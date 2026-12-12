import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/realtime_refresh_fallback.dart';

void main() {
  testWidgets(
    'healthy subscriptions and background perform no periodic refresh',
    (tester) async {
      var calls = 0;
      final fallback = RealtimeRefreshFallback(() async {
        calls++;
      });
      addTearDown(fallback.dispose);
      fallback.update(foreground: true, hasAccounts: true, allSubscribed: true);
      await tester.pump(const Duration(minutes: 20));
      expect(calls, 0);
      fallback.update(
        foreground: true,
        hasAccounts: true,
        allSubscribed: false,
      );
      await tester.pump(const Duration(minutes: 5));
      expect(calls, 1);
      fallback.update(
        foreground: false,
        hasAccounts: true,
        allSubscribed: false,
      );
      await tester.pump(const Duration(minutes: 20));
      expect(calls, 1);
      fallback.update(
        foreground: true,
        hasAccounts: false,
        allSubscribed: false,
      );
      await tester.pump(const Duration(minutes: 20));
      expect(calls, 1);
    },
  );

  testWidgets(
    'recovered subscription cancels fallback and slow requests do not overlap',
    (tester) async {
      var calls = 0;
      final pending = Completer<void>();
      final fallback = RealtimeRefreshFallback(() {
        calls++;
        return pending.future;
      });
      addTearDown(fallback.dispose);
      fallback.update(
        foreground: true,
        hasAccounts: true,
        allSubscribed: false,
      );
      await tester.pump(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 20));
      expect(calls, 1);
      fallback.update(foreground: true, hasAccounts: true, allSubscribed: true);
      pending.complete();
      await tester.pump();
      await tester.pump(const Duration(minutes: 20));
      expect(calls, 1);
    },
  );
}
