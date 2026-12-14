import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'transition_coordinator.dart';
import 'visual_activity.dart';

/// Lets Impeller age out offscreen textures after resizing, navigation or hide.
/// Its render target cache expires unused targets by rendered frames, so a
/// static scene can otherwise hold the previous scene's textures indefinitely.
class MacosRenderTargetRetirement with WidgetsBindingObserver {
  MacosRenderTargetRetirement(this._windowVisible, {bool watchIdle = false}) {
    _physicalSize = _binding.platformDispatcher.implicitView?.physicalSize;
    _wasAnimating = _motion.profile.isAnimating;
    _binding.addObserver(this);
    _motion.addListener(_motionChanged);
    if (watchIdle) _observeIdle();
  }

  static const _settleDelay = Duration(milliseconds: 160);
  // Impeller keeps an unused target for four more frames. Allow one frame
  // for the new scene and five more for eviction.
  static const _settleFrames = 6;

  final bool Function() _windowVisible;
  final _binding = WidgetsBinding.instance;
  final _motion = TransitionCoordinator.shared;
  Size? _physicalSize;
  late bool _wasAnimating;
  bool _callbackPending = false;
  bool _offscreenPending = false;
  bool _disposed = false;
  int _remaining = 0;
  Timer? _fallback;
  Timer? _idleTimer;

  // A post-frame callback does not request a frame. While the window is
  // rendering, use one timer per quiet interval, not one per vsync.
  void _observeIdle() {
    _binding.addPostFrameCallback((_) {
      if (_disposed) return;
      _armIdleCheck();
    });
  }

  void _armIdleCheck() {
    final dispatcher = _binding.platformDispatcher;
    final frame = dispatcher.frameData.frameNumber;
    _idleTimer = Timer(const Duration(seconds: 4), () {
      _idleTimer = null;
      if (_disposed) return;
      if (_canRender && frame != dispatcher.frameData.frameNumber) {
        _armIdleCheck();
        return;
      }
      _observeIdle();
      unawaited(
        retireOffscreenWhile(
          () =>
              _canRender &&
              !_wasAnimating &&
              !_binding.hasScheduledFrame &&
              frame == dispatcher.frameData.frameNumber,
        ),
      );
    });
  }

  bool get _canRender =>
      _windowVisible() &&
      isVisualForegroundLifecycle(_binding.lifecycleState) &&
      _binding.framesEnabled;

  /// A snapshot uses the same Impeller render target cache without submitting
  /// anything to the window. Its last frame and widget state stay available.
  Future<void> retireOffscreenWhile(bool Function() canContinue) async {
    if (_disposed || _offscreenPending || !canContinue()) return;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
    final picture = recorder.endRecording();
    _offscreenPending = true;
    try {
      for (var i = 0; i < _settleFrames; i++) {
        if (_disposed || !canContinue()) break;
        final image = await picture.toImage(1, 1);
        image.dispose();
      }
    } finally {
      picture.dispose();
      _offscreenPending = false;
    }
  }

  @override
  void didChangeMetrics() {
    final size = _binding.platformDispatcher.implicitView?.physicalSize;
    final previous = _physicalSize;
    _physicalSize = size;
    if (size == null ||
        size.isEmpty ||
        previous == null ||
        previous.isEmpty ||
        size == previous) {
      return;
    }
    if (!_wasAnimating) _observeSettledFrames();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isVisualForegroundLifecycle(state)) _cancel();
  }

  void _motionChanged() {
    final animating = _motion.profile.isAnimating;
    if (animating == _wasAnimating) return;
    _wasAnimating = animating;
    if (animating) {
      _cancel();
    } else {
      _observeSettledFrames();
    }
  }

  void _observeSettledFrames() {
    if (!_canRender) return;
    _remaining = _settleFrames;
    _fallback?.cancel();
    // Count frames already produced by normal rendering first.
    _fallback = Timer(_settleDelay, () {
      _fallback = null;
      if (_canRender) {
        _binding.ensureVisualUpdate();
      } else {
        _cancel();
      }
    });
    _observeNextFrame();
  }

  void _observeNextFrame() {
    if (_callbackPending) return;
    _callbackPending = true;
    _binding.addPostFrameCallback((_) {
      _callbackPending = false;
      if (_remaining == 0) return;
      _remaining--;
      if (!_canRender || _remaining == 0) {
        _cancel();
        return;
      }
      _observeNextFrame();
      if (_fallback == null) _binding.ensureVisualUpdate();
    });
  }

  void _cancel() {
    _remaining = 0;
    _fallback?.cancel();
    _fallback = null;
  }

  void dispose() {
    _disposed = true;
    _idleTimer?.cancel();
    _cancel();
    _binding.removeObserver(this);
    _motion.removeListener(_motionChanged);
  }
}
