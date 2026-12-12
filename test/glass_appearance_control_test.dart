import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/settings/glass_appearance_control.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_theme_bridge.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget host(
  ThemeController theme, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
  Widget? child,
  double textScale = 1,
}) => ChangeNotifierProvider.value(
  value: theme,
  child: AnimatedBuilder(
    animation: theme,
    builder: (context, _) => glass.LiquidGlassWidgets.wrap(
      theme: buildGlassThemeData(theme.glassStyle),
      brightnessResolver: Theme.maybeBrightnessOf,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        theme: ThemeData(
          brightness: brightness,
          fontFamily: Platform.environment['NAVO_GLASS_QA_FONT'] == null
              ? null
              : 'GallerySans',
          extensions: [
            brightness == Brightness.light ? AppColors.light : AppColors.dark,
          ],
        ),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                child: child ?? GlassAppearanceControl(theme: theme),
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in {
      'GallerySans': Platform.environment['NAVO_GLASS_QA_FONT'],
      'MaterialIcons': Platform.environment['NAVO_GLASS_QA_ICONS'],
      'packages/heroicons_flutter/Heroicons Outline':
          Platform.environment['NAVO_GLASS_QA_HEROICONS'],
      'packages/cupertino_icons/CupertinoIcons':
          Platform.environment['NAVO_GLASS_QA_CUPERTINO'],
    }.entries) {
      if (entry.value == null) continue;
      final loader = FontLoader(entry.key)
        ..addFont(File(entry.value!).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  testWidgets(
    'slider drags, saves, supports keyboard and keeps reading surfaces stable',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      await tester.pumpWidget(host(theme));
      await tester.pumpAndSettle();
      expect(theme.glassTint, 50);
      expect(find.byType(NavoGlassSlider), findsOneWidget);
      expect(find.byType(glass.GlassSegmentedControl), findsNothing);
      expect(find.byType(NavoGlassSearchBar), findsOneWidget);
      void expectMatchingPreview() {
        final searchFill =
            (tester
                        .widget<DecoratedBox>(
                          find
                              .descendant(
                                of: find.byType(NavoSearchSurface),
                                matching: find.byType(DecoratedBox),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration)
                .color;
        final thumb = tester.widget<glass.GlassSlider>(
          find.byType(glass.GlassSlider),
        );
        expect(thumb.settings?.glassColor, searchFill);
        expect(thumb.thumbColor, searchFill);
        final standaloneButton = tester.widget<glass.GlassIconButton>(
          find.byType(glass.GlassIconButton),
        );
        expect(standaloneButton.settings?.glassColor, searchFill);
      }

      expectMatchingPreview();
      await tester.drag(
        find.byKey(const ValueKey('glass-tint-slider')),
        const Offset(80, 0),
      );
      await tester.pumpAndSettle();
      expect(theme.glassTint, greaterThan(50));
      expect(prefs.getInt('glassTint.v1'), theme.glassTint);
      final focus = tester
          .widget<NavoGlassSlider>(find.byType(NavoGlassSlider))
          .focusNode!;
      focus.requestFocus();
      await tester.pump();
      final before = theme.glassTint;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(theme.glassTint, before - 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      expect(theme.glassTint, 0);
      expectMatchingPreview();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      theme.dispose();
    },
  );

  testWidgets(
    'RTL keyboard and accessibility slider adjustments are preserved',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(theme, direction: TextDirection.rtl));
      await tester.pumpAndSettle();
      final focus = tester
          .widget<NavoGlassSlider>(find.byType(NavoGlassSlider))
          .focusNode!;
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(theme.glassTint, 49);
      // Upstream 1.13 creates an explicit adjustable semantics node inside
      // its focus region; the outer slider node is a container.
      final sliderNode = tester.getSemantics(
        find.descendant(
          of: find.byType(glass.GlassSlider),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.onIncrease != null,
          ),
        ),
      );
      expect(
        sliderNode.getSemanticsData().hasAction(ui.SemanticsAction.increase),
        isTrue,
      );
      tester.binding.rootPipelineOwner.visitChildren((owner) {
        owner.semanticsOwner?.performAction(
          sliderNode.id,
          ui.SemanticsAction.increase,
        );
      });
      await tester.pumpAndSettle();
      expect(theme.glassTint, 50);
      handle.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      theme.dispose();
    },
  );

  testWidgets(
    'shared light and dark material gallery at five density positions',
    (tester) async {
      tester.view.physicalSize = const Size(2000, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final themes = <ThemeController>[];
      for (final tint in [0, 25, 50, 75, 100, 0, 25, 50, 75, 100]) {
        SharedPreferences.setMockInitialValues({'glassTint.v1': tint});
        themes.add(ThemeController(await SharedPreferences.getInstance()));
      }
      const captureKey = ValueKey('glass-density-gallery');
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                for (var row = 0; row < 2; row++)
                  Expanded(
                    child: Row(
                      children: [
                        for (var column = 0; column < 5; column++)
                          Expanded(
                            child: host(
                              themes[row * 5 + column],
                              brightness: row == 0
                                  ? Brightness.light
                                  : Brightness.dark,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // Asset decode is asynchronous to the fake test clock. Wait explicitly
      // so screenshots include the landscape, rather than an empty preview.
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/appearance/glass_landscape.png'),
          tester.element(find.byType(GlassAppearanceControl).first),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final output = Platform.environment['NAVO_GLASS_QA_OUTPUT'];
          if (output != null) {
            await File(output).writeAsBytes(bytes!.buffer.asUint8List());
          }
        } finally {
          image.dispose();
        }
      });
      await tester.pumpWidget(const SizedBox.shrink());
      for (final theme in themes) {
        theme.dispose();
      }
    },
  );
  testWidgets(
    'rendering mode persists without changing tint and can return to automatic',
    (tester) async {
      SharedPreferences.setMockInitialValues({'glassTint.v1': 73});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      await tester.pumpWidget(
        host(theme, child: GlassPerformanceControl(theme: theme)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavoChoiceChip), findsNothing);
      expect(
        find.byKey(const ValueKey('glass-performance-powerSave')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('glass-performance-settings-row')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Simplified effects'), findsOneWidget);
      expect(
        find.textContaining(
          'Your transparency and colour settings stay unchanged.',
        ),
        findsOneWidget,
      );
      final power = find.byKey(const ValueKey('glass-performance-powerSave'));
      await tester.ensureVisible(power);
      await tester.tap(power);
      await tester.pumpAndSettle();
      expect(theme.glassPerformanceMode, GlassPerformanceMode.powerSave);
      expect(prefs.getString('glassPerformanceMode.v1'), 'powerSave');
      expect(theme.glassTint, 73);
      final restored = ThemeController(prefs);
      expect(restored.glassPerformanceMode, GlassPerformanceMode.powerSave);
      restored.dispose();
      await tester.tap(
        find.byKey(const ValueKey('glass-performance-settings-row')),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(theme.glassPerformanceMode, GlassPerformanceMode.powerSave);
      await tester.tap(
        find.byKey(const ValueKey('glass-performance-settings-row')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('glass-performance-auto')));
      await tester.pumpAndSettle();
      expect(theme.glassPerformanceMode, GlassPerformanceMode.auto);
      expect(theme.glassTint, 73);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
  testWidgets(
    'performance policy row and sheet fit a narrow dark screen with large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('glass-policy-qa'),
          child: host(
            theme,
            child: GlassPerformanceControl(theme: theme),
            brightness: Brightness.dark,
            textScale: 1.6,
          ),
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey('glass-performance-settings-row')),
      );
      await tester.tap(
        find.byKey(const ValueKey('glass-performance-settings-row')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('glass-performance-auto')),
        findsOneWidget,
      );
      final output = Platform.environment['NAVO_GLASS_POLICY_QA_OUTPUT'];
      if (output != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('glass-policy-qa')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(output).writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      final effects = find.byKey(const ValueKey('glass-performance-effects'));
      await tester.ensureVisible(effects);
      await tester.tap(effects);
      await tester.pumpAndSettle();
      expect(theme.glassPerformanceMode, GlassPerformanceMode.effects);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
}
