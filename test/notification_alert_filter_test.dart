import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_alert_filter.dart';

void main() {
  test(
    'forum topic unmute overrides a muted parent while default topics inherit it',
    () {
      final defaults = notificationInheritedDefaults(
        {'use_default_mute_for': false, 'mute_for': 99},
        {'mute_for': 0},
      );
      expect(
        notificationChatIsMuted({'use_default_mute_for': true}, defaults),
        isTrue,
      );
      expect(
        notificationChatIsMuted({
          'use_default_mute_for': false,
          'mute_for': 0,
        }, defaults),
        isFalse,
      );
    },
  );

  const muted = {'use_default_mute_for': false, 'mute_for': 3600};
  Map<String, dynamic> message(String content) => {
    'type': {
      '@type': 'notificationTypeNewMessage',
      'message': {
        'content': {'@type': content},
      },
    },
  };
  bool suppress(
    Map<String, dynamic> n, {
    bool mention = true,
    Map<String, dynamic>? settings = muted,
    Map<String, dynamic>? defaults,
  }) => notificationAlertSuppressed(
    notification: n,
    chatSettings: settings,
    scopeSettings: defaults,
    isMentionGroup: mention,
  );
  test(
    'muted destinations suppress pin service and push alerts in mention groups',
    () {
      expect(suppress(message('messagePinMessage')), isTrue);
      for (final content in ['Text', 'Video', 'Photo', 'Hidden']) {
        expect(
          suppress({
            'type': {
              '@type': 'notificationTypeNewPushMessage',
              'content': {
                '@type': 'pushMessageContent$content',
                'is_pinned': true,
              },
            },
          }),
          isTrue,
        );
      }
    },
  );
  test(
    'ordinary and other service messages respect mute, genuine mentions survive',
    () {
      expect(suppress(message('messageText'), mention: false), isTrue);
      expect(suppress(message('messageText')), isFalse);
      expect(suppress(message('messageChatChangeTitle')), isTrue);
      expect(suppress(message('messageChatAddMembers')), isTrue);
      expect(
        suppress({
          'type': {'@type': 'notificationTypeNewCall'},
        }),
        isFalse,
      );
    },
  );
  test(
    'scope defaults and explicit unmute are resolved independently of sound',
    () {
      const defaults = {'mute_for': 999, 'sound_id': -1};
      expect(
        suppress(
          message('messagePinMessage'),
          settings: {'use_default_mute_for': true},
          defaults: defaults,
        ),
        isTrue,
      );
      expect(
        suppress(
          message('messagePinMessage'),
          settings: {
            'use_default_mute_for': false,
            'mute_for': 0,
            'sound_id': 0,
          },
          defaults: defaults,
        ),
        isFalse,
      );
    },
  );
  test(
    'pin and mention exclusions preserve explicit and default overrides',
    () {
      expect(
        suppress(
          message('messagePinMessage'),
          settings: {
            'mute_for': 0,
            'use_default_mute_for': false,
            'use_default_disable_pinned_message_notifications': false,
            'disable_pinned_message_notifications': true,
          },
        ),
        isFalse,
      );
      expect(
        suppress(
          message('messageText'),
          defaults: {'disable_mention_notifications': true},
        ),
        isTrue,
      );
      expect(
        suppress(
          message('messageText'),
          settings: {
            ...muted,
            'use_default_disable_mention_notifications': false,
            'disable_mention_notifications': false,
          },
          defaults: {'disable_mention_notifications': true},
        ),
        isFalse,
      );
    },
  );
}
