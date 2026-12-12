import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import 'glass_performance_controller.dart';

/// Import/export compatibility only. Rendering always uses continuous tint.
enum GlassPreset { powerSave, standard, immersive }

/// Density stays user-selected. Per-window performance may cap rendering
/// quality; accessibility may additionally require an opaque material.
double effectiveGlassLightIntensity(double value) => value;

class GlassStyleSnapshot {
  const GlassStyleSnapshot({
    required this.preset,
    required this.quality,
    required this.opacityScale,
    required this.blurScale,
    required this.thicknessScale,
    required this.refractiveIndex,
    required this.chromaticAberration,
    required this.lightIntensity,
    required this.ambientStrength,
    required this.saturation,
    required this.shadowElevation,
    required this.isReduced,
    this.surfaceOpacityScale = 1.0,
    this.tint = 50,
    this.frostEnabled = true,
    this.mode = GlassPerformanceMode.auto,
  });

  final GlassPerformanceMode mode;
  final int tint;
  final bool frostEnabled;
  final GlassPreset preset;
  final glass.GlassQuality quality;
  final double opacityScale;
  final double blurScale;
  final double thicknessScale;
  final double refractiveIndex;
  final double chromaticAberration;
  final double lightIntensity;
  final double ambientStrength;
  final double saturation;
  final double shadowElevation;
  final bool isReduced;
  final double surfaceOpacityScale;

  /// Continuous material density. Presets are import compatibility only.
  static GlassStyleSnapshot forTint(num value) {
    final tint = normalizeGlassTint(value);
    final t = tint / 100.0;
    return GlassStyleSnapshot(
      preset: GlassPreset.standard,
      tint: tint,
      quality: glass.GlassQuality.premium,
      opacityScale: 1,
      blurScale: (.3 + .6 * t) / 18,
      thicknessScale: 1,
      refractiveIndex: 1.24,
      chromaticAberration: 0,
      lightIntensity: 0,
      ambientStrength: 0,
      saturation: 1.02,
      shadowElevation: .20,
      surfaceOpacityScale: .75,
      isReduced: false,
    );
  }

  static GlassStyleSnapshot presetDefaults(GlassPreset preset) =>
      forTint(glassTintFromPreset(preset));

  static GlassStyleSnapshot reduced(num tint) => forTint(tint).copyWith(
    quality: glass.GlassQuality.minimal,
    blurScale: 0,
    lightIntensity: 0,
    ambientStrength: 0,
    chromaticAberration: 0,
    isReduced: true,
  );

  GlassStyleSnapshot copyWith({
    GlassPreset? preset,
    GlassPerformanceMode? mode,
    int? tint,
    bool? frostEnabled,
    glass.GlassQuality? quality,
    double? opacityScale,
    double? blurScale,
    double? thicknessScale,
    double? refractiveIndex,
    double? chromaticAberration,
    double? lightIntensity,
    double? ambientStrength,
    double? saturation,
    double? shadowElevation,
    bool? isReduced,
    double? surfaceOpacityScale,
  }) {
    return GlassStyleSnapshot(
      preset: preset ?? this.preset,
      mode: mode ?? this.mode,
      tint: tint ?? this.tint,
      frostEnabled: frostEnabled ?? this.frostEnabled,
      quality: quality ?? this.quality,
      opacityScale: opacityScale ?? this.opacityScale,
      blurScale: blurScale ?? this.blurScale,
      thicknessScale: thicknessScale ?? this.thicknessScale,
      refractiveIndex: refractiveIndex ?? this.refractiveIndex,
      chromaticAberration: chromaticAberration ?? this.chromaticAberration,
      lightIntensity: lightIntensity ?? this.lightIntensity,
      ambientStrength: ambientStrength ?? this.ambientStrength,
      saturation: saturation ?? this.saturation,
      shadowElevation: shadowElevation ?? this.shadowElevation,
      isReduced: isReduced ?? this.isReduced,
      surfaceOpacityScale: surfaceOpacityScale ?? this.surfaceOpacityScale,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GlassStyleSnapshot &&
      other.preset == preset &&
      other.mode == mode &&
      other.tint == tint &&
      other.frostEnabled == frostEnabled &&
      other.quality == quality &&
      other.opacityScale == opacityScale &&
      other.blurScale == blurScale &&
      other.thicknessScale == thicknessScale &&
      other.refractiveIndex == refractiveIndex &&
      other.chromaticAberration == chromaticAberration &&
      other.lightIntensity == lightIntensity &&
      other.ambientStrength == ambientStrength &&
      other.saturation == saturation &&
      other.shadowElevation == shadowElevation &&
      other.isReduced == isReduced &&
      other.surfaceOpacityScale == surfaceOpacityScale;

  @override
  int get hashCode => Object.hash(
    preset,
    mode,
    tint,
    frostEnabled,
    quality,
    opacityScale,
    blurScale,
    thicknessScale,
    refractiveIndex,
    chromaticAberration,
    lightIntensity,
    ambientStrength,
    saturation,
    shadowElevation,
    isReduced,
    surfaceOpacityScale,
  );
}

GlassPreset glassPresetFromName(String? name) {
  // The removed off preset is normalized to the cheapest supported tier.
  if (name == 'off') return GlassPreset.powerSave;
  for (final value in GlassPreset.values) {
    if (value.name == name) return value;
  }
  return GlassPreset.powerSave;
}

int normalizeGlassTint(num value) =>
    value.isFinite ? value.round().clamp(0, 100) : 50;

int glassTintFromPreset(GlassPreset preset) => switch (preset) {
  GlassPreset.powerSave => 100,
  GlassPreset.standard => 50,
  GlassPreset.immersive => 0,
};

GlassPreset legacyGlassPresetForTint(num value) =>
    switch (normalizeGlassTint(value)) {
      < 25 => GlassPreset.immersive,
      > 75 => GlassPreset.powerSave,
      _ => GlassPreset.standard,
    };

int glassTintFromLegacyStrength(num strength) {
  if (!strength.isFinite) return 50;
  final s = strength.clamp(0, 100);
  return normalizeGlassTint(
    s <= 45
        ? 100
        : s <= 70
        ? 100 - (s - 45) * 2
        : 50 - (s - 70) * 50 / 30,
  );
}

/// Shared by preference, theme-pack and child-engine decoders.
int decodeGlassTint({
  Object? tint,
  Object? preset,
  Object? strength,
  Object? quality,
  bool reduceTransparency = false,
}) {
  if (tint is num && tint.isFinite) return normalizeGlassTint(tint);
  if (preset is String &&
      ['powerSave', 'standard', 'immersive', 'off'].contains(preset)) {
    return glassTintFromPreset(glassPresetFromName(preset));
  }
  if (reduceTransparency) return 100;
  if (strength is num && strength.isFinite) {
    return glassTintFromLegacyStrength(strength);
  }
  if (quality == 'off' || quality == 'low') return 100;
  if (quality == 'high') return 0;
  if (quality is String && num.tryParse(quality) != null) {
    return glassTintFromLegacyStrength(num.parse(quality));
  }
  return 50;
}
