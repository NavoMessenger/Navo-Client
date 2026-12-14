import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/widgets.dart';

enum WindowClass { compact, medium, expanded }

/// The shell owns navigation topology while each pane publishes local metrics.
class AppChromeLayoutScope extends InheritedWidget {
  const AppChromeLayoutScope({
    super.key,
    required this.split,
    this.inspector = false,
    required super.child,
  });

  final bool split;
  final bool inspector;

  static bool canInspect(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppChromeLayoutScope>()
          ?.inspector ??
      false;

  static bool? maybeSplitOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppChromeLayoutScope>()?.split;

  @override
  bool updateShouldNotify(AppChromeLayoutScope oldWidget) =>
      split != oldWidget.split || inspector != oldWidget.inspector;
}

/// Keeps routed foreground UI inside the window's horizontal safe area.
/// The shell's wallpaper remains outside this viewport and fills the screen.
class AppSafeContentViewport extends StatelessWidget {
  const AppSafeContentViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final leftInset = MediaQuery.paddingOf(context).left;
    return SafeArea(
      top: false,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              size: Size(constraints.maxWidth, constraints.maxHeight),
              padding: media.padding.copyWith(left: 0, right: 0),
              viewPadding: media.viewPadding.copyWith(left: 0, right: 0),
              displayFeatures: leftInset == 0
                  ? media.displayFeatures
                  : [
                      for (final feature in media.displayFeatures)
                        DisplayFeature(
                          bounds: feature.bounds.shift(Offset(-leftInset, 0)),
                          type: feature.type,
                          state: feature.state,
                        ),
                    ],
            ),
            child: child,
          );
        },
      ),
    );
  }
}

/// Window geometry, independent of the operating system and device model.
@immutable
class AppChromeLayout {
  const AppChromeLayout(
    this.width, {
    this.safeInsets = EdgeInsets.zero,
    this.displayFeatures = const [],
    this.textScale = 1,
  });

  factory AppChromeLayout.fromMediaQuery(MediaQueryData media) =>
      AppChromeLayout(
        media.size.width,
        safeInsets: media.padding,
        displayFeatures: media.displayFeatures,
        textScale: media.textScaler.scale(1),
      );

  final double width;
  final EdgeInsets safeInsets;
  final List<DisplayFeature> displayFeatures;
  final double textScale;

  static const double compactBoundary = 600;
  static const double expandedBoundary = 840;
  static const double sidebarMinWidth = 280;
  static const double detailMinWidth = 480;
  static const double splitChromeWidth = 38;
  static const double paneOuterInset = 8;
  static const dockHeight = 56.0;
  static const dockInset = 8.0;
  static const dockVerticalInset = 6.0;
  static const inspectorWidth = 320.0;
  static const railSpace = 80.0;
  bool get showWideRail =>
      split &&
      verticalHinge == null &&
      safeWidth >= railSpace + 320 + _scaledDetailMin + splitChromeWidth;

  double get safeWidth => math.max(0, width - safeInsets.horizontal);

  /// A vertical hinge divides the usable window into separate panes.
  Rect? get verticalHinge {
    for (final feature in displayFeatures) {
      if (feature.type != DisplayFeatureType.hinge &&
          feature.type != DisplayFeatureType.fold) {
        continue;
      }
      final bounds = feature.bounds;
      if (bounds.height > bounds.width &&
          bounds.left > safeInsets.left &&
          bounds.right < width - safeInsets.right) {
        return bounds;
      }
    }
    return null;
  }

  Rect? get horizontalHinge {
    for (final feature in displayFeatures) {
      if (feature.type != DisplayFeatureType.hinge &&
          feature.type != DisplayFeatureType.fold) {
        continue;
      }
      final bounds = feature.bounds;
      if (bounds.width > bounds.height &&
          bounds.left <= 0 &&
          bounds.right >= width) {
        return bounds;
      }
    }
    return null;
  }

  double get leftPaneWidth => verticalHinge == null
      ? safeWidth
      : math.max(0, verticalHinge!.left - safeInsets.left);
  double get rightPaneWidth => verticalHinge == null
      ? safeWidth
      : math.max(0, width - safeInsets.right - verticalHinge!.right);

  double get _scaledDetailMin =>
      detailMinWidth + math.max(0, textScale - 1) * 80;

  WindowClass get windowClass {
    if (safeWidth < compactBoundary) return WindowClass.compact;
    if (!split) return WindowClass.medium;
    return WindowClass.expanded;
  }

  bool get split {
    if (safeWidth < expandedBoundary) return false;
    if (horizontalHinge != null) return false;
    if (verticalHinge != null) {
      return leftPaneWidth >= sidebarMinWidth + paneOuterInset &&
          rightPaneWidth >= _scaledDetailMin + paneOuterInset;
    }
    return safeWidth >= sidebarMinWidth + _scaledDetailMin + splitChromeWidth;
  }

  bool get supportsInspector =>
      split && verticalHinge == null && safeWidth >= 1280;

  static const inspectorHandle = 14.0;

  double get inspectorSidebarBudget =>
      safeWidth -
      railSpace -
      splitChromeWidth -
      _scaledDetailMin -
      inspectorHandle -
      inspectorWidth -
      64 * math.max(0, textScale - 1);

  double sidebarWidth(double requested, {double min = sidebarMinWidth}) {
    if (verticalHinge != null) return leftPaneWidth;
    final upper = math.max(
      min,
      math.min(
        440,
        safeWidth -
            (showWideRail ? railSpace : 0) -
            _scaledDetailMin -
            splitChromeWidth,
      ),
    );
    return requested.clamp(min, upper).toDouble();
  }
}
