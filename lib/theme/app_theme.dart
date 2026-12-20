//
//  app_theme.dart
//
//  Navo design tokens — cool reading surfaces, compact controls and a
//  user-selected accent. Surface/text tokens are adaptive (light/dark)
//  and live in [AppColors] — a [ThemeExtension] so flipping the scheme
//  re-resolves every surface automatically.
//

import 'package:flutter/material.dart';

import 'system_appearance.dart';

Color _hex(int rgb, [double opacity = 1]) =>
    Color((rgb & 0xFFFFFF) | 0xFF000000).withValues(alpha: opacity);

int decodeThemeAccent(Object? raw) =>
    raw is int && raw >= 0 && raw <= 0xFFFFFFFF
    ? raw | 0xFF000000
    : 0xFF007AFF; // Legacy window payloads predate the new default.

/// WCAG contrast ratio between two opaque colors.
double contrastRatio(Color foreground, Color background) {
  final foregroundLuminance = foreground
      .withValues(alpha: 1)
      .computeLuminance();
  final backgroundLuminance = background
      .withValues(alpha: 1)
      .computeLuminance();
  final lighter = foregroundLuminance > backgroundLuminance
      ? foregroundLuminance
      : backgroundLuminance;
  final darker = foregroundLuminance > backgroundLuminance
      ? backgroundLuminance
      : foregroundLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}

/// Preserve the chosen hue where possible, darkening/lightening only enough
/// for accent text to remain readable on its actual reading surface.
Color readableAccent(Color accent, Color background) {
  if (contrastRatio(accent, background) >= 4.5) return accent;
  final end = readableForeground(background);
  var low = 0.0, high = 1.0;
  for (var i = 0; i < 16; i++) {
    final middle = (low + high) / 2;
    if (contrastRatio(Color.lerp(accent, end, middle)!, background) >= 4.5) {
      high = middle;
    } else {
      low = middle;
    }
  }
  return Color.lerp(accent, end, high)!;
}

/// Resolves the actual opaque surface produced by painting [color] on an
/// opaque [underlay]. Use this before choosing content colors for translucent
/// or disabled controls.
Color compositeSurfaceColor(Color color, Color underlay) =>
    Color.alphaBlend(color, underlay.withValues(alpha: 1)).withValues(alpha: 1);

/// Chooses a readable opaque foreground while honoring [preferred] only when
/// it reaches [minimumContrast]. Black/white are used as deterministic
/// fallbacks because one of them always provides the strongest binary contrast.
Color readableForeground(
  Color background, {
  Color? preferred,
  double minimumContrast = 4.5,
}) {
  final opaqueBackground = background.withValues(alpha: 1);
  final requested = preferred?.withValues(alpha: 1);
  if (requested != null &&
      contrastRatio(requested, opaqueBackground) >= minimumContrast) {
    return requested;
  }
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);
  return contrastRatio(black, opaqueBackground) >=
          contrastRatio(white, opaqueBackground)
      ? black
      : white;
}

/// Chooses one foreground that remains readable over every gradient stop.
Color readableForegroundForGradient(
  Iterable<Color> colors, {
  Color? preferred,
  double minimumContrast = 4.5,
}) {
  final stops = colors.map((color) => color.withValues(alpha: 1)).toList();
  if (stops.isEmpty) return readableForeground(Colors.transparent);
  double weakestContrast(Color foreground) => stops
      .map((background) => contrastRatio(foreground, background))
      .reduce((a, b) => a < b ? a : b);
  final requested = preferred?.withValues(alpha: 1);
  if (requested != null && weakestContrast(requested) >= minimumContrast) {
    return requested;
  }
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);
  return weakestContrast(black) >= weakestContrast(white) ? black : white;
}

@immutable
class OutgoingBubblePalette {
  const OutgoingBubblePalette({
    required this.fill,
    required this.glassFill,
    required this.primary,
    required this.secondary,
    required this.link,
    required this.border,
    required this.status,
  });

  final Color fill;
  final Color glassFill;
  final Color primary;
  final Color secondary;
  final Color link;
  final Color border;
  final Color status;

