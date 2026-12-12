import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:image/image.dart' as img;

import 'media_work_pool.dart';

class _CancelledVideoProbe implements Exception {
  const _CancelledVideoProbe();
}

class LocalVideoInfo {
  const LocalVideoInfo(this.metadata, this.thumbnail, this.posterAttempted);
  final fvp.FvpMediaProbeResult metadata;
  final Uint8List? thumbnail;
  final bool posterAttempted;
}

Uint8List _encodePoster(
  (TransferableTypedData, int, int, int, double, bool) input,
) {
  var frame = img.Image.fromBytes(
    width: input.$2,
    height: input.$3,
    bytes: input.$1.materialize(),
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  if (input.$5.isFinite && input.$5 > 0 && input.$5 != 1) {
    frame = img.copyResize(
      frame,
      width: (frame.width * input.$5).round().clamp(1, input.$6 ? 1440 : 640),
      height: frame.height,
    );
  }
  if (input.$4 != 0) frame = img.copyRotate(frame, angle: input.$4);
  return input.$6
      ? img.encodePng(frame, level: 1)
      : img.encodeJpg(frame, quality: 75);
}

/// Exact-file identity, bounded LRU, shared in-flight work. No Flutter texture
/// is created for a thumbnail, including on Android's static-preview path.
typedef LocalVideoProbe =
    Future<fvp.FvpMediaProbeResult?> Function(
      String path, {
      bool includePreview,
    });

class LocalVideoMetadata {
  LocalVideoMetadata({
    this.capacity = 64,
    LocalVideoProbe? probe,
    this.losslessPoster = false,
    this.maximumPosterBytes = 8 << 20,
  }) : assert(capacity >= 0),
       assert(maximumPosterBytes >= 0),
       _probe = probe ?? fvp.probeMediaMetadata;
  final LocalVideoProbe _probe;
  static final shared = LocalVideoMetadata();
  static final chatPoster = LocalVideoMetadata(
    capacity: 24,
    losslessPoster: true,
    probe: (path, {bool includePreview = false}) => fvp.probeMediaMetadata(
      path,
      includePreview: includePreview,
      previewMaxEdge: 720,
      skipDarkPreroll: true,
      sdrPreviewOnly: true,
    ),
  );
  final int capacity;
  final bool losslessPoster;
  final int maximumPosterBytes;
  int _posterBytes = 0;
  final _cache = <String, LocalVideoInfo>{};
  final _flights = <String, Future<LocalVideoInfo?>>{};

  Future<LocalVideoInfo?> load(
    String path, {
    bool thumbnail = false,
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return null;
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) return null;
    final key = '$path:${stat.size}:${stat.modified.microsecondsSinceEpoch}';
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      if (!thumbnail || cached.posterAttempted) return cached;
    }
    final pending = _flights[key];
    if (pending != null) {
      LocalVideoInfo? value;
      try {
        value = await pending;
      } on _CancelledVideoProbe {
        if (isCurrent?.call() == false) return null;
        return load(path, thumbnail: thumbnail, isCurrent: isCurrent);
      }
      if (thumbnail && value != null && !value.posterAttempted) {
        return load(path, thumbnail: true, isCurrent: isCurrent);
      }
      return value;
    }
    final future = MediaWorkPool.shared.run(() async {
      if (isCurrent?.call() == false) throw const _CancelledVideoProbe();
      final metadata = await _probe(path, includePreview: thumbnail);
      if (metadata == null) return null;
      Uint8List? poster;
      final rgba = metadata.previewRgba;
      if (rgba != null &&
          metadata.previewWidth > 0 &&
          metadata.previewHeight > 0 &&
          rgba.length == metadata.previewWidth * metadata.previewHeight * 4) {
        poster = await compute(_encodePoster, (
          TransferableTypedData.fromList([rgba]),
          metadata.previewWidth,
          metadata.previewHeight,
          metadata.rotationDegrees,
          metadata.pixelAspectRatio,
          losslessPoster,
        ));
      }
      // Cache encoded posters, not the larger native readback buffer.
      final compact = fvp.FvpMediaProbeResult(
        width: metadata.width,
        height: metadata.height,
        durationMilliseconds: metadata.durationMilliseconds,
        rotationDegrees: metadata.rotationDegrees,
        pixelAspectRatio: metadata.pixelAspectRatio,
      );
      final info = LocalVideoInfo(compact, poster, thumbnail);
      final previous = _cache.remove(key);
      _posterBytes -= previous?.thumbnail?.lengthInBytes ?? 0;
      _cache[key] = info;
      _posterBytes += poster?.lengthInBytes ?? 0;
      while (_cache.length > capacity || _posterBytes > maximumPosterBytes) {
        final removed = _cache.remove(_cache.keys.first);
        _posterBytes -= removed?.thumbnail?.lengthInBytes ?? 0;
      }
      return info;
    });
    _flights[key] = future;
    try {
      return await future;
    } on _CancelledVideoProbe {
      return null;
    } finally {
      unawaited(_flights.remove(key));
    }
  }
}
