import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/content_view.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:provider/provider.dart';

class _ControlledAuth extends AuthManager {
  int calls = 0;
  Completer<void> response = Completer<void>();
  @override
  Future<void> recoverStartup() {
    calls++;
    return response.future;
  }
}

void main() {
  testWidgets(
    'real waiting page retries once, permits retry after failure, ignores late dispose',
    (tester) async {
      final auth = _ControlledAuth();
      await tester.pumpWidget(
        ChangeNotifierProvider<AuthManager>.value(
          value: auth,
          child: const MaterialApp(home: SplashView()),
        ),
      );
      await tester.pump(const Duration(seconds: 12));
      final retry = find.byType(TextButton).first;
      await tester.tap(retry);
      await tester.pump();
      await tester.tap(retry);
      expect(auth.calls, 1);
      auth.response.completeError(StateError('injected'));
      await tester.pump();
      auth.response = Completer<void>();
      await tester.tap(retry);
      await tester.pump();
      expect(auth.calls, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      auth.response.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
      auth.dispose();
    },
  );
}