  factory OutgoingBubblePalette.derive(Color brand, Brightness brightness) {
    // Fixed reading pairs for the default theme. Custom accents continue to
    // use the contrast-constrained derivation below.
    if (brand.toARGB32() == AppTheme.defaultAccent.toARGB32()) {
      final light = brightness == Brightness.light;
      final fill = light ? const Color(0xFFDBE8FF) : const Color(0xFF244578);
      final link = light ? AppTheme.defaultAccent : AppTheme.darkAccent;
      return OutgoingBubblePalette(
        fill: fill,
        glassFill: fill,
        link: link,
        status: link,
        border: link,
        primary: light ? const Color(0xFF172235) : const Color(0xFFF0F4FA),
        secondary: light ? const Color(0xFF485B76) : const Color(0xFFCDDCF3),
      );
    }
    final opaqueBrand = brand.withValues(alpha: 1);
    final hsl = HSLColor.fromColor(opaqueBrand);
    final isLight = brightness == Brightness.light;
    final targetLightness = isLight
        ? hsl.lightness.clamp(0.84, 0.92).toDouble()
        : hsl.lightness.clamp(0.34, 0.48).toDouble();
    // Leave a small quantization margin: converting HSL to 8-bit RGB and back
    // can otherwise push a nominal 72%/78% value just over its public cap.
    final targetSaturation = hsl.saturation
        .clamp(0.0, isLight ? 0.70 : 0.76)
        .toDouble();
    final fill = hsl
        .withSaturation(targetSaturation)
        .withLightness(targetLightness)
        .toColor()
        .withValues(alpha: 1);
    final primary = readableForeground(fill);
    final secondary = _mutedReadableForeground(
      primary,
      fill,
      minimumContrast: 4.5,
      maximumBlend: 0.38,
    );
    final border = _mutedReadableForeground(
      primary,
      fill,
      minimumContrast: 3,
      maximumBlend: 0.58,
    );
    final initialOpacity = isLight ? 0.88 : 0.90;
    final glassOpacity = _minimumSafeBubbleOpacity(
      fill,
      secondary,
      initialOpacity,
    );
    return OutgoingBubblePalette(
      fill: fill,
      glassFill: fill.withValues(alpha: glassOpacity),
      primary: primary,
      secondary: secondary,
      link: primary,
      border: border,
      // Progress text and delivery icons share the readable secondary ink.
      status: secondary,
    );
  }

  OutgoingBubblePalette lerp(OutgoingBubblePalette other, double t) {
    return OutgoingBubblePalette(
      fill: Color.lerp(fill, other.fill, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      link: Color.lerp(link, other.link, t)!,
      border: Color.lerp(border, other.border, t)!,
      status: Color.lerp(status, other.status, t)!,
    );
  }
}

Color _mutedReadableForeground(
  Color foreground,
  Color background, {
  required double minimumContrast,
  required double maximumBlend,
}) {
  var low = 0.0;
  var high = maximumBlend;
  for (var i = 0; i < 12; i++) {
    final middle = (low + high) / 2;
    final candidate = Color.lerp(foreground, background, middle)!;
    if (contrastRatio(candidate, background) >= minimumContrast) {
      low = middle;
    } else {
      high = middle;
    }
  }
  return Color.lerp(foreground, background, low)!.withValues(alpha: 1);
}

double _minimumSafeBubbleOpacity(
  Color fill,
  Color foreground,
  double initialOpacity,
) {
  var opacity = initialOpacity;
  while (opacity < 1) {
    final translucent = fill.withValues(alpha: opacity);
    final onBlack = compositeSurfaceColor(translucent, Colors.black);
    final onWhite = compositeSurfaceColor(translucent, Colors.white);
    if (contrastRatio(foreground, onBlack) >= 4.5 &&
        contrastRatio(foreground, onWhite) >= 4.5) {
      return opacity;
    }
    opacity = (opacity + 0.01).clamp(0.0, 1.0).toDouble();
  }
  return 1;
}

abstract final class AppTextSize {
  static const double pageTitle = 26;
  static const double sectionTitle = 20;
  static const double tiny = 10;
  static const double caption = 12;
  static const double footnote = 13;
  static const double callout = 14;
  static const double body = 15;
  static const double bodyLarge = 16;
  static const double title = 17;
  static const double display = 22;
  static const double largeDisplay = 24;
}

abstract final class AppTextWeight {
  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight semibold = FontWeight.w600;
  static const FontWeight bold = FontWeight.w700;
}

abstract final class AppTextStyle {
  static TextStyle pageTitle(BuildContext context) => TextStyle(
    fontSize: AppMotion.desktop(context)
        ? AppTextSize.display
        : AppTextSize.pageTitle,
    color: context.colors.textPrimary,
    fontWeight: AppTextWeight.semibold,
    letterSpacing: -.35,
    decoration: TextDecoration.none,
  );

