import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'wallpaper_render_policy.dart';

abstract final class FreeformGradientCodec {
  // Cache the working set, not an entire animation cycle. Visible consumers
  // share the same clock and in-flight decode; old phases are reconstructible.
  static const int _maxCachedImages =
      WallpaperRenderPolicy.gradientFrameEntries;
  static const int _maxCacheBytes = WallpaperRenderPolicy.gradientFrameBytes;
  static int _cacheBytes = 0;
  static int _cacheHits = 0;
  static int _generated = 0;
  static final _worker = _GradientWorker();
  static Future<void> shutdownWorker() => _worker.shutdown();
  static Map<String, int> get debugSnapshot => {
    'wallpaper_cache_bytes': _cacheBytes,
    'wallpaper_cache_hits': _cacheHits,
    'wallpaper_geometry_bytes':
        _GradientGeometry.cached?.coordinates.lengthInBytes ?? 0,
    'wallpaper_geometry_builds': _GradientGeometry.builds,
    'wallpaper_generated': _generated,
    'wallpaper_inflight': _inflight.length,
    'wallpaper_worker_pending': _worker.pending,
  };
  static const int _progressSteps = 32;
  // The canonical Telegram freeform frame is only 60x80. Spawning a fresh
  // isolate for each animation phase costs substantially more CPU, memory and
  // threads than its bounded pixel walk. Truly large custom previews still run
  // off the UI isolate.
  static const int _synchronousPixelLimit = 16 * 1024;

  /// Canonical images are owned exclusively by this LRU. Callers receive a
  /// clone and therefore may safely dispose their frame without invalidating
  /// another mounted wallpaper (and vice versa on memory pressure).
  static final Map<String, ui.Image> _cache = {};
  static final Map<String, _GradientRequest> _inflight = {};
  static int _generation = 0;

  static const int freeformWidth = WallpaperRenderPolicy.gradientWidth;
  static const int freeformHeight = WallpaperRenderPolicy.gradientHeight;

  static String frameIdentity({
    required List<Color> colors,
    required int width,
    required int height,
    required int phase,
    required double progress,
  }) {
    final p = (progress.clamp(0.0, 1.0) * _progressSteps).round();
    final buf = StringBuffer('$width×$height@$phase:$p|');
    for (final c in colors) {
      buf.write(c.toARGB32().toRadixString(16));
      buf.write(',');
    }
    return buf.toString();
  }

  static Future<ui.Image?> render({
    required List<Color> colors,
    required int width,
    required int height,
    int phase = 0,
    double progress = 1,
  }) async {
    if (colors.isEmpty || width <= 0 || height <= 0) return null;
    final key = frameIdentity(
      colors: colors,
      width: width,
      height: height,
      phase: phase,
      progress: progress,
    );
    final cached = _cache.remove(key);
    if (cached != null) {
      // remove + insert is the access-order touch for this compact LRU.
      _cache[key] = cached;
      _cacheHits++;
      return cached.clone();
    }

    final generation = _generation;
    var request = _inflight[key];
    if (request == null || request.generation != generation) {
      request = _GradientRequest(
        generation,
        () => _renderCanonical(
          key: key,
          generation: generation,
          colors: colors,
          width: width,
          height: height,
          phase: phase,
          progress: progress,
        ),
      );
      _inflight[key] = request;
    }
    request.waiters++;
    try {
      final image = await request.future;
      return image?.clone();
    } finally {
      request.waiters--;
      if (request.waiters == 0) {
        if (identical(_inflight[key], request)) _inflight.remove(key);
        request.image?.dispose();
      }
    }
  }

  static Future<ui.Image?> _renderCanonical({
    required String key,
    required int generation,
    required List<Color> colors,
    required int width,
    required int height,
    required int phase,
    required double progress,
  }) async {
    try {
      final argb = [for (final c in colors) c.toARGB32()];
      final job = (
        argb: argb,
        width: width,
        height: height,
        phase: phase,
        progress: progress,
      );
      final pixels = width * height <= _synchronousPixelLimit
          ? _renderRgbaIsolate(job)
          : await _worker.render(job);
      if (generation != _generation) return null;
      final image = await _decodeRgba(pixels, width, height);
      _generated++;
      if (image == null) return null;
      if (generation != _generation) {
        image.dispose();
        return null;
      }
      final bytes = image.width * image.height * 4;
      if (bytes <= _maxCacheBytes) {
        final replaced = _cache.remove(key);
        if (replaced != null) {
          _cacheBytes -= replaced.width * replaced.height * 4;
          replaced.dispose();
        }
        // Requests and the LRU own separate handles. Clearing/evicting the
        // cache cannot invalidate a frame still awaited by another consumer.
        _cache[key] = image.clone();
        _cacheBytes += bytes;
        while (_cache.length > _maxCachedImages ||
            _cacheBytes > _maxCacheBytes) {
          final evicted = _cache.remove(_cache.keys.first)!;
          _cacheBytes -= evicted.width * evicted.height * 4;
          evicted.dispose();
        }
      }
      return image;
    } catch (_) {
      return null;
    }
  }

