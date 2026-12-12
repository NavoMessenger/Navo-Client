import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/plus/plus_identity_service.dart';
import 'package:navo/resource/resource_api.dart';

class _PurchaseAccount implements PlusVerificationAccount {
  @override
  int get clientId => 7;
  @override
  bool isCurrent = true;
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> request) async =>
      request['@type'] == 'getMe'
      ? {'id': 42, 'first_name': 'Buyer'}
      : throw StateError('unexpected request');
}

void main() {
  test('cold-start binding works before loading resource plaza', () async {
    // No ResourceController, widget or account initialization is performed.
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/functions/v1/auth-telegram/plus_start');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['proof'], matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(body['device'], matches(RegExp(r'^[a-f0-9]{64}$')));
      return http.Response(
        jsonEncode({
          'code': 'test-challenge',
          'url': 'https://t.me/test_bot?start=plus_test',
        }),
        200,
      );
    });
    final identity = PlusIdentityService(client: client);
    try {
      final challenge = await identity.beginBinding();
      expect(calls, 1);
      expect(challenge.code, 'test-challenge');
    } finally {
      client.close();
      identity.dispose();
    }
  });

  test(
    'explicit offline configuration fails without a network request',
    () async {
      final previousUrl = ResourceApi.baseUrl;
      final previousKey = ResourceApi.anonKey;
      final client = MockClient(
        (_) async => fail('offline request reached network'),
      );
      final identity = PlusIdentityService(client: client);
      try {
        ResourceApi.configure(baseUrl: '  ', anonKey: '  ');
        expect(ResourceApi.isConfigured, isFalse);
        await expectLater(identity.beginBinding(), throwsStateError);
      } finally {
        ResourceApi.configure(baseUrl: previousUrl, anonKey: previousKey);
        client.close();
        identity.dispose();
      }
    },
  );

  test(
    'external purchase challenge binds plan, channel and Telegram account',
    () async {
      const token = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      final account = _PurchaseAccount();
      final client = MockClient((request) async {
        expect(
          request.url.path,
          '/functions/v1/auth-telegram/plus_purchase_start',
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['telegram_id'], '42');
        expect(body['plan'], 'annual');
        expect(body['channel'], 'windows');
        expect(body['proof'], matches(RegExp(r'^[a-f0-9]{64}$')));
        expect(body['device'], matches(RegExp(r'^[a-f0-9]{64}$')));
        return http.Response(
          jsonEncode({
            'token': token,
            'url': 'https://t.me/hisou_bot?start=plusbuy_$token',
          }),
          200,
        );
      });
      final identity = PlusIdentityService(
        client: client,
        verificationAccount: () => account,
      );
      try {
        final challenge = await identity.beginExternalPurchase(
          plan: 'annual',
          channel: 'windows',
        );
        expect(challenge.telegramId, '42');
        expect(challenge.token, token);
        account.isCurrent = false;
        await expectLater(
          identity.completeExternalBinding(challenge),
          throwsStateError,
        );
      } finally {
        client.close();
        identity.dispose();
      }
    },
  );
}