  static TextStyle rowTitle(BuildContext context) => TextStyle(
    fontSize: AppMotion.desktop(context)
        ? AppTextSize.body
        : AppTextSize.bodyLarge,
    color: context.colors.textPrimary,
    fontWeight: AppTextWeight.semibold,
    decoration: TextDecoration.none,
  );

  static TextStyle tiny(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.tiny,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle caption(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.caption,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle footnote(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.footnote,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle callout(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.callout,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle body(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.body,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle bodyLarge(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.bodyLarge,
    fontWeight: weight ?? AppTextWeight.regular,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle title(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.title,
    fontWeight: weight ?? AppTextWeight.semibold,
    color: color,
    decoration: TextDecoration.none,
  );

  static TextStyle display(Color color, {FontWeight? weight}) => TextStyle(
    fontSize: AppTextSize.display,
    fontWeight: weight ?? AppTextWeight.semibold,
    color: color,
    decoration: TextDecoration.none,
  );
}

abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double xl = 14;
  static const double xxl = 16;
  static const double section = 24;
}

abstract final class AppInsets {
  static const EdgeInsets screen = EdgeInsets.fromLTRB(
    AppSpacing.xxl,
    AppSpacing.xl,
    AppSpacing.xxl,
    AppSpacing.section,
  );
  static const EdgeInsets row = EdgeInsets.symmetric(
    horizontal: AppSpacing.xxl,
  );
  static const EdgeInsets navHeader = EdgeInsets.symmetric(
    horizontal: AppSpacing.xl,
  );
  static const EdgeInsets card = EdgeInsets.all(AppSpacing.xxl);
  static const EdgeInsets search = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
  );
  static const EdgeInsets pill = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
    vertical: AppSpacing.xs + 1,
  );
  static const EdgeInsets composerScreen = EdgeInsets.fromLTRB(
    AppSpacing.xxl,
    AppSpacing.xl,
    AppSpacing.xxl,
    AppSpacing.section,
  );
}

abstract final class AppRadius {
  static const double small = 8;
  static const double control = 12;
  static const double card = 16;
  static const double sheet = 24;

  // Names retained for existing controls. A bubble joint and a pill are
  // geometry, not extra card styles.
  static const double sm = small;
  static const double md = small;
  static const double button = control;
  static const double lg = card;
  static const double pill = 24;
  static const double bubble = card;
  static const double bubbleSm = 6;
  static const double floatingChrome = 30;
}

/// The small, semantic set of materials used by shared surfaces.
///
/// [subtle] is for inline controls, [regular] for navigation and cards, and
/// [elevated] for floating chrome and modal surfaces.
enum GlassMaterial { subtle, regular, elevated }

/// Liquid Glass blur strengths (sigma). Desktop uses a stronger branch;
/// [factor] is 0–1 (0 = off, 1 = full), driven by the appearance slider.
abstract final class AppGlassBlur {
  static double thin(BuildContext context, [double factor = 1.0]) =>
      _scaled(_baseThin(context), factor);

  static double regular(BuildContext context, [double factor = 1.0]) =>
      _scaled(_baseRegular(context), factor);

  static double thick(BuildContext context, [double factor = 1.0]) =>
      _scaled(_baseThick(context), factor);

  static double _baseThin(BuildContext context) {
    return _desktop(context) ? 14.0 : 10.0;
  }

  static double _baseRegular(BuildContext context) {
    return _desktop(context) ? 24.0 : 18.0;
  }

  static double _baseThick(BuildContext context) {
    return _desktop(context) ? 36.0 : 28.0;
  }

  static double _scaled(double base, double factor) =>
      base * factor.clamp(0.0, 1.0);

  static bool _desktop(BuildContext context) {
    final p = Theme.of(context).platform;
    return p == TargetPlatform.macOS ||
        p == TargetPlatform.windows ||
        p == TargetPlatform.linux;
  }
}

enum GlassBlur { thin, regular, thick }

abstract final class AppIconSize {
  static const double xs = 12;
  static const double sm = 13;
  static const double md = 16;
  static const double lg = 18;
  static const double xl = 20;
  static const double nav = 22;
  static const double toolbar = 24;
  static const double add = 25;
  static const double chevron = 17;
}

abstract final class AppMetric {
  static const double navHeaderHeight = 56;
  static const double listRowHeight = 64;
  static const double settingsRowHeight = 56;
  static const double compactSettingsRowHeight = 52;
  static const double avatarSize = 48;
  static const double headerAvatarSize = 40;
  static const double hitTarget = 36;
  static const double searchHeight = 36;
  static const double searchIcon = 16;
  static const double onlineDot = 7;
  static const double menuWidth = 220;
  static const double menuRowHeight = 50;
  static const double menuIconSlot = 24;
  static const double splashWordmarkSize = 36;
  static const double splashSpinnerSize = 22;
  static const double divider = 0.5;
  static const double selectedBorder = 2.5;
  static const double badgeOutlinePadding = 1.5;
  static const double unreadBadgeMin = 18;
  static const double unreadDot = 11;
  static const double settingsLeadingInset = AppSpacing.xxl;
  static const double settingsTrailingInset = AppSpacing.xl;
  static const double settingsIconDividerInset = 56;
  static const double maxBannerWidth = 300;
  static const double composerHeaderHeight = 64;
  static const double composerPublishButtonHeight = 38;
  static const double composerFormatButtonWidth = 32;
  static const double composerFormatButtonHeight = 28;
  static const double mediaTile = 92;
  static const double overlayCloseButton = 22;

  /// Matches the package's full bottom-bar capsule. Keeping the navigation
  /// chrome at its native 64 px also leaves enough room for a 28 px glyph,
  /// label and the moving glass indicator without vertically compressing it.
  static const double tabBarHeight = 64;
  static const double tabIconSlot = 26;
  static const double emptyStateIcon = 48;

  /// Max height of detail sheets as a fraction of the screen/window height.
  /// Content is scrollable inside the sheet once this cap is reached.
  static const double sheetMaxHeightFraction = 0.78;

  /// Split-pane / desktop chat-list header content height (excl. safe area).
  /// Matches [ChatListView] desktop padding: hitTarget + sm*2.
  static const double splitPaneHeaderHeight = hitTarget + AppSpacing.sm * 2;

  /// Alias for [splitPaneHeaderHeight] — desktop NavHeader / split chrome.
  static const double desktopHeaderBarHeight = splitPaneHeaderHeight;
  static const double primaryButtonHeight = 50;

  /// Sidebar drag floor (floating chrome split). High enough that the chat
  /// list's top shortcut row (广场/下载/搜索/代理/+) always fits
  /// without collapsing to icons.
  static const double desktopSidebarMin = 380;

  /// Sidebar drag ceiling (also clamped by ~55% of window width).
  static const double desktopSidebarMax = 480;
  static const double desktopSidebarFraction = 0.32;

  /// Preferred width band when computing the initial fraction clamp.
  static const double desktopSidebarPreferredMin = 320;
  static const double desktopSidebarPreferredMax = 420;
  static const double desktopSplitMinShortSide = 600;

  /// Minimum detail pane width inside a settings/list|detail split.
  static const double desktopSplitMinDetail = 240;

  /// Global minimum width for every right-side detail pane on desktop — keeps
  /// split layouts from collapsing into a mobile-style single pane.
  static const double desktopDetailMinWidth = 240;
  static const double focusRingWidth = 2;
  static const double hoverOpacity = 0.06;
  static const double pressedOpacity = 0.10;
  static const double scrimOpacity = 0.28;
  static const double elevationShadowBlur = 24;
  static const double elevationShadowY = 8;
  static const double glassShadowBlur = 28;
  static const double glassShadowY = 10;
  static const double glassShadowOpacity = 0.09;
  static const double glassBorderWidth = 0.75;
  static const double glassHighlightOpacity = 0.72;

  /// Floating liquid-glass chrome (tab bar / input bar).
  static const double floatingChromeInset = 12;
  static const double floatingChromeBottomGap = 8;
  static const double floatingSidebarInset = 8;
  static const double floatingSidebarGap = 8;

  /// 输入行/底部按钮栏的紧凑宽度阈值（小于该宽度收紧水平内边距）。
  static const double composerCompactWidth = 560;

  /// Hit target between floating sidebar and detail pane.
  static const double floatingSidebarHandleWidth = 6;
  static const double floatingSidebarHairlineWidth = 3;
  static const double floatingSidebarHairlineHeight = 36;

  /// macOS unified titlebar / traffic-light clearance when using
  /// `fullSizeContentView` (content draws under the titlebar).
  static const double desktopTitleBarHeight = 28;
  static const double desktopTitleBarLeading = 76;
  static const double desktopHeaderAvatarSize = 32;

  /// Total bottom inset for content under a floating tab bar
  /// (bar height + bottom gap; safe-area added by callers).
  static const double floatingTabBarClearance =
      tabBarHeight + floatingChromeBottomGap;

  /// Deprecated alias — splash no longer uses a mascot.
  static const double splashPenguinSize = splashWordmarkSize;
  static const double emptyStateMascot = emptyStateIcon;
}

/// Shared motion durations for page transitions, drawers, and micro-interactions.
abstract final class AppDuration {
  static const Duration instant = Duration(milliseconds: 100);
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration pageTransition = Duration(milliseconds: 260);
  static const Duration pageTransitionReverse = Duration(milliseconds: 220);
  static const Duration normal = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 320);
  static const Duration drawer = Duration(milliseconds: 220);
}

/// Shared input policy. It changes presentation only, never gesture ownership.
abstract final class AppMotion {
  static bool reduced(BuildContext context) =>
      SystemAppearance.shared.reduceMotion ||
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  static Duration duration(BuildContext context, Duration value) =>
      reduced(context) ? Duration.zero : value;

  static bool desktop(BuildContext context) =>
      switch (Theme.of(context).platform) {
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux => true,
        _ => false,
      };

  // A short attack keeps input responsive; release settles more gently.
  static Duration pressDuration(
    BuildContext context, {
    required bool pressed,
  }) => duration(
    context,
    pressed
        ? const Duration(milliseconds: 65)
        : const Duration(milliseconds: 125),
  );

  /// ScrollPosition.animateTo requires a nonzero duration.
  static void scrollTo(
    BuildContext context,
    ScrollController controller,
    double target, {
    required Duration duration,
    Curve curve = enter,
  }) {
    if (!controller.hasClients) return;
    if (duration == Duration.zero || reduced(context)) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(target, duration: duration, curve: curve);
    }
  }

  static double pressScale(BuildContext context) => reduced(context)
      ? 1
      : desktop(context)
      ? .985
      : .96;

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
}

/// Constants that read well on both light and dark, so they stay fixed.
abstract final class AppTheme {
  // MARK: Brand (mutable — driven by the user's chosen theme color via
  // [applyBrand]; explicit legacy colors are kept).
  static const int defaultBrand = 0x2458D5;
  static const defaultAccent = Color(0xFF000000 | defaultBrand);
  static const darkAccent = Color(0xFF91B4FF);
  static const darkOnAccent = Color(0xFF0C1A31);
  static Color brand = _hex(defaultBrand);
  static Color brandForeground = readableForeground(_hex(defaultBrand));
  static Color brandDeep = _hex(0x1B45AE);
  static LinearGradient brandGradient = LinearGradient(
    colors: [_hex(defaultBrand), _hex(defaultBrand)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
  static Color brandGradientForeground = readableForegroundForGradient(
    brandGradient.colors,
  );

  /// Stable accent for controls/cards with white content, including pale themes.
  static Color get actionFill => readableAccent(brand, Colors.white);
  static List<Color> get actionGradient => [
    actionFill,
    readableAccent(brandDeep, Colors.white),
  ];

  /// Re-derives the brand accent + its shades and the outgoing-bubble color
  /// from a user-chosen base color. Call before/at theme rebuilds.
  static void applyBrand(Color base) {
    brand = base;
    brandForeground = readableForeground(base);
    focusRing = base;
    final hsl = HSLColor.fromColor(base);
    brandDeep = hsl
        .withLightness((hsl.lightness - 0.08).clamp(0.0, 1.0))
        .toColor();
    brandGradient = LinearGradient(
      colors: [base, base],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    );
    brandGradientForeground = readableForegroundForGradient(
      brandGradient.colors,
    );
  }

  // MARK: Accents (constant)
  // Opaque destructive swipe background for a white foreground.
  static const dangerFill = Color(0xFFBD303A);
  static final Color tagRed = _hex(0xFF3B30);
  static final Color onlineDot = _hex(0x34C759);
  static final Color cloverGreen = _hex(0x34C759);

  // MARK: Elevation / overlays
  static Color elevationShadow = _hex(0x000000, 0.08);
  static Color scrim = _hex(0x000000, AppMetric.scrimOpacity);
  static Color focusRing = brand;

  // MARK: Metrics
  static const double rowHeight = AppMetric.listRowHeight;
  static const double avatarSize = AppMetric.avatarSize;
  static const double avatarCorner = 14;
  static const double groupAvatarCornerRatio = 0.30;
  static const double bubbleCorner = AppRadius.bubble;

  static final List<Color> avatarPalette = [
    _hex(0x007AFF),
    _hex(0x34C759),
    _hex(0xFF9500),
    _hex(0xFF2D55),
    _hex(0xAF52DE),
    _hex(0x5AC8FA),
    _hex(0xFFCC00),
    _hex(0x5856D6),
  ];

  static Color avatarColor(String title) {
    final seed = title.runes.fold<int>(0, (a, c) => a + c);
    return avatarPalette[seed % avatarPalette.length];
  }
}

@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.pinnedRow,
    required this.listHeaderTint,
    required this.card,
    required this.navBar,
    required this.groupedBackground,
    required this.chatBackground,
    required this.searchFill,
    required this.inputBarBackground,
    required this.panelBackground,
    required this.bubbleIncoming,
    required this.bubbleIncomingText,
    required this.outgoingBubble,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.divider,
    required this.action,
    required this.onAction,
    required this.success,
    required this.warning,
    required this.danger,
    required this.selectionFill,
    required this.linkBlue,
    required this.hover,
    required this.pressed,
    required this.selectedRow,
    required this.overlayScrim,
    required this.elevationShadow,
    required this.glassFill,
    required this.glassFillThick,
    required this.glassBorder,
    required this.glassHighlight,
  });