  /// Drops cache ownership under engine/watchdog memory pressure. Mounted
  /// widgets keep independent clones, so their current frame remains sharp.
  static void clearForMemoryPressure() {
    _generation++;
    _inflight.clear();
    final images = _cache.values.toList(growable: false);
    _cache.clear();
    _cacheBytes = 0;
    _GradientGeometry.cached = null;
    _worker.releaseWhenIdle();
    for (final image in images) {
      image.dispose();
    }
  }

  @visibleForTesting
  static int get cachedImageCountForTesting => _cache.length;

  @visibleForTesting
  static int get maxCachedImagesForTesting => _maxCachedImages;

  @visibleForTesting
  static int get progressStepsForTesting => _progressSteps;

  @visibleForTesting
  static void clearForTesting() => clearForMemoryPressure();

  static Future<ui.Image?> _decodeRgba(
    Uint8List pixels,
    int width,
    int height,
  ) {
    final completer = Completer<ui.Image?>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// Exposes the isolate pixel walk for unit tests.
  @visibleForTesting
  static Uint8List renderPixelsForTesting({
    required List<int> argb,
    required int width,
    required int height,
    int phase = 0,
    double progress = 1,
  }) {
    return _renderRgbaIsolate((
      argb: argb,
      width: width,
      height: height,
      phase: phase,
      progress: progress,
    ));
  }
}

class _GradientRequest {
  _GradientRequest(this.generation, Future<ui.Image?> Function() load) {
    future = load().then((value) {
      image = value;
      return value;
    });
  }
  final int generation;
  late final Future<ui.Image?> future;
  ui.Image? image;
  int waiters = 0;
}

typedef _GradientJob = ({
  List<int> argb,
  int width,
  int height,
  int phase,
  double progress,
});

/// One reusable worker for large previews; normal 60x80 frames stay synchronous.
class _GradientWorker {
  Isolate? _isolate;
  SendPort? _port;
  Future<void> _tail = Future.value();
  Timer? _idle;
  int pending = 0;
  bool _releaseRequested = false;

  Future<Uint8List> render(_GradientJob job) {
    pending++;
    _idle?.cancel();
    final result = Completer<Uint8List>();
    _tail = _tail.then((_) async {
      final reply = ReceivePort();
      try {
        if (_port == null) {
          final ready = ReceivePort();
          try {
            _isolate = await Isolate.spawn(_gradientWorkerMain, ready.sendPort);
            _port =
                await ready.first.timeout(const Duration(seconds: 10))
                    as SendPort;
          } finally {
            ready.close();
          }
        }
        _port!.send((job, reply.sendPort));
        final data = await reply.first.timeout(const Duration(seconds: 30));
        if (data is! TransferableTypedData) {
          throw StateError('Gradient render failed');
        }
        result.complete(data.materialize().asUint8List());
      } catch (error, stack) {
        _stop();
        result.completeError(error, stack);
      } finally {
        reply.close();
        pending--;
        if (pending == 0) {
          if (_releaseRequested) {
            _stop();
          } else {
            _idle = Timer(const Duration(seconds: 30), _stop);
          }
        }
      }
    });
    return result.future;
  }

  Future<void> shutdown() => _tail.whenComplete(_stop);

  void releaseWhenIdle() {
    _releaseRequested = true;
    if (pending == 0) _stop();
  }

