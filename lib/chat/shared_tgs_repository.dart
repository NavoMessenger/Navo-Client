import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../media/shared_animation.dart';
import 'custom_emoji_frame_cache.dart';
import 'tgs_composition_repository.dart';
import 'tgs_frame_pictures.dart';

/// One composition, timeline and recorded current frame per logical TGS
/// source. Placements own only leases and can paint the same [ui.Picture].
class SharedTgsRepository {
  SharedTgsRepository._();

  static final shared = SharedTgsRepository._();
  static const inactiveGrace = Duration(seconds: 2);

  final Map<SharedAnimationSourceKey, _SharedTgsEntry> _entries = {};
  final _pictureHistory = TgsPictureHistory();
  int _loads = 0;
  int _failures = 0;

  Future<SharedTgsLease?> acquire({
    required SharedAnimationSourceKey key,
    required String path,
    FrameRate? frameRate,
    double? Function()? loadPriority,
  }) async {
    var entry = _entries[key];
    if (entry == null || entry.path != path || entry.disposed) {
      entry?.dispose();
      entry = _SharedTgsEntry(path: path, history: _pictureHistory);
      _entries[key] = entry;
      _loads++;
      entry.load = _load(key, entry, path, frameRate);
    }
    entry.releaseTimer?.cancel();
    entry.releaseTimer = null;
    entry.references++;
    final request = Object();
    if (!entry.loadComplete) {
      entry.demands[request] = loadPriority ?? _unconditionalPriority;
    }
    final loaded = await entry.load;
    entry.demands.remove(request);
    if (loaded == null ||
        entry.disposed ||
        !identical(_entries[key], entry) ||
        (loadPriority != null && loadPriority() == null)) {
      _releaseEntry(key, entry, immediate: true);
      return null;
    }
    return SharedTgsLease._(this, key, entry, loaded);
  }

  static double _unconditionalPriority() => 0;

  Future<_LoadedTgs?> _load(
    SharedAnimationSourceKey key,
    _SharedTgsEntry entry,
    String path,
    FrameRate? frameRate,
  ) async {
    final composition = await TgsCompositionRepository.shared.acquire(
      key: '${key.accountSlot}:${key.fileId}',
      path: path,
      loadPriority: entry.loadPriority,
    );
    final stillNeeded = entry.loadPriority() != null;
    entry.loadComplete = true;
    entry.demands.clear();
    if (composition == null || entry.disposed) {
      composition?.release();
      if (stillNeeded) _failures++;
      return null;
    }
    return _LoadedTgs(
      composition: composition,
      drawable: LottieDrawable(composition.composition, frameRate: frameRate),
      epochMs: AnimationFrameClock.shared.elapsedMilliseconds,
    );
  }

  void _release(SharedTgsLease lease, {bool immediate = false}) {
    if (lease._released) return;
    lease._released = true;
    _releaseEntry(lease.key, lease._entry, immediate: immediate);
  }

  void _releaseEntry(
    SharedAnimationSourceKey key,
    _SharedTgsEntry entry, {
    bool immediate = false,
  }) {
    if (entry.references > 0) entry.references--;
    if (entry.references != 0 || entry.disposed) return;
    entry.pictures?.clearHistory();
    entry.releaseTimer?.cancel();
    if (immediate) {
      if (identical(_entries[key], entry)) _entries.remove(key);
      entry.dispose();
      return;
    }
    entry.releaseTimer = Timer(inactiveGrace, () {
      entry.releaseTimer = null;
      if (entry.references != 0 || !identical(_entries[key], entry)) return;
      _entries.remove(key);
      entry.dispose();
    });
  }

  void clearInactive() {
    for (final item in _entries.entries.toList(growable: false)) {
      if (item.value.references != 0) continue;
      _entries.remove(item.key);
      item.value.dispose();
    }
  }

  /// Repaintable loop history is separate from each source's current picture.
  /// Dropping history cannot blank a mounted sticker or reset its timeline.
  void clearPictureHistory() => _pictureHistory.clear();

  void clearAll() {
    for (final entry in _entries.values) {
      entry.dispose();
    }
    _entries.clear();
  }

  Map<String, int> get debugSnapshot => <String, int>{
    'sources': _entries.length,
    'placements': _entries.values.fold(
      0,
      (sum, entry) => sum + entry.references,
    ),
    'pictures': _entries.values
        .where((entry) => entry.pictures?.hasPicture ?? false)
        .length,
    'historyPictures': _pictureHistory.length,
    'historyBytes': _pictureHistory.bytes,
    'loads': _loads,
    'failures': _failures,
  };
}

class SharedTgsLease implements SharedAnimationLease {
  SharedTgsLease._(this._repository, this.key, this._entry, this._loaded);

