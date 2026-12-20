import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'app_theme.dart';
import 'glass_performance_controller.dart';
import 'glass_profile.dart';

enum GlassSurfaceRole {
  navigation,
  control,
  card,
  overlay,
  media,
  list,
  mediaControl,
  notice,
}

/// Semantic material tokens shared by controls, layers and independent engines.
abstract final class GlassVisualPolicy {
  /// Renderer classification belongs with the material policy. Consumers may
  /// adapt their backing paint without selecting or overriding saved quality.
  static bool usesRefraction(glass.GlassQuality quality) =>
      quality == glass.GlassQuality.premium;

  static GlassStyleSnapshot _style(Object value) => value is GlassStyleSnapshot
      ? value
      : GlassStyleSnapshot.presetDefaults(value as GlassPreset);

  static glass.GlassQuality quality(
    GlassStyleSnapshot style,
    GlassSurfaceRole role, {
    bool highContrast = false,
    bool isolatedNavigation = false,
    bool lensAvailable = false,
  }) {
    if (style.isReduced ||
        highContrast ||
        role == GlassSurfaceRole.list ||
        role == GlassSurfaceRole.media ||
        role == GlassSurfaceRole.card) {
      return glass.GlassQuality.minimal;
    }
    if (style.mode == GlassPerformanceMode.powerSave ||
        style.quality == glass.GlassQuality.minimal) {
      return glass.GlassQuality.minimal;
    }
    // Only a moving indicator with a verified per-window budget can
    // request refraction. The track and all other surfaces remain local.
    if (isolatedNavigation &&
        role == GlassSurfaceRole.navigation &&
        style.quality == glass.GlassQuality.premium &&
        lensAvailable) {
      return glass.GlassQuality.premium;
    }
    // Standard with zero blur paints the local material without reading the
    // compositor backdrop. Premium refraction needs a separate scene pass.
    return glass.GlassQuality.standard;
  }

  // Preserve the library's selected/unselected masks at every tier.
  // MaskingQuality.off can draw two copies of the selected glyph on press.
  // Suppress the overhang itself when motion is reduced.
  static EdgeInsets indicatorExpansion(bool motion) => motion
      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
      : EdgeInsets.zero;

  /// A raised selection lens sits above an already tinted track. Reusing
  /// the track fill here paints two near-opaque bodies over the selected icon.
  static glass.LiquidGlassSettings indicator(
    GlassStyleSnapshot style,
    glass.LiquidGlassSettings track,
  ) {
    // Minimal draws this pass *over* the selected glyphs. Its backing
    // track already handles readability and reduced transparency.
    if (!allowsMotion(style)) {
      return track.copyWith(
        glassColor: track.glassColor.withValues(
          alpha: style.isReduced ? 0 : .05,
        ),
        shadow: const [],
        shadowElevation: 0,
      );
    }
    final density = tintDensity(style);
    return glass.LiquidGlassSettings.ios27Indicator.copyWith(
      bodyMode: glass.GlassBodyMode.clear,
      glassColor: track.glassColor.withValues(alpha: .04 + .12 * density),
      lightAngle: track.lightAngle,
      rimLight: track.rimLight,
      saturation: style.saturation,
      shadow: const [],
      shadowElevation: 0,
      frost: 0,
    );
  }

  // The eased density matches the search preview across the slider range.
  static double tintDensity(GlassStyleSnapshot style) {
    final t = style.tint / 100;
    return t + .32 * t * (1 - t);
  }

  static double opacity(Object appearance, Brightness brightness) {
    final style = _style(appearance);
    if (style.isReduced) return 1;
    final t = tintDensity(style);
    final floor = switch (style.mode) {
      GlassPerformanceMode.powerSave => .97,
      GlassPerformanceMode.auto => .86,
      GlassPerformanceMode.effects => .78,
    };
    return floor + (1 - floor) * t;
  }

  static double fillAlpha(
    Object appearance,
    Brightness brightness,
    GlassSurfaceRole role, {
    double requested = 1,
  }) => opaque(_style(appearance), role) ? 1 : opacity(appearance, brightness);

  static bool vivid(GlassStyleSnapshot style) =>
      !style.isReduced && style.mode == GlassPerformanceMode.effects;

