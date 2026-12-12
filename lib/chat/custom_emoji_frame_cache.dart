import 'package:lottie/lottie.dart';

export 'demand_animation_frame_clock.dart'
    show AnimationFrameClock, AnimationFrameCallback;

/// Dart fallback state for inline custom emoji.
///
/// The former RenderCache.raster path counted pixels instead of RGBA bytes and
/// cached every exact progress value, so its advertised 50 MB could retain
/// roughly 200 MB of ui.Image data. The pure-Dart renderer deliberately
/// performs vector drawing without a raster-frame cache.
class CustomEmojiFrameCache {
  CustomEmojiFrameCache._();
  static final shared = CustomEmojiFrameCache._();

  final Map<String, _SharedDrawableEntry> _drawables = {};
  int _draws = 0;

  CustomEmojiDrawableLease acquireDrawable(
    String key,
    LottieComposition composition,
    FrameRate? frameRate,
  ) {
    final existing = _drawables[key];
    final entry =
        existing ??
        (_drawables[key] = _SharedDrawableEntry(
          LottieDrawable(composition, frameRate: frameRate),
        ));
    entry.references++;
    return CustomEmojiDrawableLease._(this, key, entry);
  }

  void _releaseDrawable(CustomEmojiDrawableLease lease) {
    if (lease._released) return;
    lease._released = true;
    final entry = _drawables[lease.key];
    if (entry == null) return;
    entry.references--;
    if (entry.references <= 0) {
      _drawables.remove(lease.key);
    }
  }

  void recordDraw() {
    _draws++;
  }

  /// Drops every shared fallback drawable no longer owned by a visible view.
  void clearInactive() {
    _drawables.removeWhere((_, entry) => entry.references <= 0);
  }

  void clearAll() {
    clearInactive();
    _drawables.clear();
  }

  Map<String, int> get debugSnapshot => {
    'owners': _drawables.values.fold(0, (sum, item) => sum + item.references),
    'acquires': 0,
    'releases': 0,
    'draws': _draws,
    'sharedDrawables': _drawables.length,
  };
}

class _SharedDrawableEntry {
  _SharedDrawableEntry(this.drawable);

  final LottieDrawable drawable;
  int references = 0;
  double? lastProgress;
}

class CustomEmojiDrawableLease {
  CustomEmojiDrawableLease._(this._cache, this.key, this._entry);

  final CustomEmojiFrameCache _cache;
  final String key;
  final _SharedDrawableEntry _entry;
  bool _released = false;

  LottieDrawable get drawable => _entry.drawable;

  void setProgress(double progress) {
    if (_released || _entry.lastProgress == progress) return;
    _entry.lastProgress = progress;
    _entry.drawable.setProgress(progress);
  }

  void release() => _cache._releaseDrawable(this);
}
