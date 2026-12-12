import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_request_builders.dart';

void main() {
  test('addContact uses current importedContact schema', () {
    final request = TdRequestBuilders.addContact(
      userId: 42,
      phoneNumber: '123',
      firstName: 'Ada',
      lastName: 'Lovelace',
    );

    expect(request['user_id'], 42);
    expect(request['share_phone_number'], isFalse);
    expect(request['contact'], {
      '@type': 'importedContact',
      'phone_number': '123',
      'first_name': 'Ada',
      'last_name': 'Lovelace',
      'note': null,
    });
  });

  test('mute update preserves unrelated notification settings', () {
    final request = TdRequestBuilders.notificationSettingsWithMute({
      '@type': 'chatNotificationSettings',
      '@extra': 'response-only',
      'use_default_sound': true,
      'use_default_show_preview': false,
      'show_preview': true,
      'mute_for': 60,
    }, muted: true);

    expect(request['@extra'], isNull);
    expect(request['mute_for'], 2147483647);
    expect(request['use_default_mute_for'], isFalse);
    expect(
      request['use_default_disable_pinned_message_notifications'],
      isFalse,
    );
    expect(request['disable_pinned_message_notifications'], isTrue);
    expect(request['use_default_sound'], isTrue);
    expect(request['use_default_show_preview'], isFalse);
    expect(request['show_preview'], isTrue);
  });

  test(
    'unmute preserves pin and mention classification without muting ordinary pins',
    () {
      final request = TdRequestBuilders.notificationSettingsWithMute({
        'use_default_disable_pinned_message_notifications': false,
        'disable_pinned_message_notifications': true,
        'use_default_disable_mention_notifications': false,
        'disable_mention_notifications': false,
      }, muted: false);
      expect(request['mute_for'], 0);
      expect(request['disable_pinned_message_notifications'], isTrue);
      expect(request['disable_mention_notifications'], isFalse);
    },
  );

  test(
    'notification overrides preserve unknown fields and use TDLib story poster schema',
    () {
      final next = TdRequestBuilders.chatNotificationSettingsWithOverrides(
        {
          '@type': 'chatNotificationSettings',
          'unknown_future_field': 7,
          'show_story_poster': true,
        },
        showStoryPoster: false,
        useDefaultShowStoryPoster: false,
      );
      expect(next['unknown_future_field'], 7);
      expect(next['show_story_poster'], isFalse);
      expect(next['use_default_show_story_poster'], isFalse);
      expect(next, isNot(contains('show_story_sender')));
    },
  );

  test('permission update preserves unknown and new permission fields', () {
    final request = TdRequestBuilders.chatPermissionsWithValue(
      {
        '@type': 'chatPermissions',
        '@extra': 'response-only',
        'can_send_basic_messages': true,
        'can_react_to_messages': true,
        'can_edit_tag': true,
        'future_permission': true,
      },
      key: 'can_add_link_previews',
      value: false,
    );

    expect(request['@extra'], isNull);
    expect(request['can_add_link_previews'], isFalse);
    expect(request['can_react_to_messages'], isTrue);
    expect(request['can_edit_tag'], isTrue);
    expect(request['future_permission'], isTrue);
  });
}
