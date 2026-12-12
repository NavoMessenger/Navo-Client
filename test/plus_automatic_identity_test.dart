import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/plus/plus_identity_service.dart';

class Account implements PlusVerificationAccount {
  @override
  final clientId = 12;
  @override
  bool isCurrent = true;
  bool blocked = false;
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
    calls.add(request['@type'] as String);
    switch (request['@type']) {
      case 'getMe':
        return {'id': 72, 'first_name': 'Test'};
      case 'searchPublicChat':
        return {
          'id': 90,
          'type': {'@type': 'chatTypePrivate', 'user_id': 90},
        };
      case 'sendBotStartMessage':
        expect(request['parameter'], 'plus_test');
        return {'@type': blocked ? 'error' : 'message'};
    }
    throw StateError('Unexpected Telegram operation');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final scenario in [
    'success',
    'wrong identity',
    'blocked bot',
    'switched account',
    'closed page',
  ]) {
    test('automatic identity: $scenario', () async {
      final account = Account()..blocked = scenario == 'blocked bot';
      late PlusIdentityService identity;
      var checks = 0, starts = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('plus_start')) {
          starts++;
          return http.Response(
            jsonEncode({
              'code': 'test',
              'url': 'https://t.me/test_bot?start=plus_test',
            }),
            200,
          );
        }
        checks++;
        if (scenario == 'switched account') account.isCurrent = false;
        if (scenario == 'closed page') identity.cancelAutomaticVerification();
        return http.Response(
          jsonEncode({
            'access_token': 'test',
            'expires_at': 4102444800,
            'tg_user_id': scenario == 'wrong identity' ? '73' : '72',
            'user': {'id': 'owner'},
          }),
          200,
        );
      });
      identity = PlusIdentityService(
        client: client,
        verificationAccount: () => account,
      );
      addTearDown(() {
        identity.dispose();
        client.close();
      });
      if (scenario == 'success') {
        final first = identity.ensureCurrentAccount();
        final duplicate = identity.ensureCurrentAccount();
        await Future.wait([first, duplicate]);
        expect(identity.telegramId, '72');
        expect(identity.displayName, 'Test');
        await identity.ensureCurrentAccount();
        expect(
          starts,
          1,
          reason: 'valid session must avoid another bot challenge',
        );
      } else {
        await expectLater(identity.ensureCurrentAccount(), throwsStateError);
        expect(identity.signedIn, isFalse);
      }
      expect(account.calls.where((x) => x == 'sendBotStartMessage').length, 1);
      expect(checks, scenario == 'blocked bot' ? 0 : 1);
      expect(account.calls, isNot(contains('toggleChatIsBlocked')));
    });
  }
}
