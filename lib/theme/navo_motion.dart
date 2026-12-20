import 'package:flutter/material.dart';

import 'adaptive_glass.dart';
import 'app_theme.dart';
import 'glass_performance_controller.dart';

/// Per-window policy. Sample once when an interaction starts. No global clock.
enum MotionLevel {
  off,
  light,
  normal,
  rich;

  static MotionLevel of(BuildContext context) {
    if (AppMotion.reduced(context) || !TickerMode.valuesOf(context).enabled) {
      return off;
    }
    final scope = GlassPerformanceScope.maybeOf(context);
    if (scope == null) return normal;
    if (scope.motionLimited || scope.mode == GlassPerformanceMode.powerSave) {
      return light;
    }
    if (scope.mode == GlassPerformanceMode.effects) return rich;
    return switch (scope.motionTier) {
      GlassPerformanceTier.minimal => light,
      GlassPerformanceTier.standard ||
      GlassPerformanceTier.premiumLite => normal,
      GlassPerformanceTier.premium => rich,
    };
  }

  Duration time(int low, int medium, int high) => Duration(
    milliseconds: switch (this) {
      off => 0,
      light => low,
      normal => medium,
      rich => high,
    },
  );
  bool get spatial => this == normal || this == rich;
}

enum MotionKind { pop, enter, send, receive, move, pane, expand, celebrate }

/// Keeps the real child mounted. Unlike a cross-fade, never retains an old
/// editor, media player, account, or message. Idle rows own no ticker.
class MotionCue extends StatefulWidget {
  const MotionCue({
    super.key,
    required this.child,
    this.event,
    this.initial = false,
    this.kind = MotionKind.pop,
    this.distance = 0,
    this.enabled = true,
    this.anchor = Alignment.center,
    this.origin,
  });
  final Widget child;
  final Object? event;
  final bool initial, enabled;
  final MotionKind kind;
  final double distance;
  final AlignmentGeometry anchor;
  final Offset? origin;
  @override
  State<MotionCue> createState() => _MotionCueState();
}

class _MotionCueState extends State<MotionCue> with TickerProviderStateMixin {
  AnimationController? _controller;
  MotionLevel _level = MotionLevel.off;
  bool _first = true;
  Offset _from = Offset.zero;
  double _remaining = 0;
  Offset? _origin;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first) {
      _first = false;
      if (widget.initial) _start();
    } else if (_controller != null &&
        MotionLevel.of(context) == MotionLevel.off) {
      _stop();
    }
  }

  @override
  void didUpdateWidget(MotionCue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _stop();
    } else if (oldWidget.event != widget.event) {
      final move = widget.kind == MotionKind.move;
      final delta = move && oldWidget.event is int && widget.event is int
          ? ((oldWidget.event as int) - (widget.event as int)) * widget.distance
          : 0.0;
      _start(delta);
    }
  }

  void _start([double delta = 0]) {
    if (!widget.enabled) return;
    final level = MotionLevel.of(context);
    final kind = widget.kind;
    final rich = level == MotionLevel.rich;
    if (level == MotionLevel.off ||
        (kind == MotionKind.move &&
            (!level.spatial ||
                delta == 0 ||
                delta.abs() > widget.distance * 12))) {
      _stop();
      return;
    }
    _level = level;
    _origin = level.spatial ? widget.origin : null;
    final dx = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    _from = !level.spatial
        ? Offset.zero
        : switch (kind) {
            MotionKind.move => Offset(0, delta + _from.dy * _remaining),
            MotionKind.send => Offset((rich ? -32 : -12) * dx, rich ? 38 : 22),
            MotionKind.receive => Offset(-8 * dx, 8),
            MotionKind.pane => Offset((rich ? 28 : 14) * dx, 0),
            MotionKind.enter ||
            MotionKind.celebrate => Offset(0, rich ? 14 : 8),
            _ => Offset.zero,
          };
    final controller = _controller ??= AnimationController(vsync: this)
      ..addStatusListener(_status);
    controller.duration = switch (kind) {
      MotionKind.send => level.time(95, 195, 255),
      MotionKind.pop => level.time(80, 135, 190),
      MotionKind.celebrate => level.time(100, 220, 320),
      _ => level.time(95, 175, 225),
    };
    controller.forward(from: 0);
    final origin = _origin;
    if (origin != null && kind == MotionKind.send) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _origin != origin || _controller != controller) return;
        final box = context.findRenderObject();
        if (box is! RenderBox ||
            !box.attached ||
            !box.hasSize ||
            box.size.height > 156) {
          return;
        }
        final local = box.globalToLocal(origin);
        if (!local.isFinite) return;
        _from = Offset(
          (local.dx - box.size.width / 2).clamp(-220.0, 0.0),
          (local.dy - box.size.height / 2).clamp(8.0, 100.0),
        );
      });
    }
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) setState(_stop);
  }

  void _stop() {
    _controller?.dispose();
    _controller = null;
    _remaining = 0;
    _origin = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller ?? kAlwaysCompleteAnimation,
    child: widget.child,
    builder: (context, child) {
      final t = _controller?.value ?? 1.0;
      final kind = widget.kind;
      final rich = _level == MotionLevel.rich;
      final move = kind == MotionKind.move;
      final spring =
          rich &&
          (kind == MotionKind.pop ||
              kind == MotionKind.celebrate ||
              kind == MotionKind.send);
      final k =
          1 -
          (spring ? const Cubic(.2, .86, .28, 1.13) : Curves.easeOutCubic)
              .transform(t);
      _remaining = k;
      final amount = !_level.spatial
          ? 0.0
          : switch (kind) {
              MotionKind.pop => rich ? .24 : .12,
              MotionKind.send => rich ? .19 : .06,
              MotionKind.celebrate => rich ? .34 : .12,
              MotionKind.expand => rich ? .14 : .06,
              MotionKind.move => rich && _from.dy > 0 ? -.012 : 0.0,
              _ => 0.0,
            };
      final offset = _from * k;
      final opacity =
          move ||
              kind == MotionKind.pane ||
              kind == MotionKind.expand && _level.spatial
          ? 1.0
          : (t * (_level == MotionLevel.light ? 1.0 : 2.8)).clamp(0.0, 1.0);
      return Transform(
        alignment: widget.anchor,
        transform: Matrix4.identity()
          ..translateByDouble(offset.dx, offset.dy, 0, 1)
          ..scaleByDouble(1 - amount * k, 1 - amount * k, 1, 1),
        child: Opacity(
          opacity: opacity,
          child: kind == MotionKind.send
              ? CustomPaint(
                  foregroundPainter: rich && t < 1 ? _SendGlint(t) : null,
                  child: child,
                )
              : child,
        ),
      );
    },
  );
}