  final SharedTgsRepository _repository;
  @override
  final SharedAnimationSourceKey key;
  final _SharedTgsEntry _entry;
  final _LoadedTgs _loaded;
  bool _released = false;
  bool _visible = true;
  double _distance = 0;
  double? _paintedFrame;

  @override
  int? get textureId => null;

  @override
  Size get decodedSize => Size.square(key.physicalSizeBucket.toDouble());

  @override
  bool get firstFrameReady => !_entry.disposed;

  int get durationMs => _loaded.durationMs;

  double progressAt(int elapsedMs) {
    if (_released || _entry.disposed) return 0;
    final duration = _loaded.durationMs <= 0 ? 1000 : _loaded.durationMs;
    final elapsed = (elapsedMs - _loaded.epochMs).clamp(0, 1 << 31);
    return key.mode == SharedAnimationMode.loop
        ? (elapsed % duration) / duration
        : (elapsed / duration).clamp(0.0, 1.0);
  }

  bool get completed =>
      key.mode == SharedAnimationMode.oncePerVisibility &&
      progressAt(AnimationFrameClock.shared.elapsedMilliseconds) >= 1;

  double _paintProgress(int fps) {
    if (completed) return 1;
    final elapsed = AnimationFrameClock.shared.elapsedMilliseconds;
    final interval = (1000 / fps).round();
    return progressAt((elapsed ~/ interval) * interval);
  }

  double _frameFor(double progress) =>
      _loaded.drawable.composition.roundProgress(
        progress,
        frameRate: _loaded.drawable.frameRate ?? FrameRate.composition,
      );

  /// Compare with this placement's last paint, not a source-wide flag: every
  /// placement must see a new frame even when another placement painted first.
  bool get needsRepaint {
    if (_released || _entry.disposed || !_visible) return false;
    final fps = AnimationResourceGovernor.shared.frameRateFor(_distance);
    return fps > 0 && _paintedFrame != _frameFor(_paintProgress(fps));
  }

  bool paint(Canvas canvas, Rect destination, {Color? tint}) {
    if (_released || _entry.disposed || !_visible || destination.isEmpty) {
      return false;
    }
    final fps = AnimationResourceGovernor.shared.frameRateFor(_distance);
    if (fps == 0) return false;
    final progress = _paintProgress(fps);
    final picture = _entry.pictureFor(
      _loaded,
      progress,
      key.physicalSizeBucket,
      cacheHistory: key.mode == SharedAnimationMode.loop,
    );
    if (picture == null) return false;
    _paintedFrame = _frameFor(progress);
    canvas.save();
    canvas.translate(destination.left, destination.top);
    canvas.scale(
      destination.width / key.physicalSizeBucket,
      destination.height / key.physicalSizeBucket,
    );
    if (tint != null) {
      canvas.saveLayer(
        Offset.zero & Size.square(key.physicalSizeBucket.toDouble()),
        Paint()..colorFilter = ColorFilter.mode(tint, BlendMode.srcATop),
      );
    }
    canvas.drawPicture(picture);
    if (tint != null) canvas.restore();
    canvas.restore();
    return true;
  }

  @override
  void updateVisibility({
    required bool visible,
    required double normalizedDistanceToCenter,
  }) {
    _visible = visible;
    _distance = normalizedDistanceToCenter.clamp(0.0, 1.0);
  }

  @override
  void release() => _repository._release(this);
  void releaseImmediately() => _repository._release(this, immediate: true);
}

class _SharedTgsEntry {
  _SharedTgsEntry({required this.path, required this.history});

  final String path;
  final TgsPictureHistory history;
  late Future<_LoadedTgs?> load;
  int references = 0;
  Timer? releaseTimer;
  TgsFramePictures? pictures;
  bool disposed = false;
  bool loadComplete = false;
  final demands = <Object, double? Function()>{};

  double? loadPriority() {
    if (disposed) return null;
    double? best;
    for (final demand in demands.values) {
      final value = demand();
      if (value != null && (best == null || value < best)) best = value;
    }
    return best;
  }

  ui.Picture? pictureFor(
    _LoadedTgs loaded,
    double progress,
    int size, {
    required bool cacheHistory,
  }) {
    if (disposed) return null;
    pictures ??= TgsFramePictures(
      drawable: loaded.drawable,
      size: size,
      history: history,
      cacheHistory: cacheHistory,
    );
    return pictures!.pictureFor(progress);
  }

  void dispose() {
    if (disposed) return;
    disposed = true;
    releaseTimer?.cancel();
    releaseTimer = null;
    pictures?.dispose();
    pictures = null;
    load.then((loaded) => loaded?.composition.release());
  }
}

class _LoadedTgs {
  _LoadedTgs({
    required this.composition,
    required this.drawable,
    required this.epochMs,
  });

  final TgsCompositionLease composition;
  final LottieDrawable drawable;
  final int epochMs;
  int get durationMs => composition.composition.duration.inMilliseconds;
}
