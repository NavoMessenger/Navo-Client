import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_bridge.dart';
import 'package:navo/miniapp/mini_app_card.dart';
import 'package:navo/miniapp/mini_app_checkout.dart';
import 'package:navo/miniapp/mini_app_operations.dart';
import 'package:navo/miniapp/mini_app_scanner.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:zxing2/qrcode.dart' as zx;

void main() {
  test('tokenization endpoints reject untrusted hosts and mixed modes', () {
    const provider = {
      '@type': 'paymentProviderSmartGlocal',
      'public_token': 'example',
    };
    expect(
      miniAppTokenEndpoint(provider, test: true)?.host,
      'tgb-playground.smart-glocal.com',
    );
    expect(
      miniAppTokenEndpoint(provider, test: false)?.host,
      'tgb.smart-glocal.com',
    );
    for (final host in [
      'fake-smart-glocal.com',
      'tgb.smart-glocal.com.evil.test',
      'tgb.smart-glocal.com@evil.test',
      'tgb.smart-glocal.com:8443',
      'tgb-playground.smart-glocal.com',
    ]) {
      expect(
        miniAppTokenEndpoint({
          ...provider,
          'tokenize_url': 'https://$host/cds/v1/tokenize/card',
        }, test: false),
        isNull,
      );
    }
    const stripe = {
      '@type': 'paymentProviderStripe',
      'publishable_key': 'pk_test_demo',
      'tokenize_url': 'https://evil.test',
    };
    expect(miniAppTokenEndpoint(stripe, test: true)?.host, 'api.stripe.com');
    expect(miniAppTokenEndpoint(stripe, test: false), isNull);
  });

  test('scanner decodes BGRA camera frames including row padding', () {
    final matrix = zx.Encoder.encode(
      'mini-test',
      zx.ErrorCorrectionLevel.h,
    ).matrix!;
    final side = (matrix.width + 8) * 6;
    final stride = side * 4 + 8;
    final frame = Uint8List(side * stride)..fillRange(0, side * stride, 255);
    for (var x = 24; x < side - 24; x++) {
      for (var y = 24; y < side - 24; y++) {
        if (matrix.get(x ~/ 6 - 4, y ~/ 6 - 4) == 1) {
          final index = y * stride + x * 4;
          frame.fillRange(index, index + 3, 0);
        }
      }
    }
    expect(decodeMiniAppQr((side, side, stride, frame)), 'mini-test');
    expect(decodeMiniAppQr((side, side, stride, Uint8List(1))), isNull);
  });

  test('only authenticated channel messages from this view are accepted', () {
    final channel = MiniAppChannel('https://app.example/path?token=hidden');
    final script = channel.script('Host');
    expect(
      script,
      contains('window.location.origin !== "https://app.example"'),
    );
    expect(script, isNot(contains('hidden')));
    final prefix = RegExp(
      'var payload = "([^"]+)"',
    ).firstMatch(script)!.group(1)!;
    final received = <String>[];
    channel.receive('web_app_request_phone', received.add);
    MiniAppChannel(
      'https://app.example/',
    ).receive('${prefix}other', received.add);
    channel.receive('${prefix}ok', received.add);
    expect(received, ['ok']);
  });

  test('minor units, discounts, shipping and recurring Stars', () {
    for (final entry in {
      'JPY': 'JPY 105',
      'USD': 'USD 1.05',
      'KWD': 'KWD 0.105',
    }.entries) {
      expect(
        miniAppPrice(
          {
            '@type': 'paymentFormTypeRegular',
            'invoice': {
              'currency': entry.key,
              'price_parts': [
                {'amount': 120},
                {'amount': -20},
              ],
            },
          },
          {
            'price_parts': [
              {'amount': 5},
            ],
          },
        ),
        entry.value,
      );
    }
    expect(
      miniAppPrice({
        '@type': 'paymentFormTypeStarSubscription',
        'pricing': {'star_count': 10, 'period': 2592000},
      }),
      '⭐ 10',
    );
    expect(paymentUrl('http://example.com'), isNull);
    expect(paymentUrl('https://a@b.test/pay'), isNull);
    expect(paymentUrl('https://b.test/pay'), 'https://b.test/pay');
  });

  late MiniAppOperations ops;
  final requests = <Map<String, dynamic>>[];
  var active = true;
  setUp(() {
    active = true;
    requests.clear();
    final client = TdClient.forTesting(
      clients: {0: 7},
      query: (req, id) async {
        expect(id, 7);
        requests.add(req);
        return switch (req['@type']) {
          'canBotSendMessages' => {'@type': 'ok'},
          'getUser' => {'first_name': 'shop'},
          'getPaymentForm' => {
            'id': '123456',
            'seller_bot_user_id': 44,
            'type': {
              '@type': 'paymentFormTypeRegular',
              'saved_credentials': [
                {'id': 'known'},
              ],
            },
          },
          'getTemporaryPasswordState' => {'has_password': false},
          'validateOrderInfo' => {
            'order_info_id': 'order',
            'shipping_options': [
              {'id': 'post'},
            ],
          },
          'createTemporaryPassword' => {'has_password': true},
          'sendPaymentForm' => {
            'success': false,
            'verification_url': 'https://example.com/verify',
          },
          'sendWebAppCustomRequest' => throw TdError({
            'code': 400,
            'message': 'METHOD_INVALID',
          }),
          _ => throw StateError('invalid operation'),
        };
      },
    );
    ops = MiniAppOperations(client, 7, 42, () => active);
  });
  test('existing grant skips prompts and custom error is returned', () async {
    expect(await ops.call('checkWrite', {}), {'allowed': true});
    expect(requests.single['bot_user_id'], 42);
    expect(await ops.call('custom', {'method': 'a', 'params': {}}), {
      'error': 'METHOD_INVALID',
    });
    active = false;
    await expectLater(ops.call('allowWrite', {}), throwsStateError);
    expect(requests, hasLength(2));
  });

  test(
    'reject stale forms and wrong shipping, submit valid payment only once',
    () async {
      const reference = {'slug': 'coffee', 'id': '123456'};
      await ops.call('invoice', reference);
      await ops.call('order', {
        ...reference,
        'info': {'@type': 'orderInfo'},
      });
      final payment = {
        ...reference,
        'credentials': {
          '@type': 'inputCredentialsSaved',
          'saved_credentials_id': 'known',
        },
        'password': 'demo',
        'shipping': 'post',
      };
      await expectLater(
        ops.call('pay', {...payment, 'slug': 'other'}),
        throwsStateError,
      );
      await expectLater(
        ops.call('pay', {...payment, 'shipping': 'wrong'}),
        throwsStateError,
      );
      final first = ops.call('pay', payment);
      await expectLater(ops.call('pay', payment), throwsStateError);
      expect(await first, {
        'status': 'pending',
        'url': 'https://example.com/verify',
      });
      final request = requests
          .where((r) => r['@type'] == 'sendPaymentForm')
          .single;
      expect(request['order_info_id'], 'order');
      expect(request['shipping_option_id'], 'post');
      expect(request.containsKey('password'), isFalse);
      expect(request['input_invoice'], {
        '@type': 'inputInvoiceName',
        'name': 'coffee',
      });
    },
  );
}