  final Color background;
  final Color pinnedRow;
  final Color listHeaderTint;
  final Color card;
  final Color navBar;
  final Color groupedBackground;
  final Color chatBackground;
  final Color searchFill;
  final Color inputBarBackground;
  final Color panelBackground;
  final Color bubbleIncoming;
  final Color bubbleIncomingText;
  final OutgoingBubblePalette outgoingBubble;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color divider;
  final Color action;
  final Color onAction;
  final Color success;
  final Color warning;
  final Color danger;
  final Color selectionFill;
  final Color linkBlue;
  final Color hover;
  final Color pressed;
  final Color selectedRow;
  final Color overlayScrim;
  final Color elevationShadow;

  /// Liquid Glass translucent fills / chrome.
  final Color glassFill;
  final Color glassFillThick;
  final Color glassBorder;
  final Color glassHighlight;

  static final AppColors light = AppColors(
    background: _hex(0xF4F6FA),
    pinnedRow: _hex(0xEEF1F6),
    listHeaderTint: _hex(0xFFFFFF, .86),
    card: _hex(0xFFFFFF),
    navBar: _hex(0xFFFFFF, .88),
    groupedBackground: _hex(0xEFF2F7),
    chatBackground: _hex(0x000000, 0.0),
    searchFill: _hex(0xEEF1F6),
    inputBarBackground: _hex(0xFFFFFF, .88),
    panelBackground: _hex(0xFFFFFF),
    bubbleIncoming: _hex(0xFFFFFF),
    bubbleIncomingText: _hex(0x172235),
    outgoingBubble: OutgoingBubblePalette.derive(
      _hex(AppTheme.defaultBrand),
      Brightness.light,
    ),
    textPrimary: _hex(0x172235),
    textSecondary: _hex(0x59687D),
    textTertiary: _hex(0x5D6B7F),
    divider: _hex(0xE4E9F0),
    action: _hex(0x2458D5),
    onAction: _hex(0xFFFFFF),
    success: _hex(0x107254),
    warning: _hex(0x925100),
    danger: _hex(0xBD303A),
    selectionFill: _hex(0xE5EDFF),
    linkBlue: _hex(0x2458D5),
    hover: _hex(0x2561B0, AppMetric.hoverOpacity),
    pressed: _hex(0x23549C, AppMetric.pressedOpacity),
    selectedRow: _hex(0x2458D5, .12),
    overlayScrim: _hex(0x000000, 0.28),
    elevationShadow: _hex(0x000000, 0.12),
    glassFill: _hex(0xFFFFFF, .46),
    glassFillThick: _hex(0xFFFFFF, .68),
    glassBorder: _hex(0xFFFFFF, 0.78),
    glassHighlight: _hex(0xFFFFFF, 0.52),
  );