  /// Paint the reflections behind the controls, leaving the center clear.
  /// These local gradients also work on windows without GPU refraction.
  static LinearGradient? sheen(
    GlassStyleSnapshot style,
    GlassSurfaceRole role, {
    Color? accent,
  }) {
    if (style.isReduced ||
        style.mode == GlassPerformanceMode.powerSave ||
        (role != GlassSurfaceRole.navigation &&
            role != GlassSurfaceRole.control)) {
      return null;
    }
    final color = accent ?? AppTheme.brand;
    if (!vivid(style)) {
      return LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: .07),
          Colors.transparent,
          color.withValues(alpha: .045),
        ],
      );
    }
    final cyan = Color.lerp(color, const Color(0xff43e6fa), .72)!;
    final iris = Color.lerp(color, const Color(0xffa07aff), .68)!;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0, .13, .21, .43, .64, .91, 1],
      colors: [
        cyan.withValues(alpha: .24),
        cyan.withValues(alpha: .085),
        Colors.white.withValues(alpha: .13),
        Colors.transparent,
        Colors.transparent,
        iris.withValues(alpha: .16),
        cyan.withValues(alpha: .19),
      ],
    );
  }

  static Color selection(GlassStyleSnapshot style, Color accent) {
    final alpha = style.isReduced
        ? .18
        : switch (style.mode) {
            GlassPerformanceMode.powerSave => .09,
            GlassPerformanceMode.auto => .14,
            GlassPerformanceMode.effects => .23,
          };
    return accent.withValues(alpha: alpha);
  }

  /// Fit the accent to the least favorable reflection behind the label.
  static Color selectionForeground(
    Color accent,
    Color fill,
    LinearGradient? gradient,
  ) {
    if (gradient == null) return readableAccent(accent, fill);
    final dark = fill.computeLuminance() < .179;
    var worst = fill;
    var luminance = fill.computeLuminance();
    for (final stop in gradient.colors) {
      final color = compositeSurfaceColor(stop, fill);
      final next = color.computeLuminance();
      if (dark ? next > luminance : next < luminance) {
        worst = color;
        luminance = next;
      }
    }
    return readableAccent(accent, worst);
  }

  /// Leave opaque reading surfaces and overlays neutral.
  static Color surfaceColor(
    GlassStyleSnapshot style,
    Brightness brightness,
    GlassSurfaceRole role,
    AppColors colors,
  ) {
    final recessed = compositeSurfaceColor(
      colors.searchFill,
      colors.background,
    );
    if (role == GlassSurfaceRole.card || role == GlassSurfaceRole.list) {
      return colors.card;
    }
    final raised = colors.glassFillThick.withValues(alpha: 1);
    final base = role == GlassSurfaceRole.mediaControl
        ? Colors.black
        : Color.lerp(recessed, raised, tintDensity(style))!;
    final coolGlass =
        vivid(style) &&
        (role == GlassSurfaceRole.navigation ||
            role == GlassSurfaceRole.control);
    final body = coolGlass
        ? Color.lerp(
            base,
            brightness == Brightness.dark
                ? const Color(0xff203559)
                : const Color(0xffd2eaff),
            .24,
          )!
        : base;
    return body.withValues(alpha: fillAlpha(style, brightness, role));
  }

  /// Shared by the package theme and all explicitly configured surfaces.
  static double blur(GlassStyleSnapshot style, GlassSurfaceRole role) => 0;
  static double thickness(GlassStyleSnapshot style) => style.isReduced
      ? 0
      : switch (style.mode) {
          GlassPerformanceMode.powerSave => 0,
          GlassPerformanceMode.auto => 24,
          GlassPerformanceMode.effects => 32,
        };

  static double light(GlassStyleSnapshot style, Brightness brightness) =>
      style.mode == GlassPerformanceMode.effects
      ? (brightness == Brightness.dark ? .29 : .55)
      : 0;

  static double fresnel(GlassStyleSnapshot style, Brightness brightness) =>
      style.mode == GlassPerformanceMode.effects
      ? (brightness == Brightness.dark ? .32 : .62)
      : 0;

  static bool allowsMotion(GlassStyleSnapshot style) =>
      !style.isReduced &&
      style.mode != GlassPerformanceMode.powerSave &&
      (style.mode != GlassPerformanceMode.auto ||
          style.quality != glass.GlassQuality.minimal);

  static double scrollEdgeOpacity(
    GlassStyleSnapshot style,
    Brightness brightness, {
    bool blurBackdrop = false,
  }) {
    if (style.isReduced ||
        (!blurBackdrop && style.mode == GlassPerformanceMode.powerSave)) {
      return 0;
    }
    final base = brightness == Brightness.dark ? .10 : .07;
    final density = tintDensity(style);
    return base +
        density * .16 +
        (style.mode == GlassPerformanceMode.effects ? .04 : 0);
  }

  /// Local tint and rim for controls and overlays.
  static glass.LiquidGlassSettings material(
    GlassStyleSnapshot style,
    Brightness brightness,
    GlassSurfaceRole role, {
    AppColors? colors,
  }) {
    final base = brightness == Brightness.dark
        ? glass.LiquidGlassSettings.ios27Dark
        : glass.LiquidGlassSettings.ios27Light;
    final q = tintDensity(style);
    final flat =
        opaque(style, role) || style.mode == GlassPerformanceMode.powerSave;
    final enhanced = !flat && style.mode == GlassPerformanceMode.effects;
    // The shader's native rim and the vector fallback have different
    // transfer curves. The latter clamps rimLight at 1 before applying a
    // white stroke. Keep that stroke quiet, especially on dark surfaces.
    final vector = style.quality == glass.GlassQuality.minimal;
    final dark = brightness == Brightness.dark;
    final rim = vector
        ? (dark ? .38 : .58) * (enhanced ? 1.25 : 1)
        : base.rimLight * (enhanced ? (dark ? 1.06 : 1.40) : 1);
    final edge = 1.12 - .22 * q;
    return base.copyWith(
      glassColor: surfaceColor(
        style,
        brightness,
        role,
        colors ??
            (brightness == Brightness.dark ? AppColors.dark : AppColors.light),
      ),
      // Keep the same composited tint as the flat search surface. The
      // adaptive body remaps luminance against the scene.
      bodyMode: glass.GlassBodyMode.clear,
      bodyShade: 0,
      // Keep wallpaper colors close to the app recipe. The upstream presets
      // boost saturation (2.1 light / 1.4 dark), overwhelming clear surfaces.
      saturation: style.saturation,
      blur: blur(style, role),
      // The package converts frost into a backdrop blur on the standard tier.
      frost: 0,
      frostOpacity: brightness == Brightness.dark ? .4 + .6 * q : .25 + .7 * q,
      thickness: flat ? 0 : thickness(style),
      lightIntensity: flat ? 0 : light(style, brightness) * (vector ? .35 : 1),
      fresnelStrength: flat ? 0 : fresnel(style, brightness),
      ambientStrength: 0,
      chromaticAberration: 0,
      rimLight: flat ? 0 : rim * edge,
      rimShade: flat ? 0 : base.rimShade,
      rimShadeEnds: flat ? 0 : base.rimShadeEnds,
      edgeAbsorption: flat ? 0 : base.edgeAbsorption * (dark ? .6 : 1) * edge,
      glowIntensity: 0,
    );
  }

  static double edgeInset(Object appearance) => 5;
  static Duration pressDuration(Object appearance) =>
      const Duration(milliseconds: 100);
  static Duration selectionDuration(Object appearance) =>
      const Duration(milliseconds: 220);
  static Duration enterDuration(Object appearance) =>
      const Duration(milliseconds: 300);
  static Duration exitDuration(Object appearance) =>
      const Duration(milliseconds: 240);
  static Curve enterCurve(Object appearance) => AppMotion.enter;
  static List<BoxShadow> shadows(Object appearance, Brightness brightness) => [
    BoxShadow(
      color: Colors.black.withValues(
        alpha: brightness == Brightness.dark ? .16 : .08,
      ),
      blurRadius: 12,
      offset: const Offset(0, 3),
    ),
  ];
  static double get maxLightHz => 0;
  static bool opaque(GlassStyleSnapshot style, GlassSurfaceRole role) =>
      style.isReduced ||
      role == GlassSurfaceRole.list ||
      role == GlassSurfaceRole.media ||
      role == GlassSurfaceRole.card;
}
