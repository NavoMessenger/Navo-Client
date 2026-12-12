import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'back button keeps page leading inset when a desktop titlebar inset exists',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());

      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(600, 400),
                padding: EdgeInsets.only(top: 52),
              ),
              child: Scaffold(
                body: NavHeader(title: 'Settings', onBack: () {}),
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getTopLeft(find.byTooltip('Back')).dx,
        AppInsets.navHeader.left,
      );
    },
  );

  testWidgets('header keeps controls inside asymmetric horizontal insets', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(600, 400),
              padding: EdgeInsets.only(left: 40, right: 12),
            ),
            child: Scaffold(
              body: NavHeader(
                title: 'Settings',
                onBack: () {},
                trailing: const SizedBox(
                  key: ValueKey('header-action'),
                  width: 44,
                  height: 44,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.byTooltip('Back')).dx,
      AppInsets.navHeader.left + 40,
    );
    expect(
      tester.getTopRight(find.byKey(const ValueKey('header-action'))).dx,
      600 - AppInsets.navHeader.right - 12,
    );
  });
}
