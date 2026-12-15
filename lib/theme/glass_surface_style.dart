//
//  glass_surface_style.dart
//
//  Shared liquid-glass styling helpers. Every glass surface in the app should
//  be built from `liquid_glass_widgets` primitives; these pure functions keep
//  the old AppColors blur/thickness/shape tokens in one place.
//

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:provider/provider.dart';

import 'adaptive_glass.dart';
import 'app_theme.dart';
import 'child_engine_glass.dart';
import 'glass_motion_coordinator.dart';
import 'glass_performance_controller.dart';
import 'glass_profile.dart';
import 'glass_visual_policy.dart';
import 'system_appearance.dart';
import 'shared_glass_material_scope.dart';
import 'theme_controller.dart';

/// Semantic role used to keep expensive glass limited to small, static chrome
/// while dense scrolling content stays on a cheaper renderer.
typedef GlassSemantic = GlassSurfaceRole;

/// Reading/form content hosted inside an already-glass overlay shell.
class OpaqueGlassContent extends InheritedWidget {
  const OpaqueGlassContent({super.key, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OpaqueGlassContent>() != null;
  @override
  bool updateShouldNotify(OpaqueGlassContent oldWidget) => false;
}

Widget _opaqueChrome(
  BuildContext context, {
  required Widget child,
  required BorderRadius radius,
  required GlassStyleSnapshot style,
  EdgeInsetsGeometry? padding,
  Clip clipBehavior = Clip.antiAlias,
  bool showBorder = true,
}) => Material(
  color: opaqueSurfaceColor(context, elevated: true, style: style),
  shape: RoundedRectangleBorder(
    borderRadius: radius,
    side:
        showBorder &&
            (Theme.of(context).brightness != Brightness.dark ||
                MediaQuery.highContrastOf(context))
        ? BorderSide(color: context.colors.divider, width: .5)
        : BorderSide.none,
  ),
  clipBehavior: clipBehavior,
  child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
);

glass.GlassQuality glassQualityForSemantic(
  GlassStyleSnapshot style,
  GlassSemantic semantic,
) {
  return GlassVisualPolicy.quality(style, semantic);
}

bool glassMotionAllowed(BuildContext context, {GlassStyleSnapshot? style}) =>
    GlassVisualPolicy.allowsMotion(style ?? glassStyleOf(context)) &&
    !AppMotion.reduced(context) &&
    !MediaQuery.highContrastOf(context);

/// Serialize the preference, never an accessibility downgrade.
int glassPreferredTintOf(BuildContext context) {
  try {
    return context.read<ThemeController>().glassTint;
  } catch (_) {
    return ChildGlassStyleScope.maybeOf(context)?.tint ?? 50;
  }
}

GlassPerformanceMode glassPreferredPerformanceModeOf(BuildContext context) {
  try {
    return context.read<ThemeController>().glassPerformanceMode;
  } catch (_) {
    return GlassPerformanceScope.maybeOf(context)?.mode ??
        GlassPerformanceMode.auto;
  }
}

GlassPreset glassPreferredPresetOf(BuildContext context) =>
    legacyGlassPresetForTint(glassPreferredTintOf(context));

/// Local material preview without notifying the global appearance controller.
class GlassStylePreview extends InheritedWidget {
  const GlassStylePreview({
    super.key,
    required this.style,
    required super.child,
  });
  final GlassStyleSnapshot style;
  static GlassStyleSnapshot? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassStylePreview>()?.style;
  @override
  bool updateShouldNotify(GlassStylePreview oldWidget) =>
      oldWidget.style != style;
}

GlassStyleSnapshot glassStyleOf(BuildContext context, {bool listen = true}) {
  // Retained routes/tabs keep their state, not their offscreen GPU filters.
  // The inherited dependency restores the selected optics before repainting
  // the page when it becomes visible again; preferences are never changed.
  final visible = listen
      ? TickerMode.valuesOf(context).enabled
      : TickerMode.getValuesNotifier(context).value.enabled;
  if (!visible) {
    return GlassStyleSnapshot.reduced(glassPreferredTintOf(context));
  }
  final controller = listen
      ? context.watch<ThemeController?>()
      : context.read<ThemeController?>();
  final style =
      GlassStylePreview.maybeOf(context) ??
      controller?.glassStyle ??
      ChildGlassStyleScope.maybeOf(context) ??
      GlassStyleSnapshot.forTint(50);
  final resolved = MediaQuery.highContrastOf(context)
      ? GlassStyleSnapshot.reduced(style.tint)
      : SystemAppearance.shared.resolve(style);
  return GlassPerformanceScope.apply(context, resolved);
}

glass.GlassQuality glassQualityFor(
  BuildContext context,
  GlassStyleSnapshot style, {
  GlassSemantic semantic = GlassSemantic.card,
  bool isolatedNavigation = false,
}) {
  return GlassVisualPolicy.quality(
    style,
    semantic,
    isolatedNavigation: isolatedNavigation,
    lensAvailable:
        isolatedNavigation &&
        GlassPerformanceScope.maybeOf(context)?.quality ==
            glass.GlassQuality.premium &&
        !AppMotion.reduced(context),
    highContrast: MediaQuery.highContrastOf(context),
  );
}

/// Since liquid_glass_widgets 1.2, `blur: 0` intentionally keeps the standard
/// shader active. Navo's `enableBlur: false` contract means the opposite: the
/// caller selected a cheap, non-refracting surface (usually repeated content),
/// so make the shader-free tier explicit.
glass.GlassQuality glassQualityForSurface(
  GlassStyleSnapshot style, {
  required GlassSemantic semantic,
  required bool enableBlur,
  Brightness brightness = Brightness.light,
  bool highContrast = false,
}) => enableBlur
    ? GlassVisualPolicy.quality(style, semantic, highContrast: highContrast)
    : glass.GlassQuality.minimal;

/// Creates package-native glass settings from the app's legacy blur/material
/// tokens. Use this from call sites instead of rebuilding `LiquidGlassSettings`
/// manually.
glass.LiquidGlassSettings glassSettingsFor(
  BuildContext context, {
  required GlassBlur blur,
  required double factor,
  required bool enableBlur,
  GlassMaterial? material,
  GlassSemantic semantic = GlassSemantic.card,
  Color? fill,
  Color? tint,
  Color? backerColor,
  Color? platformViewFallbackColor,
  bool showShadow = false,
  bool showHighlight = true,
  GlassStyleSnapshot? style,
}) {
  final snapshot = style ?? glassStyleOf(context);
  final reduce = factor <= 0;
  final sigma = (!enableBlur || reduce)
      ? 0.0
      : GlassVisualPolicy.blur(snapshot, semantic);
  final brightness = Theme.of(context).brightness;
  final optics = GlassVisualPolicy.material(
    snapshot,
    brightness,
    semantic,
    colors: context.colors,
  );
  var fillColor = (fill ?? optics.glassColor).withValues(
    alpha: optics.glassColor.a,
  );
  if (tint != null) {
    fillColor = Color.alphaBlend(
      tint.withValues(alpha: 0.12 + 0.06 * factor.clamp(0.0, 1.0)),
      fillColor.withValues(alpha: 1),
    ).withValues(alpha: fillColor.a);
  }
  // Menus, suggestions and sheets must remain legible above photos even
  // before focus. Keep the chosen tint and reserve extra opacity for text.
  final reading = semantic == GlassSemantic.overlay;
  if (reading) {
    fillColor = fillColor.withValues(
      alpha: .95 + .05 * GlassVisualPolicy.tintDensity(snapshot),
    );
    if (snapshot.isReduced || MediaQuery.highContrastOf(context)) {
      fillColor = fillColor.withValues(alpha: 1);
    }
  }
  final highlight = showHighlight && !reduce ? optics.lightIntensity : 0.0;

  return optics.copyWith(
    blur: sigma,
    glassColor: fillColor,
    lightIntensity: highlight,
    rimLight: showHighlight && !reduce ? optics.rimLight : 0,
    glowIntensity: 0,
    fresnelStrength: highlight > 0 ? optics.fresnelStrength : 0,
    shadowElevation: showShadow ? snapshot.shadowElevation : 0.0,
    backerColor:
        backerColor ??
        (reading ? context.colors.background.withValues(alpha: .96) : null),
    platformViewFallbackColor:
        platformViewFallbackColor ?? fillColor.withValues(alpha: 1),
    platformViewMode: glass.PlatformViewGlassMode.fallbackColor,
    // Keep the upstream paraxial lens and directional rim model.
    shadow: showShadow ? optics.shadow : const [],
  );
}

/// Creates the package-native shape object for a rounded glass surface.
glass.LiquidShape glassShapeFor(
  BorderRadius? borderRadius,
  AppColors colors, {
  bool showBorder = true,
  Brightness brightness = Brightness.light,
  bool highContrast = false,
}) {
  final radius = borderRadius ?? BorderRadius.circular(AppRadius.card);
  final side = showBorder && highContrast
      ? BorderSide(color: colors.textPrimary, width: 1)
      : BorderSide.none;
  final allSame =
      radius.topLeft == radius.topRight &&
      radius.topRight == radius.bottomRight &&
      radius.bottomRight == radius.bottomLeft;
  if (allSame) {
    return glass.LiquidRoundedSuperellipse(
      borderRadius: radius.topLeft.x,
      side: side,
    );
  }
  return glass.LiquidRoundedRectangle(
    borderRadius: radius.topLeft.x,
    side: side,
  );
}

List<BoxShadow> _glassShadows(AppColors c, double elevation) {
  if (elevation <= 0) return const [];
  final strength = elevation.clamp(0.0, 2.0) / 2.0;
  return [
    BoxShadow(
      color: c.elevationShadow.withValues(
        alpha: AppMetric.glassShadowOpacity * (0.35 + 0.65 * strength),
      ),
      blurRadius: AppMetric.glassShadowBlur * (0.4 + strength),
      offset: Offset(0, AppMetric.glassShadowY * (0.4 + strength)),
    ),
  ];
}

/// Semantic surface fill/border colors used by call sites. These keep the
/// raw `glass*` tokens inside this single style file instead of repeating them
/// across pages.
Color surfaceFill(
  BuildContext context, {
  bool thick = false,
  double alpha = 1,
}) {
  final color = thick
      ? context.colors.glassFillThick
      : context.colors.glassFill;
  return color.withValues(alpha: alpha.clamp(0.0, 1.0));
}

Color surfaceBorder(BuildContext context, {double alpha = 1}) {
  // Content separators retain their own neutral token; optical glass edges
  // are owned by glassShapeFor and the renderer, never a second page border.
  final colors = context.colors;
  final requestedAlpha = alpha.clamp(0.0, 1.0);
  if (Theme.of(context).brightness == Brightness.dark &&
      !MediaQuery.highContrastOf(context)) {
    return colors.divider.withValues(
      alpha: colors.divider.a * .18 * requestedAlpha,
    );
  }
  if (glassStyleOf(context).isReduced) {
    return colors.glassBorder.withValues(alpha: requestedAlpha);
  }
  return colors.divider.withValues(
    alpha: colors.divider.a * .8 * requestedAlpha,
  );
}

/// A dense glass field keeps text readable while letting a little of the
/// surrounding surface show at low tint. The compositor needs only flat paint.
Color glassFieldFill(BuildContext context) {
  final colors = context.colors;
  final recessed = compositeSurfaceColor(colors.searchFill, colors.background);
  if (MediaQuery.highContrastOf(context)) return recessed;
  return GlassVisualPolicy.surfaceColor(
    glassStyleOf(context),
    Theme.of(context).brightness,
    GlassSemantic.control,
    colors,
  );
}

/// Muted field affordances still need to read over contrasting wallpaper.
Color glassFieldHintColor(BuildContext context) {
  final colors = context.colors;
  final hint = Color.lerp(colors.textPrimary, colors.textSecondary, .65)!;
  return glassForegroundColor(context, hint);
}

/// Keeps labels legible even over the most contrasting possible backdrop.
Color glassForegroundColor(
  BuildContext context,
  Color foreground, {
  Color? fill,
}) {
  final background = compositeSurfaceColor(
    fill ?? glassFieldFill(context),
    Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black,
  );
  return readableAccent(foreground, background);
}

/// Returns an opaque page base or raised glass reading surface.
///
/// Many older routes used a transparent Scaffold so the chat wallpaper could
/// show through.  That makes route transitions and asynchronous rebuilds
/// expose the window background for a frame.  Compositing the themed panel
/// over the themed background keeps the visual token while guaranteeing an
/// alpha of 1.0.
Color opaqueSurfaceColor(
  BuildContext context, {
  bool elevated = false,
  GlassStyleSnapshot? style,
}) {
  final colors = context.colors;
  final isLight = Theme.of(context).brightness == Brightness.light;
  // The stock light background is intentionally very bright, but using it
  // directly as every page canvas makes the opaque-surface migration look
  // like one large white sheet.  Keep alpha at 1.0 while grounding daytime
  // pages toward the grouped surface; this preserves contrast with cards and
  // still respects custom theme colors.
  final pageBase = isLight
      ? Color.lerp(colors.background, colors.groupedBackground, 0.75)!
      : colors.background;
  if (!elevated) {
    return Color.alphaBlend(
      colors.panelBackground.withValues(alpha: .20),
      pageBase,
    ).withValues(alpha: 1);
  }
  // Resolidify the glass tint locally so reading surfaces never reveal
  // scrolling text behind them. Match the previous palette near the midpoint.
  final density = MediaQuery.highContrastOf(context)
      ? .58
      : GlassVisualPolicy.tintDensity(style ?? glassStyleOf(context));
  final elevatedOpacity = isLight ? .25 + .42 * density : .34 + .60 * density;
  return Color.alphaBlend(
    colors.glassFillThick.withValues(alpha: elevatedOpacity),
    pageBase,
  ).withValues(alpha: 1);
}

/// A readable glass color for notices on arbitrary chat wallpapers. Repeated
/// transcript labels can paint this color directly without a shader layer.
Color glassNoticeColor(BuildContext context, {GlassStyleSnapshot? style}) =>
    GlassVisualPolicy.surfaceColor(
      style ?? glassStyleOf(context),
      Theme.of(context).brightness,
      GlassSemantic.notice,
      context.colors,
    );

/// Uses the shared readable material for sheets, menus and suggestions.
glass.LiquidGlassSettings overlayGlassSettings(
  BuildContext context, {
  bool listen = true,
}) {
  return glassSettingsFor(
    context,
    blur: GlassBlur.thick,
    factor: 1,
    enableBlur: true,
    semantic: GlassSemantic.overlay,
    showShadow: true,
    style: glassStyleOf(context, listen: listen),
  );
}

/// Core glass surface. Kept as a helper function (not a widget class) so the
/// project no longer exposes a custom `FrostedSurface` type while retaining the
/// old call-site parameters during the mechanical migration.
Widget glassSurface({
  required Widget child,
  GlassBlur blur = GlassBlur.regular,
  GlassSemantic semantic = GlassSemantic.card,
  GlassMaterial? material,
  BorderRadius? borderRadius,
  EdgeInsetsGeometry? padding,
  double? width,
  double? height,
  bool showBorder = true,
  bool showHighlight = true,
  bool showShadow = false,
  bool enableBlur = true,
  Color? fill,
  Color? tint,
  Clip clipBehavior = Clip.antiAlias,
}) {
  return Builder(
    builder: (context) {
      // Secondary desktop engines (Mini App windows) intentionally do not
      // bootstrap the main app's preference-backed ThemeController.  Read the
      // inherited style when it exists, but retain the standard glass profile
      // for those isolated windows instead of failing their first frame.
      final style = glassStyleOf(context);
      final c = context.colors;
      final radius = borderRadius ?? BorderRadius.circular(AppRadius.card);
      if (GlassVisualPolicy.opaque(style, semantic) ||
          MediaQuery.highContrastOf(context)) {
        return SizedBox(
          width: width,
          height: height,
          child: _opaqueChrome(
            context,
            style: style,
            radius: radius,
            padding: padding,
            clipBehavior: clipBehavior,
            child: child,
          ),
        );
      }
      final quality = glassQualityForSurface(
        style,
        semantic: semantic,
        enableBlur: enableBlur,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      );
      final settings = glassSettingsFor(
        context,
        blur: blur,
        factor: 1,
        enableBlur: enableBlur,
        material: material,
        semantic: semantic,
        fill: fill,
        tint: tint,
        showShadow: showShadow,
        showHighlight: showHighlight,
        style: style,
      );
      final shared = SharedGlassMaterialScope.canShare(
        context,
        semantic,
        settings,
        quality,
      );
      final body = glass.GlassContainer(
        useOwnLayer: !shared,
        quality: quality,
        clipBehavior: clipBehavior,
        shape: glassShapeFor(
          radius,
          c,
          showBorder: showBorder,
          brightness: Theme.of(context).brightness,
          highContrast: MediaQuery.highContrastOf(context),
        ),
        settings: shared ? null : settings,
        child: SharedGlassMaterialScope.blocked(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: showHighlight
                  ? GlassVisualPolicy.sheen(style, semantic)
                  : null,
            ),
            child: padding == null
                ? child
                : Padding(padding: padding, child: child),
          ),
        ),
      );
      final clipped = ClipRRect(
        borderRadius: radius,
        clipBehavior: clipBehavior,
        child: RepaintBoundary(child: body),
      );
      if (!showShadow) {
        return SizedBox(width: width, height: height, child: clipped);
      }
      return SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: _glassShadows(
              c,
              style.isReduced ? 0.0 : style.shadowElevation,
            ),
          ),
          child: clipped,
        ),
      );
    },
  );
}

