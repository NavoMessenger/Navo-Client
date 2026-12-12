import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:navo/auth/login_view.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RestorablePhoneAuth extends AuthManager {
  @override
  AuthStep get step => const AuthWaitPhoneNumber();

  @override
  String? get lastPhoneNumber => '+999991234567';
}

class _PasswordAuth extends AuthManager {
  @override
  AuthStep get step => const AuthWaitPassword('');
}

void main() {
  testWidgets('editing a restored phone number is not undone by rebuilds', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final auth = _RestorablePhoneAuth();
    final accounts = AccountStore(prefs);
    addTearDown(theme.dispose);
    addTearDown(auth.dispose);
    addTearDown(accounts.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider.value(value: accounts),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: const LoginView(),
        ),
      ),
    );

    final field = find.byType(TextField);
    expect(
      find.text(
        "Navo will send a verification code to the Telegram account you're signing in to. If you don't have a Telegram account yet, create one using the official Telegram app first.",
      ),
      findsOneWidget,
    );
    expect(find.text('Official Telegram app'), findsNothing);
    expect(find.text('Delete Telegram account'), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, '+999991234567');

    await tester.enterText(field, '+999991');
    await tester.pump();

    expect(tester.widget<TextField>(field).controller!.text, '+999991');

    await tester.enterText(field, '');
    await tester.pump();

    expect(tester.widget<TextField>(field).controller!.text, '+');
  });

  testWidgets('password step keeps account deletion out of login', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final auth = _PasswordAuth();
    final accounts = AccountStore(prefs);
    addTearDown(theme.dispose);
    addTearDown(auth.dispose);
    addTearDown(accounts.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider.value(value: accounts),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: const LoginView(),
        ),
      ),
    );

    expect(find.text('Delete Telegram account'), findsNothing);
  });
}
