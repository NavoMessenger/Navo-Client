import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app_theme.dart';
import 'glass_performance_controller.dart';
import 'glass_profile.dart';
import 'glass_visual_policy.dart';

/// Bridges the app's existing adaptive [AppColors] tokens into the
/// `liquid_glass_widgets` theme. Density is continuous; semantic quality and
/// accessibility use the same policy for package and Navo-owned controls.
GlassThemeData buildGlassThemeData(
  GlassStyleSnapshot style, {
  bool reduceMotion = false,
}) {
  final enhanced = style.mode == GlassPerformanceMode.effects;
  return GlassThemeData(
    interaction: reduceMotion || !GlassVisualPolicy.allowsMotion(style)
        ? const GlassInteractionSettings(
            stretch: 0,
            interactionScale: 1,
            anchorStretch: false,
          )
        : GlassInteractionSettings(
            stretch: enhanced ? .32 : .18,
            interactionScale: enhanced ? 1.035 : 1.02,
            resistance: .025,
            anchorStretch: true,
          ),
    light: GlassThemeVariant(
      settings: _themeMaterial(style, Brightness.light),
      quality: GlassVisualPolicy.quality(style, GlassSurfaceRole.control),
      glowColors: GlassGlowColors(
        primary: Colors.transparent,
        glowBlurRadius: 0,
        glowOpacity: 0,
        secondary: AppColors.light.withAccent(AppTheme.brand).linkBlue,
        danger: const Color(0xFFFF3B30),
      ),
      borderRadius: AppRadius.card,
    ),
    dark: GlassThemeVariant(
      settings: _themeMaterial(style, Brightness.dark),
      quality: GlassVisualPolicy.quality(style, GlassSurfaceRole.control),
      glowColors: GlassGlowColors(
        // Static optics remain enabled; pointer-following glow stays off.
        primary: Colors.transparent,
        secondary: AppColors.dark.withAccent(AppTheme.brand).linkBlue,
        danger: const Color(0xFFFF453A),
        glowBlurRadius: 0,
        glowOpacity: 0,
      ),
      borderRadius: AppRadius.card,
    ),
  );
}

GlassThemeSettings _themeMaterial(
  GlassStyleSnapshot style,
  Brightness brightness,
) {
  final s = GlassVisualPolicy.material(
    style,
    brightness,
    GlassSurfaceRole.control,
  );
  return GlassThemeSettings(
    glassColor: s.glassColor,
    thickness: s.thickness,
    blur: s.blur,
    frost: s.frost,
    frostOpacity: s.frostOpacity,
    frostClamp: s.frostClamp,
    frostWeight: s.frostWeight,
    blurWeight: s.blurWeight,
    lightAngle: s.lightAngle,
    lightIntensity: s.lightIntensity,
    ambientStrength: s.ambientStrength,
    fresnelStrength: s.fresnelStrength,
    refractiveIndex: s.refractiveIndex,
    saturation: s.saturation,
    chromaticAberration: s.chromaticAberration,
    edgeAbsorption: s.edgeAbsorption,
    rimShade: s.rimShade,
    rimShadeEnds: s.rimShadeEnds,
    rimLight: s.rimLight,
    bodyShade: s.bodyShade,
    lensModel: s.lensModel,
    specularSharpness: s.specularSharpness,
    sizeAdaptive: s.sizeAdaptive,
  );
}
