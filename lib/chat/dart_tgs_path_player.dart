import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import 'custom_emoji_frame_cache.dart';
import 'tgs_composition_repository.dart';

/// Pure-Dart Lottie player for callers that already own a local `.tgs` path.
class DartTgsPathPlayer extends StatefulWidget {
  const DartTgsPathPlayer({
    super.key,
    required this.cacheKey,
    required this.path,
    this.active = true,
    this.loop = true,
    this.fallback = const SizedBox.expand(),
    this.onCompleted,
  });

  final String cacheKey;
  final String path;
  final bool active;
  final bool loop;
  final Widget fallback;
  final VoidCallback? onCompleted;

  @override
  State<DartTgsPathPlayer> createState() => _DartTgsPathPlayerState();
}

class _DartTgsPathPlayerState extends State<DartTgsPathPlayer>
    with TickerProviderStateMixin {
  TgsCompositionLease? _lease;
  LottieDrawable? _drawable;
  AnimationController? _controller;
  int _generation = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(DartTgsPathPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.path != widget.path ||
        oldWidget.loop != widget.loop) {
      _release();
      unawaited(_load());
    } else if (oldWidget.active != widget.active) {
      _applyActive();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _failed = false;
    final lease = await TgsCompositionRepository.shared.acquire(
      key: widget.cacheKey,
      path: widget.path,
      loadPriority: () => mounted && generation == _generation ? 0 : null,
    );
    if (!mounted || generation != _generation) {
      lease?.release();
      return;
    }
    if (lease == null) {
      setState(() => _failed = true);
      return;
    }
    final drawable = LottieDrawable(lease.composition);
    final controller = AnimationController(
      vsync: this,
      duration: lease.composition.duration,
    );
    if (!widget.loop) {
      controller.addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onCompleted?.call();
      });
    }
    _lease = lease;
    _drawable = drawable;
    _controller = controller;
    _applyActive();
    setState(() {});
  }

  void _applyActive() {
    final controller = _controller;
    if (controller == null) return;
    if (!widget.active) {
      controller.stop();
    } else if (widget.loop) {
      unawaited(controller.repeat());
    } else if (!controller.isCompleted) {
      unawaited(controller.forward());
    }
  }

  void _release() {
    _generation++;
    _controller?.dispose();
    _controller = null;
    _drawable = null;
    _lease?.release();
    _lease = null;
  }

  void _paintFailed() {
    if (mounted && !_failed) {
      _controller?.stop();
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final drawable = _drawable;
    final controller = _controller;
    if (_failed || drawable == null || controller == null) {
      return widget.fallback;
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => CustomPaint(
        painter: _DartTgsPainter(
          drawable: drawable,
          progress: controller.value,
          onFailed: _paintFailed,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DartTgsPainter extends CustomPainter {
  const _DartTgsPainter({
    required this.drawable,
    required this.progress,
    required this.onFailed,
  });

  final LottieDrawable drawable;
  final double progress;
  final VoidCallback onFailed;

  @override
  void paint(Canvas canvas, Size size) {
    final saveCount = canvas.getSaveCount();
    try {
      drawable.setProgress(progress);
      drawable.draw(
        canvas,
        Offset.zero & size,
        fit: BoxFit.contain,
        alignment: Alignment.center,
      );
      CustomEmojiFrameCache.shared.recordDraw();
    } catch (_) {
      while (canvas.getSaveCount() > saveCount) {
        canvas.restore();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => onFailed());
    }
  }

  @override
  bool shouldRepaint(_DartTgsPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.drawable != drawable;
}
