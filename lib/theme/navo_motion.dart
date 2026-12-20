import 'dart:math' as math;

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

enum SendShape {
  text(.19),
  paragraph(.045),
  reply(.12),
  forward(.15),
  voice(.21),
  file(.16),
  sticker(.46),
  photo(.26),
  video(.23),
  album(.14);

  const SendShape(this.shrink);
  final double shrink;
}

enum MotionKind {
  call,
  counter,
  pop,
  enter,
  send,
  receive,
  move,
  pane,
  expand,
  celebrate,
}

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
    this.shape = SendShape.text,
  });
  final Widget child;
  final Object? event;
  final bool initial, enabled;
  final MotionKind kind;
  final double distance;
  final AlignmentGeometry anchor;
  final Offset? origin;
  final SendShape shape;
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
            MotionKind.counter => Offset(0, rich ? 7 : 4),
            MotionKind.send => switch (widget.shape) {
              SendShape.paragraph => Offset(0, rich ? 22 : 12),
              SendShape.forward => Offset((rich ? -42 : -18) * dx, 6),
              SendShape.voice => Offset(0, rich ? 44 : 20),
              SendShape.sticker => Offset(-18 * dx, rich ? 66 : 32),
              _ => Offset((rich ? -32 : -12) * dx, rich ? 38 : 22),
            },
            MotionKind.receive => Offset(-8 * dx, 8),
            MotionKind.pane => Offset((rich ? 28 : 14) * dx, 0),
            MotionKind.enter ||
            MotionKind.celebrate => Offset(0, rich ? 14 : 8),
            _ => Offset.zero,
          };
    final controller = _controller ??= AnimationController(vsync: this)
      ..addStatusListener(_status);
    controller.duration = switch (kind) {
      MotionKind.send =>
        widget.shape == SendShape.sticker
            ? level.time(95, 220, 310)
            : level.time(95, 195, 255),
      MotionKind.counter => level.time(80, 125, 165),
      MotionKind.pop => level.time(80, 135, 190),
      MotionKind.call => level.time(95, 190, 320),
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
            box.size.height > 300 ||
            widget.shape == SendShape.paragraph) {
          return;
        }
        final local = box.globalToLocal(origin);
        if (!local.isFinite) return;
        _from = Offset(
          (local.dx - box.size.width / 2).clamp(-220.0, 220.0),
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
              MotionKind.send => widget.shape.shrink * (rich ? 1 : .45),
              MotionKind.celebrate => rich ? .34 : .12,
              MotionKind.call || MotionKind.expand => rich ? .14 : .06,
              MotionKind.move => rich && _from.dy > 0 ? -.012 : 0.0,
              _ => 0.0,
            };
      final sending = kind == MotionKind.send;
      final tilt = rich && sending
          ? switch (widget.shape) {
              SendShape.sticker => -.22,
              SendShape.file => .06,
              SendShape.photo => -.045,
              _ => 0.0,
            }
          : 0.0;
      final offset = _from * k;
      final opacity =
          move ||
              kind == MotionKind.pane ||
              kind == MotionKind.expand && _level.spatial
          ? 1.0
          : (t * (_level == MotionLevel.light ? 1.0 : 2.8)).clamp(0.0, 1.0);
      final matrix = Matrix4.identity()
        ..translateByDouble(offset.dx, offset.dy, 0, 1);
      if (tilt != 0 && k != 0) matrix.rotateZ(tilt * k);
      final horizontal =
          sending &&
          (widget.shape == SendShape.voice || widget.shape == SendShape.reply);
      return Transform(
        alignment: widget.anchor,
        transform: matrix
          ..scaleByDouble(
            1 - amount * k,
            1 - amount * k * (horizontal ? .32 : 1),
            1,
            1,
          ),
        child: Opacity(
          opacity: opacity,
          alwaysIncludeSemantics: true,
          child: kind == MotionKind.call
              ? CustomPaint(
                  painter: rich && t < 1 ? _CallRing(t) : null,
                  child: child,
                )
              : sending || kind == MotionKind.celebrate
              ? CustomPaint(
                  foregroundPainter: rich && t < 1
                      ? _SendGlint(t, sending ? widget.shape : null)
                      : null,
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
  const _SendGlint(this.t, this.shape);
  final SendShape? shape;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.height < 12 || size.width < 28) return;
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 2.4 * t * (1 - t))
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final center = size.center(Offset.zero);
    if (shape == null || shape == SendShape.sticker) {
      final radius = math.min(center.dx, center.dy);
      for (var i = 0; i < 12; i++) {
        paint.color = [
          const Color(0xffffbd47),
          const Color(0xff51caff),
          const Color(0xfffe83b8),
        ][i % 3].withValues(alpha: 4 * t * (1 - t));
        final angle = i * math.pi / 6 + t * .28;
        final direction = Offset(math.cos(angle), math.sin(angle));
        final point = center + direction * radius * (.46 + .46 * t);
        canvas.drawLine(
          point,
          point + direction * math.min(4, radius * .08),
          paint,
        );
      }
      return;
    }
    if (shape == SendShape.voice) {
      for (var i = 0; i < 11; i++) {
        final h =
            math.min(8.0, center.dy * .6) *
            (.6 + .4 * math.sin(i * 1.6 - 10 * t));
        final p = Offset(size.width * (.34 + .04 * i), center.dy);
        canvas.drawLine(p - Offset(0, h), p + Offset(0, h), paint);
      }
      return;
    }
    if (shape == SendShape.album) {
      final inset = (1 - t) * .18;
      canvas.drawLine(
        Offset(center.dx, size.height * inset),
        Offset(center.dx, size.height * (1 - inset)),
        paint,
      );
      canvas.drawLine(
        Offset(size.width * inset, center.dy),
        Offset(size.width * (1 - inset), center.dy),
        paint,
      );
      return;
    }
    if (shape == SendShape.video) {
      paint.style = PaintingStyle.stroke;
      canvas.drawArc(
        Rect.fromCircle(
          center: center,
          radius: math.min(24, math.min(center.dx, center.dy) * .65),
        ),
        -math.pi / 2,
        math.pi * 2 * t,
        false,
        paint,
      );
      return;
    }
    if (shape == SendShape.reply ||
        shape == SendShape.file ||
        shape == SendShape.paragraph) {
      canvas.drawLine(
        const Offset(5, 6),
        Offset(5, 6 + (size.height - 12) * t),
        paint,
      );
      return;
    }
    if (size.height > 140) return;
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
  bool shouldRepaint(_SendGlint old) => old.t != t || old.shape != shape;
}

