import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/settings/settings_view.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'pushed mobile settings keeps a back action after a child page returns',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: ThemeData(extensions: [AppColors.light]),
            home: const Scaffold(body: Text('Chats')),
          ),
        ),
      );

      unawaited(
        navigatorKey.currentState!.push<void>(
          MaterialPageRoute<void>(builder: (_) => const SettingsView()),
        ),
      );
      await tester.pumpAndSettle();

      unawaited(
        navigatorKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Chat folders')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.byType(SettingsView), findsOneWidget);
      final backButton = find.descendant(
        of: find.byType(NavHeader),
        matching: find.byType(NavoGlassIconButton),
      );
      expect(backButton, findsOneWidget);

      await tester.tap(backButton);
      await tester.pumpAndSettle();
      expect(find.text('Chats'), findsOneWidget);
      expect(navigatorKey.currentState!.canPop(), isFalse);
    },
  );

  testWidgets('settings branch root does not invent a back action', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: const SettingsView(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('返回'), findsNothing);
  });

  testWidgets('split settings stays an embedded root on a poppable route', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const Scaffold(body: Text('Parent')),
        ),
      ),
    );
    unawaited(
      navigatorKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => SettingsView(onOpenDetail: (_, _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SettingsView), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
  });
}