  static final AppColors dark = AppColors(
    background: _hex(0x101722),
    pinnedRow: _hex(0x222E40),
    listHeaderTint: _hex(0x192333, .86),
    card: _hex(0x192333),
    navBar: _hex(0x192333, .88),
    groupedBackground: _hex(0x101722),
    chatBackground: _hex(0x000000, 0.0),
    searchFill: _hex(0x222E40),
    inputBarBackground: _hex(0x192333, .88),
    panelBackground: _hex(0x192333),
    bubbleIncoming: _hex(0x192333),
    bubbleIncomingText: _hex(0xF0F4FA),
    outgoingBubble: OutgoingBubblePalette.derive(
      _hex(AppTheme.defaultBrand),
      Brightness.dark,
    ),
    textPrimary: _hex(0xF0F4FA),
    textSecondary: _hex(0xABBAD0),
    textTertiary: _hex(0x98AAC2),
    divider: _hex(0x2A3648),
    action: _hex(0x91B4FF),
    onAction: _hex(0x0C1A31),
    success: _hex(0x64D8AD),
    warning: _hex(0xFFD081),
    danger: _hex(0xFF939E),
    selectionFill: _hex(0x223858),
    linkBlue: _hex(0x91B4FF),
    hover: _hex(0xFFFFFF, AppMetric.hoverOpacity),
    pressed: _hex(0xFFFFFF, AppMetric.pressedOpacity),
    selectedRow: _hex(0x91B4FF, .16),
    overlayScrim: _hex(0x000000, 0.45),
    elevationShadow: _hex(0x000000, 0.45),
    glassFill: _hex(0x192333, .46),
    glassFillThick: _hex(0x192333, .68),
    glassBorder: _hex(0xFFFFFF, 0.24),
    glassHighlight: _hex(0xFFFFFF, 0.16),
  );