/// Glass background for a localized group that contains other glass controls.
///
/// Unlike [glassSurface], this deliberately does not use [glass.GlassContainer]:
/// that foundational surface marks descendants as avoiding refraction and can
/// clip spring overshoot. The package layer is the supported composition model
/// for toolbars, composers, drawers, and other grouped interactive chrome.
Widget glassControlGroup({
  required Widget child,
  GlassBlur blur = GlassBlur.regular,
  GlassSemantic semantic = GlassSemantic.control,
  GlassMaterial? material,
  BorderRadius? borderRadius,
  EdgeInsetsGeometry? padding,
  double? width,
  double? height,
  bool showBorder = true,
  bool showHighlight = true,
  bool showShadow = false,
  bool enableBlur = true,
  Color? fill,
  Color? tint,
  Clip clipBehavior = Clip.antiAlias,
}) {
  return Builder(
    builder: (context) {
      final style = glassStyleOf(context);
      final colors = context.colors;
      final radius = borderRadius ?? BorderRadius.circular(AppRadius.card);
      if (GlassVisualPolicy.opaque(style, semantic) ||
          MediaQuery.highContrastOf(context)) {
        return SizedBox(
          width: width,
          height: height,
          child: _opaqueChrome(
            context,
            style: style,
            radius: radius,
            padding: padding,
            clipBehavior: clipBehavior,
            child: child,
          ),
        );
      }
      final content = padding == null
          ? child
          : Padding(padding: padding, child: child);
      final shape = glassShapeFor(
        radius,
        colors,
        showBorder: showBorder,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      );
      final quality = glassQualityForSurface(
        style,
        semantic: semantic,
        enableBlur: enableBlur,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      );
      final settings = glassSettingsFor(
        context,
        blur: blur,
        factor: 1,
        enableBlur: enableBlur,
        material: material,
        semantic: semantic,
        fill: fill,
        tint: tint,
        showShadow: showShadow,
        showHighlight: showHighlight,
        style: style,
      );
      final shared = SharedGlassMaterialScope.canShare(
        context,
        semantic,
        settings,
        quality,
      );
      final body = Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: glass.AdaptiveGlass.grouped(
                shape: shape,
                quality: quality,
                clipBehavior: clipBehavior,
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
          ),
          SharedGlassMaterialScope.blocked(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: showHighlight
                    ? GlassVisualPolicy.sheen(style, semantic)
                    : null,
              ),
              child: content,
            ),
          ),
        ],
      );
      final layer = shared
          ? body
          : glass.AdaptiveLiquidGlassLayer(
              quality: quality,
              clipBehavior: clipBehavior,
              shape: shape,
              settings: settings,
              child: body,
            );
      final clipped = ClipRRect(
        borderRadius: radius,
        clipBehavior: clipBehavior,
        child: RepaintBoundary(child: layer),
      );
      final sized = SizedBox(width: width, height: height, child: clipped);
      if (semantic == GlassSemantic.navigation ||
          semantic == GlassSemantic.control) {
        return GlassMotionFocus(
          enabled: glassMotionAllowed(context),
          borderRadius: radius,
          showShadow: showShadow,
          flowRole: semantic == GlassSemantic.navigation
              ? GlassFlowRole.navigation
              : GlassFlowRole.control,
          child: sized,
        );
      }
      if (!showShadow) return sized;
      return SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: _glassShadows(
              colors,
              style.isReduced ? 0.0 : style.shadowElevation,
            ),
          ),
          child: clipped,
        ),
      );
    },
  );
}

