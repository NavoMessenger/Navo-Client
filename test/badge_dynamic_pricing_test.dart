import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/resource/resource_api.dart';

class _Issuer implements BadgeAccount {
  @override
  int get userId => 220;
  @override
  bool get valid => true;
  @override
  void check() {}
  @override
  Future<bool> authorize({
    bool fresh = false,
    Future<bool> Function(Uri)? manualStart,
  }) async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'pricing at iPhone width previews before saving, stays in the issuer session',
    (tester) async {
      if (badgeTestnetOrigin == null) return;
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FlutterSecureStorage.setMockInitialValues({});
      ResourceApi.configure(
        baseUrl: 'https://example.invalid',
        anonKey: 'test',
      );
      await OwnerSessionStore.save(
        220,
        'issuer-test',
        '',
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
      const token = 'cbfde52c-079f-4d52-909d-23aa04cffdbb';
      final c = CommunityBadgeCampaign.fromJson({
        'public_token': token,
        'badge_title': 'Edition',
        'ton_testnet': true,
        'ton_collection': 'root',
        'supply': 100,
      });
      final calls = <String>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showBadgePricing(context, _Issuer(), c),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(calls, ['read']);
          expect(find.textContaining('0.5 TON'), findsWidgets);
          await tester.enterText(find.byType(TextFormField).first, '0.3');
          await tester.pumpAndSettle();
          Future<void> tap(String zh, String en) async {
            final item = find.text(badgeTonText(zh, en));
            await tester.ensureVisible(item);
            await tester.pumpAndSettle();
            await tester.tap(item);
            await tester.pumpAndSettle();
          }

          await tap('高级定价', 'Advanced pricing');
          await tap('添加阶梯', 'Add tier');
          await tap('预览新价格', 'Preview prices');
          expect(calls, ['read', 'preview']);
          expect(find.textContaining('0.3 TON'), findsWidgets);
          await tap('确认保存', 'Save changes');
          expect(calls, ['read', 'preview', 'save']);
          expect(tester.takeException(), isNull);
        },
        () => MockClient((req) async {
          expect(req.url.path, endsWith('/ton-pricing'));
          expect(req.headers['Authorization'], 'Bearer issuer-test');
          final d = jsonDecode(req.body);
          expect(d['token'], token);
          expect(d['tg_user_id'], 220);
          calls.add(d['action']);
          if (d['action'] != 'read') {
            expect(d['version'], 2);
            expect(d['rules'][0]['price'], '300000000');
            expect(d['rules'][0]['tiers'][0]['count'], 100);
          }
          final row = {
            'price': '500000000',
            'reason': 'base',
            'timeline': [],
            'remaining': [],
          };
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'phase': 'live',
                'version': 2,
                'current': [row],
                'preview': [
                  {
                    ...row,
                    'price': d['action'] == 'read' ? '500000000' : '300000000',
                  },
                ],
                'rules':
                    d['rules'] ??
                    [
                      {'price': '500000000'},
                    ],
                'history': [],
              },
            }),
            200,
          );
        }),
      );
    },
  );
}
