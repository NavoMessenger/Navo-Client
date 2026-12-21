import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/service_message_row.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/gift/gift_models.dart';
import 'package:navo/giveaway/giveaway_orders.dart';
import 'package:navo/giveaway/giveaway_service.dart';
import 'package:navo/giveaway/giveaway_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/premium/premium_gift_detail_view.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const english = AppLocalizations(Locale('en'));
const host = -1000000000777;
const extra = -1000000000333;
const prepaid = '9007199254740997';
const starsPrize = {'@type': 'giveawayPrizeStars', 'star_count': 500};
const premiumPrize = {'@type': 'giveawayPrizePremium', 'month_count': 3};
const limits = GiveawayLimits(2, 2, 604800);
TdObject rules({String country = 'CN'}) => limits.parameters(
  host: host,
  additional: [extra],
  until: giveawayNow + 86400,
  onlyNew: true,
  public: false,
  countryCodes: [country],
  description: 'Concert ticket',
);
TdObject post(TdObject params, {bool premium = false}) => {
  '@type': 'message',
  'chat_id': host,
  'id': 100,
  'date': 123,
  'content': {
    '@type': 'messageGiveaway',
    'parameters': params,
    'winner_count': 5,
    'prize': premium ? premiumPrize : starsPrize,
  },
};

class FakeTelegram {
  final requests = <TdObject>[];
  bool active = true,
      enabled = true,
      starsBlocked = false,
      demoted = false,
      channel = true,
      consumed = false,
      timeout = false;
  int account = 9;
  final history = <TdObject>[];
  final pages = <int, List<TdObject>>{};
  late final session = GiveawaySession(42, () => active, answer);
  late final admin = GiveawayAdmin(session, host, direct: true);
  Future<TdObject> answer(TdObject request) async {
    requests.add(request);
    switch (request.type) {
      case 'getMe':
        return {'@type': 'user', 'id': account};
      case 'getChat':
        return {
          '@type': 'chat',
          'id': request['chat_id'],
          'title': 'Test',
          'type': {
            '@type': 'chatTypeSupergroup',
            'supergroup_id': 77,
            'is_channel': channel,
          },
        };
      case 'getSupergroup':
        return {
          '@type': 'supergroup',
          'id': 77,
          'join_by_request': true,
          'status': {'@type': 'chatMemberStatusLeft'},
        };
      case 'getChatMember':
        return {
          '@type': 'chatMember',
          'member_id': request['member_id'],
          'status': {
            '@type': 'chatMemberStatusAdministrator',
            'rights': {'can_post_messages': !demoted},
          },
        };
      case 'getChatBoostStatus':
        return {
          '@type': 'chatBoostStatus',
          'prepaid_giveaways': [
            if (!consumed)
              {
                '@type': 'prepaidGiveaway',
                'id': prepaid,
                'prize': starsPrize,
                'winner_count': 5,
              },
          ],
        };
      case 'getApplicationConfig':
        return {
          '@type': 'jsonValueObject',
          'members': [
            {
              'key': 'giveaway_gifts_purchase_available',
              'value': {'@type': 'jsonValueBoolean', 'value': enabled},
            },
            if (starsBlocked)
              {
                'key': 'stars_purchase_blocked',
                'value': {'@type': 'jsonValueBoolean', 'value': true},
              },
          ],
        };
      case 'getStarGiveawayPaymentOptions':
        return {
          '@type': 'starGiveawayPaymentOptions',
          'options': [
            {
              'star_count': 500,
              'amount': 1099,
              'currency': 'USD',
              'winner_options': [
                {'winner_count': 5, 'won_star_count': 100},
              ],
            },
          ],
        };
      case 'getPremiumGiveawayPaymentOptions':
        return {
          '@type': 'premiumGiveawayPaymentOptions',
          'options': [
            {
              'month_count': 3,
              'amount': 1599,
              'currency': 'EUR',
              'winner_count': 5,
            },
          ],
        };
      case 'getChatHistory':
        return {
          '@type': 'messages',
          'messages':
              pages[request.int64('from_message_id')] ?? history.toList(),
        };
      case 'launchPrepaidGiveaway':
        consumed = true;
        if (timeout) throw TimeoutException('interrupted');
        history.add(post(request.obj('parameters')!));
        return {'@type': 'ok'};
      case 'getGiveawayInfo':
        return {
          '@type': 'giveawayInfoOngoing',
          'status': {'@type': 'giveawayParticipantStatusEligible'},
        };
      case 'joinChat':
        return {
          '@type': 'error',
          'code': 400,
          'message': 'INVITE_REQUEST_SENT',
        };
      default:
        throw StateError('Unexpected request');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeTelegram tg;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tg = FakeTelegram();
  });

