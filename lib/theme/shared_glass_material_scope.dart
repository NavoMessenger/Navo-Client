import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import 'glass_visual_policy.dart';

/// Ownership of one local, disjoint set of glass shapes. A container blocks
/// its contents so overlapping descendants cannot join its shared backdrop.
class SharedGlassMaterialScope extends InheritedWidget {
  const SharedGlassMaterialScope({
    required this.layerKey,
    required this.semantic,
    required this.settings,
    required this.quality,
    required this.route,
    required this.appBar,
    required super.child,
  });
  const SharedGlassMaterialScope.blocked({required super.child})
    : layerKey = null,
      semantic = null,
      settings = null,
      quality = null,
      route = null,
      appBar = null;
  final Key? layerKey;
  final GlassSurfaceRole? semantic;
  final glass.LiquidGlassSettings? settings;
  final glass.GlassQuality? quality;
  final ModalRoute<dynamic>? route;
  final glass.GlassAppBar? appBar;
  static bool canShare(
    BuildContext context,
    GlassSurfaceRole semantic,
    glass.LiquidGlassSettings settings,
    glass.GlassQuality quality,
  ) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<SharedGlassMaterialScope>();
    // The renderer suppresses shadows in dark mode. Those otherwise identical
    // materials can share without changing any visible shadow in that mode.
    glass.LiquidGlassSettings? comparable(glass.LiquidGlassSettings? value) =>
        Theme.of(context).brightness == Brightness.dark
        ? value?.copyWith(shadowElevation: 0, shadow: const [])
        : value;
    return scope != null &&
        scope.layerKey != null &&
        // App bars isolate their paint order; routes own separate backgrounds.
        identical(scope.route, ModalRoute.of(context)) &&
        identical(
          scope.appBar,
          context.findAncestorWidgetOfExactType<glass.GlassAppBar>(),
        ) &&
        scope.semantic == semantic &&
        comparable(scope.settings) == comparable(settings) &&
        scope.quality == quality &&
        context
                .findAncestorWidgetOfExactType<glass.AdaptiveLiquidGlassLayer>()
                ?.key ==
            scope.layerKey;
  }

  @override
  bool updateShouldNotify(SharedGlassMaterialScope oldWidget) =>
      layerKey != oldWidget.layerKey ||
      semantic != oldWidget.semantic ||
      settings != oldWidget.settings ||
      quality != oldWidget.quality ||
      !identical(route, oldWidget.route) ||
      !identical(appBar, oldWidget.appBar);
}
