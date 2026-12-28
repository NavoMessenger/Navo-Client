import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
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

  testWidgets('resume cannot reprice even a locked zero price', (tester) async {
    await tester.pumpWidget(sheet(locked: 0));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
  });
}
