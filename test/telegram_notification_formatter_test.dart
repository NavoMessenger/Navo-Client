import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/notifications/notification_controller.dart';
import 'package:navo/notifications/telegram_notification_formatter.dart';

void main() {
  test('local and remote voice durations match, albums show item count', () {
    for (final type in ['messageVoiceNote', 'pushMessageContentVoiceNote']) {
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': type,
          'voice_note': {'duration': 64},
        }),
        endsWith('1:04'),
      );
    }
    expect(
      TelegramNotificationFormatter.summaryForContent({
        '@type': 'pushMessageContentMediaAlbum',
        'total_count': 4,
      }),
      endsWith('× 4'),
    );
  });
  Map<String, dynamic> notification(Map<String, dynamic> type) => {
    '@type': 'notification',
    'id': 7,
    'date': 1,
    'is_silent': false,
    'type': type,
  };

  test('secret and spoiler pushes hide content even with previews on', () {
    for (final flag in ['is_secret', 'has_spoiler']) {
      final value = TelegramNotificationFormatter.format(
        notification: notification({
          '@type': 'notificationTypeNewPushMessage',
          'message_id': 42,
          'content': {
            '@type': 'pushMessageContentPhoto',
            flag: true,
            'caption': 'private',
          },
        }),
        chatTitle: 'Friends',
        senderName: 'Sam',
        isGroup: true,
        showPreview: true,
      );
      expect(value.contentHidden, isTrue);
      expect(value.title, 'Navo');
      expect(value.body, TelegramNotificationFormatter.genericMessageBody());
      expect(value.messageId, 42);
    }
  });

  test('private text uses chat title and message text', () {
    final value = TelegramNotificationFormatter.format(
      notification: notification({
        '@type': 'notificationTypeNewMessage',
        'message': {
          '@type': 'message',
          'id': 99,
          'is_outgoing': false,
          'content': {
            '@type': 'messageText',
            'text': {
              '@type': 'formattedText',
              'text': 'hello @Alice https://t.me/News/42',
            },
          },
        },
      }),
      chatTitle: 'Alice',
      senderName: 'Alice',
      isGroup: false,
      showPreview: true,
    );
    expect(value.title, 'Alice');
    expect(value.body, 'hello @Alice https://t.me/News/42');
    expect(value.messageId, 99);
  });

  test(
    'missed call previews distinguish voice and video in each Chinese locale',
    () {
      const bodies = {
        'en': ['Missed voice call', 'Missed video call'],
        'zh-Hans': ['未接语音来电', '未接视频来电'],
        'zh-Hant': ['未接語音來電', '未接視訊來電'],
      };
      final previous = Intl.defaultLocale;
      addTearDown(() => Intl.defaultLocale = previous);
      for (final entry in bodies.entries) {
        Intl.defaultLocale = entry.key;
        for (final isVideo in [false, true]) {
          expect(
            TelegramNotificationFormatter.format(
              notification: notification({
                '@type': 'notificationTypeNewMessage',
                'message': {
                  'content': {
                    '@type': 'messageCall',
                    'is_video': isVideo,
                    'discard_reason': {'@type': 'callDiscardReasonMissed'},
                  },
                },
              }),
              chatTitle: 'Alice',
              senderName: '',
              isGroup: false,
              showPreview: true,
            ).body,
            entry.value[isVideo ? 1 : 0],
          );
        }
      }
    },
  );

  test('group push text prefixes sender and supports partial push data', () {
    final value = TelegramNotificationFormatter.format(
      notification: notification({
        '@type': 'notificationTypeNewPushMessage',
        'message_id': 101,
        'sender_name': 'Bob',
        'is_outgoing': false,
        'content': {
          '@type': 'pushMessageContentText',
          'text': 'group text',
          'is_pinned': false,
        },
      }),
      chatTitle: 'Team',
      senderName: '',
      isGroup: true,
      showPreview: true,
    );
    expect(value.title, 'Team');
    expect(value.body, 'Bob: group text');
    expect(value.messageId, 101);
  });

  test('local and push previews render the same compact title and body', () {
    final forms = [
      {
        '@type': 'notificationTypeNewMessage',
        'message': {
          'content': {
            '@type': 'messageText',
            'text': {'text': 'first\nsecond'},
          },
        },
      },
      {
        '@type': 'notificationTypeNewPushMessage',
        'content': {'@type': 'pushMessageContentText', 'text': 'first\nsecond'},
      },
    ];
    for (final type in forms) {
      final value = TelegramNotificationFormatter.format(
        notification: notification(type),
        chatTitle: 'Team\nChat',
        senderName: 'Bob\tSmith',
        isGroup: true,
        showPreview: true,
      );
      expect(value.title, 'Team Chat');
      expect(value.body, 'Bob Smith: first second');
    }
  });

  test('channel video-chat push uses live-stream wording', () {
    final value = TelegramNotificationFormatter.format(
      notification: notification({
        '@type': 'notificationTypeNewPushMessage',
        'message_id': 102,
        'content': {'@type': 'pushMessageContentVideoChatStarted'},
      }),
      chatTitle: '频道',
      senderName: '',
      isGroup: true,
      isChannel: true,
      showPreview: true,
    );
    expect(value.body, anyOf(contains('直播'), contains('Live stream')));
    expect(value.body, isNot(contains('群')));
  });

  test('notification route preserves forum and direct-message topics', () {
    for (final entry in <(Map<String, dynamic>, int, bool)>[
      ({'@type': 'messageTopicForum', 'forum_topic_id': 41}, 41, false),
      (
        {
          '@type': 'messageTopicDirectMessages',
          'direct_messages_chat_topic_id': 42,
        },
        42,
        true,
      ),
    ]) {
      final value = TelegramNotificationFormatter.format(
        notification: notification({
          '@type': 'notificationTypeNewMessage',
          'message': {
            '@type': 'message',
            'id': 99,
            'is_outgoing': false,
            'topic_id': entry.$1,
            'content': {
              '@type': 'messageText',
              'text': {'@type': 'formattedText', 'text': 'hello'},
            },
          },
        }),
        chatTitle: 'Topic',
        senderName: 'Alice',
        isGroup: true,
        showPreview: true,
      );
      expect(value.threadId, entry.$2);
      expect(value.directMessagesTopic, entry.$3);
    }
  });

  test(
    'media, album, checklist, giveaway and reaction have safe summaries',
    () {
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': 'pushMessageContentPhoto',
        }),
        isNotEmpty,
      );
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': 'pushMessageContentMediaAlbum',
        }),
        isNotEmpty,
      );
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': 'pushMessageContentChecklist',
        }),
        isNotEmpty,
      );
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': 'pushMessageContentGiveaway',
        }),
        isNotEmpty,
      );
      expect(
        TelegramNotificationFormatter.summaryForContent({
          '@type': 'pushMessageContentReaction',
          'reaction': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
        }),
        contains('👍'),
      );
    },
  );

  test('pinned push content keeps sender and pinned semantics', () {
    final value = TelegramNotificationFormatter.format(
      notification: notification({
        '@type': 'notificationTypeNewPushMessage',
        'message_id': 12,
        'sender_name': 'Alice',
        'is_outgoing': false,
        'content': {'@type': 'pushMessageContentPhoto', 'is_pinned': true},
      }),
      chatTitle: 'Team',
      senderName: 'Alice',
      isGroup: true,
      showPreview: true,
    );
    expect(value.title, 'Team');
    expect(value.body, contains('Alice'));
    expect(value.body, isNot(equals('Alice')));
  });

  test('disabled preview and hidden push content reveal no metadata', () {
    for (final entry in [
      (
        showPreview: false,
        content: {'@type': 'pushMessageContentText', 'text': 'secret'},
      ),
      (showPreview: true, content: {'@type': 'pushMessageContentHidden'}),
    ]) {
      final value = TelegramNotificationFormatter.format(
        notification: notification({
          '@type': 'notificationTypeNewPushMessage',
          'message_id': 5,
          'sender_name': 'Alice',
          'is_outgoing': false,
          'content': entry.content,
        }),
        chatTitle: 'Private Chat',
        senderName: 'Alice',
        isGroup: false,
        showPreview: entry.showPreview,
      );
      expect(value.title, 'Navo');
      expect(value.body, isNot(contains('secret')));
      expect(value.body, isNot(contains('Alice')));
    }
  });

  test('system ids are stable and account scoped', () {
    expect(systemNotificationId(0, 7, 123), systemNotificationId(0, 7, 123));
    expect(
      systemNotificationId(0, 7, 123),
      isNot(systemNotificationId(1, 7, 123)),
    );
    expect(
      systemNotificationId(0, 7, 123),
      isNot(systemNotificationId(0, 8, 123)),
    );
    expect(systemNotificationId(0, 7, 123), greaterThanOrEqualTo(0));
  });
}
