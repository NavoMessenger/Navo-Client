//
//  wallpaper_render_math.dart
//
//  Pure rendering math ported from official Telegram Android:
//  - effectivePatternIntensity: TDLib `is_inverted` → negative intensity
//    (BackgroundType.cpp: `is_inverted ? -max(intensity, 1) : intensity`).
//  - patternTintIsDark: MotionBackgroundDrawable.isDark/getPatternColor
//    (channel-wise average of up to 4 colors, HSB brightness < 0.3 → dark).
//  - gradientPhaseAndProgress: MotionBackgroundDrawable.updateAnimation
//    indeterminate loop (8 phases, progress 1→0 inside each phase).
//  - softLightChannel: exact Skia soft-light formula used by
//    Utilities.applySoftLight (image.cpp LUT), for tests / CPU fallbacks.
//

import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:flutter/widgets.dart' show Alignment, Size;

import 'wallpaper_render_policy.dart';

/// Motion wallpaper phase cycle: one full 8-phase rotation.
/// Deliberately slower than official Android's ~8s indeterminate loop — the
/// continuous swirl reads as dizzying in dark themes, so we use a calmer 16s
/// cycle for both light and dark.
const int kWallpaperMotionCycleMs = WallpaperRenderPolicy.motionCycleMs;

/// Minimum interval between motion frame regenerations (~30fps). Ticker still
/// runs at vsync, but we only regenerate (and advance) at most every 33ms to
/// avoid jitter from per-frame isolate spawns.
const Duration kWallpaperMotionMinFrame = WallpaperRenderPolicy.frameInterval;

/// Upper bound for pattern tile rasterization (long edge, px). Pattern masks
/// are rasterized at the drawn size × devicePixelRatio so strokes stay crisp
/// on Retina / high-DPR displays (official decodes at device resolution).
const double kWallpaperPatternMaxEdge =
    WallpaperRenderPolicy.patternMaxEdge * 1.0;

/// Resolves the signed rendering intensity.
///
/// Accepts both TDLib semantics (positive `intensity` 0..100 plus a separate
/// `isInverted` flag, mapping to `is_inverted ? -max(intensity,1) : intensity`)
/// and the editor's signed slider (-100..100 where negative means inverted).
/// Dark mode keeps the sign; light mode flips negative to positive — official
/// Android `Theme.getThemeIntensity` does the same so inverted patterns never
/// render as a black blob over a light background.
int effectivePatternIntensity({
  required int intensity,
  required bool isInverted,
  required bool isDark,
}) {
  // intensity 0 means "pattern invisible" (solid fill only) — for pattern
  // wallpapers that renders as a pure-black void in the picker/preview (e.g.
  // server entries with backgroundFillSolid color 0 + intensity 0). Render at
  // the server's default 50 instead so the design stays visible.
  final base = intensity == 0 ? 50 : intensity;
  final raw = isInverted ? -math.max(base.abs(), 1) : base;
  final effective = isDark ? raw : raw.abs();
  return effective.clamp(-100, 100);
}

/// Average of up to 4 ARGB colors, channel-wise (official getAverageColor).
int _averageColor(List<int> colors) {
  var r = 0, g = 0, b = 0;
  var n = 0;
  for (final c in colors) {
    if (c == 0) continue;
    r += (c >> 16) & 0xFF;
    g += (c >> 8) & 0xFF;
    b += c & 0xFF;
    n++;
  }
  if (n == 0) return 0xFF000000;
  return (0xFF << 24) | ((r ~/ n) << 16) | ((g ~/ n) << 8) | (b ~/ n);
}

/// Official `isDark`: average color → HSB brightness (max channel / 255) < 0.3.
bool patternTintIsDark(List<int> fills) {
  final avg = _averageColor(fills);
  final maxChannel = math.max(
    (avg >> 16) & 0xFF,
    math.max((avg >> 8) & 0xFF, avg & 0xFF),
  );
  return maxChannel / 255.0 < 0.3;
}

/// Pattern tint used by official getPatternColor: white on dark gradients,
/// black on light gradients.
Color patternTintColor(List<int> fills) => patternTintIsDark(fills)
    ? const Color(0xFFFFFFFF)
    : const Color(0xFF000000);

/// Indeterminate motion loop (official `updateAnimation`):
/// `t` in [0,1) over one full 8-phase cycle → (phase, progress).
/// progress goes 1→0 inside each phase and interpolates from the *next*
/// phase's positions to the current phase's positions (official semantics).
({int phase, double progress}) gradientPhaseAndProgress(double t) {
  final normalized = t - t.floorToDouble();
  final phase = ((normalized * 8).floor() % 8);
  final frac = normalized * 8 - phase;
  return (phase: phase, progress: 1.0 - frac);
}

/// Official soft-light blend, one channel, alpha_src = alpha_dst = 1
/// (image.cpp `build_luts`). [cs] source channel, [cb] backdrop channel.
double softLightChannel(double cs, double cb) {
  final s = cs.clamp(0.0, 1.0);
  final b = cb.clamp(0.0, 1.0);
  double result;
  if (s <= 0.5) {
    result = b * (1.0 + (2.0 * s - 1.0) * (1.0 - b));
  } else {
    final g = b <= 0.25
        ? (16.0 * b * b + 4.0 * b) * (b - 1.0) + 7.0 * b
        : math.sqrt(b) - b;
    result = b + (2.0 * s - 1.0) * g;
  }
  return result.clamp(0.0, 1.0);
}

/// src-over blend of [dst] with [src] using alpha [a] (used by tests to
/// verify the canvas compositor math).
double blendSrcOver(double dst, double src, double a) =>
    dst * (1 - a) + src * a;

/// Desktop-style pattern tiling (tdesktop chat_theme.cpp):
/// tile height = area height, tile width = height × pattern aspect;
/// columns = ceil(area.width / tileW) forced odd; centered by [xshift].
/// Rows are always 1 (tile height equals the area height).
({double tileW, double tileH, int cols, double xshift}) tiledPatternLayout(
  Size area,
  double tileAspect,
) {
  final tileH = math.max(area.height, 0.0);
  final tileW = tileH * tileAspect;
  if (tileW <= 0 || area.width <= 0 || area.height <= 0) {
    return (tileW: tileW, tileH: tileH, cols: 1, xshift: 0.0);
  }
  final cx = (area.width / tileW).ceil();
  final cols = ((cx ~/ 2) * 2) + 1;
  final xshift = (area.width - cols * tileW) / 2;
  return (tileW: tileW, tileH: tileH, cols: cols, xshift: xshift);
}

/// One rotation convention for previews, solid/linear fallbacks and patterns.
(Alignment, Alignment) wallpaperGradientEnds(int degrees) {
  final rad = (degrees % 360) * math.pi / 180;
  final dx = math.sin(rad);
  final dy = -math.cos(rad);
  return (Alignment(-dx, -dy), Alignment(dx, dy));
}
