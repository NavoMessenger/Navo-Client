//
//  summary_share_render.dart
//
//  Headless Canvas render of the summary share card → PNG bytes.
//  Matches SummaryShareCard liquid-glass look (soft orbs + frosted panel).
//

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/modern_ui.dart';
import 'summary_result.dart';

const double kSummaryShareExportWidth = 1080;

/// Builds an export-sized share-card PNG without mounting widgets.
Future<Uint8List?> buildSummarySharePng({
  required SummaryResult result,
  required String chatTitle,
  required String rangeLabel,
  required Color brandColor,
  required String todoLabel,
  required Brightness brightness,
  String? footer,
}) async {
  try {
    final palette = _SharePalette(brightness: brightness, brand: brandColor);
    final footerText =
        (footer ?? AppStrings.t(AppStringKeys.summaryShareFooter)).trim();
    final title = result.title.trim().isNotEmpty
        ? result.title.trim()
        : AppStrings.t(AppStringKeys.summarySheetTitle);
    final bullets = result.bullets.isNotEmpty
        ? result.bullets
        : (result.raw.trim().isEmpty
              ? const <String>[]
              : result.raw
                    .split(RegExp(r'\r?\n'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .take(5)
                    .toList());

    ui.Image? logo;
    try {
      logo = await _decodeAssetImage(NavoLogo.asset);
    } catch (e) {
      debugPrint('summary share render: logo load failed: $e');
    }

    try {
      final layout = _measureShareCard(
        palette: palette,
        title: title,
        chatTitle: chatTitle.trim(),
        rangeLabel: rangeLabel.trim(),
        bullets: bullets,
        todoText: result.hasTodo
            ? '${todoLabel.isEmpty ? 'Todo' : todoLabel}: ${result.todo}'
            : null,
        footer: footerText,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      _paintShareCard(
        canvas: canvas,
        layout: layout,
        palette: palette,
        logo: logo,
      );

      final picture = recorder.endRecording();
      ui.Image? image;
      try {
        image = await picture.toImage(
          layout.size.width.ceil(),
          layout.size.height.ceil(),
        );
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        return byteData?.buffer.asUint8List();
      } finally {
        image?.dispose();
        picture.dispose();
      }
    } finally {
      logo?.dispose();
    }
  } catch (e, st) {
    debugPrint('summary share render failed: $e\n$st');
    return null;
  }
}

Future<ui.Image> _decodeAssetImage(String asset) async {
  final data = await rootBundle.load(asset);
  final codec = await ui.instantiateImageCodec(
    data.buffer.asUint8List(),
    targetWidth: 112,
    targetHeight: 112,
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

class _SharePalette {
  _SharePalette({required Brightness brightness, required this.brand})
    : isDark = brightness == Brightness.dark,
      bgTop = brightness == Brightness.dark
          ? const Color(0xFF1A2233)
          : const Color(0xFFF3F7FC),
      bgBottom = brightness == Brightness.dark
          ? const Color(0xFF0E141F)
          : const Color(0xFFE8EEF7),
      glassFill = brightness == Brightness.dark
          ? const Color(0x33FFFFFF)
          : const Color(0xE6FFFFFF),
      glassBorder = brightness == Brightness.dark
          ? const Color(0x40FFFFFF)
          : const Color(0x99FFFFFF),
      primary = brightness == Brightness.dark
          ? const Color(0xFFF5F7FA)
          : const Color(0xFF0F172A),
      secondary = brightness == Brightness.dark
          ? const Color(0xFFB8C0D0)
          : const Color(0xFF64748B);

  final bool isDark;
  final Color brand;
  final Color bgTop;
  final Color bgBottom;
  final Color glassFill;
  final Color glassBorder;
  final Color primary;
  final Color secondary;
}

class _ShareLayout {
  const _ShareLayout({
    required this.size,
    required this.pad,
    required this.contentWidth,
    required this.logoSize,
    required this.brandGap,
    required this.headerAfter,
    required this.chatAfter,
    required this.titleAfter,
    required this.cardPad,
    required this.cardRadius,
    required this.bulletSize,
    required this.bulletGap,
    required this.bulletSpacing,
    required this.todoPad,
    required this.todoRadius,
    required this.todoBefore,
    required this.footerBefore,
    required this.outerRadius,
    required this.rangePadH,
    required this.rangePadV,
    required this.titlePainter,
    required this.chatPainter,
    required this.brandPainter,
    required this.rangePainter,
    required this.footerPainter,
    required this.bulletPainters,
    required this.indexPainters,
    required this.todoPainter,
    required this.cardHeight,
  });

  final Size size;
  final double pad;
  final double contentWidth;
  final double logoSize;
  final double brandGap;
  final double headerAfter;
  final double chatAfter;
  final double titleAfter;
  final double cardPad;
  final double cardRadius;
  final double bulletSize;
  final double bulletGap;
  final double bulletSpacing;
  final double todoPad;
  final double todoRadius;
  final double todoBefore;
  final double footerBefore;
  final double outerRadius;
  final double rangePadH;
  final double rangePadV;
  final TextPainter titlePainter;
  final TextPainter? chatPainter;
  final TextPainter brandPainter;
  final TextPainter? rangePainter;
  final TextPainter? footerPainter;
  final List<TextPainter> bulletPainters;
  final List<TextPainter> indexPainters;
  final TextPainter? todoPainter;
  final double cardHeight;
}

TextPainter _tp(
  String text,
  TextStyle style, {
  double? maxWidth,
  TextAlign align = TextAlign.left,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: align,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxWidth ?? double.infinity);
  return painter;
}

_ShareLayout _measureShareCard({
  required _SharePalette palette,
  required String title,
  required String chatTitle,
  required String rangeLabel,
  required List<String> bullets,
  required String? todoText,
  required String footer,
}) {
  const width = kSummaryShareExportWidth;
  const pad = 40.0;
  const logoSize = 56.0;
  const brandGap = 16.0;
  const headerAfter = 28.0;
  const chatAfter = 12.0;
  const titleAfter = 28.0;
  const cardPad = 28.0;
  const cardRadius = 22.0;
  const bulletSize = 36.0;
  const bulletGap = 16.0;
  const bulletSpacing = 18.0;
  const todoPad = 18.0;
  const todoRadius = 14.0;
  const todoBefore = 24.0;
  const footerBefore = 28.0;
  const outerRadius = 28.0;
  const rangePadH = 16.0;
  const rangePadV = 8.0;
  const titleSize = 36.0;
  const bodySize = 24.0;

  const contentWidth = width - pad * 2;

  final brandPainter = _tp(
    'Navo',
    TextStyle(
      fontSize: 32,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.6,
      color: palette.primary,
    ),
  );

  TextPainter? rangePainter;
  if (rangeLabel.isNotEmpty) {
    rangePainter = _tp(
      rangeLabel,
      TextStyle(
        fontSize: 18,
        color: palette.brand,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  TextPainter? chatPainter;
  if (chatTitle.isNotEmpty) {
    chatPainter = _tp(
      chatTitle,
      TextStyle(
        fontSize: 20,
        color: palette.secondary,
        fontWeight: FontWeight.w500,
      ),
      maxWidth: contentWidth,
    );
  }

  final titlePainter = _tp(
    title,
    TextStyle(
      fontSize: titleSize,
      fontWeight: FontWeight.w700,
      color: palette.primary,
      height: 1.25,
      letterSpacing: -0.4,
    ),
    maxWidth: contentWidth,
  );

  const bulletTextWidth = contentWidth - cardPad * 2 - bulletSize - bulletGap;
  final bulletPainters = <TextPainter>[];
  final indexPainters = <TextPainter>[];
  for (var i = 0; i < bullets.length; i++) {
    indexPainters.add(
      _tp(
        '${i + 1}',
        const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
        align: TextAlign.center,
      ),
    );
    bulletPainters.add(
      _tp(
        bullets[i],
        TextStyle(fontSize: bodySize, height: 1.4, color: palette.primary),
        maxWidth: bulletTextWidth,
      ),
    );
  }

  TextPainter? todoPainter;
  if (todoText != null && todoText.isNotEmpty) {
    todoPainter = _tp(
      todoText,
      TextStyle(
        fontSize: bodySize,
        fontWeight: FontWeight.w600,
        color: palette.brand,
        height: 1.35,
      ),
      maxWidth: contentWidth - cardPad * 2 - todoPad * 2,
    );
  }

  TextPainter? footerPainter;
  if (footer.isNotEmpty) {
    footerPainter = _tp(
      footer,
      TextStyle(fontSize: 18, color: palette.secondary),
      maxWidth: contentWidth,
    );
  }

  var bulletsBlock = 0.0;
  for (var i = 0; i < bulletPainters.length; i++) {
    if (i > 0) bulletsBlock += bulletSpacing;
    bulletsBlock += bulletSize > bulletPainters[i].height
        ? bulletSize
        : bulletPainters[i].height;
  }

  var cardInner = bulletsBlock;
  if (todoPainter != null) {
    if (bullets.isNotEmpty) cardInner += todoBefore;
    cardInner += todoPad * 2 + todoPainter.height;
  }
  final cardHeight = cardPad * 2 + cardInner;

  final headerH =
      logoSize >
          (rangePainter != null
              ? rangePainter.height + rangePadV * 2
              : brandPainter.height)
      ? logoSize
      : (rangePainter != null
            ? rangePainter.height + rangePadV * 2
            : brandPainter.height);

  var height = pad + headerH + headerAfter;
  if (chatPainter != null) {
    height += chatPainter.height + chatAfter;
  }
  height += titlePainter.height + titleAfter;
  height += cardHeight + footerBefore;
  if (footerPainter != null) height += footerPainter.height;
  height += pad;

  return _ShareLayout(
    size: Size(width, height),
    pad: pad,
    contentWidth: contentWidth,
    logoSize: logoSize,
    brandGap: brandGap,
    headerAfter: headerAfter,
    chatAfter: chatAfter,
    titleAfter: titleAfter,
    cardPad: cardPad,
    cardRadius: cardRadius,
    bulletSize: bulletSize,
    bulletGap: bulletGap,
    bulletSpacing: bulletSpacing,
    todoPad: todoPad,
    todoRadius: todoRadius,
    todoBefore: todoBefore,
    footerBefore: footerBefore,
    outerRadius: outerRadius,
    rangePadH: rangePadH,
    rangePadV: rangePadV,
    titlePainter: titlePainter,
    chatPainter: chatPainter,
    brandPainter: brandPainter,
    rangePainter: rangePainter,
    footerPainter: footerPainter,
    bulletPainters: bulletPainters,
    indexPainters: indexPainters,
    todoPainter: todoPainter,
    cardHeight: cardHeight,
  );
}

void _paintOrb(Canvas canvas, Offset c, double r, Color color) {
  final paint = Paint()
    ..shader = ui.Gradient.radial(c, r, [color, color.withValues(alpha: 0)]);
  canvas.drawCircle(c, r, paint);
}

void _paintShareCard({
  required Canvas canvas,
  required _ShareLayout layout,
  required _SharePalette palette,
  required ui.Image? logo,
}) {
  final rect = Offset.zero & layout.size;
  final rrect = RRect.fromRectAndRadius(
    rect,
    Radius.circular(layout.outerRadius),
  );

  // Soft mist base (not brand-heavy diagonal — titles stay readable).
  canvas.drawRRect(
    rrect,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(layout.size.width, layout.size.height),
        [palette.bgTop, palette.bgBottom],
      ),
  );

  canvas.save();
  canvas.clipRRect(rrect);

  final w = layout.size.width;
  final h = layout.size.height;
  final mist =
      (palette.isDark ? const Color(0xFF7DD3FC) : const Color(0xFFBFDBFE))
          .withValues(alpha: palette.isDark ? 0.18 : 0.45);
  final brandSoft = palette.brand.withValues(
    alpha: palette.isDark ? 0.38 : 0.22,
  );
  final glow = Colors.white.withValues(alpha: palette.isDark ? 0.08 : 0.55);

  _paintOrb(canvas, Offset(w * 0.88, h * 0.12), w * 0.42, mist);
  _paintOrb(canvas, Offset(w * 0.12, h * 0.78), w * 0.48, brandSoft);
  _paintOrb(canvas, Offset(w * 0.72, h * 0.72), w * 0.36, glow);
  _paintOrb(canvas, Offset(w * 0.35, h * 0.08), w * 0.28, glow);

  // Top sheen for header contrast.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w, h * 0.28),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h * 0.28), [
        Colors.white.withValues(alpha: palette.isDark ? 0.10 : 0.55),
        Colors.transparent,
      ]),
  );

  var y = layout.pad;
  final x = layout.pad;

  // Header row: logo + brand + range chip
  final logoRect = Rect.fromLTWH(x, y, layout.logoSize, layout.logoSize);
  if (logo != null) {
    final logoRRect = RRect.fromRectAndRadius(
      logoRect,
      const Radius.circular(14),
    );
    canvas.save();
    canvas.clipRRect(logoRRect);
    paintImage(
      canvas: canvas,
      rect: logoRect,
      image: logo,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
    );
    canvas.restore();
  } else {
    canvas.drawRRect(
      RRect.fromRectAndRadius(logoRect, const Radius.circular(14)),
      Paint()..color = palette.brand.withValues(alpha: 0.3),
    );
  }

  layout.brandPainter.paint(
    canvas,
    Offset(
      x + layout.logoSize + layout.brandGap,
      y + (layout.logoSize - layout.brandPainter.height) / 2,
    ),
  );

  final rangePainter = layout.rangePainter;
  if (rangePainter != null) {
    final chipW = rangePainter.width + layout.rangePadH * 2;
    final chipH = rangePainter.height + layout.rangePadV * 2;
    final chipX = x + layout.contentWidth - chipW;
    final chipY = y + (layout.logoSize - chipH) / 2;
    final chipRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(chipX, chipY, chipW, chipH),
      const Radius.circular(999),
    );
    canvas.drawRRect(
      chipRRect,
      Paint()
        ..color = Colors.white.withValues(alpha: palette.isDark ? 0.12 : 0.55),
    );
    canvas.drawRRect(
      chipRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = palette.brand.withValues(alpha: palette.isDark ? 0.35 : 0.28),
    );
    rangePainter.paint(
      canvas,
      Offset(chipX + layout.rangePadH, chipY + layout.rangePadV),
    );
  }

  y += layout.logoSize + layout.headerAfter;

  final chatPainter = layout.chatPainter;
  if (chatPainter != null) {
    chatPainter.paint(canvas, Offset(x, y));
    y += chatPainter.height + layout.chatAfter;
  }

  layout.titlePainter.paint(canvas, Offset(x, y));
  y += layout.titlePainter.height + layout.titleAfter;

  // Frosted glass content card (simulated: translucent fill + border + shadow).
  final cardRect = Rect.fromLTWH(x, y, layout.contentWidth, layout.cardHeight);
  final cardRRect = RRect.fromRectAndRadius(
    cardRect,
    Radius.circular(layout.cardRadius),
  );
  canvas.drawRRect(
    cardRRect.shift(const Offset(0, 10)),
    Paint()
      ..color = Colors.black.withValues(alpha: palette.isDark ? 0.28 : 0.06)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
  );
  canvas.drawRRect(cardRRect, Paint()..color = palette.glassFill);
  canvas.drawRRect(
    cardRRect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = palette.glassBorder,
  );

  var cy = y + layout.cardPad;
  final cx = x + layout.cardPad;
  for (var i = 0; i < layout.bulletPainters.length; i++) {
    if (i > 0) cy += layout.bulletSpacing;
    final bp = layout.bulletPainters[i];
    final rowH = layout.bulletSize > bp.height ? layout.bulletSize : bp.height;

    final circleCenter = Offset(
      cx + layout.bulletSize / 2,
      cy + layout.bulletSize / 2,
    );
    canvas.drawCircle(
      circleCenter,
      layout.bulletSize / 2 + 2,
      Paint()
        ..color = palette.brand.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      circleCenter,
      layout.bulletSize / 2,
      Paint()..color = palette.brand,
    );
    final ip = layout.indexPainters[i];
    ip.paint(
      canvas,
      Offset(circleCenter.dx - ip.width / 2, circleCenter.dy - ip.height / 2),
    );

    bp.paint(canvas, Offset(cx + layout.bulletSize + layout.bulletGap, cy));
    cy += rowH;
  }

  final todoPainter = layout.todoPainter;
  if (todoPainter != null) {
    if (layout.bulletPainters.isNotEmpty) cy += layout.todoBefore;
    final todoW = layout.contentWidth - layout.cardPad * 2;
    final todoH = todoPainter.height + layout.todoPad * 2;
    final todoRect = Rect.fromLTWH(cx, cy, todoW, todoH);
    final todoRRect = RRect.fromRectAndRadius(
      todoRect,
      Radius.circular(layout.todoRadius),
    );
    canvas.drawRRect(
      todoRRect,
      Paint()
        ..color = palette.brand.withValues(alpha: palette.isDark ? 0.22 : 0.12),
    );
    canvas.drawRRect(
      todoRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = palette.brand.withValues(alpha: 0.22),
    );
    todoPainter.paint(canvas, Offset(cx + layout.todoPad, cy + layout.todoPad));
  }

  y += layout.cardHeight + layout.footerBefore;
  layout.footerPainter?.paint(canvas, Offset(x, y));

  canvas.restore();

  // Outer glass rim
  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = palette.glassBorder,
  );
}
