import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/moments/discovery/cloud.dart';
import 'package:navo/plus/plus_identity_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PlusIdentityService identity;
  late Future<http.Response> Function(http.Request) respond;
  const pull = {'epoch': 1, 'after': 0, 'changes': [], 'clear': false};
  const reply = {
    'epoch': 1,
    'reset': false,
    'cursor': 0,
    'more': false,
    'records': [],
    'results': [],
  };
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = MockClient((request) => respond(request));
    identity = http.runWithClient(
      () => PlusIdentityService.shared,
      () => client,
    );
    for (final id in ['101', '102']) {
      await identity.accept({
        'access_token': 'test-$id',
        'expires_at': 4102444800,
        'tg_user_id': id,
        'user': {'id': 'user-$id'},
      });
    }
  });
  setUp(() {
    identity.activateTelegramId('101');
    respond = (_) async => fail('unexpected request');
  });

  test('authenticated owner and delta use the discovery endpoint', () async {
    respond = (request) async {
      expect(request.url.path, '/functions/v1/plus/discovery');
      expect(request.headers['Authorization'], 'Bearer test-101');
      expect(jsonDecode(request.body), {'telegram_id': '101', ...pull});
      return http.Response(jsonEncode(reply), 200);
    };
    expect(await DiscoveryCloud.exchange('101', pull), reply);
  });

  test(
    'other account and unknown or private fields stay off network',
    () async {
      await expectLater(DiscoveryCloud.exchange('999', pull), throwsStateError);
      for (final field in ['body', 'notifications', 'history', 'token']) {
        await expectLater(
          DiscoveryCloud.exchange('101', {
            ...pull,
            'changes': [
              {
                'id': 'rule:a',
                'op': 'a',
                'base': 0,
                'deleted': false,
                'data': {field: 'private'},
              },
            ],
          }),
          throwsFormatException,
        );
      }
    },
  );

  test('ignores late response even after switching back', () async {
    final pending = Completer<http.Response>();
    final sent = Completer<void>();
    respond = (_) {
      sent.complete();
      return pending.future;
    };
    final response = DiscoveryCloud.exchange('101', pull);
    await sent.future;
    identity.activateTelegramId('102');
    identity.activateTelegramId('101');
    pending.complete(http.Response(jsonEncode(reply), 200));
    await expectLater(response, throwsStateError);
  });

  test('server refusal never counts as a successful pull', () async {
    respond = (_) async => http.Response('{"error":"plus_required"}', 403);
    await expectLater(DiscoveryCloud.exchange('101', pull), throwsStateError);
  });
}