  /// Quiet, static surface lighting. Custom photos and video retain their
  /// original pixels. Foreground contrast is independent of the accent hue.
  LinearGradient? atmosphere(
    BuildContext context, {
    Color? base,
    bool vivid = false,
  }) {
    if (!vivid ||
        MediaQuery.highContrastOf(context) ||
        SystemAppearance.shared.reduceTransparency) {
      return null;
    }
    final canvas = base ?? background;
    const intensity = .055;
    Color tint(Color value) =>
        Color.alphaBlend(value.withValues(alpha: intensity), canvas);
    return LinearGradient(
      begin: AlignmentDirectional.topStart,
      end: AlignmentDirectional.bottomEnd,
      stops: const [0, .48, 1],
      colors: [
        tint(Color.lerp(AppTheme.brand, const Color(0xFF32CBE7), .6)!),
        canvas,
        tint(const Color(0xFF8974ED)),
      ],
    );
  }

  AppColors withAccent(Color accent) {
    final darkMode = background.computeLuminance() < .5;
    final standard = accent.toARGB32() == AppTheme.defaultAccent.toARGB32();
    if (standard && (identical(this, light) || identical(this, dark))) {
      return this;
    }
    final resolved = standard && darkMode ? AppTheme.darkAccent : accent;
    var link = readableAccent(resolved, background);
    link = readableAccent(link, card);
    // The same action ink appears on active rows and inside input controls.
    // Derive these once with the palette, never during list-item builds.
    final selected = Color.alphaBlend(
      link.withValues(alpha: selectedRow.a),
      card,
    );
    link = readableAccent(link, searchFill);
    link = readableAccent(link, selected);
    return copyWith(
      linkBlue: link,
      action: link,
      onAction: readableForeground(
        link,
        preferred: darkMode ? AppTheme.darkOnAccent : Colors.white,
      ),
      selectedRow: resolved.withValues(alpha: selectedRow.a),
      selectionFill: selected,
      outgoingBubble: OutgoingBubblePalette.derive(
        accent,
        darkMode ? Brightness.dark : Brightness.light,
      ),
    );
  }

