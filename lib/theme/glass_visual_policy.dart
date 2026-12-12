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
    // Standard with zero blur paints the local material without reading the
    // compositor backdrop. Premium refraction needs a separate scene pass.
    return glass.GlassQuality.standard;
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
      GlassPerformanceMode.powerSave => .92,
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

  /// The same neutral body used by the search field and glass chrome.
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
    final raised = colors.glassFillThick.withValues(alpha: 1);
    final base = role == GlassSurfaceRole.mediaControl
        ? Colors.black
        : Color.lerp(recessed, raised, tintDensity(style))!;
    return base.withValues(alpha: fillAlpha(style, brightness, role));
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
      style.mode == GlassPerformanceMode.effects ? .55 : 0;

  static double fresnel(GlassStyleSnapshot style, Brightness brightness) =>
      style.mode == GlassPerformanceMode.effects ? .62 : 0;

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
      lightIntensity: flat ? 0 : light(style, brightness),
      fresnelStrength: flat ? 0 : fresnel(style, brightness),
      ambientStrength: 0,
      chromaticAberration: 0,
      rimLight: flat ? 0 : base.rimLight * (enhanced ? 1.45 : 1),
      rimShade: flat ? 0 : base.rimShade,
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
