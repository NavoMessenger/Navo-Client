import 'package:navo/auth/login_view.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/settings/account_backup_view.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PhoneAuth extends AuthManager {
  @override
  AuthStep get step => const AuthWaitPhoneNumber();
}

void main() {
  for (final preset in ['powerSave', 'standard', 'immersive']) {
    testWidgets('$preset login restoration returns with one header click', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'glassPreset.v2': preset});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      bool? result;
      final router = GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(
            path: '/login',
            builder: (context, state) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await context.push<bool>('/login/account-restore');
                },
                child: const Text('Restore'),
              ),
            ),
            routes: [
              GoRoute(
                path: 'account-restore',
                builder: (_, _) => const AccountBackupView(
                  showCreateAction: false,
                  returnToPhoneOnBack: true,
                  excludeLoggedInBackups: true,
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp.router(
            routerConfig: router,
            theme: ThemeData(
              platform: TargetPlatform.macOS,
              extensions: [AppColors.light],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Restore'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AccountBackupView), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(NavHeader),
          matching: find.byType(NavoGlassIconButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AccountBackupView), findsNothing);
      expect(result, isTrue);
      result = null;
      await tester.tap(find.text('Restore'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AccountBackupView), findsNothing);
      expect(result, isTrue);
    });
  }
  testWidgets('one back removes restored duplicate recovery pages only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    final router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, _) => const Scaffold(body: Text('Phone login')),
          routes: [
            GoRoute(
              path: 'account-restore',
              builder: (_, _) => const AccountBackupView(
                showCreateAction: false,
                returnToPhoneOnBack: true,
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp.router(
          routerConfig: router,
          theme: ThemeData(extensions: [AppColors.light]),
        ),
      ),
    );
    final first = router.push<bool>('/login/account-restore');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final second = router.push<bool>('/login/account-restore');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(
        of: find.byType(NavHeader),
        matching: find.byType(NavoGlassIconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AccountBackupView), findsNothing);
    expect(router.canPop(), isFalse);
    expect(find.text('Phone login'), findsOneWidget);
    expect(await first, isTrue);
    expect(await second, isTrue);
  });
  testWidgets('rapid restore activation opens only one recovery page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final auth = _PhoneAuth();
    final accounts = AccountStore(prefs);
    addTearDown(theme.dispose);
    addTearDown(auth.dispose);
    addTearDown(accounts.dispose);
    final router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, _) => const LoginView(),
          routes: [
            GoRoute(
              path: 'account-restore',
              builder: (_, _) => const AccountBackupView(
                showCreateAction: false,
                returnToPhoneOnBack: true,
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider.value(value: accounts),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: ThemeData(extensions: [AppColors.light]),
        ),
      ),
    );
    final action = tester
        .widget<GestureDetector>(
          find
              .descendant(
                of: find.byTooltip(
                  AppStrings.t(AppStringKeys.accountBackupRestoreAccount),
                ),
                matching: find.byType(GestureDetector),
              )
              .first,
        )
        .onTap!;
    // Two activations before the next rendered frame must not stack routes.
    action();
    action();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(
        of: find.byType(NavHeader),
        matching: find.byType(NavoGlassIconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AccountBackupView), findsNothing);
    expect(router.canPop(), isFalse);
    // The guard is released after close; the same entry remains usable.
    action();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AccountBackupView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AccountBackupView), findsNothing);
    expect(router.canPop(), isFalse);
  });
}
