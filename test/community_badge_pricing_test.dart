import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/resource/resource_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'earnings requires the selected account session and preserves cursors',
    () async {
      if (badgeTestnetOrigin == null) {
        await expectLater(
          CommunityPassportApi.earnings(200),
          throwsA(isA<CommunityPassportException>()),
        );
        return;
      }
      FlutterSecureStorage.setMockInitialValues({});
      ResourceApi.configure(
        baseUrl: 'https://example.invalid',
        anonKey: 'test',
      );
      await OwnerSessionStore.save(
        200,
        'selected-token',
        '',
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
      var requests = 0;
      const series = 'cbfde52c-079f-4d52-909d-23aa04cffdbb';
      await http.runWithClient(
        () async {
          await expectLater(
            CommunityPassportApi.earnings(100),
            throwsA(isA<CommunityPassportException>()),
          );
          final result = await CommunityPassportApi.earnings(
            200,
            campaignId: series,
            before: '9321',
          );
          expect(result['creator'], '9007199154740990123456789');
        },
        () => MockClient((request) async {
          requests++;
          expect(
            request.url.path,
            endsWith('/community-badge-ai/ton-earnings'),
          );
          expect(request.headers['Authorization'], 'Bearer selected-token');
          expect(jsonDecode(request.body), {
            'tg_user_id': 200,
            'before': '9321',
            'campaign_id': series,
          });
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {'creator': '9007199154740990123456789'},
            }),
            200,
          );
        }),
      );
      expect(requests, 1);
    },
  );

  test(
    'direct mint sends the locked prices, never a client-provided amount or wallet on purchase',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      ResourceApi.configure(
        baseUrl: 'https://example.invalid',
        anonKey: 'test',
      );
      await OwnerSessionStore.save(
        220,
        'issuer-token',
        '',
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
      const token = 'cbfde52c-079f-4d52-909d-23aa04cffdbb';
      final c = CommunityBadgeCampaign.fromJson({
        'public_token': token,
        'ton_testnet': true,
        'direct_nft': true,
        'supply': 2,
        'status': 'active',
        'style_mode': 'choice',
        'ton_price_nano': '0',
        'ton_style_prices': ['0', '200000000'],
        'styles': [
          for (final n in [1, 2])
            {'qty': 1, 'left': 1, 'url': 'https://example.invalid/$n.png'},
        ],
      });
      expect(c.directNft && c.chooseStyle, isTrue);
      expect(c.priceAt(0), 0);
      expect(c.priceAt(1), 200000000);
      expect(directBadgeCost(c, 1), contains('0.3'));
      var calls = 0;
      await http.runWithClient(
        () async {
          final link = await CommunityPassportApi.testnetLaunch(
            token: token,
            userId: 220,
            issue: true,
            priceNano: 0,
            stylePrices: c.stylePrices,
          );
          expect(link.queryParameters, {'token': token});
          final order = await CommunityPassportApi.directOrder(c, 220, 1);
          expect(order['price_nano'], '200000000');
          await CommunityPassportApi.directOrder(c, 220, 1, check: true);
        },
        () => MockClient((req) async {
          expect(req.headers['Authorization'], 'Bearer issuer-token');
          calls++;
          if (calls == 1) {
            expect(req.url.path, endsWith('/ton-launch'));
            expect(jsonDecode(req.body), {
              'token': token,
              'tg_user_id': 220,
              'issue': true,
              'price_nano': '0',
              'style_prices': ['0', '200000000'],
              'creator_percent': 70,
            });
            return http.Response(
              jsonEncode({
                'ok': true,
                'data': {'ticket': token + token},
              }),
              200,
            );
          }
          expect(req.url.path, endsWith('/ton-buy'));
          expect(jsonDecode(req.body), {
            'token': token,
            'tg_user_id': 220,
            'style_index': 1,
            if (calls == 3) 'check': true,
          });
          return http.Response(
            jsonEncode({'ok': true, 'price_nano': '200000000'}),
            200,
          );
        }),
      );
      expect(calls, 3);
    },
    skip: badgeTestnetOrigin == null,
  );

  test(
    'split precision and cumulative TON values never round through double',
    () {
      expect(parseBadgePrice('0'), 0);
      expect(parseBadgePrice(' 1,23456789 '), 1234567890);
      expect(parseBadgePrice('0.00000001'), 10);
      expect(parseBadgePrice('9007199.15474099'), 9007199154740990);
      expect(
        badgeTonAmount('9007199154740990123456789'),
        '9007199154740990.123456789',
      );
      expect(badgeTonAmount(9), '0.000000009');
      expect(badgeTonAmount(0), '0');
      expect(badgeTonAmount(100000000), '0.1');
      expect(badgeTonAmount(null), '—');
      for (final bad in [
        '',
        '-1',
        '0.000000001',
        '1e10',
        '2.',
        '1.1,2',
        '9007199.154741',
        '+1',
        'NaN',
      ]) {
        expect(parseBadgePrice(bad), isNull, reason: bad);
      }
    },
  );

  Widget sheet({int? locked}) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: BadgePriceSheet(title: 'Navo', lockedPrice: locked),
      ),
    ),
  );

  testWidgets(
    'free, preset and custom prices update both shares and the advance',
    (tester) async {
      await tester.pumpWidget(sheet());
      final input = find.byType(TextField);
      expect(tester.widget<TextField>(input).controller!.text, '0');
      await tester.tap(find.text('0.5'));
      await tester.pumpAndSettle();
      expect(find.textContaining('70%'), findsOneWidget);
      expect(find.textContaining('Navo 30%'), findsOneWidget);
      expect(find.textContaining('0.35 TON'), findsOneWidget);
      expect(find.textContaining('0.15 TON'), findsOneWidget);
      expect(find.textContaining('0.6 '), findsOneWidget);
      await tester.enterText(input, '-1');
      await tester.pump();
      expect(
        tester.widget<NavoGlassButton>(find.byType(NavoGlassButton)).onPressed,
        isNull,
      );
      await tester.enterText(input, '0.00000001');
      await tester.pumpAndSettle();
      expect(find.textContaining('0.000000007 TON'), findsOneWidget);
      expect(find.textContaining('0.000000003 TON'), findsOneWidget);
      expect(
        tester.widget<NavoGlassButton>(find.byType(NavoGlassButton)).onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'direct issuer edits separate prices, invalid hidden price blocks submit',
    (t) async {
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BadgePriceSheet(
                title: 'Pair',
                direct: true,
                styleUrls: ['', ''],
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '0.5');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('badge-style-1')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '0');
      await t.enterText(find.byType(TextField), '0.000000001');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('badge-style-0')));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '0.5',
      );
      expect(
        t.widget<NavoGlassButton>(find.byType(NavoGlassButton)).onPressed,
        isNull,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('resume cannot reprice even a locked zero price', (tester) async {
    await tester.pumpWidget(sheet(locked: 0));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
  });
}
