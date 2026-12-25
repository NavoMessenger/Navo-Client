import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/app/app_navigator.dart';
import 'package:navo/app/os_deep_link_controller.dart';
import 'package:navo/app/pending_link_store.dart';
import 'package:navo/app/theme_link_controller.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:navo/chat/link_handler.dart';
import 'package:navo/settings/app_lock_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthManager {
  @override
  AuthStep step = const AuthWaitPhoneNumber();

  void signIn() {
    step = const AuthReady();
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'cold launch waits for login, route, foreground and real unlock',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final lock = AppLockController.shared
        ..initialize(await SharedPreferences.getInstance());
      final auth = _Auth();
      FlutterSecureStorage.setMockInitialValues({});
      final store = PendingLinkStore(await SharedPreferences.getInstance());
      final links = OsDeepLinkController(store: store);
      addTearDown(links.dispose);
      final themes = ThemeLinkController.shared;
      final router = GoRouter(
        navigatorKey: appNavigatorKey,
        initialLocation: '/login',
        routes: [
          for (final path in ['/login', '/app/messages'])
            GoRoute(path: path, builder: (_, _) => const Scaffold()),
        ],
      );
      addTearDown(auth.dispose);
      addTearDown(router.dispose);
      const url = 'https://t.me/example';
      int opens() =>
          TelegramLinkDiagnostics.debugSnapshot['public_username'] ?? 0;
      final before = opens();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final previous = OsDeepLinkController(store: store)..handleUrl(url);
      await previous.flushed;
      previous.dispose();
      await links.restore();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthManager>.value(value: auth),
            ChangeNotifierProvider.value(value: lock),
            ChangeNotifierProvider.value(value: links),
            ChangeNotifierProvider.value(value: themes),
          ],
          child: MaterialApp.router(
            theme: ThemeData(extensions: [AppColors.light]),
            routerConfig: router,
            builder: (_, child) =>
                OsDeepLinkHost(router: router, child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(links.pendingUrls, [url]);
      auth.signIn();
      await tester.pumpAndSettle();
      expect(links.pendingUrls, [url]);
      await lock.setPin('123456');
      await lock.setDecoyPin('654321');
      router.go('/app/messages');
      lock.lock();
      await tester.pumpAndSettle();
      expect(links.pendingUrls, [url]);
      expect(lock.verifyPin('654321'), isTrue);
      await tester.pumpAndSettle();
      expect(links.pendingUrls, [url]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(lock.verifyPin('123456'), isTrue);
      await tester.pump();
      expect(links.pendingUrls, [url]);
      expect(opens(), before);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(links.pendingUrls, isEmpty);
      expect(opens(), before + 1);

      links.handleUrl(url);
      expect(tester.binding.hasScheduledFrame, isTrue);
      lock.lock();
      await tester.pump();
      expect(links.pendingUrls, [url]);
      expect(lock.verifyPin('123456'), isTrue);
      await tester.pumpAndSettle();
      expect(opens(), before + 2);

      links.handleUrl('navo://open?path=%2Fexample');
      links.handleUrl('tg://resolve?domain=example');
      await tester.pumpAndSettle();
      expect(links.pendingUrls, isEmpty);
      expect(opens(), before + 4);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('a login proxy bypasses ordinary links without dropping them', () {
    final links = OsDeepLinkController.shared;
    const chat = 'tg://resolve?domain=example';
    const passport = 'navo://passport?token=example';
    const proxy =
        'tg://webproxy?server=proxy.example.com&secret=0123456789abcdef0123456789abcdef';
    links.handleUrl(chat);
    links.handleUrl('navo://passport.invalid?token=example');
    links.handleUrl(passport);
    links.handleUrl(proxy);
    expect(links.consumeNext(prelogin: true), proxy);
    expect(links.consumeNext(prelogin: true), isNull);
    expect(links.pendingUrls, [chat, passport]);
    expect(links.consumeNext(), chat);
    expect(links.consumeNext(), passport);
  });
}
