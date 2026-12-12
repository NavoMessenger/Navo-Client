import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/notifications/telegram_notification_formatter.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> message(Map<String, dynamic> content, {int id = 100}) => {
  '@type': 'message',
  'id': id,
  'chat_id': -10,
  'date': id,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
  'content': content,
};

Map<String, dynamic> chat(Map<String, dynamic> last) => {
  '@type': 'chat',
  'id': -10,
  'title': 'Team',
  'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 10},
  'last_message': last,
};

void main() {
  final originalLocale = Intl.defaultLocale;
  tearDown(() {
    Intl.defaultLocale = originalLocale;
  });
  for (final locale in ['en', 'zh_Hans']) {
    final zh = locale.startsWith('zh');
    final cases = [
      (
        {
          '@type': 'messageChatAddMembers',
          'member_user_ids': [2],
        },
        zh ? '加入了群组' : 'joined the group',
      ),
      (
        {
          '@type': 'messageChatAddMembers',
          'member_user_ids': [3],
        },
        zh ? '邀请了 Bob' : 'added Bob',
      ),
      (
        {'@type': 'messageChatDeleteMember', 'user_id': 2},
        zh ? '退出了群组' : 'left the group',
      ),
      (
        {'@type': 'messageChatDeleteMember', 'user_id': 3},
        zh ? '移除了 Bob' : 'removed Bob',
      ),
      (
        {'@type': 'messageChatJoinByLink'},
        zh ? '通过邀请链接加入' : 'joined via invite link',
      ),
      (
        {'@type': 'messageChatJoinByRequest'},
        zh ? '通过申请加入' : 'joined by request',
      ),
    ];
    for (final entry in cases) {
      test(
        '$locale ${entry.$1} full notification preserves actor and targets',
        () {
          Intl.defaultLocale = locale;
          final raw = message(entry.$1);
          final notification = TelegramNotificationFormatter.format(
            notification: {
              'type': {'@type': 'notificationTypeNewMessage', 'message': raw},
            },
            chatTitle: 'Team',
            senderName: 'Alice',
            isGroup: true,
            showPreview: true,
            serviceUsers: {3: 'Bob'},
          );
          expect(notification.body, 'Alice ${entry.$2}');
          expect(notification.body, isNot(contains('Alice:')));
          final hidden = TelegramNotificationFormatter.format(
            notification: {
              'type': {'@type': 'notificationTypeNewMessage', 'message': raw},
            },
            chatTitle: 'Team',
            senderName: 'Alice',
            isGroup: true,
            showPreview: false,
            serviceUsers: {3: 'Bob'},
          );
          expect(hidden.title, 'Navo');
          expect(hidden.body, isNot(contains('Alice')));
          expect(hidden.body, isNot(contains('Bob')));
          // Parsing list snapshots must retain the sender ID for self-join/leave.
          final preview = TDParse.chat(chat(raw))!.lastMessage;
          if (entry.$1['user_id'] == 2 ||
              entry.$1['member_user_ids'].toString() == '[2]') {
            expect(preview, entry.$2);
          }
        },
      );
    }
    for (final add in [true, false]) {
      for (final voluntary in [true, false]) {
        for (final self in [true, false]) {
          test('$locale push add=$add voluntary=$voluntary self=$self', () {
            Intl.defaultLocale = locale;
            final content = {
              '@type': add
                  ? 'pushMessageContentChatAddMembers'
                  : 'pushMessageContentChatDeleteMember',
              'member_name': 'Bob',
              'is_current_user': self,
              if (add) 'is_returned': voluntary else 'is_left': voluntary,
            };
            final value = TelegramNotificationFormatter.format(
              notification: {
                'type': {
                  '@type': 'notificationTypeNewPushMessage',
                  'sender_name': 'Alice',
                  'content': content,
                },
              },
              chatTitle: 'Team',
              senderName: '',
              isGroup: true,
              showPreview: true,
            );
            final target = self ? (zh ? '你' : 'you') : 'Bob';
            final action = voluntary
                ? (add
                      ? (zh ? '加入了群组' : 'joined the group')
                      : (zh ? '退出了群组' : 'left the group'))
                : (add
                      ? (zh ? '邀请了 $target' : 'added $target')
                      : (zh ? '移除了 $target' : 'removed $target'));
            expect(value.body, 'Alice $action');
          });
        }
      }
    }
  }

  for (final replaceBeforeName in [false, true]) {
    testWidgets(
      'list hydrates member names; late target cannot replace newer message=$replaceBeforeName',
      (tester) async {
        Intl.defaultLocale = 'en';
        ChatStateStore.shared.resetForTesting();
        final target = Completer<Map<String, dynamic>>();
        final client = TdClient.forTesting(
          clients: {0: 10},
          query: (request, client) async {
            if (request['@type'] == 'getUser') {
              if (request['user_id'] == 3) return target.future;
              return {'@type': 'user', 'id': 2, 'first_name': 'Alice'};
            }
            return {};
          },
        );
        final last = message({
          '@type': 'messageChatAddMembers',
          'member_user_ids': [3],
        });
        final initial = message({
          '@type': 'messageText',
          'text': {'text': 'old text'},
        }, id: 99);
        ChatStateStore.shared.seedChat(chat(initial), accountSlot: 0);
        final summary = TDParse.chat(chat(initial))!;
        final model = ChatListViewModel(client: client)
          ..seedSummaryForTesting(summary);

        ChatStateStore.shared.applyUpdateForTesting({
          '@type': 'updateChatLastMessage',
          'chat_id': -10,
          'last_message': last,
        }, accountSlot: 0);
        await tester.pump();
        if (replaceBeforeName) {
          ChatStateStore.shared.applyUpdateForTesting({
            '@type': 'updateChatLastMessage',
            'chat_id': -10,
            'last_message': message({
              '@type': 'messageText',
              'text': {'text': 'new text'},
            }, id: 101),
          }, accountSlot: 0);
          await tester.pump();
        }
        target.complete({'@type': 'user', 'id': 3, 'first_name': 'Bob'});
        await tester.pumpAndSettle();
        expect(summary.lastSender, 'Alice');
        expect(
          summary.lastMessage,
          replaceBeforeName ? 'new text' : 'added Bob',
        );
        model.dispose();
        await tester.pump(const Duration(milliseconds: 400));
        ChatStateStore.shared.resetForTesting();
      },
    );
  }
}