/// Full-width page header layout with no backdrop, tint, border, or shadow.
/// Glass material belongs to the individual controls inside the header.
Widget pageHeaderBar({
  required Widget child,
  double? height,
  EdgeInsetsGeometry? padding,
}) {
  return SizedBox(
    width: double.infinity,
    height: height,
    child: Padding(
      padding: padding ?? EdgeInsets.zero,
      child: RepaintBoundary(child: child),
    ),
  );
}

/// Full-bleed glass bar.
Widget glassBar({
  required Widget child,
  GlassBlur blur = GlassBlur.regular,
  GlassSemantic semantic = GlassSemantic.navigation,
  GlassMaterial? material,
  BoxBorder? border,
  double? height,
  EdgeInsetsGeometry? padding,
  Color? fill,
  bool enableBlur = true,
  bool rimless = false,
}) {
  return Builder(
    builder: (context) {
      final style = glassStyleOf(context);
      const shape = glass.LiquidRoundedRectangle(borderRadius: 0);
      if (GlassVisualPolicy.opaque(style, semantic) ||
          MediaQuery.highContrastOf(context)) {
        return SizedBox(
          width: double.infinity,
          height: height,
          child: _opaqueChrome(
            context,
            style: style,
            radius: BorderRadius.zero,
            padding: padding,
            clipBehavior: Clip.hardEdge,
            showBorder: false,
            child: child,
          ),
        );
      }
      final quality = rimless
          ? glass.GlassQuality.minimal
          : glassQualityForSurface(
              style,
              semantic: semantic,
              enableBlur: enableBlur,
              brightness: Theme.of(context).brightness,
              highContrast: MediaQuery.highContrastOf(context),
            );
      final settings = glassSettingsFor(
        context,
        blur: blur,
        factor: 1,
        enableBlur: enableBlur,
        material: material,
        semantic: semantic,
        fill: fill,
        style: style,
      );
      return SizedBox(
        height: height,
        width: double.infinity,
        child: glass.AdaptiveLiquidGlassLayer(
          quality: quality,
          clipBehavior: Clip.hardEdge,
          shape: shape,
          settings: settings,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: glass.AdaptiveGlass.grouped(
                    shape: shape,
                    quality: quality,
                    clipBehavior: Clip.hardEdge,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: GlassVisualPolicy.sheen(style, semantic),
                        border: border,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: padding ?? EdgeInsets.zero,
                child: RepaintBoundary(child: child),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Floating glass capsule.
Widget glassFloatingBar({
  required Widget child,
  GlassBlur blur = GlassBlur.thick,
  GlassSemantic semantic = GlassSemantic.navigation,
  double? height,
  EdgeInsetsGeometry? padding,
  EdgeInsetsGeometry? margin,
  BorderRadius? borderRadius,
  Color? fill,
  Color? tint,
  bool enableBlur = true,
  Clip clipBehavior = Clip.antiAlias,
}) {
  return Padding(
    padding:
        margin ??
        const EdgeInsets.fromLTRB(
          AppMetric.floatingChromeInset,
          0,
          AppMetric.floatingChromeInset,
          AppMetric.floatingChromeBottomGap,
        ),
    child: glassControlGroup(
      blur: blur,
      semantic: semantic,
      material: GlassMaterial.elevated,
      height: height,
      padding: padding,
      fill: fill,
      tint: tint,
      enableBlur: enableBlur,
      showShadow: true,
      clipBehavior: clipBehavior,
      borderRadius:
          borderRadius ?? BorderRadius.circular(AppRadius.floatingChrome),
      child: child,
    ),
  );
}

/// Rounded glass card.
Widget glassCard({
  required Widget child,
  GlassBlur blur = GlassBlur.regular,
  // This compatibility helper is used predominantly for repeated cards in
  // ListView/GridView content. Keep it shader-free by default per the package
  // performance guide; focal hero cards opt into GlassSemantic.card through
  // NavoGlassCard or an explicit semantic argument.
  GlassSemantic semantic = GlassSemantic.list,
  BorderRadius? borderRadius,
  EdgeInsetsGeometry? margin,
  EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  bool showShadow = false,
  bool enableBlur = true,
  Clip clipBehavior = Clip.antiAlias,
}) {
  return Builder(
    builder: (context) {
      final style = glassStyleOf(context);
      final radius = borderRadius ?? BorderRadius.circular(AppRadius.card);
      if (GlassVisualPolicy.opaque(style, semantic) ||
          MediaQuery.highContrastOf(context)) {
        final colors = context.colors;
        final card = ClipRRect(
          borderRadius: radius,
          clipBehavior: clipBehavior,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: opaqueSurfaceColor(context, elevated: true),
              borderRadius: radius,
              border: MediaQuery.highContrastOf(context)
                  ? Border.all(color: colors.textSecondary, width: 1)
                  : null,
              boxShadow: showShadow
                  ? _glassShadows(colors, style.shadowElevation * 0.35)
                  : const [],
            ),
            // Ink must paint above the opaque decoration, not on a distant
            // page Material underneath it. One shared surface per card also
            // preserves ListTile selected/hover colors without extra shaders.
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: padding,
                child: RepaintBoundary(child: child),
              ),
            ),
          ),
        );
        return margin == null ? card : Padding(padding: margin, child: card);
      }
      final quality = glassQualityForSurface(
        style,
        semantic: semantic,
        enableBlur: enableBlur,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      );
      final settings = glassSettingsFor(
        context,
        blur: blur,
        factor: 1,
        enableBlur: enableBlur,
        material: GlassMaterial.regular,
        semantic: semantic,
        showShadow: showShadow,
        style: style,
      );
      final shared = SharedGlassMaterialScope.canShare(
        context,
        semantic,
        settings,
        quality,
      );
      final card = glass.GlassContainer.card(
        useOwnLayer: !shared,
        quality: quality,
        clipBehavior: clipBehavior,
        padding: padding,
        shape: glassShapeFor(
          radius,
          context.colors,
          brightness: Theme.of(context).brightness,
          highContrast: MediaQuery.highContrastOf(context),
        ),
        settings: shared ? null : settings,
        child: SharedGlassMaterialScope.blocked(
          child: RepaintBoundary(child: child),
        ),
      );
      return margin == null ? card : Padding(padding: margin, child: card);
    },
  );
}

/// Compact glass pill.
Widget glassPill({
  required Widget child,
  double? height,
  EdgeInsetsGeometry? padding,
  GlassBlur blur = GlassBlur.thin,
  GlassSemantic semantic = GlassSemantic.control,
  Color? fill,
  Color? tint,
  Clip clipBehavior = Clip.antiAlias,
}) {
  return glassSurface(
    blur: blur,
    semantic: semantic,
    material: GlassMaterial.subtle,
    borderRadius: BorderRadius.circular(AppRadius.pill),
    height: height,
    padding: padding,
    fill: fill,
    tint: tint,
    clipBehavior: clipBehavior,
    child: child,
  );
}

/// Generic tinted glass panel. It derives the fill and border colors from the
/// active [AppColors], so call sites don't need to repeat `glassFill` /
/// `glassBorder` tokens. Use this for simple rounded card/chip surfaces that
/// previously used a hand-written `BoxDecoration`.
Widget glassPanel(
  BuildContext context, {
  required Widget child,
  bool thick = false,
  GlassSemantic semantic = GlassSemantic.card,
  double alpha = 1,
  BorderRadius? borderRadius,
  EdgeInsetsGeometry? padding,
  EdgeInsetsGeometry? margin,
  Clip clipBehavior = Clip.none,
  double blur = 0,
  double thickness = 12,
  bool useOwnLayer = true,
  bool showBorder = true,
}) {
  final style = glassStyleOf(context);
  final panel = glassSurface(
    semantic: semantic,
    borderRadius: borderRadius,
    padding: padding,
    showBorder: showBorder,
    showShadow: false,
    // Legacy blur=0 is not a global off switch for controls. Material optics
    // come from the shared tint; reading roles keep their opaque fast path.
    enableBlur: !GlassVisualPolicy.opaque(style, semantic),
    clipBehavior: clipBehavior,
    child: child,
  );
  return margin == null ? panel : Padding(padding: margin, child: panel);
}