  void _stop() {
    _idle?.cancel();
    _idle = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _port = null;
    _releaseRequested = false;
  }
}

void _gradientWorkerMain(SendPort ready) {
  final requests = ReceivePort();
  ready.send(requests.sendPort);
  requests.listen((dynamic message) {
    final (job, reply) = message as (_GradientJob, SendPort);
    try {
      reply.send(TransferableTypedData.fromList([_renderRgbaIsolate(job)]));
    } catch (_) {
      reply.send(null);
    }
  });
}

/// Isolate entry: pixel walk → RGBA bytes (avoids freezing the UI isolate).
Uint8List _renderRgbaIsolate(
  ({List<int> argb, int width, int height, int phase, double progress}) job,
) {
  final colors = job.argb;
  final width = job.width;
  final height = job.height;
  final phase = job.phase.clamp(0, 7);
  final progress = job.progress.clamp(0.0, 1.0);
  // Official: 4th color == 0 → 3 colors (alpha bytes included in the check).
  final count = colors.length >= 4 && colors[3] != 0 ? 4 : 3;

  final previousPhase = phase + 1 > 7 ? 0 : phase + 1;
  final previous = _gatherPositions(previousPhase);
  final current = _gatherPositions(phase);

  final positions = <List<double>>[
    for (var i = 0; i < 4; i++)
      [
        previous[i][0] + (current[i][0] - previous[i][0]) * progress,
        previous[i][1] + (current[i][1] - previous[i][1]) * progress,
      ],
  ];
  final out = Uint8List(width * height * 4);
  var o = 0;
  final geometry = _GradientGeometry.forSize(width, height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final index = (y * width + x) * 2;
      final point = geometry == null
          ? _swirlPoint(x, y, width, height)
          : (geometry.coordinates[index], geometry.coordinates[index + 1]);
      final pixelX = point.$1;
      final pixelY = point.$2;

      var distanceSum = 0.0;
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      for (var i = 0; i < count; i++) {
        final colorPos = positions[i];
        final dx = pixelX - colorPos[0];
        final dy = pixelY - colorPos[1];
        var distance = math.max(0.0, 0.9 - math.sqrt(dx * dx + dy * dy));
        distance = distance * distance * distance * distance;
        distanceSum += distance;
        final c = colors[i];
        r += distance * ((c >> 16) & 0xFF);
        g += distance * ((c >> 8) & 0xFF);
        b += distance * (c & 0xFF);
      }
      if (distanceSum <= 0) {
        out[o++] = 0;
        out[o++] = 0;
        out[o++] = 0;
        out[o++] = 255;
        continue;
      }
      out[o++] = (r / distanceSum).round().clamp(0, 255);
      out[o++] = (g / distanceSum).round().clamp(0, 255);
      out[o++] = (b / distanceSum).round().clamp(0, 255);
      out[o++] = 255;
    }
  }
  return out;
}

const _basePositions = <List<double>>[
  [0.80, 0.10],
  [0.60, 0.20],
  [0.35, 0.25],
  [0.25, 0.60],
  [0.20, 0.90],
  [0.40, 0.80],
  [0.65, 0.75],
  [0.75, 0.40],
];

List<List<double>> _gatherPositions(int phase) {
  final positions = <List<double>>[];
  for (var i = 0; i < 4; i++) {
    var pos = phase + i * 2;
    while (pos >= 8) {
      pos -= 8;
    }
    final p = _basePositions[pos];
    positions.add([p[0], 1.0 - p[1]]);
  }
  return positions;
}

(double, double) _swirlPoint(int x, int y, int width, int height) {
  final centerDistanceY = y / height - 0.5;
  final centerDistanceX = x / width - 0.5;
  final centerDistanceY2 = centerDistanceY * centerDistanceY;
  final distance = math.sqrt(
    centerDistanceX * centerDistanceX + centerDistanceY2,
  );
  final factor = 0.35 * distance;
  final theta = factor * factor * 0.8 * 8.0;
  final sinTheta = math.sin(theta);
  final cosTheta = math.cos(theta);
  return (
    (0.5 + centerDistanceX * cosTheta - centerDistanceY * sinTheta).clamp(
      0.0,
      1.0,
    ),
    (0.5 + centerDistanceX * sinTheta + centerDistanceY * cosTheta).clamp(
      0.0,
      1.0,
    ),
  );
}

/// Like the official iOS swirl map, geometry depends on dimensions, not the
/// palette or animation phase. One bounded map serves all frames per isolate.
class _GradientGeometry {
  _GradientGeometry(this.width, this.height)
    : coordinates = Float64List(width * height * 2) {
    var i = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final point = _swirlPoint(x, y, width, height);
        coordinates[i++] = point.$1;
        coordinates[i++] = point.$2;
      }
    }
  }
  final int width;
  final int height;
  final Float64List coordinates;
  static _GradientGeometry? cached;
  static int builds = 0;
  static _GradientGeometry? forSize(int width, int height) {
    if (width * height > WallpaperRenderPolicy.geometryMapPixels) return null;
    if (cached?.width == width && cached?.height == height) return cached;
    builds++;
    return cached = _GradientGeometry(width, height);
  }
}
