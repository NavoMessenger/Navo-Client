import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/gift/gift_purchase_offer.dart';
import 'package:navo/gift/gift_purchase_offer_card.dart';
import 'package:navo/gift/gift_purchase_offer_sheet.dart';
import 'package:navo/tdlib/service_message_event.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> content({
  String state = 'Pending',
  int? expiration,
  bool ton = false,
}) => {
  '@type': 'messageUpgradedGiftPurchaseOffer',
  'gift': {'title': 'Pool Float', 'name': 'PoolFloat-174431', 'number': 174431},
  'state': {'@type': 'giftPurchaseOfferState$state'},
  'price': ton
      ? {'@type': 'giftResalePriceTon', 'toncoin_cent_count': 725}
      : {'@type': 'giftResalePriceStar', 'star_count': 500},
  'expiration_date':
      expiration ?? DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400,
};
ServiceMessageEvent event(Map<String, dynamic> data) =>
    ServiceMessageEvent.fromJson(data, {
      '@type': 'messageSenderUser',
      'user_id': 9,
    });

Future<void> host(WidgetTester tester, Widget child) async {
  SharedPreferences.setMockInitialValues({});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => Intl.defaultLocale = 'en');
  tearDown(() => Intl.defaultLocale = null);

  test(
    'offer parser preserves price type, gift and state but no arbitrary payload',
    () {
      final data = content(ton: true);
      data['invoice_payload'] = 'private';
      final parsed = event(data);
      final offer = GiftPurchaseOffer(parsed);
      expect(offer.title, 'Pool Float #174431');
      expect(offer.price!.label, 'TON 7.25');
      expect(offer.price!.toJson(), data['price']);
      expect(offer.pending(DateTime.now()), isTrue);
      expect(parsed.fields.containsKey('invoice_payload'), isFalse);
    },
  );
  test(
    'integer prices reject zero, fractional Stars and over-precision TON',
    () {
      for (final text in ['0', '-1', 'NaN', '1.2', '1e3', '9007199254740992']) {
        expect(GiftOfferPrice.fromInput(text, ton: false), isNull);
      }
      expect(GiftOfferPrice.fromInput('1.999', ton: true), isNull);
      expect(GiftOfferPrice.fromInput('7.05', ton: true)!.amount, 705);
      expect(GiftOfferPrice.fromInput('500', ton: false)!.amount, 500);
    },
  );
  test('unknown state, missing price and expired offers fail closed', () {
    expect(
      GiftPurchaseOffer(
        event(content(state: 'Unknown')),
      ).pending(DateTime.now()),
      isFalse,
    );
    final missing = content()..remove('price');
    expect(GiftPurchaseOffer(event(missing)).pending(DateTime.now()), isFalse);
    expect(
      GiftPurchaseOffer(event(content(expiration: 1))).pending(DateTime.now()),
      isFalse,
    );
    expect(
      GiftPurchaseOffer(
        event(content(state: 'Accepted', expiration: 1)),
      ).expired(DateTime.now()),
      isFalse,
    );
  });
  test('processing uses message id and an explicit accept boolean', () async {
    final requests = <Map<String, dynamic>>[];
    final service = GiftOfferService((request) async {
      requests.add(request);
      return {'@type': 'ok'};
    });
    await service.resolve(123, accept: true);
    await service.resolve(123, accept: false);
    expect(requests, [
      {'@type': 'processGiftPurchaseOffer', 'message_id': 123, 'accept': true},
      {'@type': 'processGiftPurchaseOffer', 'message_id': 123, 'accept': false},
    ]);
  });
  test(
    'send keeps TON cents, exact duration, owner and additional Stars fee',
    () async {
      Map<String, dynamic>? request;
      final service = GiftOfferService((r) async {
        request = r;
        return {'@type': 'ok'};
      });
      await service.send(
        owner: {'@type': 'messageSenderUser', 'user_id': 9},
        name: 'PoolFloat-174431',
        price: const GiftOfferPrice(725, ton: true),
        duration: 129600,
        paidStars: 3,
      );
      expect(request!['price'], {
        '@type': 'giftResalePriceTon',
        'toncoin_cent_count': 725,
      });
      expect(request!['duration'], 129600);
      expect(request!['paid_message_star_count'], 3);
      await expectLater(
        service.send(
          owner: {},
          name: 'x',
          price: const GiftOfferPrice(1),
          duration: 60,
          paidStars: 0,
        ),
        throwsArgumentError,
      );
    },
  );
  test('earnings use TDLib seller share, not the complement', () async {
    final service = GiftOfferService(
      (r) async => {'@type': 'optionValueInteger', 'value': 800},
    );
    expect(
      const GiftOfferPrice(
        500,
      ).proceedsLabel(await service.earnings(const GiftOfferPrice(500))),
      '★ 400',
    );
    expect(const GiftOfferPrice(700, ton: true).proceedsLabel(900), 'TON 6.3');
  });

  for (final state in ['Accepted', 'Rejected', 'Expired', 'Outgoing']) {
    testWidgets('$state offers cannot be accepted or rejected', (tester) async {
      final data = content(
        state: ['Expired', 'Outgoing'].contains(state) ? 'Pending' : state,
        expiration: state == 'Expired' ? 1 : null,
      );
      await host(
        tester,
        GiftPurchaseOfferCard(
          message: ChatMessage(
            id: 123,
            chatId: 1,
            date: 1,
            text: '',
            isOutgoing: state == 'Outgoing',
          ),
          event: event(data),
          actor: 'Alice',
          query: (_) async => throw StateError('No requests allowed'),
        ),
      );
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Reject'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final accept in [true, false]) {
    testWidgets(
      '${accept ? 'accept' : 'reject'} waits for confirmation and submits once',
      (tester) async {
        final requests = <Map<String, dynamic>>[];
        final completed = Completer<Map<String, dynamic>>();
        await host(
          tester,
          GiftPurchaseOfferCard(
            message: ChatMessage(
              id: 123,
              chatId: 1,
              date: 1,
              text: '',
              isOutgoing: false,
            ),
            event: event(content()),
            actor: 'Alice',
            query: (r) async {
              requests.add(r);
              if (r['@type'] == 'getOption') {
                return {'@type': 'optionValueInteger', 'value': 800};
              }
              if (r['@type'] == 'getMessage') return {'content': content()};
              return completed.future;
            },
          ),
        );
        await tester.tap(find.text(accept ? 'Accept' : 'Reject'));
        await flush(tester);
        expect(
          requests.where((r) => r['@type'] == 'processGiftPurchaseOffer'),
          isEmpty,
        );
        expect(
          find.textContaining(
            accept
                ? 'After fees, you receive ★ 400'
                : 'Reject the purchase offer from Alice',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(accept ? 'Sell for ★ 500' : 'Reject').last);
        await flush(tester);
        expect(
          requests.where((r) => r['@type'] == 'processGiftPurchaseOffer'),
          hasLength(1),
        );
        expect(requests.last['accept'], accept);
        completed.complete({'@type': 'ok'});
        await flush(tester);
        expect(find.text('Accept'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test('valuation compares both currencies in USD cents', () async {
    final star = content()..['gift']['value_usd_amount'] = 1000;
    final ton = content(ton: true)..['gift']['value_usd_amount'] = 1500;
    final service = GiftOfferService(
      (r) async => {
        '@type': 'optionValueInteger',
        'value': r['name'] == 'million_toncoin_to_usd_rate' ? 3000000 : 1410,
      },
    );
    expect(await service.comparison(GiftPurchaseOffer(event(star))), -30);
    expect(await service.comparison(GiftPurchaseOffer(event(ton))), 45);
  });

  for (final race in [true, false]) {
    testWidgets(
      race
          ? 'a decision on another client prevents processing'
          : 'failed processing does not mark an offer accepted',
      (tester) async {
        final requests = <Map<String, dynamic>>[];
        await host(
          tester,
          GiftPurchaseOfferCard(
            message: ChatMessage(
              id: 123,
              chatId: 1,
              date: 1,
              text: '',
              isOutgoing: false,
            ),
            event: event(content()),
            actor: 'Alice',
            query: (r) async {
              requests.add(r);
              if (r['@type'] == 'getOption') {
                return {'@type': 'optionValueInteger', 'value': 800};
              }
              if (r['@type'] == 'getMessage') {
                return {
                  'content': content(state: race ? 'Accepted' : 'Pending'),
                };
              }
              throw StateError('NETWORK_FAILURE');
            },
          ),
        );
        await tester.tap(find.text('Accept'));
        await flush(tester);
        await tester.tap(find.text('Sell for ★ 500'));
        await flush(tester);
        expect(
          requests.where((r) => r['@type'] == 'processGiftPurchaseOffer'),
          hasLength(race ? 0 : 1),
        );
        expect(
          find.text('Offer accepted.'),
          race ? findsOneWidget : findsNothing,
        );
        expect(find.text('Accept'), race ? findsNothing : findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('gift offer actions fit a narrow screen with enlarged text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await host(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: GiftPurchaseOfferCard(
          message: ChatMessage(
            id: 123,
            chatId: 1,
            date: 1,
            text: '',
            isOutgoing: false,
          ),
          event: event(content()),
          actor: 'Alice',
          query: (_) async => {},
        ),
      ),
    );
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final expired in [false, true]) {
    testWidgets('rejection event renders its terminal result ($expired)', (
      tester,
    ) async {
      final data = content()
        ..['@type'] = 'messageUpgradedGiftPurchaseOfferRejected'
        ..['was_expired'] = expired;
      await host(
        tester,
        GiftPurchaseOfferCard(
          message: ChatMessage(
            id: 123,
            chatId: 1,
            date: 1,
            text: '',
            isOutgoing: false,
          ),
          event: event(data),
          actor: 'Alice',
          query: (_) async => {},
        ),
      );
      expect(
        find.textContaining(expired ? 'has expired.' : 'was rejected.'),
        findsOneWidget,
      );
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Reject'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('cancel acceptance sends no processing request', (tester) async {
    final requests = <Map<String, dynamic>>[];
    await host(
      tester,
      GiftPurchaseOfferCard(
        message: ChatMessage(
          id: 123,
          chatId: 1,
          date: 1,
          text: '',
          isOutgoing: false,
        ),
        event: event(content()),
        actor: 'Alice',
        query: (r) async {
          requests.add(r);
          return {'@type': 'optionValueInteger', 'value': 800};
        },
      ),
    );
    await tester.tap(find.text('Accept'));
    await flush(tester);
    await tester.tap(find.text('Cancel'));
    await flush(tester);
    expect(
      requests.where((r) => r['@type'] == 'processGiftPurchaseOffer'),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('send form shows additional message fee before payment', (
    tester,
  ) async {
    final requests = <Map<String, dynamic>>[];
    final gift = <String, dynamic>{
      'title': 'Pool Float',
      'name': 'PoolFloat-174431',
      'number': 174431,
      'can_send_purchase_offer': true,
      'owner_id': {'@type': 'messageSenderUser', 'user_id': 9},
    };
    await host(
      tester,
      GiftPurchaseOfferSheet(
        gift: gift,
        ownerName: 'Alice',
        query: (r) async {
          requests.add(r);
          switch (r['@type']) {
            case 'getUpgradedGift':
              return gift;
            case 'getOption':
              return {'@type': 'optionValueInteger', 'value': 100000};
            case 'getUserFullInfo':
              return {'outgoing_paid_message_star_count': 3};
            default:
              return {'@type': 'ok'};
          }
        },
      ),
    );
    await tester.enterText(find.byType(TextFormField), '500');
    await tester.tap(find.text('Offer to Buy').last);
    await flush(tester);
    expect(find.textContaining('Additional message fee: ★ 3'), findsOneWidget);
    expect(find.text('Pay ★ 503'), findsOneWidget);
    expect(
      requests.where((r) => r['@type'] == 'sendGiftPurchaseOffer'),
      isEmpty,
    );
    await tester.tap(find.text('Cancel'));
    await flush(tester);
    expect(
      requests.where((r) => r['@type'] == 'sendGiftPurchaseOffer'),
      isEmpty,
    );
    await tester.tap(find.text('Offer to Buy').last);
    await flush(tester);
    await tester.tap(find.text('Pay ★ 503'));
    await flush(tester);
    final sends = requests
        .where((r) => r['@type'] == 'sendGiftPurchaseOffer')
        .toList();
    expect(sends, hasLength(1));
    expect(sends.single['price'], {
      '@type': 'giftResalePriceStar',
      'star_count': 500,
    });
    expect(sends.single['paid_message_star_count'], 3);
    expect(sends.single['duration'], 86400);
    await tester.pumpWidget(const SizedBox());
  });
}
