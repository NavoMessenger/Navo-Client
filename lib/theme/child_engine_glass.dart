import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../components/app_tooltip_scope.dart';
import 'adaptive_glass.dart';
import 'app_theme.dart';
import 'glass_performance_controller.dart';
import 'glass_profile.dart';
import 'system_appearance.dart';

/// Secondary Flutter engines have their own Dart isolate and widget tree.
/// Initialize and wrap each one explicitly so shader preloading, accessibility,
/// brightness, and the user-selected preset behave like the main engine.
final childGlassTint = ValueNotifier<int>(50);
final childGlassPerformance = ValueNotifier<GlassPerformanceMode>(
  GlassPerformanceMode.auto,
);
final childAccent = ValueNotifier<int>(0xFF000000 | AppTheme.defaultBrand);
void applyChildAccent(Object? raw) {
  final color = decodeThemeAccent(raw);
  AppTheme.applyBrand(Color(color));
  childAccent.value = color;
}

final childEngineGlassStyle = GlassStyleSnapshot.presetDefaults(
  GlassPreset.standard,
);

class ChildGlassStyleScope extends InheritedWidget {
  const ChildGlassStyleScope({
    super.key,
    required this.style,
    required super.child,
  });
  final GlassStyleSnapshot style;
  static GlassStyleSnapshot? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChildGlassStyleScope>()?.style;
  @override
  bool updateShouldNotify(ChildGlassStyleScope oldWidget) =>
      style != oldWidget.style;
}

Future<void> initializeChildEngineGlass() async {
  await SystemAppearance.shared.initialize();
  await glass.LiquidGlassWidgets.initialize(
    enablePerformanceMonitor: false,
    warmUpMode: glass.GlassWarmUpMode.never,
  );
}

Widget wrapChildEngineGlass(
  Widget child, {
  String preset = 'standard',
  int? tint,
  String windowRole = 'auxiliary',
  GlassPerformanceMode? performanceMode,
  ValueListenable<GlassPerformanceMode>? livePerformanceMode,
  ValueListenable<int>? liveTint,
  ValueListenable<String>? livePreset,
}) => AnimatedBuilder(
  animation: Listenable.merge([
    SystemAppearance.shared,
    childAccent,
    ?liveTint,
    ?livePerformanceMode,
    ?livePreset,
  ]),
  child: AppTooltipScope(child: child),
  builder: (context, child) {
    final style = SystemAppearance.shared.resolve(
      GlassStyleSnapshot.forTint(
        liveTint?.value ??
            decodeGlassTint(tint: tint, preset: livePreset?.value ?? preset),
      ),
    );
    return NavoAdaptiveGlass(
      style: style,
      mode:
          livePerformanceMode?.value ??
          performanceMode ??
          GlassPerformanceMode.auto,
      windowRole: windowRole,
      reduceMotion: SystemAppearance.shared.reduceMotion,
      child: ChildGlassStyleScope(style: style, child: child!),
    );
  },
);
