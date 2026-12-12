import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'wallpaper_render_math.dart';

/// Portable composition core shared by Android/iOS Impeller and desktop
/// Skia/Metal. TDLib adapters own sources; this painter owns only draw commands.
class WallpaperCompositorPainter extends CustomPainter {
  WallpaperCompositorPainter({
    required this.fills,
    required this.inverted,
    required this.intensity,
    required this.brightness,
    required this.fillImage,
    required this.tileImage,
    this.rotationAngle = 0,
    this.tiledPattern = false,
  });

  final List<Color> fills;
  final bool inverted;
  final int intensity;
  final Brightness brightness;
  final ui.Image? fillImage;
  final ui.Image? tileImage;
  final int rotationAngle;

  /// Desktop-style tiling (tile height = area height, odd columns centered);
  /// false keeps the Android-style cover draw (compact grid tiles).
  final bool tiledPattern;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final effective = effectivePatternIntensity(
      intensity: intensity,
      isInverted: inverted,
      isDark: brightness == Brightness.dark,
    );
    final opacity = effective.abs() / 100.0;
    final fill = fillImage;
    final tile = tileImage;

    // Official negative intensity (is_inverted): black base, gradient masked
    // by pattern alpha, overall scaled by |intensity|/100
    // (wallpaper_neg_intensity.agsl: gradient.rgb * pattern.a * intensity).
    if (effective < 0) {
      if (fill == null) {
        canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
        return;
      }
      canvas.save();
      canvas.clipRect(rect);
      _drawCover(canvas, size, fill);
      if (tile != null) {
        _drawPatternMask(
          canvas,
          size,
          tile,
          paint: Paint()
            ..blendMode = BlendMode.modulate
            ..colorFilter = ColorFilter.mode(
              Colors.white.withValues(alpha: opacity),
              BlendMode.srcIn,
            )
            ..filterQuality = FilterQuality.medium,
        );
      } else {
        canvas.drawRect(
          rect,
          Paint()
            ..blendMode = BlendMode.modulate
            ..color = Colors.white.withValues(alpha: opacity),
        );
      }
      // Restore opaque black behind the modulated pixels. The result is
      // gradient * patternAlpha * intensity, without a full-screen layer.
      canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstOver
          ..color = Colors.black,
      );
      canvas.restore();
      return;
    }

    // Official positive intensity
    // (wallpaper_pos_intensity.agsl): mix(gradient,
    // softLight(gradient, tint @ intensity/100), pattern.a).
    if (fill != null) {
      _drawCover(canvas, size, fill);
    } else {
      _paintFillFallback(canvas, size, rect);
    }
    if (tile == null) return;
    final tint = patternTintColor([for (final c in fills) c.toARGB32()]);
    if (fill != null || fills.every((color) => color.a == 1)) {
      // On an opaque backdrop, masking the soft-light result is equivalent
      // to multiplying the source alpha by the mask. Draw it directly instead
      // of allocating a screen-sized layer and drawing the backdrop twice.
      canvas.save();
      canvas.clipRect(rect);
      _drawPatternMask(
        canvas,
        size,
        tile,
        paint: Paint()
          ..blendMode = BlendMode.softLight
          ..colorFilter = ColorFilter.mode(
            tint.withValues(alpha: opacity),
            BlendMode.srcIn,
          )
          ..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
      return;
    }
    // Preserve the original composition for callers supplying translucent
    // fallback colors; official backgrounds and built-ins are opaque.
    canvas.saveLayer(rect, Paint());
    if (fill != null) {
      _drawCover(canvas, size, fill);
    } else {
      _paintFillFallback(canvas, size, rect);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.softLight
        ..color = tint.withValues(alpha: opacity),
    );
    _drawPatternMask(canvas, size, tile);
    canvas.restore();
  }

  static Rect _coverRect(Size size, ui.Image image) {
    final sw = image.width.toDouble();
    final sh = image.height.toDouble();
    final scale = math.max(size.width / sw, size.height / sh);
    final w = sw * scale;
    final h = sh * scale;
    return Rect.fromLTWH((size.width - w) / 2, (size.height - h) / 2, w, h);
  }

  /// Official wallpaper draw: gradient bitmap scaled to cover, centered,
  /// bilinear filtered (MotionBackgroundDrawable.draw + FILTER_BITMAP).
  void _drawCover(Canvas canvas, Size size, ui.Image image) {
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(
      image,
      src,
      _coverRect(size, image),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  /// Pattern contributes alpha only (official `extractAlpha`); RGB is
  /// irrelevant. Non-compact uses desktop tiling (tile height = area height,
  /// odd columns centered); compact keeps cover (single tile).
  void _drawPatternMask(
    Canvas canvas,
    Size size,
    ui.Image tile, {
    Paint? paint,
  }) {
    final tilePaint =
        paint ??
        (Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium);
    final src = Rect.fromLTWH(
      0,
      0,
      tile.width.toDouble(),
      tile.height.toDouble(),
    );
    if (!tiledPattern) {
      canvas.drawImageRect(tile, src, _coverRect(size, tile), tilePaint);
      return;
    }
    final layout = tiledPatternLayout(size, tile.width / tile.height);
    if (layout.tileW <= 0 || layout.tileH <= 0) return;
    // Sample one continuous repeated texture. Separate image rectangles
    // anti-alias each tile edge and leave seams at fractional device pixels.
    final shader = ui.ImageShader(
      tile,
      TileMode.repeated,
      TileMode.clamp,
      Float64List.fromList([
        layout.tileW / tile.width,
        0,
        0,
        0,
        0,
        layout.tileH / tile.height,
        0,
        0,
        0,
        0,
        1,
        0,
        layout.xshift,
        0,
        0,
        1,
      ]),
      filterQuality: FilterQuality.medium,
    );
    try {
      tilePaint.shader = shader;
      canvas.drawRect(Offset.zero & size, tilePaint);
    } finally {
      tilePaint.shader = null;
      // Recorded pictures retain their own shader resource reference.
      shader.dispose();
    }
  }

  /// Fallback while the freeform image is not ready / for 1–2 color fills.
  /// Official solid fills render the color directly (no readability lift).
  void _paintFillFallback(Canvas canvas, Size size, Rect rect) {
    if (fills.isEmpty) {
      canvas.drawRect(
        rect,
        Paint()
          ..color = brightness == Brightness.dark
              ? const Color(0xFF1C1C1E)
              : const Color(0xFFE8EEF5),
      );
      return;
    }
    if (fills.length == 1) {
      canvas.drawRect(rect, Paint()..color = fills.first);
      return;
    }
    final ends = wallpaperGradientEnds(rotationAngle);
    final from = Offset(
      (ends.$1.x + 1) / 2 * size.width,
      (ends.$1.y + 1) / 2 * size.height,
    );
    final to = Offset(
      (ends.$2.x + 1) / 2 * size.width,
      (ends.$2.y + 1) / 2 * size.height,
    );
    final paint = Paint()
      ..shader = ui.Gradient.linear(from, to, fills, [
        for (var i = 0; i < fills.length; i++) i / (fills.length - 1),
      ]);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant WallpaperCompositorPainter oldDelegate) {
    return oldDelegate.fillImage != fillImage ||
        oldDelegate.tileImage != tileImage ||
        oldDelegate.inverted != inverted ||
        oldDelegate.intensity != intensity ||
        oldDelegate.brightness != brightness ||
        oldDelegate.rotationAngle != rotationAngle ||
        oldDelegate.tiledPattern != tiledPattern ||
        !listEquals(oldDelegate.fills, fills);
  }
}