  test(
    'restart recovers interrupted preflight, never retries submitted giveaway',
    () async {
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog(stars: true)).single;
      final conditions = rules();
      final prefs = await SharedPreferences.getInstance();
      const key = 'navo.giveaway.v1.9.$host';
      late List<String> interrupted;
      await tg.admin.submit(offer, conditions, (_) async {
        interrupted = prefs.getStringList(key)!;
        return false;
      }, visible: () => true);
      final journal = jsonDecode(interrupted.single)['journal'] as String;
      for (final entry in <String?, GiveawayState>{
        null: GiveawayState.canceled,
        'pending': GiveawayState.unknown,
        'paid': GiveawayState.paid,
        'failed': GiveawayState.failed,
      }.entries) {
        await prefs.setStringList(key, interrupted);
        if (entry.key != null) await prefs.setString(journal, entry.key!);
        final restored = GiveawayAdmin(tg.session, host, direct: true);
        await restored.initialize();
        final order = restored.orders.single;
        expect(order.state, entry.value);
        expect(
          order.blocks(offer, conditions),
          ['pending', 'paid'].contains(entry.key),
        );
      }
    },
  );

  test(
    'localized giveaway keeps the original prize and region in all locales',
    () {
      final event = TDParse.message(post(rules()))!.serviceEvent!;
      final titles = <String>{};
      for (final locale in AppLocalizations.supportedLocales) {
        final strings = AppLocalizations(locale);
        titles.add(giveawayTitle(event, strings));
        final lines = giveawayLines(
          event,
          strings,
          (id) => 'Group $id',
        ).join(' ');
        expect(lines, contains('500'));
        expect(lines, contains('Concert ticket'));
        expect(lines, contains('CN'));
        expect(lines, contains('Group $extra'));
        expect(lines, isNot(contains('{value')));
        expect(lines, isNot(contains('.000')));
        final result = GiveawayResult(host, 100, event, {
          '@type': 'giveawayInfoCompleted',
          'is_winner': true,
          'won_star_count': 77,
        });
        expect(result.status(strings, {}), contains('77'));
      }
      expect(titles.length, AppLocalizations.supportedLocales.length);
    },
  );

  test(
    '500 Stars · five people and Premium are ordinary posts. No scroll-time eligibility query',
    () async {
      for (final premium in [true, false]) {
        final message = TDParse.message(post(rules(), premium: premium))!;
        expect(message.isService, isFalse);
        expect(message.isRepeatable, isTrue);
        final text = giveawayLines(
          message.serviceEvent!,
          english,
          (id) => '$id',
        ).join(' ');
        expect(text, contains(premium ? '3 months' : '500 Stars'));
        expect(text, contains('5 prizes'));
        expect(text, contains('CN'));
        expect(text, contains('Concert ticket'));
        expect(text, contains('$extra'));
        expect(text, isNot(contains('.000')));
      }
      expect(tg.requests, isEmpty);
      final r = await tg.session.inspect(TDParse.message(post(rules()))!);
      expect(r.eligible, isTrue);
      expect(r.requiredChats, [host, extra]);
      expect(tg.requests.single['message_id'], 100);
      final chat = await tg.session.chat(extra);
      expect(chat.canJoin && !chat.member && chat.approval, isTrue);
      expect(await tg.session.join(extra), isFalse);
    },
  );

  test(
    'created, deleted and hidden posts never send service IDs to getGiveawayInfo',
    () async {
      final message = post(rules());
      for (final type in [
        'messageGiveawayCreated',
        'messageGiveawayCompleted',
        'messageGiveawayPrizeStars',
      ]) {
        message['content'] = {
          '@type': type,
          'star_count': 100,
          'transaction_id': 'sensitive',
          'giveaway_message_id': 0,
          'boosted_chat_id': host,
        };
        final parsed = TDParse.message(message)!;
        expect(
          parsed.serviceEvent!.fields.containsKey('transaction_id'),
          isFalse,
        );
        await expectLater(
          tg.session.inspect(parsed),
          throwsA(isA<GiveawayUnavailable>()),
        );
      }
      expect(tg.requests, isEmpty);
      final ids = <int>[];
      final session = GiveawaySession(1, () => true, (q) async {
        if (q.type == 'getMessage') return post(rules());
        ids.add(q.integer('message_id')!);
        return {
          '@type': 'giveawayInfoCompleted',
          'winner_count': 5,
          'is_winner': false,
        };
      });
      message['id'] = 201;
      message['content'] = {
        '@type': 'messageGiveawayCompleted',
        'giveaway_message_id': 100,
        'winner_count': 5,
      };
      final result = await session.inspect(TDParse.message(message)!);
      expect(result.status(english, {}), 'You did not win');
      message['content'] = {
        '@type': 'messageGiveawayWinners',
        'boosted_chat_id': host,
        'giveaway_message_id': 100,
        'winner_user_ids': [42],
      };
      await session.inspect(TDParse.message(message)!);
      expect(ids, [100, 201]);
    },
  );

  test(
    'private source denial and wrong target never query eligibility',
    () async {
      final msg = TDParse.message({
        ...post(rules()),
        'id': 201,
        'content': {
          '@type': 'messageGiveawayCompleted',
          'giveaway_message_id': 100,
        },
      })!;
      for (final denied in [true, false]) {
        final session = GiveawaySession(1, () => true, (q) async {
          expect(q.type, 'getMessage');
          if (denied) {
            throw TdError({'code': 403, 'message': 'CHANNEL_PRIVATE'});
          }
          return {...post(rules()), 'chat_id': extra};
        });
        await expectLater(
          session.inspect(msg),
          throwsA(denied ? isA<TdError>() : isA<GiveawayUnavailable>()),
        );
      }
    },
  );

  test(
    'eligibility, pending draw, refunded, no winners and prizes stay distinct',
    () {
      final event = TDParse.message(post(rules()))!.serviceEvent!;
      GiveawayResult info(TdObject data) =>
          GiveawayResult(host, 100, event, data);
      final statuses = {
        'Eligible',
        'Participating',
        'AlreadyWasMember',
        'Administrator',
        'DisallowedCountry',
      };
      final labels = {
        for (final s in statuses)
          info({
            '@type': 'giveawayInfoOngoing',
            'status': {
              '@type': 'giveawayParticipantStatus$s',
              'chat_id': extra,
            },
          }).status(english, {}),
      };
      expect(labels, hasLength(5));
      expect(
        info({
          '@type': 'giveawayInfoOngoing',
          'is_ended': true,
        }).status(english, {}),
        'Selecting winners',
      );
      const won = {
        '@type': 'giveawayInfoCompleted',
        'is_winner': true,
        'won_star_count': 77,
      };
      expect(info(won).won, 77);
      expect(info({...won, 'was_refunded': true}).won, 0);
      expect(
        info({
          ...won,
          'is_winner': false,
          'winner_count': 0,
        }).status(english, {}),
        'No winners selected',
      );
      expect(info({...won, 'gift_code': 'example'}).code, 'example');
    },
  );

  test(
    'code eligibility comes from checked use date and account, never is_unclaimed',
    () {
      final gift = GiftParse.messageGiftInfo({
        '@type': 'messagePremiumGiftCode',
        'is_unclaimed': false,
        'is_from_giveaway': true,
        'code': 'example',
      })!;
      expect(gift.isFromGiveaway && !gift.isUnclaimed, isTrue);
      const valid = {
        '@type': 'premiumGiftCodeInfo',
        'user_id': 9,
        'use_date': 0,
      };
      expect(giftCodeStatus(valid, 9), GiftCodeStatus.available);
      expect(giftCodeStatus(valid, 7), GiftCodeStatus.otherAccount);
      expect(
        giftCodeStatus({...valid, 'use_date': 123}, 9),
        GiftCodeStatus.used,
      );
      expect(giftCodeStatus({}, 9), GiftCodeStatus.unavailable);
    },
  );

  test(
    'prepaid launch preserves int64, price-free payload, rules and reconciles both records',
    () async {
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog()).single;
      final conditions = rules();
      final order = await tg.admin.submit(
        offer,
        conditions,
        (_) async => fail('checkout'),
        visible: () => true,
      );
      final request = tg.requests.singleWhere(
        (r) => r.type == 'launchPrepaidGiveaway',
      );
      expect(request['giveaway_id'], prepaid);
      expect(request['parameters'], conditions);
      expect(request['star_count'], 500);
      expect(request['winner_count'], 5);
      expect(order.state, GiveawayState.published);
      expect(order.post, 100);
      expect(
        tg.admin.orders.single.data.toString(),
        isNot(contains('Concert ticket')),
      );
      expect(
        tg.requests.where((r) => r.type == 'getChatBoostStatus'),
        hasLength(3),
      );
    },
  );

  test(
    'direct Premium payment cannot relaunch, duplicate taps are rejected',
    () async {
      tg.channel = false;
      tg.demoted =
          true; // A supergroup administrator need not have posting rights.
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog(stars: false)).single;
      final conditions = rules();
      final start = Completer<void>(), confirm = Completer<bool>();
      var count = 0;
      Future<bool?> checkout(TdObject invoice) async {
        count++;
        expect(invoice.type, 'inputInvoiceTelegram');
        expect(
          invoice.obj('purpose')?.type,
          'telegramPaymentPurposePremiumGiveaway',
        );
        expect(invoice.obj('purpose')?.integer('month_count'), 3);
        start.complete();
        return confirm.future;
      }

      final first = tg.admin.submit(
        offer,
        conditions,
        checkout,
        visible: () => true,
      );
      await start.future;
      expect(tg.admin.orders.single.state, GiveawayState.verifying);
      await expectLater(
        tg.admin.submit(offer, conditions, checkout, visible: () => true),
        throwsStateError,
      );
      confirm.complete(true);
      expect((await first).state, GiveawayState.paid);
      tg.history.add(post(conditions, premium: true));
      await tg.admin.reconcile(tg.admin.orders.single);
      expect(tg.admin.orders.single.state, GiveawayState.published);
      await expectLater(
        tg.admin.submit(offer, conditions, checkout, visible: () => true),
        throwsA(isA<GiveawayUnavailable>()),
      );
      expect(count, 1);
      expect(
        tg.requests.any((r) => r.type == 'launchPrepaidGiveaway'),
        isFalse,
      );
    },
  );

  test(
    'Stars checkout separates price from pool and tracks cancellation, failure and unknown',
    () async {
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog(stars: true)).single;
      final conditions = rules();
      final invoice = offer.request(conditions).obj('purpose')!;
      expect(invoice.type, 'telegramPaymentPurposeStarGiveaway');
      expect(invoice['amount'], 1099);
      expect(invoice['star_count'], 500);
      expect(offer.each, 100);
      for (final state in [
        GiveawayState.canceled,
        GiveawayState.failed,
        GiveawayState.unknown,
      ]) {
        final order = await tg.admin.submit(offer, conditions, (_) async {
          if (state == GiveawayState.failed) {
            throw const GiveawayPaymentFailed();
          }
          return state == GiveawayState.canceled ? false : null;
        }, visible: () => true);
        expect(order.state, state);
      }
      expect(tg.admin.orders, hasLength(3));
      await expectLater(
        tg.admin.submit(
          offer,
          conditions,
          (_) async => fail('repeated checkout'),
          visible: () => true,
        ),
        throwsA(isA<GiveawayUnavailable>()),
      );
    },
  );

  test(
    'overlapping short pages resume after restart without a second launch',
    () async {
      tg.timeout = true;
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog()).single;
      final conditions = rules();
      final order = await tg.admin.submit(
        offer,
        conditions,
        (_) async => fail('unexpected checkout'),
        visible: () => true,
      );
      // Each page repeats its boundary. Matching evidence is on the sixth page.
      for (var i = 0; i < 5; i++) {
        tg.pages[i == 0 ? 0 : 110 - i] = [
          {'id': 110 - i},
          {'id': 109 - i},
        ];
      }
      tg.pages[105] = [
        {'id': 105},
        post(conditions),
      ];
      await tg.admin.reconcile(order);
      expect(tg.admin.orders.single.cursor, 105);
      expect(tg.admin.orders.single.unresolved, isTrue);
      final reopened = GiveawayAdmin(tg.session, host, direct: false);
      await reopened.initialize();
      await reopened.reconcile(reopened.orders.single);
      expect(reopened.orders.single.state, GiveawayState.published);
      expect(reopened.orders.single.post, 100);
      expect(
        tg.requests.where((r) => r.type == 'launchPrepaidGiveaway'),
        hasLength(1),
      );
    },
  );

  test(
    'prepaid timeout stays locked after restart until matching post is found',
    () async {
      tg.timeout = true;
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog()).single;
      final conditions = rules();
      final order = await tg.admin.submit(
        offer,
        conditions,
        (_) async => false,
        visible: () => true,
      );
      expect(order.state, GiveawayState.unknown);
      final restored = GiveawayAdmin(tg.session, host, direct: false);
      await restored.initialize();
      expect(restored.orders.single.unresolved, isTrue);
      tg.history.add(post({...conditions, 'only_new_members': false}));
      await restored.reconcile(order);
      expect(restored.orders.single.unresolved, isTrue);
      tg.history.add(post(conditions));
      await restored.reconcile(order);
      expect(restored.orders.single.state, GiveawayState.published);
      expect(
        tg.requests.where((r) => r.type == 'launchPrepaidGiveaway'),
        hasLength(1),
      );
    },
  );

  test(
    'demotion, store distribution, disabled config and switching account block checkout',
    () async {
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog(stars: true)).single;
      Future<GiveawayOrder> run() => tg.admin.submit(
        offer,
        rules(),
        (_) async => fail('unexpected checkout'),
        visible: () => true,
      );
      tg.demoted = true;
      await expectLater(run(), throwsA(isA<GiveawayPermissionError>()));
      tg.demoted = false;
      tg.enabled = false;
      await expectLater(run(), throwsA(isA<GiveawayUnavailable>()));
      tg.enabled = true;
      expect(
        (await GiveawayAdmin(
          tg.session,
          host,
          direct: false,
        ).purchaseAccess()).premium,
        isFalse,
      );
      tg.active = false;
      await expectLater(run(), throwsStateError);
      expect(tg.admin.orders, isEmpty);
      expect(() => rules(country: 'FT'), throwsFormatException);
    },
  );

  testWidgets('channel launch and post have separate actions at narrow width', (
    tester,
  ) async {
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    var longPressed = false;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: ListView(
                children: [
                  ServiceMessageRow(
                    message: TDParse.message({
                      ...post(rules()),
                      'content': {
                        '@type': 'messageGiveawayCreated',
                        'star_count': 500,
                      },
                    })!,
                  ),
                  ServiceMessageRow(
                    message: TDParse.message(post(rules()))!,
                    chatTitle: 'Test host',
                    isChannel: true,
                    onLongPress: (_) => longPressed = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Check eligibility and results'), findsOneWidget);
    expect(find.byIcon(Icons.redeem_rounded), findsOneWidget);
    expect(
      find.widgetWithText(NavoGlassButton, 'Check eligibility and results'),
      findsOneWidget,
    );
    expect(find.text('View details'), findsNothing);
    expect(find.text('Pool of 500 Stars'), findsNWidgets(2));
    await tester.longPress(find.text('5 prizes'));
    expect(longPressed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'large text in a narrow dark group keeps all restrictions and the action',
    (tester) async {
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(
              brightness: Brightness.dark,
              extensions: [AppColors.dark],
            ),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: Scaffold(
                body: SizedBox(
                  width: 280,
                  child: ListView(
                    children: [
                      ServiceMessageRow(
                        message: TDParse.message(post(rules(), premium: true))!,
                        chatTitle: 'A group with a long name',
                        isChannel: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('3 months'), findsOneWidget);
      expect(find.textContaining('CN'), findsOneWidget);
      expect(find.textContaining('Concert ticket'), findsOneWidget);
      expect(find.textContaining('$extra'), findsOneWidget);
      final button = find.widgetWithText(
        NavoGlassButton,
        'Check eligibility and results',
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manual join pending remains distinct and triggers a fresh status check',
    (tester) async {
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: GiveawayView(
              message: TDParse.message(post(rules()))!,
              chatTitle: 'Test host',
              session: tg.session,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Not joined'), findsNWidgets(2));
      await tester.ensureVisible(find.text('Request').first);
      await tester.tap(find.text('Request').first);
      await tester.pump();
      await tester.pump();
      expect(find.text('Request pending'), findsOneWidget);
      expect(
        tg.requests.where((r) => r.type == 'getGiveawayInfo'),
        hasLength(2),
      );
    },
  );

  test(
    'Stars history matches the account, original chat, post and non-refunded amount',
    () async {
      TdObject deposit(int chat, int id, bool refund) => {
        '@type': 'starTransaction',
        'date': 123,
        'is_refund': refund,
        'star_amount': {'@type': 'starAmount', 'star_count': 77},
        'type': {
          '@type': 'starTransactionTypeGiveawayDeposit',
          'chat_id': chat,
          'giveaway_message_id': id,
        },
      };
      final service = GiveawaySession(1, () => true, (q) async {
        if (q.type == 'getMe') return {'id': 12};
        expect(q.type, 'getStarTransactions');
        expect(q.obj('owner_id')?.int64('user_id'), 12);
        return {
          'transactions': [
            deposit(host, 100, false),
            deposit(extra, 100, false),
            deposit(host, 101, false),
            deposit(host, 100, true),
          ],
          'next_offset': 'next',
        };
      });
      final result = await service.deposits(host, 100, '');
      expect(result.next, 'next');
      expect(
        result.deposits.single.obj('star_amount')?.int64('star_count'),
        77,
      );
    },
  );

  test(
    'one publication cannot resolve two orders or turn unknown payment into paid',
    () async {
      await tg.admin.initialize();
      final paid = (await tg.admin.catalog(stars: true)).single;
      final credit = (await tg.admin.catalog()).single;
      final params = rules();
      final order = await tg.admin.submit(
        paid,
        params,
        (_) async => null,
        visible: () => true,
      );
      expect(order.state, GiveawayState.unknown);
      await expectLater(
        tg.admin.submit(
          credit,
          params,
          (_) async => fail('checkout'),
          visible: () => true,
        ),
        throwsA(isA<GiveawayUnavailable>()),
      );
      expect(
        tg.requests.where((q) => q.type == 'launchPrepaidGiveaway'),
        isEmpty,
      );
      tg.history.add(post(params));
      await tg.admin.reconcile(order);
      final found = tg.admin.orders.single;
      expect(found.post, 100);
      expect(found.paymentState, GiveawayState.unknown);
      expect(found.paymentUnconfirmed, isTrue);
      expect(found.state, GiveawayState.unknown);
      expect(found.blocks(credit, params), isTrue);
      // Simulate duplicate unresolved entries written by an older build.
      final prefs = await SharedPreferences.getInstance();
      const key = 'navo.giveaway.v1.9.$host';
      final old = GiveawayOrder({
        ...order.data,
        'id': 98765,
        'prepaid': prepaid,
      });
      await prefs.setStringList(key, [
        ...prefs.getStringList(key)!,
        jsonEncode(old.data),
      ]);
      tg.consumed = true;
      await tg.admin.reconcile(old);
      expect(tg.admin.orders.where((o) => o.post == 100), hasLength(1));
      expect(
        tg.admin.orders.singleWhere((o) => o.prepaid == prepaid).unresolved,
        isTrue,
      );
      tg.history.insert(0, {...post(params), 'id': 101});
      await tg.admin.reconcile(old);
      expect(
        tg.admin.orders.singleWhere((o) => o.prepaid == prepaid).post,
        101,
      );
    },
  );

  test(
    'manual verification resumes at page six after reopening the admin page',
    () async {
      final params = rules();
      var paid = false;
      final requests = <int>[];
      final session = GiveawaySession(42, () => true, (q) async {
        if (q.type != 'getChatHistory' || !paid) return tg.answer(q);
        final cursor = q.int64('from_message_id')!;
        requests.add(cursor);
        final id = cursor == 0 ? 105 : cursor - 1;
        return {
          '@type': 'messages',
          'messages': [
            if (id > 100)
              {
                'id': id,
                'chat_id': host,
                'content': {'@type': 'messageText'},
              }
            else
              post(params),
          ],
        };
      });
      final admin = GiveawayAdmin(session, host, direct: true);
      await admin.initialize();
      final offer = (await admin.catalog(stars: true)).single;
      final result = await admin.submit(offer, params, (_) async {
        paid = true;
        return true;
      }, visible: () => true);
      expect(result.state, GiveawayState.paid);
      expect(result.cursor, 101);
      expect(requests, [0, 105, 104, 103, 102]);
      final reopened = GiveawayAdmin(session, host, direct: true);
      await reopened.initialize();
      await reopened.reconcile(reopened.orders.single);
      expect(requests.last, 101);
      expect(reopened.orders.single.post, 100);
      expect(reopened.orders.single.cursor, 0);
      expect(reopened.orders.single.paymentState, GiveawayState.paid);
      expect(reopened.orders.single.state, GiveawayState.published);
    },
  );

  test(
    'boost entry requires the originating active account before opening',
    () {
      final client = TdClient.forTesting(
        clients: {0: 42, 1: 99},
        query: (_, _) async => fail('no reads'),
      );
      final initial = GiveawaySession.capture(client);
      expect(initial.canOpen(42), isTrue);
      client.activateForTesting(1);
      expect(initial.canOpen(42), isFalse);
      final replacement = GiveawaySession.capture(client);
      expect(replacement.canOpen(42), isFalse);
      expect(replacement.canOpen(99), isTrue);
    },
  );

  test(
    'explicit Stars purchase block preserves Premium offers and prepaid rights',
    () async {
      await tg.admin.initialize();
      final offer = (await tg.admin.catalog(stars: true)).single;
      tg.starsBlocked = true;
      final access = await tg.admin.purchaseAccess();
      expect(access.stars, isFalse);
      expect(access.premium, isTrue);
      await expectLater(
        tg.admin.submit(
          offer,
          rules(),
          (_) async => fail('checkout'),
          visible: () => true,
        ),
        throwsA(isA<GiveawayUnavailable>()),
      );
      final credit = (await tg.admin.catalog()).single;
      final result = await tg.admin.submit(
        credit,
        rules(),
        (_) async => fail('checkout'),
        visible: () => true,
      );
      expect(result.state, GiveawayState.published);
    },
  );

  testWidgets(
    'Stars DM without original ID verifies a delayed exact credit after explicit refresh',
    (tester) async {
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final message = TDParse.message({
        '@type': 'message',
        'id': 321,
        'chat_id': 777000,
        'date': 123,
        'content': {
          '@type': 'messageGiveawayPrizeStars',
          'star_count': 77,
          'boosted_chat_id': host,
          'giveaway_message_id': 0,
          'transaction_id': 'credit-for-owner',
        },
      })!;
      final event = message.serviceEvent!;
      expect(event.fields.toString(), isNot(contains('credit-for-owner')));
      TdObject row(String id, int chat, bool refund) => {
        '@type': 'starTransaction',
        'id': id,
        'date': 123,
        'star_amount': {'star_count': 77},
        'is_refund': refund,
        'type': {
          '@type': 'starTransactionTypeGiveawayDeposit',
          'chat_id': chat,
          'giveaway_message_id': 0,
        },
      };
      final offsets = <String>[];
      final session = GiveawaySession(42, () => true, (q) async {
        if (q.type == 'getMe') return {'id': 9};
        expect(q.type, 'getStarTransactions');
        offsets.add(q.str('offset')!);
        return {
          '@type': 'starTransactions',
          'next_offset': '',
          'transactions': [
            row('unrelated', host, false),
            row('credit-for-owner', extra, false),
            row('credit-for-owner', host, true),
            if (offsets.length > 1) row('credit-for-owner', host, false),
          ],
        };
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: GiveawayView(
              message: message,
              chatTitle: 'DM',
              session: session,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Check transactions'));
      await tester.pump();
      expect(find.textContaining('No matching deposit'), findsOneWidget);
      await tester.tap(find.text('Check again'));
      await tester.pump();
      await tester.pump();
      expect(offsets, ['', '']);
      expect(find.textContaining('+77 Stars'), findsOneWidget);
      expect(find.textContaining('credit-for-owner'), findsNothing);
      final result = await session.deposits(host, 0, '', prize: event);
      expect(result.deposits.single.containsKey('id'), isFalse);
      await expectLater(
        session.deposits(host, 0, ''),
        throwsA(isA<GiveawayUnavailable>()),
      );
    },
  );
}
