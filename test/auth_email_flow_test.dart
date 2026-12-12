//
//  auth_email_flow_test.dart
//
//  Unit tests for the TDLib email-auth state parsers used by the login flow
//  (authorizationStateWaitEmailCode.code_info / email_address_reset_state).
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/auth_manager.dart';

void main() {
  group('authEmailCodeInfoFrom', () {
    test('parses email_address_pattern and length', () {
      final info = authEmailCodeInfoFrom({
        'email_address_pattern': 'j***@gmail.com',
        'length': 6,
      });
      expect(info.pattern, 'j***@gmail.com');
      expect(info.length, 6);
    });

    test('tolerates missing code_info', () {
      final info = authEmailCodeInfoFrom(null);
      expect(info.pattern, '');
      expect(info.length, 0);
    });
  });

  group('authEmailResetStateFrom', () {
    test('maps available / pending / none states', () {
      final available = authEmailResetStateFrom({
        '@type': 'emailAddressResetStateAvailable',
        'wait_period': 60,
      });
      expect(available.state, AuthEmailResetState.available);
      expect(available.seconds, 60);

      final pending = authEmailResetStateFrom({
        '@type': 'emailAddressResetStatePending',
        'reset_in': 30,
      });
      expect(pending.state, AuthEmailResetState.pending);
      expect(pending.seconds, 30);

      expect(authEmailResetStateFrom(null).state, AuthEmailResetState.none);
      expect(
        authEmailResetStateFrom({'@type': 'somethingElse'}).state,
        AuthEmailResetState.none,
      );
    });
  });
}
