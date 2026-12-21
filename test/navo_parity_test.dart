import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_send_permissions.dart';
import 'package:navo/chat/chat_picker_search.dart';
import 'package:navo/chat/instant_article.dart';
import 'package:navo/chat/interactive_links.dart';
import 'package:navo/chat/voice_waveform.dart';
import 'package:navo/gift/gift_auction_view.dart';
import 'package:navo/miniapp/telegram_invoice_checkout.dart';
import 'package:navo/miniapp/telegram_purchase_links.dart';
import 'package:navo/notifications/notification_quick_action.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/td_request_builders.dart';

void main() {
  test('ambiguous TDLib errors keep the payment pending', () {
    for (final code in [0, -1, 408, 500, 502, 503, 504]) {
      expect(telegramPaymentErrorStatus(code), 'pending');
    }
    for (final code in [400, 403, 429]) {
      expect(telegramPaymentErrorStatus(code), 'failed');
    }
  });
  test(
    'attachment bot needs both link and bot permissions for each target',
    () {
      const bot = <String, dynamic>{
        'supports_group_chats': true,
        'supports_channel_chats': true,
        'supports_user_chats': true,
      };
      const allowed = <String, dynamic>{
        'allow_group_chats': true,
        'allow_bot_chats': true,
      };
      expect(canUseAttachmentBot(bot, allowed, ChatKind.group), isTrue);
      expect(canUseAttachmentBot(bot, allowed, ChatKind.channel), isFalse);
      expect(canUseAttachmentBot(bot, allowed, ChatKind.bot), isFalse);
      expect(canUseAttachmentBot(bot, null, ChatKind.secret), isFalse);
      expect(
        canUseAttachmentBot(bot, null, ChatKind.privateChat, self: true),
        isFalse,
      );
    },
  );
  test(
    'a closing or malformed affiliate program cannot prompt for approval',
    () {
      const terms = <String, dynamic>{
        'commission_per_mille': 120,
        'month_count': 0,
      };
      expect(affiliateTerms({'parameters': terms, 'end_date': 1}), isNull);
      expect(
        affiliateTerms({
          'parameters': {...terms, 'commission_per_mille': 1001},
          'end_date': 0,
        }),
        isNull,
      );
      expect(
        affiliateTerms({'parameters': terms, 'end_date': 0}),
        contains('12.0%'),
      );
    },
  );
  test('top up and gift packages cannot swap price, units or recipient', () {
    const stars = <String, dynamic>{
      '@type': 'starPaymentOption',
      'currency': 'EUR',
      'amount': 599,
      'star_count': 500,
    };
    const premium = <String, dynamic>{
      '@type': 'premiumGiftPaymentOption',
      'currency': 'EUR',
      'amount': 1599,
      'month_count': 3,
    };
    expect(purchasePurpose(stars)?['star_count'], 500);
    expect(purchasePurpose(stars)?['amount'], 599);
    expect(purchasePurpose(stars, recipient: 1), isNull);
    expect(purchasePurpose({...stars, 'amount': -1}), isNull);
    expect(purchasePurpose({...stars, 'currency': 'XTR'}), isNull);
    expect(purchasePurpose(premium), isNull);
    expect(purchasePurpose(premium, recipient: 1)?['user_id'], 1);
    expect(purchasePurpose(premium, recipient: 1)?['month_count'], 3);
  });
  test(
    'bot keyboard keeps the request id, constraints and forced quiz mode',
    () {
      final buttons = TDParse.replyKeyboardMarkup({
        '@type': 'replyMarkupShowKeyboard',
        'rows': [
          for (final type in [
            'keyboardButtonTypeRequestUsers',
            'keyboardButtonTypeRequestPoll',
          ])
            [
              {
                'text': 'Choose',
                'type': {
                  '@type': type,
                  'id': -42,
                  'force_quiz': true,
                  'max_quantity': 2,
                },
              },
            ],
        ],
      })!.rows;
      expect(buttons.first.single.request?['id'], -42);
      expect(buttons.last.single.request?['force_quiz'], isTrue);
      const disabled = MessageButton(
        text: 'x',
        type: 'inlineKeyboardButtonTypeDisabled',
      );
      expect(disabled.disabled, isTrue);
      expect(
        TdRequestBuilders.inputMessagePoll(
          question: 'q',
          options: ['a', 'b'],
          correctAnswer: 0,
        ).obj('type'),
        {
          '@type': 'inputPollTypeQuiz',
          'correct_option_ids': [0],
        },
      );
    },
  );

  test(
    'live coordinates use the nested location and reject invalid points',
    () {
      TdObject post(double lat) => {
        '@type': 'messageLiveLocation',
        'expires_in': 120,
        'location': {
          '@type': 'liveLocation',
          'location': {'latitude': lat, 'longitude': -71.5},
        },
      };
      expect(TDParse.locationAttachment(post(46))!.longitude, -71.5);
      expect(TDParse.locationAttachment(post(110)), isNull);
      expect(TDParse.locationAttachment(post(double.nan)), isNull);
      expect(
        TDParse.messageText(post(46)),
        isNot(TDParse.messageText({...post(46), 'expires_in': 0})),
      );
      for (final type in [
        'messageChatAddedToCommunity',
        'messageChatRemovedFromCommunity',
        'messageChatJoinFromCommunity',
        'messageUnpaidMessagesAllowedByLink',
      ]) {
        expect(TDParse.isServiceContent(type), isTrue);
      }
    },
  );
  const chat = <String, dynamic>{
    '@type': 'chat',
    'id': -42,
    'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 42},
    'permissions': {
      'can_send_basic_messages': false,
      'can_send_documents': false,
      'can_send_audios': false,
      'can_send_photos': false,
      'can_send_videos': false,
      'can_send_video_notes': false,
      'can_send_voice_notes': false,
      'can_send_polls': false,
      'can_send_other_messages': false,
    },
  };
  var role = 'chatMemberStatusMember';
  var count = 0, required = 2, price = 0;
  var broadcast = false, closed = false;
  Future<TdObject> request(TdObject r) async => switch (r.type) {
    'getSupergroup' => {
      '@type': 'supergroup',
      'id': 42,
      'is_forum': true,
      'is_broadcast_group': broadcast,
      'status': {
        '@type': role,
        'is_member': true,
        'permissions': chat['permissions'],
      },
    },
    'getForumTopic' => {
      'info': {'is_closed': closed},
    },
    'getSupergroupFullInfo' => {
      '@type': 'supergroupFullInfo',
      'my_boost_count': count,
      'unrestrict_boost_count': required,
      'outgoing_paid_message_star_count': price,
    },
    _ => throw StateError('Unexpected request ${r.type}'),
  };
  setUp(() {
    role = 'chatMemberStatusMember';
    count = 0;
    required = 2;
    price = 0;
    broadcast = false;
    closed = false;
  });
  test(
    'ordinary group member, threshold changes, transfer, expiry and disabled setting',
    () async {
      for (final n in [1, 2, 3, 1, 0]) {
        count = n;
        expect(await resolveNotificationReply(chat, request), n >= 2);
        expect(await canForwardToChat(chat, request), n >= 2);
      }
      count = 8;
      for (final n in [0, 9, -1]) {
        required = n;
        expect(await resolveNotificationReply(chat, request), isFalse);
      }
      required = 8;
      expect(await resolveNotificationReply(chat, request), isTrue);
      required = 7;
      expect(
        GroupBoostAccess.fromFull({
          'unrestrict_boost_count': 7,
          'my_boost_count': 3,
        }).missing,
        4,
      );
    },
  );
  test(
    'individual status overrides 8 boosts, including on stale notifications',
    () async {
      count = 8;
      for (final r in [
        'chatMemberStatusBanned',
        'chatMemberStatusRestricted',
        'chatMemberStatusLeft',
      ]) {
        role = r;
        expect(await resolveNotificationReply(chat, request), isFalse);
        expect(await canForwardToChat(chat, request), isFalse);
      }
      role = 'chatMemberStatusMember';
      broadcast = true;
      expect(await resolveNotificationReply(chat, request), isFalse);
      expect(await canForwardToChat(chat, request), isFalse);
    },
  );
  test(
    'paid sends, closed topics, outages do not acquire quick reply permission',
    () async {
      count = 2;
      price = 1;
      expect(await resolveNotificationReply(chat, request), isFalse);
      price = 0;
      closed = true;
      expect(
        await resolveNotificationReply(chat, request, topicId: 8),
        isFalse,
      );
      expect(
        await resolveNotificationReply(
          chat,
          (_) async => throw StateError('offline'),
        ),
        isFalse,
      );
      closed = false;
      expect(await resolveNotificationReply(chat, request, topicId: 8), isTrue);
    },
  );
  test(
    'profile boost and discussion are independent with no duplicate actions',
    () {
      for (final b in [false, true]) {
        for (final d in [false, true]) {
          final profile = profileActionLayoutFor(
            mode: PeerProfileMode.channel,
            isMember: true,
            isMuted: false,
            hasDiscuss: d,
            canBoost: b,
            canDm: true,
            canPromote: true,
          );
          final actions = [
            ...profile.primary,
            ...profile.overflow,
          ].map((e) => e.kind).toList();
          expect(actions.contains(ProfileActionKind.boost), b);
          expect(actions.contains(ProfileActionKind.discuss), d);
          expect(actions.toSet().length, actions.length);
        }
      }
    },
  );
  test(
    'ordinary messages keep text while showing sender boost count only for users',
    () {
      ChatMessage parse(String type) => TDParse.message({
        '@type': 'message',
        'id': 10,
        'chat_id': -1,
        'sender_id': {'@type': type, 'user_id': 5, 'chat_id': -1},
        'sender_boost_count': 1,
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 't.me/Example @Example'},
        },
      })!;
      expect(parse('messageSenderUser').senderBoostCount, 1);
      expect(parse('messageSenderChat').senderBoostCount, 0);
      expect(parse('messageSenderUser').text, 't.me/Example @Example');
    },
  );
  test(
    'collaborative checklist uses nested permissions and completion evidence',
    () {
      final list = TDParse.checklistAttachment({
        '@type': 'messageChecklist',
        'can_mark_tasks_as_done': true,
        'list': {
          'can_add_tasks': true,
          'can_mark_tasks_as_done': false,
          'tasks': [
            {'id': 1, 'completion_date': 50},
            {
              'id': 2,
              'completed_by': {'@type': 'messageSenderUser', 'user_id': 4},
            },
            {'id': 3, 'completion_date': 0, 'completed_by': null},
          ],
        },
      })!;
      expect(list.canMarkAsDone, isFalse);
      expect(list.canAddTasks, isTrue);
      expect(list.completedCount, 2);
      expect(list.tasks.last.isCompleted, isFalse);
      expect(list.tasks[1].completedBy!['user_id'], 4);
    },
  );
  test('buy buttons never use the callback payload', () {
    const buy = MessageButton(text: 'Pay', type: 'inlineKeyboardButtonTypeBuy');
    expect(buy.isBuy, isTrue);
    expect(buy.isCallback, isFalse);
    expect(
      const MessageButton(
        text: 'Go',
        type: 'inlineKeyboardButtonTypeCallback',
      ).isCallback,
      isTrue,
    );
  });
  test(
    'price, currency, account and immutable invoice identity are checked',
    () {
      final input = <String, dynamic>{
        '@type': 'inputInvoiceTelegram',
        'purpose': {
          'currency': 'EUR',
          'amount': 501,
          'private': 'never persist',
        },
      };
      TdObject form(String code, int second) => {
        'type': {
          'invoice': {
            'currency': code,
            'price_parts': [
              {'amount': 500},
              {'amount': second},
            ],
          },
        },
      };
      expect(telegramInvoicePriceMatches(input, form('EUR', 1)), isTrue);
      expect(telegramInvoicePriceMatches(input, form('USD', 1)), isFalse);
      expect(telegramInvoicePriceMatches(input, form('EUR', 2)), isFalse);
      expect(invoiceJournalKey(1, input), isNot(invoiceJournalKey(2, input)));
      expect(invoiceJournalKey(1, input), isNot(contains('never persist')));
    },
  );
  test('auction never redirects an existing bid or accepts a past round', () {
    final state = <String, dynamic>{
      '@type': 'auctionStateActive',
      'start_date': 100,
      'end_date': 400,
      'min_bid': 200,
      'current_round_end_date': 300,
      'current_round_number': 2,
      'user_bid': {
        'star_count': 200,
        'next_bid_star_count': 215,
        'owner_id': {'@type': 'messageSenderUser', 'user_id': 12},
      },
    };
    expect(auctionQuote(state, 12, 255)?.minimum, 215);
    expect(auctionQuote(state, 13, 255), isNull);
    expect(auctionQuote(state, 12, 301), isNull);
    expect(auctionQuote(state, 12, 99), isNull);
  });
  test('one-time note flag round trips without ordinary note side effects', () {
    final one = voiceNoteInput('a', 1, '', once: true);
    expect(
      one.obj('self_destruct_type')?.type,
      'messageSelfDestructTypeImmediately',
    );
    expect(voiceNoteInput('a', 1, ''), isNot(contains('self_destruct_type')));
    final note = TDParse.message({
      'id': 2,
      'chat_id': 5,
      'self_destruct_type': one['self_destruct_type'],
      'content': {
        '@type': 'messageVideoNote',
        'video_note': {
          'video': {'id': 9},
        },
      },
    })!;
    expect(note.isOneTimeNote, isTrue);
    expect(note.videoNote?.id, 9);
    expect(note.isRepeatable, isFalse);
    expect(note.playbackVideo, isNull);
  });
  test('instant view keeps rich text and URL targets as received', () {
    final page = articleBlocks({
      'blocks': [
        {
          '@type': 'pageBlockParagraph',
          'text': {
            '@type': 'richTextUrl',
            'url': 'https://t.me/Example',
            'text': {'@type': 'richTextPlain', 'text': 'Read'},
          },
        },
      ],
    });
    expect(page.single.text, 'Read');
    expect(page.single.entities.single.url, 'https://t.me/Example');
  });
}
