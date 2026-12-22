import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/boost/boost_models.dart';
import 'package:navo/boost/boost_registry.dart';
import 'package:navo/boost/chat_boost_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Telegram {
  _Telegram({this.channel = false, this.admin = true, this.publish = true});
  final bool channel, admin, publish;
  bool applied = false, max = false, failList = false, failSlots = false;
  bool noSlots = false;
  final requests = <TdObject>[];
  static const link = 'https://t.me/NavoMessenger?boost';
  late final client = TdClient.forTesting(
    clients: {0: 32, 1: 55},
    query: (q, clientId) async {
      expect(clientId, 32);
      requests.add(q);
      switch (q.type) {
        case 'getChatBoostStatus':
          return {
            '@type': 'chatBoostStatus',
            'level': 0,
            'boost_count': applied ? 5 : 4,
            'current_level_boost_count': 0,
            'next_level_boost_count': max ? 0 : 7,
            'boost_url': link,
            'applied_slot_ids': [if (applied) 2],
            'premium_member_count': 88,
            'premium_member_percentage': 2.7911,
            'prepaid_giveaways': [
              {
                'id': '9007199254740993',
                'winner_count': 5,
                'prize': {'@type': 'giveawayPrizeStars', 'star_count': 500},
              },
            ],
          };
        case 'getAvailableChatBoostSlots':
          if (noSlots) {
            return {'@type': 'chatBoostSlots', 'slots': <TdObject>[]};
          }
          if (failSlots) throw StateError('unavailable');
          return slots;
        case 'boostChat':
          expect(q['slot_ids'], [2]);
          applied = true;
          return slots;
        case 'getChat':
          return {
            'title': q['chat_id'] == -11 ? 'Navo Messenger' : 'Previous group',
            'type': {
              '@type': 'chatTypeSupergroup',
              'supergroup_id': 11,
              'is_channel': channel,
            },
          };
        case 'getSupergroup':
          return {
            'status': {
              '@type': admin
                  ? 'chatMemberStatusAdministrator'
                  : 'chatMemberStatusMember',
              'rights': {'can_post_messages': publish},
            },
          };
        case 'getSupergroupFullInfo':
          return {'unrestrict_boost_count': 2};
        case 'getChatBoostFeatures':
          return {
            'features': [
              {'level': 1, 'story_per_day_count': 1},
              if (q['is_channel'] == true)
                {'level': 50, 'can_disable_sponsored_messages': true}
              else
                {'level': 8, 'can_set_custom_emoji_sticker_set': true},
            ],
          };
        case 'getChatBoosts':
          if (failList) throw StateError('privacy');
          return {
            '@type': 'foundChatBoosts',
            'total_count': 4,
            'boosts': [
              {
                'id': '123',
                'count': 4,
                'expiration_date': 1800458340,
                'source': {'@type': 'chatBoostSourcePremium', 'user_id': 25},
              },
              if (q['offset'] == 'second')
                {
                  'id': 'abc',
                  'count': 1,
                  'source': {
                    '@type': 'chatBoostSourceGiveaway',
                    'is_unclaimed': true,
                  },
                },
            ],
            'next_offset': 'second',
          };
        case 'getUser':
          return {'@type': 'user', 'id': 25, 'first_name': 'Alex Chen'};
        default:
          throw UnsupportedError(q.type!);
      }
    },
  );
  TdObject get slots => {
    '@type': 'chatBoostSlots',
    'slots': [
      for (final pair in [(2, applied ? -11 : 0), (4, -22)])
        {
          'slot_id': pair.$1,
          'currently_boosted_chat_id': pair.$2,
          'expiration_date': 2100000000,
          'cooldown_until_date': 0,
        },
    ],
  };
}

Future<void> _pump(
  WidgetTester tester,
  _Telegram tg, {
  double width = 640,
  bool dark = false,
  double scale = 1,
  bool slots = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  await tester.binding.setSurfaceSize(Size(width, 1220));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          extensions: [dark ? AppColors.dark : AppColors.light],
        ),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 1220),
              textScaler: TextScaler.linear(scale),
            ),
            child: ChatBoostView(
              chatId: -11,
              embedded: true,
              client: tg.client,
              openSlots: slots,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
}

