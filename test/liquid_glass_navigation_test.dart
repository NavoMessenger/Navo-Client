import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ThemeController> themeController({int strength = 100}) async {
    SharedPreferences.setMockInitialValues({'glassStrength': strength});
    return ThemeController(await SharedPreferences.getInstance());
  }

  test('legacy glassStrength 0 migrates to power-save preset', () async {
    SharedPreferences.setMockInitialValues({'glassStrength': 0});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    expect(theme.glassPreset, GlassPreset.powerSave);
  });

  Widget host(ThemeController theme, Widget child, {Size? size}) {
    final home = size == null
        ? child
        : MediaQuery(
            data: MediaQueryData(size: size),
            child: child,
          );
    final app = ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: home,
      ),
    );
    return app;
  }

  test('retired off preset normalizes to power-save', () async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'off'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    expect(theme.glassPreset, GlassPreset.powerSave);
  });

  testWidgets('unread badge cannot be cleared by dragging', (tester) async {
    final theme = await themeController();
    var cleared = false;
    await tester.pumpWidget(
      host(
        theme,
        Scaffold(
          body: Center(
            child: UnreadBadge(count: 8, onClear: () => cleared = true),
          ),
        ),
      ),
    );

    await tester.drag(find.byType(UnreadBadge), const Offset(120, 0));
    await tester.pumpAndSettle();

    expect(cleared, isFalse);
    expect(find.text('8'), findsOneWidget);
  });

  testWidgets('reaction unread badge renders heart icon', (tester) async {
    final theme = await themeController();
    await tester.pumpWidget(
      host(
        theme,
        const Scaffold(
          body: Center(child: UnreadBadge(count: 2, reaction: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppIcon), findsOneWidget);
  });

  test('settings delegates split topology to the app router shell', () {
    final source = File(
      'lib/settings/settings_split_shell.dart',
    ).readAsStringSync();
    expect(source, isNot(contains('Navigator(')));
    expect(source, isNot(contains('SettingsSplitController')));
    expect(source, contains('onOpenDetail: widget.onOpenDetail'));
  });
}
