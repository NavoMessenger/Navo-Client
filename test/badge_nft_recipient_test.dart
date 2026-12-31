import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_nft_notices.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_collection_tile.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/resource/resource_api.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

CommunityBadgeClaim fixture(
  String token,
  String state, {
  bool normal = false,
}) => CommunityBadgeClaim.fromJson({
  'id': 'claim-$token',
  'public_token': token,
  'serial_no': 8,
  'nft_state': state,
  'nft_notice': true,
  'campaign': {
    'id': 'edition',
    'badge_title': 'Original badge',
    'chat_title': 'Community',
    'status': 'closed',
    'supply': 10,
    'claimed_count': 10,
    if (!normal) ...{
      'ton_testnet': true,
      'ton_existing': true,
      'ton_collection': 'series',
    },
  },
});

class _AccountFake extends ChangeNotifier implements AccountStore {
  @override
  AccountSummary get activeSummary =>
      AccountSummary(slot: 3, userId: 804, name: 'Test', phone: '');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'delivery, opening the collection and account isolation are independent',
    () async {
      SharedPreferences.setMockInitialValues({});
      final inbox = BadgeNftInbox();
      var calls = 0;
      Future<List<String>> fetch() async {
        calls++;
        return ['a', 'a', 'b'];
      }

      expect(await inbox.check(1, load: fetch), {'a', 'b'});
      await inbox.presented(1, {'a', 'b'});
      expect(await inbox.check(1, load: fetch), isEmpty);
      expect(calls, 1);
      final restart = BadgeNftInbox();
      expect(await restart.check(1, load: fetch), isEmpty);
      expect(restart.unread(1), {'a', 'b'});
      restart.opened(1, {'a'});
      expect(restart.unread(1), {'b'});
      expect(await restart.check(2, load: fetch), {'a', 'b'});
      expect(
        await restart.check(3, load: () async => throw Exception()),
        isEmpty,
      );
      expect(await restart.check(3, load: fetch), {'a', 'b'});
    },
  );

  test('ordinary and unconfigured claims never expose wallet actions', () {
    expect(fixture('regular', 'available', normal: true).supportsNft, isFalse);
    expect(
      fixture('test', 'available').supportsNft,
      badgeTestnetOrigin != null,
    );
    expect(fixture('gift', 'gifted').nftNotice, isFalse);
    expect(fixture('new', 'minted').nftNotice, isFalse);
    expect(fixture('old', 'available').nftNotice, isTrue);
    expect(fixture('unknown', 'bad').nftState, isNull);
  });
  test('ownership checks do not depend on a wallet origin', () {
    expect(fixture('sent', 'gifted').canWear, isFalse);
    expect(fixture('existing', 'minted').canWear, isFalse);
    expect(fixture('unminted', 'available').canWear, isTrue);
  });
  if (badgeTestnetOrigin == null) return;

  Map<String, dynamic> record(String key, int number, bool held) => {
    'id': 'claim-$key',
    'public_token': key,
    'serial_no': number,
    'nft_state': held ? 'minted' : 'gifted',
    'held': held,
    'received': number != 8,
    'ownership_id': 'v-$key',
    'campaign': {
      'id': 'edition',
      'ton_testnet': true,
      'ton_collection': 'series',
    },
  };
  test(
    'keep every serial, deduplicate own claims and scope wear to the exact number',
    () {
      final assets = BadgeWallet.fromJson({
        'address': 'wallet-B',
        'items': [
          record('eight', 8, false),
          record('nine', 9, true),
          record('ten', 10, true),
        ],
      });
      final all = assets.merge([
        fixture('eight', 'minted'),
        fixture('regular', 'available', normal: true),
      ]);
      expect(all.length, 4);
      expect(assets.count, 2);
      expect(all.singleWhere((c) => c.id == 'claim-eight').canWear, isFalse);
      expect(all.last.canWear, isTrue);
      final slot = CommunityBadgeWearSlot.fromJson({
        'campaign_id': 'edition',
        'claim_id': 'claim-nine',
      });
      expect(all.where(slot.matches).single.serialNumber, 9);
      expect(all.where(slot.matches).single.noticeKey, 'gift:v-nine');
      expect(assets.merge([]).length, 3);
    },
  );

  testWidgets(
    'direct sale button preserves serial and wear menu at narrow widths',
    (tester) async {
      final held = CommunityBadgeClaim.fromJson(
        record('shared', 9, true),
        wallet: 'wallet-B',
      );
      int opened = 0, sales = 0, menus = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 96,
              height: 117,
              child: ProfileBadgeCollectionTile(
                claim: held,
                worn: true,
                showManage: true,
                onManage: () => menus++,
                onOpen: () => opened++,
                onSale: () => sales++,
                saleLabel: 'Sell',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('#0009'), findsOneWidget);
      await tester.tap(find.text('Sell'));
      expect(sales, 1);
      expect(opened, 0);
      expect(menus, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'gifted holder can transfer again, original account cannot reuse holder state',
    (tester) async {
      final held = CommunityBadgeClaim.fromJson(
        record('shared', 9, true),
        wallet: 'wallet-B',
      );
      final sent = CommunityBadgeClaim.fromJson(
        record('shared', 9, false),
        wallet: 'wallet-A',
      );
      expect(sent.canWear, isFalse);
      expect(held.canWear, isTrue);
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      BadgeTestnetButton(claim: sent),
                      BadgeTestnetButton(claim: held),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(BadgeNftSync.watch(sent).value, BadgeNftState.gifted);
          expect(BadgeNftSync.watch(held).value, BadgeNftState.minted);
          expect(
            find.text(badgeTonText('转赠 NFT', 'Transfer NFT')),
            findsOneWidget,
          );
        },
        () => MockClient(
          (_) async => http.Response(
            jsonEncode({
              'collection': 'series',
              'owner': 'wallet-B',
              'action': 'gift',
              'nft_state': 'gifted',
            }),
            200,
          ),
        ),
      );
    },
  );

  testWidgets(
    'foreground notice opens the collection, keeps unread until viewed and stays quiet on resume',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final savedUrl = ResourceApi.baseUrl;
      final savedKey = ResourceApi.anonKey;
      ResourceApi.configure(
        baseUrl: 'https://example.invalid',
        anonKey: 'test',
      );
      addTearDown(
        () => ResourceApi.configure(baseUrl: savedUrl, anonKey: savedKey),
      );
      final store = _AccountFake();
      addTearDown(store.dispose);
      var opened = 0;
      final requests = <(String, String)>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            ChangeNotifierProvider<AccountStore>.value(
              value: store,
              child: MaterialApp(
                home: Scaffold(
                  body: BadgeNftNoticeHost(
                    open: () {
                      opened++;
                    },
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pumpAndSettle();

          expect(requests, hasLength(1));
          expect(requests.first.$1, endsWith('/get_badge_ton_notices'));
          expect(jsonDecode(requests.first.$2), {'p_tg_user_id': 804});
          expect(find.byIcon(Icons.workspace_premium_rounded), findsOneWidget);
          await tester.tap(find.byIcon(Icons.workspace_premium_rounded));
          await tester.pumpAndSettle();
          expect(opened, 1);
          expect(BadgeNftInbox.shared.unread(804), {'notice'});
          BadgeNftInbox.shared.opened(804, {'notice'});
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(requests, hasLength(1));
          expect(find.byIcon(Icons.workspace_premium_rounded), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((req) async {
          requests.add((req.url.path, req.body));
          return http.Response('["notice"]', 200);
        }),
      );
    },
  );

  test(
    'chain reads deduplicate and never accept unrelated collections',
    () async {
      final claim = fixture('single', 'available');
      var calls = 0;
      await http.runWithClient(
        () async {
          expect(
            await Future.wait([
              BadgeNftSync.refresh(claim),
              BadgeNftSync.refresh(claim),
            ]),
            [BadgeNftState.minted, BadgeNftState.minted],
          );
          expect(calls, 1);
          await expectLater(BadgeNftSync.refresh(claim), throwsFormatException);
          expect(BadgeNftSync.watch(claim).value, BadgeNftState.minted);
        },
        () => MockClient((request) async {
          expect(request.url.origin, badgeTestnetOrigin!.origin);
          expect(request.url.path, '/ton/status');
          expect(jsonDecode(request.body), {'claim': true, 'token': 'single'});
          return http.Response(
            jsonEncode({
              'collection': ++calls == 1 ? 'series' : 'wrong',
              'action': 'gift',
              'nft_state': 'minted',
            }),
            200,
          );
        }),
      );
    },
  );

  for (final state in BadgeNftState.values) {
    testWidgets('card and actions reflect ${state.name} without any signing', (
      tester,
    ) async {
      final claim = fixture('card-${state.name}', state.name);
      var collected = false;
      var calls = 0;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(
                        width: 115,
                        height: 148,
                        child: ProfileBadgeCollectionTile(
                          claim: claim,
                          worn: true,
                          showManage: true,
                          onOpen: () {},
                        ),
                      ),
                      SizedBox(
                        width: 320,
                        child: BadgeTestnetButton(
                          claim: claim,
                          onCollect: () {
                            collected = true;
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('#0008'), findsOneWidget);
          expect(find.text(badgeNftLabel(state)), findsOneWidget);
          expect(
            find.byIcon(Icons.auto_awesome_outlined),
            state == BadgeNftState.available ? findsOneWidget : findsNothing,
          );
          expect(
            find.byIcon(Icons.open_in_new_rounded),
            state == BadgeNftState.available ? findsNothing : findsOneWidget,
          );
          expect(
            find.byIcon(Icons.card_giftcard),
            state == BadgeNftState.minted ? findsOneWidget : findsNothing,
          );
          if (state == BadgeNftState.available) {
            await tester.tap(find.byIcon(Icons.bookmark_add_outlined));
            expect(collected, isTrue);
          }
          expect(tester.takeException(), isNull);
          expect(calls, 1);
        },
        () => MockClient((r) async {
          calls++;
          return http.Response(
            jsonEncode({
              'collection': 'series',
              'action': state == BadgeNftState.available ? 'upgrade' : 'gift',
              'nft_state': state.name,
            }),
            200,
          );
        }),
      );
    });
  }
}