class _CallRing extends CustomPainter {
  const _CallRing(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(13 * t),
        Radius.circular(24 + 13 * t),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: .5 * (1 - t)),
    );
  }

  @override
  bool shouldRepaint(_CallRing old) => t != old.t;
}

/// Finite burst per typing session, including when status updates repeat.
class TypingCue extends StatelessWidget {
  const TypingCue({super.key});
  @override
  Widget build(BuildContext context) {
    final level = MotionLevel.of(context);
    if (!level.spatial) return const SizedBox.shrink();
    return SizedBox(
      width: 21,
      height: 12,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: level.time(0, 600, 960),
        builder: (context, t, _) => CustomPaint(
          painter: _Dots(t, level == MotionLevel.rich, context.colors.linkBlue),
        ),
      ),
    );
  }
}

class _Dots extends CustomPainter {
  const _Dots(this.t, this.rich, this.color);
  final double t;
  final bool rich;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final lift =
          math.sin(math.pi * t) *
          math.sin((rich ? 4 : 2) * math.pi * t - i * 1.2);
      canvas.drawCircle(Offset(3 + i * 5, 6 - 2.8 * lift), 1.75, paint);
    }
  }

  @override
  bool shouldRepaint(_Dots old) =>
      t != old.t || color != old.color || rich != old.rich;
}

class ReactionFlight extends StatelessWidget {
  const ReactionFlight({
    super.key,
    required this.start,
    required this.end,
    required this.emoji,
    required this.onEnd,
  });
  final Offset start, end;
  final String emoji;
  final VoidCallback onEnd;
  @override
  Widget build(BuildContext context) {
    final level = MotionLevel.of(context);
    return Align(
      alignment: Alignment.topLeft,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: level.time(0, 165, 245),
        curve: Curves.easeOutCubic,
        onEnd: onEnd,
        child: SizedBox.square(
          dimension: 32,
          child: Center(
            child: Text(
              emoji,
              style: const TextStyle(fontSize: 24),
              textScaler: TextScaler.noScaling,
            ),
          ),
        ),
        builder: (context, t, child) {
          final arc = level == MotionLevel.rich ? math.sin(t * math.pi) : 0.0;
          return Transform.translate(
            offset: Offset.lerp(start, end, t)! - Offset(16, 16 + arc * 34),
            child: Transform.scale(
              scale: 1 + .3 * arc - .4 * t,
              child: Opacity(
                opacity: level.spatial ? 1 - t * t * t : 0,
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}

class JumpHighlight extends StatelessWidget {
  const JumpHighlight({super.key});
  @override
  Widget build(BuildContext context) {
    final level = MotionLevel.of(context);
    final color = context.colors.linkBlue;
    Widget highlight(double alpha) => DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(12),
      ),
    );
    if (!level.spatial) return highlight(.18);
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 680),
      tween: Tween(begin: 0, end: 1),
      builder: (context, t, _) => highlight(
        (level == MotionLevel.rich ? .24 : .19) *
            math.min(1, .5 + 4 * t) *
            math.min(1, 2.5 * (1 - t)),
      ),
    );
  }
}
