import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/auth_manager.dart';

void main() {
  test('normal shutdown never surfaces AuthClosed to the login router', () {
    expect(shouldSurfaceClosedAuthorization(isShuttingDown: true), isFalse);
    expect(shouldSurfaceClosedAuthorization(isShuttingDown: false), isTrue);
  });

  test('unexpected close reuses the slot and never invokes login reset', () {
    final login = File('lib/auth/login_view.dart').readAsStringSync();
    final start = login.indexOf('void _maybeRecoverClosedAuth');
    final end = login.indexOf('\n  ///', start + 10);
    final method = login.substring(start, end);
    expect(method, contains('recoverUnexpectedlyClosedAccount'));
    expect(method, contains('isShuttingDown'));
    expect(method, isNot(contains('resetActiveLoginToPhone')));

    final client = File('lib/tdlib/td_client.dart').readAsStringSync();
    final restartStart = client.indexOf(
      'bool restartActiveClientPreservingData',
    );
    final restartEnd = client.indexOf(
      '\n  Future<int> restoreSessionSlot',
      restartStart,
    );
    final restart = client.substring(restartStart, restartEnd);
    expect(restart, contains('_activeSlot'));
    expect(restart, isNot(contains('deleteSlotData')));
    expect(restart, isNot(contains('_closeAndForgetSlot')));
  });
}