/// A route-scoped tag. Inspectors and threads on the same route opt out.
class PeerAvatarFlight extends StatelessWidget {
  const PeerAvatarFlight({
    super.key,
    required this.chatId,
    required this.child,
  });
  final int? chatId;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (chatId == null || AppMotion.desktop(context)) return child;
    return HeroMode(
      enabled: MotionLevel.of(context) == MotionLevel.rich,
      child: Hero(
        tag: (PeerAvatarFlight, chatId),
        transitionOnUserGestures: true,
        child: child,
      ),
    );
  }
}

/// Paint only geometry after deletion. Never retain text, pixels or a media
/// player to simulate an exit.
class DismissalTrace extends StatelessWidget {
  const DismissalTrace({super.key, required this.onEnd});
  final VoidCallback onEnd;
  @override
  Widget build(BuildContext context) {
    final level = MotionLevel.of(context);
    return TweenAnimationBuilder<double>(
      duration: level.time(0, 145, 230),
      tween: Tween(begin: 0, end: 1),
      onEnd: onEnd,
      builder: (context, t, _) => CustomPaint(
        painter: _TracePainter(
          t,
          level == MotionLevel.rich,
          context.colors.linkBlue,
        ),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  _TracePainter(this.t, this.rich, this.color);
  final double t;
  final bool rich;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: .17 * (1 - t));
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * (1 - .16 * t),
      height: size.height * (1 - .88 * t),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(16)),
      paint,
    );
    if (!rich) return;
    paint.color = color.withValues(alpha: .55 * (1 - t));
    for (var i = 0; i < 18; i++) {
      final x = (i * 7 % 19 + .5) / 19;
      final y = (i * 13 % 17 + .5) / 17;
      canvas.drawCircle(
        Offset(x * size.width, y * size.height - t * (6 + i % 5 * 3)),
        (1 + i % 3) * (1 - t),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.t != t || old.rich != rich || old.color != color;
}

class _SendGlint extends CustomPainter {
  const _SendGlint(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.height > 140 || size.width < 28) return;
    final width = size.width * .26;
    final x = 6 + (size.width - width - 12) * t;
    canvas.drawLine(
      Offset(x, 1),
      Offset(x + width, 1),
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.6
        ..color = Colors.white.withValues(alpha: 1.6 * t * (1 - t)),
    );
  }

  @override
  bool shouldRepaint(_SendGlint old) => old.t != t;
}
