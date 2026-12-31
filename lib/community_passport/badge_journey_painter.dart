import 'dart:math' as math;

import 'package:flutter/material.dart';

/// All motion stays in this canvas. The same summit and serial follow the
/// recipient from the profile into a share card and finally the collection.
class BadgeJourneyPainter extends CustomPainter {
  BadgeJourneyPainter({
    required this.progress,
    required this.dark,
    required this.serial,
  }) : super(repaint: progress);
  final Animation<double> progress;
  final bool dark;
  final TextPainter serial;
  static const _gold = [
    Color(0xfffff7c4),
    Color(0xffe69932),
    Color(0xffffdb79),
    Color(0xfffff4bc),
    Color(0xffc37b24),
  ];
  static const _navy = Color(0xff143659);
  static const _ivory = Color(0xffffedbb);

  static Paint _fill(Color color) => Paint()..color = color;
  static Paint _gradient(Rect bounds, List<Color> colors) => Paint()
    ..shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors,
    ).createShader(bounds);
  static void _star(Canvas canvas, Offset center, double r, Color color) {
    final path = Path();
    for (int i = 0; i < 8; i++) {
      final offset =
          center +
          Offset.fromDirection(i * math.pi / 4, i.isEven ? r : r * .32);
      if (i == 0) {
        path.moveTo(offset.dx, offset.dy);
      } else {
        path.lineTo(offset.dx, offset.dy);
      }
    }
    canvas.drawPath(path..close(), _fill(color));
  }

  static void _medal(
    Canvas c,
    Offset center,
    double radius, {
    double angle = 0,
    int motif = 0,
  }) {
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(angle);
    c.scale(radius / 60);
    const bounds = Rect.fromLTWH(-60, -60, 120, 120);
    c.drawShadow(Path()..addOval(bounds), const Color(0x73234069), 5, false);
    c.drawCircle(Offset.zero, 60, _gradient(bounds, _gold));
    c.drawCircle(Offset.zero, 55, _fill(_navy));
    final dot = _fill(_ivory);
    for (int i = 0; i < 48; i++) {
      c.drawCircle(
        Offset.fromDirection(math.pi * i / 24, 51),
        i % 6 == 0 ? 1.6 : .8,
        dot,
      );
    }
    c.drawCircle(Offset.zero, 47, dot);
    c.clipPath(Path()..addOval(const Rect.fromLTWH(-46, -46, 92, 92)));
    if (motif != 0) {
      c.drawPaint(
        _gradient(
          bounds,
          motif == 1
              ? const [Color(0xffcb95ff), Color(0xff584cbe), Color(0xff2d257d)]
              : const [Color(0xffffc077), Color(0xffe76d54), Color(0xffae3557)],
        ),
      );
      if (motif == 1) {
        c.drawCircle(const Offset(-5, -4), 23, dot);
        c.drawCircle(const Offset(4, -11), 21, _fill(const Color(0xff6860c8)));
        _star(c, const Offset(14, 0), 12, Colors.white);
        _star(c, const Offset(-27, 20), 4, _ivory);
      } else {
        for (int i = 0; i < 9; i++) {
          c.rotate(math.pi * 2 / 9);
          c.drawOval(const Rect.fromLTWH(-7, -29, 14, 24), dot);
        }
        c.drawCircle(Offset.zero, 10, _fill(const Color(0xff8e3c3a)));
      }
    } else {
      c.drawPaint(
        _gradient(bounds, const [
          Color(0xff2787d0),
          Color(0xff73d6ec),
          Color(0xffffeda6),
        ]),
      );
      c.drawCircle(const Offset(17, -17), 15, _fill(const Color(0xffffdd78)));
      c.drawPath(
        Path()
          ..moveTo(-60, 28)
          ..lineTo(-12, -35)
          ..lineTo(9, -6)
          ..lineTo(22, -18)
          ..lineTo(55, 16)
          ..lineTo(56, 55)
          ..lineTo(-60, 55)
          ..close(),
        _fill(const Color(0xff387ba1)),
      );
      c.drawPath(
        Path()
          ..moveTo(-12, -35)
          ..lineTo(24, 14)
          ..lineTo(1, 7)
          ..close(),
        _fill(const Color(0xff23517a)),
      );
      c.drawPath(
        Path()
          ..moveTo(-32, -9)
          ..lineTo(-12, -35)
          ..lineTo(3, -14)
          ..lineTo(-11, -20)
          ..lineTo(-14, -12)
          ..lineTo(-19, -18)
          ..close()
          ..moveTo(10, -6)
          ..lineTo(22, -18)
          ..lineTo(34, -6)
          ..lineTo(21, -11)
          ..lineTo(19, -7)
          ..lineTo(16, -11)
          ..close(),
        _fill(Colors.white),
      );
      c.drawPath(
        Path()
          ..moveTo(-52, 5)
          ..quadraticBezierTo(-23, -3, 2, 12)
          ..lineTo(44, 24)
          ..lineTo(56, 58)
          ..lineTo(-52, 58)
          ..close(),
        _fill(const Color(0xff108b86)),
      );
      c.drawPath(
        Path()
          ..moveTo(-55, 9)
          ..quadraticBezierTo(-14, 29, 15, 13)
          ..quadraticBezierTo(39, 1, 52, 10)
          ..lineTo(58, 60)
          ..lineTo(-55, 60)
          ..close(),
        _fill(const Color(0xff0a505c)),
      );
      c.drawPath(
        Path()
          ..moveTo(4, 9)
          ..cubicTo(-20, 18, 29, 23, -16, 47)
          ..lineTo(12, 50)
          ..cubicTo(34, 26, -12, 16, 4, 9),
        dot,
      );
      for (final x in [-35.0, -27.0, 30.0, 38.0]) {
        final top = x.abs() > 33 ? -8.0 : -3.0;
        c.drawPath(
          Path()
            ..moveTo(x, top)
            ..lineTo(x - 8, 21)
            ..lineTo(x + 8, 21)
            ..close(),
          _fill(_navy),
        );
      }
    }
    c.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = progress.value * 6;
    double ease(double start, double end) => Curves.easeInOutCubic.transform(
      ((t - start) / (end - start)).clamp(0.0, 1.0),
    );
    final scene = Offset.zero & size;
    final sky = dark
        ? const [Color(0xff182e59), Color(0xff283a68), Color(0xff433761)]
        : const [Color(0xffcbe9ff), Color(0xffdef3ff), Color(0xffe3daff)];
    canvas.drawRect(scene, _gradient(scene, sky));
    canvas.save();
    canvas.clipRect(scene);
    final scale = math.min(size.width / 310, size.height / 164);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    final w = size.width / (2 * scale);
    final h = size.height / (2 * scale);
    final panel = dark ? const Color(0xff23334e) : Colors.white;
    final ink = dark ? const Color(0xffdae7ff) : const Color(0xff2456a2);
    final line = dark ? const Color(0xff526684) : const Color(0xffd3e1f4);
    for (final sign in [-1, 1]) {
      canvas.save();
      canvas.scale(sign.toDouble(), 1);
      canvas.drawPath(
        Path()
          ..moveTo(-w, h)
          ..lineTo(-w, 36)
          ..lineTo(-186, 22)
          ..lineTo(-132, -14)
          ..lineTo(-106, 13)
          ..lineTo(-80, -3)
          ..lineTo(19, h)
          ..close(),
        _fill(ink.withValues(alpha: .055)),
      );
      canvas.drawPath(
        Path()
          ..moveTo(-w, h)
          ..lineTo(-w, 40)
          ..quadraticBezierTo(-130, 20, -48, 65)
          ..lineTo(75, h)
          ..close(),
        _fill(ink.withValues(alpha: .075)),
      );
      canvas.restore();
    }
    for (int i = 0; i < 8; i++) {
      final r = 2 + 1.9 * (1 + math.sin(t * 3 + i));
      _star(
        canvas,
        Offset((i.isEven ? 1 : -1) * (66 + 11.0 * i), -58.0 + (i * 47) % 105),
        r,
        i % 3 == 0
            ? const Color(0xffffb946)
            : Colors.white.withValues(alpha: .91),
      );
    }

    // Badges fly between the same anchor points as their destination cards.
    final wear = ease(.85, 1.55);
    final send = ease(2.12, 2.95);
    final collect = ease(4.08, 4.92);
    void card(Rect r, double radius, Color color) {
      final shape = RRect.fromRectAndRadius(r, Radius.circular(radius));
      canvas.drawShadow(
        Path()..addRRect(shape),
        const Color(0x42223a65),
        4,
        false,
      );
      canvas.drawRRect(shape, _fill(color));
    }

    void bar(double x, double y, double width, double height, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, width, height),
          Radius.circular(height / 2),
        ),
        _fill(color),
      );
    }

    void label(Offset at, {double scale = 1}) {
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.scale(scale);
      serial.paint(canvas, Offset(-serial.width / 2, -serial.height / 2));
      canvas.restore();
    }

    final profileX = -94 * send;
    if (wear > 0 && collect < 1) {
      canvas.save();
      canvas.translate(profileX, 155 * (1 - wear + collect));
      card(const Rect.fromLTWH(-53, -62, 106, 124), 18, panel);
      canvas.drawCircle(
        const Offset(0, -27),
        22,
        _fill(const Color(0xff6b8cf5)),
      );
      canvas.drawCircle(const Offset(0, -33), 7, _fill(Colors.white));
      canvas.drawArc(
        const Rect.fromLTWH(-13, -23, 26, 17),
        math.pi,
        math.pi,
        true,
        _fill(Colors.white),
      );
      bar(-24, 2, 48, 5, line);
      canvas.restore();
    }
    if (send > 0 && collect < 1) {
      canvas.save();
      canvas.translate(175 * (1 - send), 155 * collect);
      card(const Rect.fromLTWH(6, -53, 138, 108), 17, panel);
      bar(69, -32, 57, 6, line);
      label(const Offset(92, -12), scale: .86);
      final show = ease(2.86, 3.35);
      bar(17, 12, 54, 30, Color.lerp(line, const Color(0xff2866da), show)!);
      bar(79, 12, 54, 30, line);
      final tick = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(
        Path()
          ..moveTo(37, 26)
          ..lineTo(42, 31)
          ..lineTo(51, 22),
        tick,
      );
      canvas.drawPath(
        Path()
          ..moveTo(100, 33)
          ..lineTo(112, 21)
          ..lineTo(103, 21)
          ..moveTo(112, 21)
          ..lineTo(112, 30),
        tick..color = ink,
      );
      canvas.restore();
      if (send == 1 && collect == 0) {
        for (int i = 0; i < 4; i++) {
          canvas.drawCircle(
            Offset(-35 + i * 10.0, -20),
            2,
            _fill(ink.withValues(alpha: .62)),
          );
        }
        final ping = ease(3.25, 3.95);
        canvas.drawCircle(
          const Offset(106, 27),
          ping * 24,
          tick
            ..color = ink.withValues(alpha: 1 - ping)
            ..strokeWidth = 1.6,
        );
      }
    }
    if (collect > 0) {
      for (final sign in [-1, 1]) {
        final step = ease(sign < 0 ? 4.2 : 4.52, sign < 0 ? 5.1 : 5.45);
        _medal(
          canvas,
          Offset(sign * (84 + 36 * (1 - step)), 6 + 139 * (1 - step)),
          35,
          angle: sign * (.21 + .54 * (1 - step)),
          motif: sign < 0 ? 1 : 2,
        );
      }
    }
    final main = Offset.lerp(
      Offset(0, -8 + 40 * wear),
      Offset(42, -20 + 155 * (1 - wear)),
      send,
    )!;
    final center = Offset.lerp(main, const Offset(0, -8), collect)!;
    final radius =
        54 + 6 * ease(0, .43) - 6 * ease(.43, .79) - 34 * wear + 34 * collect;
    _medal(
      canvas,
      center,
      radius,
      angle: -.25 * (1 - ease(0, .82)) + .18 * math.sin(send * math.pi),
    );
    if (send > 0 && collect < 1) {
      _medal(canvas, Offset(-94, 32 + 155 * collect), 20 * send);
    }
    final tag = 1 - wear + collect;
    if (tag > 0) {
      canvas.save();
      canvas.translate(0, 50 + 60 * (1 - tag) + 14 * (1 - ease(.1, .52)));
      card(const Rect.fromLTWH(-39, -13, 78, 26), 13, panel);
      label(Offset.zero);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(BadgeJourneyPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      dark != oldDelegate.dark ||
      serial != oldDelegate.serial;
}