  @override
  AppColors copyWith({
    Color? background,
    Color? pinnedRow,
    Color? listHeaderTint,
    Color? card,
    Color? navBar,
    Color? groupedBackground,
    Color? chatBackground,
    Color? searchFill,
    Color? inputBarBackground,
    Color? panelBackground,
    Color? bubbleIncoming,
    Color? bubbleIncomingText,
    OutgoingBubblePalette? outgoingBubble,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? divider,
    Color? action,
    Color? onAction,
    Color? success,
    Color? warning,
    Color? danger,
    Color? selectionFill,
    Color? linkBlue,
    Color? hover,
    Color? pressed,
    Color? selectedRow,
    Color? overlayScrim,
    Color? elevationShadow,
    Color? glassFill,
    Color? glassFillThick,
    Color? glassBorder,
    Color? glassHighlight,
  }) {
    return AppColors(
      background: background ?? this.background,
      pinnedRow: pinnedRow ?? this.pinnedRow,
      listHeaderTint: listHeaderTint ?? this.listHeaderTint,
      card: card ?? this.card,
      navBar: navBar ?? this.navBar,
      groupedBackground: groupedBackground ?? this.groupedBackground,
      chatBackground: chatBackground ?? this.chatBackground,
      searchFill: searchFill ?? this.searchFill,
      inputBarBackground: inputBarBackground ?? this.inputBarBackground,
      panelBackground: panelBackground ?? this.panelBackground,
      bubbleIncoming: bubbleIncoming ?? this.bubbleIncoming,
      bubbleIncomingText: bubbleIncomingText ?? this.bubbleIncomingText,
      outgoingBubble: outgoingBubble ?? this.outgoingBubble,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      divider: divider ?? this.divider,
      action: action ?? this.action,
      onAction: onAction ?? this.onAction,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      selectionFill: selectionFill ?? this.selectionFill,
      linkBlue: linkBlue ?? this.linkBlue,
      hover: hover ?? this.hover,
      pressed: pressed ?? this.pressed,
      selectedRow: selectedRow ?? this.selectedRow,
      overlayScrim: overlayScrim ?? this.overlayScrim,
      elevationShadow: elevationShadow ?? this.elevationShadow,
      glassFill: glassFill ?? this.glassFill,
      glassFillThick: glassFillThick ?? this.glassFillThick,
      glassBorder: glassBorder ?? this.glassBorder,
      glassHighlight: glassHighlight ?? this.glassHighlight,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      background: Color.lerp(background, other.background, t)!,
      pinnedRow: Color.lerp(pinnedRow, other.pinnedRow, t)!,
      listHeaderTint: Color.lerp(listHeaderTint, other.listHeaderTint, t)!,
      card: Color.lerp(card, other.card, t)!,
      navBar: Color.lerp(navBar, other.navBar, t)!,
      groupedBackground: Color.lerp(
        groupedBackground,
        other.groupedBackground,
        t,
      )!,
      chatBackground: Color.lerp(chatBackground, other.chatBackground, t)!,
      searchFill: Color.lerp(searchFill, other.searchFill, t)!,
      inputBarBackground: Color.lerp(
        inputBarBackground,
        other.inputBarBackground,
        t,
      )!,
      panelBackground: Color.lerp(panelBackground, other.panelBackground, t)!,
      bubbleIncoming: Color.lerp(bubbleIncoming, other.bubbleIncoming, t)!,
      bubbleIncomingText: Color.lerp(
        bubbleIncomingText,
        other.bubbleIncomingText,
        t,
      )!,
      outgoingBubble: outgoingBubble.lerp(other.outgoingBubble, t),
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      action: Color.lerp(action, other.action, t)!,
      onAction: Color.lerp(onAction, other.onAction, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      selectionFill: Color.lerp(selectionFill, other.selectionFill, t)!,
      linkBlue: Color.lerp(linkBlue, other.linkBlue, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      pressed: Color.lerp(pressed, other.pressed, t)!,
      selectedRow: Color.lerp(selectedRow, other.selectedRow, t)!,
      overlayScrim: Color.lerp(overlayScrim, other.overlayScrim, t)!,
      elevationShadow: Color.lerp(elevationShadow, other.elevationShadow, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassFillThick: Color.lerp(glassFillThick, other.glassFillThick, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ??
      (Theme.brightnessOf(this) == Brightness.dark
              ? AppColors.dark
              : AppColors.light)
          .withAccent(AppTheme.brand);
}
