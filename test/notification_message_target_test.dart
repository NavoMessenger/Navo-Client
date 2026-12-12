import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_message_target.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('push synchronization grace is bounded by persisted click time', () {
    final clicked = DateTime.utc(2026, 10, 24);
    expect(
      notificationPushRecoveryAllowed(
        clicked,
        now: clicked.add(const Duration(seconds: 5)),
      ),
      isTrue,
    );
    expect(
      notificationPushRecoveryAllowed(
        clicked,
        now: clicked.add(notificationPushRecoveryWindow),
      ),
      isFalse,
    );
    expect(notificationPushRecoveryAllowed(null, now: clicked), isFalse);
    expect(
      notificationPushRecoveryAllowed(
        clicked,
        now: clicked.add(const Duration(minutes: 10)),
        synchronized: false,
      ),
      isTrue,
    );
  });

  test(
    'push cache and getMessage 404 hydrate the exact history message',
    () async {
      final requests = <Map<String, dynamic>>[];
      final result = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        recoverPushMessage: true,
        query: (request) async {
          requests.add(request);
          if (request['@type'] != 'getChatHistory') {
            throw TdError({'code': 404, 'message': 'Not Found'});
          }
          return {
            '@type': 'messages',
            'messages': [
              {'@type': 'message', 'chat_id': 1, 'id': 100},
              {
                '@type': 'message',
                'chat_id': 1,
                'id': 99,
                'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 7},
              },
            ],
          };
        },
      );
      expect(result.status, NotificationMessageTargetStatus.available);
      expect(result.threadId, 7);
      final history = requests.last;
      expect(history['from_message_id'], 99);
      expect(history['only_local'], isFalse);
    },
  );

  test(
    'push placeholder stays retryable; never opens neighboring or other chat messages',
    () async {
      final result = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        recoverPushMessage: true,
        query: (request) async {
          if (request['@type'] == 'getChatHistory') {
            return {
              '@type': 'messages',
              'messages': [
                {'@type': 'message', 'chat_id': 1, 'id': 98},
                {'@type': 'message', 'chat_id': 2, 'id': 99},
              ],
            };
          }
          throw TdError({'code': 404, 'message': 'Not Found'});
        },
      );
      expect(result.status, NotificationMessageTargetStatus.transientFailure);
    },
  );

  test('push grace does not retry forbidden access or malformed IDs', () async {
    for (final error in [
      TdError({'code': 403, 'message': 'CHANNEL_PRIVATE'}),
      TdError({'code': 400, 'message': 'MESSAGE_ID_INVALID'}),
    ]) {
      var histories = 0;
      final result = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        recoverPushMessage: true,
        query: (request) async {
          if (request['@type'] == 'getChatHistory') histories++;
          throw error;
        },
      );
      expect(
        result.status,
        NotificationMessageTargetStatus.permanentlyUnavailable,
      );
      expect(histories, 0);
    }
  });
  test('exact notification targets require both chat and message ids', () {
    expect(
      hasExactNotificationMessageTarget(chatId: -1001, messageId: 42),
      isTrue,
    );
    expect(hasExactNotificationMessageTarget(chatId: -1001), isFalse);
    expect(
      hasExactNotificationMessageTarget(chatId: 0, messageId: 42),
      isFalse,
    );
    expect(
      hasExactNotificationMessageTarget(chatId: -1001, messageId: 0),
      isFalse,
    );
  });

  test(
    'ordinary reply threads and zero IDs never scope notification history',
    () {
      expect(notificationMessageTopic({'message_thread_id': 42}), (
        null,
        false,
      ));
      expect(notificationMessageTopic({'message_thread_id': 0}), (null, false));
      expect(
        notificationMessageTopic({
          'topic_id': {'@type': 'messageTopicThread', 'message_thread_id': 42},
        }),
        (null, false),
      );
    },
  );
  test('explicit forum and direct-message topics remain scoped', () {
    expect(
      notificationMessageTopic({
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 42},
      }),
      (42, false),
    );
    expect(
      notificationMessageTopic({
        'topic_id': {
          '@type': 'messageTopicDirectMessages',
          'direct_messages_chat_topic_id': 43,
        },
      }),
      (43, true),
    );
  });
  for (final forum in [false, true]) {
    test('legacy supergroup thread verifies forum capability $forum', () async {
      final requests = <String>[];
      final target = await resolveNotificationMessageTopic(
        chatId: 1,
        messageId: 99,
        query: (request) async {
          requests.add(request['@type'] as String);
          return switch (request['@type']) {
            'getMessageLocally' => {
              '@type': 'message',
              'id': 99,
              'message_thread_id': 42,
            },
            'getChat' => {
              '@type': 'chat',
              'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 2},
            },
            'getSupergroup' => {'@type': 'supergroup', 'is_forum': forum},
            _ => throw StateError('unexpected request'),
          };
        },
      );
      expect(target, (forum ? 42 : null, false));
      expect(requests, ['getMessageLocally', 'getChat', 'getSupergroup']);
    });
  }
  test(
    'uncached forum message uses network without losing its topic',
    () async {
      final target = await resolveNotificationMessageTopic(
        chatId: 1,
        messageId: 99,
        query: (request) async {
          if (request['@type'] == 'getMessageLocally')
            throw StateError('not cached');
          return {
            '@type': 'message',
            'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 42},
          };
        },
      );
      expect(target, (42, false));
    },
  );
  test(
    'unresolved target fails for retry instead of trusting stale payload scope',
    () async {
      expect(
        resolveNotificationMessageTopic(
          chatId: 1,
          messageId: 99,
          query: (_) async => throw StateError('offline'),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'exact target preflight separates available, terminal and transient',
    () async {
      final available = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        query: (request) async => {
          '@type': 'message',
          'id': 99,
          'topic_id': {
            '@type': 'messageTopicDirectMessages',
            'direct_messages_chat_topic_id': 7,
          },
        },
      );
      expect(available.status, NotificationMessageTargetStatus.available);
      expect(available.threadId, 7);
      expect(available.directMessagesTopic, isTrue);

      final unavailable = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        query: (request) async {
          if (request['@type'] == 'getMessageLocally') {
            throw StateError('cache miss');
          }
          throw TdError({'code': 404, 'message': 'MESSAGE_NOT_FOUND'});
        },
      );
      expect(
        unavailable.status,
        NotificationMessageTargetStatus.permanentlyUnavailable,
      );

      final transient = await resolveExactNotificationMessageTarget(
        chatId: 1,
        messageId: 99,
        query: (request) async {
          if (request['@type'] == 'getMessageLocally') {
            throw StateError('cache miss');
          }
          throw TimeoutException('offline');
        },
      );
      expect(
        transient.status,
        NotificationMessageTargetStatus.transientFailure,
      );
    },
  );
}