void main() {
  setUp(() => Intl.defaultLocale = 'en');
  test('threshold cost differs from the remaining boosts at every level', () {
    BoostStatus status(int current, int count, int next) =>
        BoostStatus.fromJson({
          'current_level_boost_count': current,
          'boost_count': count,
          'next_level_boost_count': next,
        });
    final sample = status(0, 4, 7);
    expect(sample.progress, 4 / 7);
    expect(sample.remaining, 3);
    expect(sample.levelCost, 7);
    final high = status(10, 12, 20);
    expect(high.progress, 0.2);
    expect(high.remaining, 8);
    expect(high.levelCost, 10);
    expect(status(20, 25, 0).isMaxLevel, isTrue);
    expect(status(20, 25, 0).progress, 1);
    expect(status(20, 25, 25).remaining, 0);
    expect(status(20, 15, 25).progress, 0);
  });
  test('cooldown ends on the boundary and expiry disables the slot', () {
    final slot = BoostSlot.fromJson({
      'slot_id': 2,
      'currently_boosted_chat_id': -2,
      'cooldown_until_date': 5,
      'expiration_date': 10,
    });
    expect(slot.availableFor(-1, 4), isFalse);
    expect(slot.availableFor(-1, 5), isTrue);
    expect(slot.availableFor(-2, 5), isFalse);
    expect(slot.availableFor(-1, 10), isFalse);
  });
  testWidgets(
    'group dashboard shows the actual fill and public figures, paginates without duplicates and copies the exact link',
    (tester) async {
      final tg = _Telegram();
      await _pump(tester, tg);
      expect(find.text('~88'), findsOneWidget);
      expect(find.text('2.79%'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('boost-fill'))).width,
        closeTo((640 - 64) * 4 / 7, 1),
      );
      expect(find.text('Alex Chen'), findsOneWidget);
      expect(find.textContaining('500'), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.giveawayTitle)),
        findsOneWidget,
      );
      final more = find.text(AppStrings.t(AppStringKeys.giftWallLoadMore));
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Alex Chen'), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.boostUnclaimed)),
        findsOneWidget,
      );
      expect(more, findsNothing);
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (method) async {
          calls.add(method);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final url = find.text('t.me/NavoMessenger?boost');
      await tester.ensureVisible(url);
      await tester.tap(url);
      await tester.pumpAndSettle();
      expect(
        calls
            .singleWhere((c) => c.method == 'Clipboard.setData')
            .arguments['text'],
        _Telegram.link,
      );
      await tester.pump(const Duration(seconds: 4));
    },
  );
  testWidgets(
    'member gets group-only levels and never requests administrator data',
    (tester) async {
      final tg = _Telegram(admin: false);
      await _pump(tester, tg, width: 320, dark: true, scale: 1.35);
      expect(find.text('~88'), findsNothing);
      expect(
        find.text(AppStrings.t(AppStringKeys.giveawayTitle)),
        findsNothing,
      );
      await tester.tap(find.text(AppStrings.t(AppStringKeys.boostFeatures)));
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.boostPerkCustomEmojiStickers)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.boostPerkNoSponsored)),
        findsNothing,
      );
      expect(tg.requests.any((q) => q.type == 'getChatBoosts'), isFalse);
    },
  );
  testWidgets(
    'channel admin without post rights sees stats but no giveaway action',
    (tester) async {
      final tg = _Telegram(channel: true, publish: false);
      await _pump(tester, tg);
      expect(find.text('~88'), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.giveawayTitle)),
        findsNothing,
      );
      expect(
        tg.requests.any((q) => q.type == 'getSupergroupFullInfo'),
        isFalse,
      );
      await tester.tap(find.text(AppStrings.t(AppStringKeys.boostFeatures)));
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.boostPerkNoSponsored)),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'boost link applies the free slot once and refreshes the server count',
    (tester) async {
      final tg = _Telegram(admin: false);
      await _pump(tester, tg, slots: true);
      expect(find.text('Previous group'), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.boostToUnlock)),
        findsOneWidget,
      );
      await tester.tap(find.text(AppStrings.t(AppStringKeys.boostApply)));
      await tester.pumpAndSettle();
      expect(tg.requests.where((q) => q.type == 'boostChat'), hasLength(1));
      expect(find.text('5'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    },
  );
  testWidgets(
    'failed list is retryable and max level cannot apply another boost',
    (tester) async {
      final tg = _Telegram(channel: true)
        ..failList = true
        ..max = true;
      await _pump(tester, tg);
      expect(find.text(AppStrings.t(AppStringKeys.boostApply)), findsNothing);
      expect(
        find.text(AppStrings.t(AppStringKeys.boostNoBoostsYet)),
        findsNothing,
      );
      tg.failList = false;
      await tester.tap(find.text(AppStrings.t(AppStringKeys.summaryRetry)));
      await tester.pumpAndSettle();
      expect(find.text('Alex Chen'), findsOneWidget);
    },
  );

  test(
    'cross-device boosts group active slots by chat and show the first expiry',
    () {
      final slots = [
        for (final (chat, start, expiry) in [
          (-1, 2, 55),
          (-2, 6, 110),
          (-1, 3, 75),
          (-3, 1, 10),
          (0, 0, 80),
        ])
          BoostSlot.fromJson({
            'currently_boosted_chat_id': chat,
            'start_date': start,
            'expiration_date': expiry,
          }),
      ];
      final rows = recordsFromBoostSlots(slots, 10);
      expect(rows.map((row) => row.chatId), [-2, -1]);
      expect(rows.last.expirationDate, 55);
      expect(rows.last.boostCount, 2);
    },
  );
  testWidgets('slot failure does not prompt a purchase and retry loads slots', (
    tester,
  ) async {
    final tg = _Telegram()..failSlots = true;
    await _pump(tester, tg, slots: true);
    expect(find.text(AppStrings.t(AppStringKeys.premiumTitle)), findsNothing);
    tg.failSlots = false;
    await tester.tap(find.text(AppStrings.t(AppStringKeys.summaryRetry)));
    await tester.pumpAndSettle();
    expect(find.text('Previous group'), findsOneWidget);
  });
  testWidgets('unavailable premium and changed account never trigger a boost', (
    tester,
  ) async {
    final tg = _Telegram(admin: false)..noSlots = true;
    await _pump(tester, tg, slots: true);
    expect(find.text(AppStrings.t(AppStringKeys.boostNoSlots)), findsOneWidget);
    tg.noSlots = false;
    await tester.tap(
      find.byTooltip(AppStrings.t(AppStringKeys.giveawayRefresh)),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.textContaining(AppStrings.t(AppStringKeys.boostSlotFree)),
    );
    await tester.pumpAndSettle();
    tg.client.activateForTesting(1);
    await tester.tap(find.text(AppStrings.t(AppStringKeys.boostApply)));
    await tester.pumpAndSettle();
    expect(tg.requests.where((q) => q.type == 'boostChat'), isEmpty);
  });
  testWidgets('transfer names the source and requires explicit confirmation', (
    tester,
  ) async {
    final tg = _Telegram(admin: false);
    await _pump(tester, tg, slots: true);
    await tester.tap(find.text('Previous group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.t(AppStringKeys.boostApply)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Previous group · ×1'), findsOneWidget);
    expect(tg.requests.where((q) => q.type == 'boostChat'), isEmpty);
  });
  testWidgets(
    'a narrow, scaled dashboard scrolls both the actions and the share buttons into view',
    (tester) async {
      final tg = _Telegram(channel: true);
      Intl.defaultLocale = 'de';
      await _pump(tester, tg, width: 320, dark: true, scale: 1.5);
      final url = find.text('t.me/NavoMessenger?boost');
      await tester.scrollUntilVisible(
        url,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.boostShareLink)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'returning from another app refreshes live boosts without making a transfer',
    (tester) async {
      final tg = _Telegram(admin: false);
      await _pump(tester, tg);
      tg.applied = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(tg.requests.where((q) => q.type == 'boostChat'), isEmpty);
    },
  );

  test(
    'max level still permits a member to meet their own unlock threshold',
    () async {
      final tg = _Telegram()..max = true;
      final result = await submitVerifiedBoost(
        chatId: -11,
        slotIds: [2],
        displayed: tg.slots.objects('slots')!.map(BoostSlot.fromJson).toList(),
        applied: const [],
        requiredForUnlock: 2,
        current: () => true,
        query: (q) => tg.client.queryTo(q, 32),
        confirmTransfer: () async => true,
      );
      expect(result, isNotNull);
      expect(tg.requests.where((r) => r.type == 'boostChat'), hasLength(1));
    },
  );
  test(
    'a target reaching max level before confirmation aborts without sending',
    () async {
      final tg = _Telegram()..max = true;
      final result = await submitVerifiedBoost(
        chatId: -11,
        slotIds: [2],
        displayed: tg.slots.objects('slots')!.map(BoostSlot.fromJson).toList(),
        applied: const [],
        current: () => true,
        query: (q) => tg.client.queryTo(q, 32),
        confirmTransfer: () async => true,
      );
      expect(result, isNull);
      expect(tg.requests.map((q) => q.type), ['getChatBoostStatus']);
    },
  );
}
