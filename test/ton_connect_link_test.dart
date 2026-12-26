import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/os_deep_link_controller.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/chat/ton_connect_link.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:qr_flutter/qr_flutter.dart';

const manifest = 'https://ton-testnet.navo.im/tonconnect-manifest.json';
const traceId = '01234567-1234-4567-89ab-0123456789ab';
TdObject fixture({String network = '-3', String url = manifest}) => {
  '@type': 'internalLinkTypeTonConnect',
  'version': 2,
  'dapp_client_id': 'a' * 64,
  'connect_request': {
    '@type': 'tonConnectConnectRequest',
    'manifest_url': url,
    'items': [
      {'@type': 'tonConnectConnectItemAddress', 'network': network},
      {'@type': 'tonConnectConnectItemProof', 'payload': 'b' * 64},
    ],
  },
  'return_strategy': 'googlechrome://',
  'rpc_request': '',
  'trace_id': traceId,
};

void main() {
  test(
    'Navo restores the full v2 testnet wallet request from the native TDLib type',
    () {
      final request = TonConnectLink.fromTd(fixture())!;
      expect(request.host, 'ton-testnet.navo.im');
      expect(request.needsProof, isTrue);
      expect(request.uri.toString(), startsWith('tc://?v=2&'));
      final q = request.uri.queryParameters;
      expect(q['id'], 'a' * 64);
      expect(q['trace_id'], traceId);
      expect(q['ret'], 'googlechrome://');
      expect(jsonDecode(q['r']!), {
        'manifestUrl': manifest,
        'items': [
          {'name': 'ton_addr', 'network': '-3'},
          {'name': 'ton_proof', 'payload': 'b' * 64},
        ],
      });
      final encoded = request.uri.query
          .replaceAll('.', '%2E')
          .replaceAll('-', '%2D')
          .replaceAll('_', '%5F')
          .replaceAll('&', '-')
          .replaceAll('=', '__')
          .replaceAll('%', '--');
      final packed = 'tonconnect-$encoded';
      expect(packed.length, 549);
      final os = OsDeepLinkController();
      addTearDown(os.dispose);
      final resolve = 'tg://resolve?domain=sendgrams&startapp=$packed';
      for (final url in [
        'https://t.me/sendgrams?startapp=$packed',
        resolve,
        'tg://sendgrams?startapp=$packed',
      ]) {
        os.handleUrl(url);
        final target = TelegramLinkParser.parse(os.consumeNext()!)!;
        expect(target.normalizedUrl, url.startsWith('tg:') ? resolve : url);
        expect(target.isSimplePublicUsername, isFalse);
      }
    },
  );
  test(
    'keeps money transfers, unrelated bots and ambiguous links unchanged',
    () {
      for (final url in [
        'tg://sendgrams?to=abc&amount=10',
        'tg://sendgrams?startapp=tonconnect-a&to=abc',
        'tg://sendgrams?startapp=tonconnect-a&startapp=b',
        'https://t.me/otherbot?startapp=tonconnect-v__2',
      ]) {
        expect(TelegramLinkParser.parse(url)!.normalizedUrl, url);
      }
    },
  );
  test('rejects wrong networks, embedded actions and unsafe manifests', () {
    for (final data in [
      fixture(network: '-239'),
      fixture(network: ''),
      fixture(url: 'http://example.com/test'),
      fixture(url: 'https://trusted.example@evil.example/manifest'),
      fixture()..['rpc_request'] = 'unexpected',
      fixture()..['dapp_client_id'] = 'bad',
      fixture()..['version'] = 3,
    ]) {
      expect(TonConnectLink.fromTd(data), isNull);
    }
    final custom = fixture()
      ..['return_strategy'] = 'navo://open?entry=untrusted';
    expect(TonConnectLink.fromTd(custom)!.uri.queryParameters['ret'], 'back');
  });
  testWidgets(
    'a wallet is opened only by tap, with QR if no handler is installed',
    (tester) async {
      final request = TonConnectLink.fromTd(fixture())!;
      final opened = <Uri>[];
      var current = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TonConnectSheet(
                request: request,
                isCurrent: () => current,
                openWallet: (uri) async {
                  opened.add(uri);
                  return false;
                },
              ),
            ),
          ),
        ),
      );
      expect(find.text('ton-testnet.navo.im'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      expect(opened, isEmpty);
      final button = find.byIcon(Icons.account_balance_wallet_outlined);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened, [request.uri]);
      expect(find.byType(QrImageView), findsOneWidget);
      current = false;
      await tester.ensureVisible(button);
      await tester.tap(button);
      expect(opened, hasLength(1));
    },
  );
}
