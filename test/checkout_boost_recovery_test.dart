import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/boost/boost_models.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/miniapp/mini_app_operations.dart';
import 'package:navo/miniapp/telegram_invoice_checkout.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const slug = {'@type': 'inputInvoiceName', 'name': 'product'};
  for (final preflight in [true, false]) {
    test('password timeout before submit = $preflight', () async {
      final events = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 5},
        query: (q, id) async {
          events.add(q.type!);
          return switch (q.type) {
            'getPaymentForm' => {
              'id': '1',
              'seller_bot_user_id': 6,
              'type': {
                '@type': 'paymentFormTypeRegular',
                'saved_credentials': [
                  {'id': 'saved'},
                ],
              },
            },
            'getUser' => {'first_name': 'seller'},
            'getTemporaryPasswordState' => {'has_password': false},
            'createTemporaryPassword' when !preflight => {'has_password': true},
            'createTemporaryPassword' ||
            'sendPaymentForm' => throw TimeoutException('timeout'),
            _ => fail(q.type!),
          };
        },
      );
      final op = MiniAppOperations.checkout(
        client,
        5,
        () => true,
        slug,
        beforeSubmit: () async => events.add('marker'),
      );
      await op.call('invoice', {'slug': 'product'});
      final pay = await op.call('pay', {
        'slug': 'product',
        'id': '1',
        'password': 'demo',
        'credentials': {
          '@type': 'inputCredentialsSaved',
          'saved_credentials_id': 'saved',
        },
      });
      expect(pay['status'], preflight ? 'failed' : 'pending');
      expect(events.skip(3), [
        'createTemporaryPassword',
        if (!preflight) ...['marker', 'sendPaymentForm'],
      ]);
    });
  }

  testWidgets('inactive transcript and recycled slot cannot fetch an invoice', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final ctx = tester.element(find.byType(Scaffold));
    final calls = <int>[];
    final client = TdClient.forTesting(
      clients: {0: 5, 1: 8},
      query: (q, id) async {
        calls.add(id);
        return {};
      },
    );
    client.activateForTesting(1);
    for (final original in [5, 7]) {
      await openMessageInvoice(ctx, 12, 15, clientId: original, td: client);
    }
    expect(calls, isEmpty);
  });

  testWidgets('only a matching message receipt clears a pending charge', (
    tester,
  ) async {
    final key = invoiceJournalKey(9, {
      '@type': 'inputInvoiceMessage',
      'chat_id': 12,
      'message_id': 15,
    });
    SharedPreferences.setMockInitialValues({key: 'pending'});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final ctx = tester.element(find.byType(Scaffold));
    var receipt = 0;
    final calls = <String>[];
    final client = TdClient.forTesting(
      clients: {0: 5},
      query: (q, id) async {
        calls.add(q.type!);
        return switch (q.type) {
          'getMe' => {'id': 9},
          'getMessage' => {
            'chat_id': 12,
            'id': 15,
            'content': {
              '@type': 'messageInvoice',
              'receipt_message_id': receipt,
            },
          },
          'getPaymentReceipt'
              when q['chat_id'] == 12 && q['message_id'] == 16 =>
            {
              '@type': 'paymentReceipt',
              'date': 1111,
              'type': {
                '@type': 'paymentReceiptTypeStars',
                'star_count': 10,
                'transaction_id': 'confirmed',
              },
            },
          _ => fail(q.type!),
        };
      },
    );
    Future<void> read() =>
        openMessageInvoice(ctx, 12, 15, clientId: 5, td: client);
    await read();
    expect(prefs.getString(key), 'pending');
    receipt = 16;
    final opened = read();
    await tester.pumpAndSettle();
    expect(prefs.getString(key), 'paid');
    expect(find.textContaining('confirmed'), findsOneWidget);
    // getMe may be returned from TdClient's per-account read cache.
    expect(calls.where((name) => name != 'getMe'), [
      'getMessage',
      'getMessage',
      'getPaymentReceipt',
    ]);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    await opened;
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an interrupted transaction review cannot open a new checkout', (
    tester,
  ) async {
    final key = invoiceJournalKey(9, slug);
    SharedPreferences.setMockInitialValues({key: 'pending'});
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final ctx = tester.element(find.byType(Scaffold));
    final calls = <String>[];
    final client = TdClient.forTesting(
      clients: {0: 5},
      query: (q, id) async {
        calls.add(q.type!);
        return switch (q.type) {
          'getMe' => {'id': 9},
          'getPaymentForm' => {'seller_bot_user_id': 6},
          'getChatHistory' => throw TimeoutException('offline'),
          _ => fail(q.type!),
        };
      },
    );
    final review = openTelegramInvoiceCheckout(
      ctx,
      inputInvoice: slug,
      clientId: 5,
      td: client,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AppStrings.t(AppStringKeys.invoiceReviewTransactions)),
    );
    await tester.pumpAndSettle();
    expect(await review, isNull);
    expect(calls, ['getMe', 'getPaymentForm', 'getChatHistory']);
    expect(
      find.text(AppStrings.t(AppStringKeys.invoiceSeparateOrder)),
      findsNothing,
    );
    expect((await SharedPreferences.getInstance()).getString(key), 'pending');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'pending slug requires transaction review, a separate order and a fresh checkout',
    (tester) async {
      final key = invoiceJournalKey(9, slug);
      SharedPreferences.setMockInitialValues({key: 'pending'});
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final ctx = tester.element(find.byType(Scaffold));
      final calls = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 5},
        query: (q, id) async {
          calls.add(q.type!);
          return switch (q.type) {
            'getMe' => {'id': 9},
            'getPaymentForm' => {'seller_bot_user_id': 6},
            'getChatHistory' => {
              '@type': 'messages',
              'messages': [
                {
                  'chat_id': 6,
                  'id': 2,
                  'date': 1111,
                  'content': {
                    '@type': 'messagePaymentSuccessful',
                    'invoice_name': 'product',
                    'currency': 'USD',
                    'total_amount': 300,
                  },
                },
              ],
            },
            'getUser' => {'first_name': 'seller'},
            _ => fail(q.type!),
          };
        },
      );
      Future<bool?> open() => openTelegramInvoiceCheckout(
        ctx,
        inputInvoice: slug,
        clientId: 5,
        td: client,
      );
      final review = open();
      await tester.pumpAndSettle();
      expect(await open(), false);
      expect(calls, ['getMe']);
      await tester.tap(
        find.text(AppStrings.t(AppStringKeys.invoiceReviewTransactions)),
      );
      await tester.pumpAndSettle();
      expect(calls, ['getMe', 'getPaymentForm', 'getChatHistory']);
      expect(find.textContaining('USD 3.00'), findsOneWidget);
      await tester.tap(
        find.text(AppStrings.t(AppStringKeys.invoiceSeparateOrder)),
      );
      await tester.pumpAndSettle();
      // Malformed fresh form fails preflight, retaining the first pending charge.
      expect(await review, false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(key), 'pending');
      expect(calls.where((c) => c == 'getPaymentForm'), hasLength(2));
      expect(calls, isNot(contains('sendPaymentForm')));
      await tester.pump(const Duration(seconds: 5));
    },
  );

  test(
    'review never manufactures evidence for Stars or gifts, and rejects giveaways',
    () async {
      for (final purpose in ['Stars', 'PremiumGift', 'StarGiveaway']) {
        final data = {
          '@type': 'inputInvoiceTelegram',
          'purpose': {'@type': 'telegramPaymentPurpose$purpose', 'user_id': 6},
        };
        final rows = recentInvoiceTransactions(
          account: 9,
          invoice: data,
          query: (q) async {
            if (purpose == 'Stars') {
              expect(q.type, 'getStarTransactions');
              expect(q.obj('owner_id')?['user_id'], 9);
              return {
                '@type': 'starTransactions',
                'transactions': [
                  {
                    'id': 'recent',
                    'date': 1000,
                    'is_refund': false,
                    'star_amount': {'star_count': 100},
                  },
                ],
              };
            }
            expect(q.type, 'getChatHistory');
            expect(q['chat_id'], 6);
            return {'@type': 'messages', 'messages': []};
          },
        );
        if (purpose == 'StarGiveaway') {
          await expectLater(rows, throwsFormatException);
        } else {
          expect(await rows, purpose == 'Stars' ? hasLength(1) : isEmpty);
        }
      }
    },
  );

  test(
    'live broadcast and topic updates preserve member restrictions and boosts',
    () {
      final vm = ChatViewModel(
        chatId: -1001,
        title: 'Peer',
        markReadOnOpen: false,
      );
      addTearDown(vm.dispose);
      vm.applyChatHeaderForTesting({
        'id': -1001,
        'title': 'Peer',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 1,
          'is_channel': false,
        },
        'permissions': {
          for (final k in [
            'basic_messages',
            'audios',
            'documents',
            'photos',
            'videos',
            'video_notes',
            'voice_notes',
            'polls',
            'other_messages',
          ])
            'can_send_$k': false,
        },
      });
      void group(TdObject change) => vm.applyConversationUpdateForTesting({
        '@type': 'updateSupergroup',
        'supergroup': {'id': 1, ...change},
      });
      void topics() => vm.applyConversationUpdateForTesting({
        '@type': 'updateChatViewAsTopics',
        'chat_id': -1001,
        'view_as_topics': false,
      });
      group({
        'status': {'@type': 'chatMemberStatusMember'},
      });
      expect(vm.canSendAnyMessages, false);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateSupergroupFullInfo',
        'supergroup_id': 1,
        'supergroup_full_info': {
          'unrestrict_boost_count': 2,
          'my_boost_count': 2,
        },
      });
      topics();
      expect(vm.canSendBasicMessages, true);
      group({'is_broadcast_group': true});
      topics();
      expect(vm.canSendAnyMessages, false);
      group({'is_broadcast_group': false});
      expect(vm.canSendAnyMessages, true);
      group({
        'status': {'@type': 'chatMemberStatusBanned'},
      });
      topics();
      expect(vm.canSendAnyMessages, false);
    },
  );

  test(
    'slot ownership changes on another device, including through confirmation',
    () async {
      for (final scenario in [
        'free',
        'moved',
        'changedInDialog',
        'transfer',
        'targetChanged',
      ]) {
        final events = <String>[];
        final original = ['changedInDialog', 'transfer'].contains(scenario)
            ? -3
            : 0;
        var owner = scenario == 'moved' ? -4 : original;
        TdObject slot(int chat) => {
          'slot_id': 1,
          'currently_boosted_chat_id': chat,
          'expiration_date': 4102444800,
          'cooldown_until_date': 0,
        };
        final result = await submitVerifiedBoost(
          chatId: -2,
          slotIds: [1],
          displayed: [BoostSlot.fromJson(slot(original))],
          applied: [],
          current: () => true,
          confirmTransfer: () async {
            events.add('confirm');
            if (scenario == 'changedInDialog') owner = -4;
            return true;
          },
          query: (q) async {
            events.add(q.type!);
            return switch (q.type) {
              'getChatBoostStatus' => {
                '@type': 'chatBoostStatus',
                'applied_slot_ids': [if (scenario == 'targetChanged') 2],
              },
              'getAvailableChatBoostSlots' => {
                '@type': 'chatBoostSlots',
                'slots': [slot(owner)],
              },
              'boostChat' => {
                '@type': 'chatBoostSlots',
                'slots': [slot(-2)],
              },
              _ => fail(q.type!),
            };
          },
        );
        final allowed = ['free', 'transfer'].contains(scenario);
        expect(result != null, allowed, reason: scenario);
        expect(events.contains('boostChat'), allowed);
        if (original != 0) {
          expect(
            events.where((e) => e == 'getAvailableChatBoostSlots'),
            hasLength(2),
          );
          expect(events, contains('confirm'));
        }
      }
    },
  );
}
