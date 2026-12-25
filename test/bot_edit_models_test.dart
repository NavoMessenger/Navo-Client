//
//  bot_edit_models_test.dart
//
//  Guards the bot-editing request builders, parsers and owner gate against
//  the TDLib 1.8.65 semantics they wrap (see lib/bots/bot_edit_models.dart).
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/bots/bot_edit_models.dart';

void main() {
  test(
    'bot privacy prefers HTTP policy then advertised command then Telegram',
    () {
      final command = {
        'commands': [
          {'command': 'privacy'},
        ],
      };
      expect(
        botPrivacyLink({
          ...command,
          'privacy_policy_url': 'https://example.org/policy',
        }),
        'https://example.org/policy',
      );
      expect(botPrivacyLink(command), isNull);
      expect(
        botPrivacyLink({'privacy_policy_url': 'file:///invalid'}),
        'https://telegram.org/privacy-tpa',
      );
    },
  );
  group('botCanBeEdited', () {
    test('true for owned userTypeBot', () {
      expect(
        botCanBeEdited({
          'type': {'@type': 'userTypeBot', 'can_be_edited': true},
        }),
        isTrue,
      );
    });

    test('true for fork userTypeRegularBot', () {
      expect(
        botCanBeEdited({
          'type': {'@type': 'userTypeRegularBot', 'can_be_edited': true},
        }),
        isTrue,
      );
    });

    test('false for non-owned / missing / non-bot', () {
      expect(
        botCanBeEdited({
          'type': {'@type': 'userTypeBot', 'can_be_edited': false},
        }),
        isFalse,
      );
      expect(
        botCanBeEdited({
          'type': {'@type': 'userTypeBot'},
        }),
        isFalse,
      );
      expect(botCanBeEdited(null), isFalse);
      expect(
        botCanBeEdited({
          'type': {'@type': 'userTypeRegular'},
        }),
        isFalse,
      );
    });
  });

  group('isBotOwnerFor', () {
    test('can_be_edited wins without full info', () {
      expect(
        isBotOwnerFor({
          'type': {'@type': 'userTypeBot', 'can_be_edited': true},
        }, null),
        isTrue,
      );
    });

    test('edit-links fallback covers missing can_be_edited', () {
      expect(
        isBotOwnerFor(
          {
            'type': {'@type': 'userTypeBot'},
          },
          {
            'bot_info': {
              'edit_commands_link': {'@type': 'x'},
            },
          },
        ),
        isTrue,
      );
    });

    test('false when neither signal is present', () {
      expect(
        isBotOwnerFor(
          {
            'type': {'@type': 'userTypeBot'},
          },
          {
            'bot_info': {'can_get_revenue_statistics': true},
          },
        ),
        isFalse,
      );
      expect(isBotOwnerFor(null, null), isFalse);
    });
  });

  group('botUsernames', () {
    test('parses active and disabled', () {
      final names = botUsernames({
        'usernames': {
          'active_usernames': ['navo_bot', 'navo2'],
          'disabled_usernames': ['old_name'],
        },
      });
      expect(names.active, ['navo_bot', 'navo2']);
      expect(names.disabled, ['old_name']);
      expect(names.primary, 'navo_bot');
    });

    test('empty when missing', () {
      final names = botUsernames(null);
      expect(names.active, isEmpty);
      expect(names.disabled, isEmpty);
      expect(names.primary, isEmpty);
    });
  });

  group('botInfoFields', () {
    test('parses text fields and media flag', () {
      final fields = botInfoFields({
        'bot_info': {
          'short_description': 'about',
          'description': 'long',
          'has_media_previews': true,
        },
      });
      expect(fields.shortDescription, 'about');
      expect(fields.description, 'long');
      expect(fields.hasMediaPreviews, isTrue);
      expect(fields.editCommandsLink, isNull);
    });

    test('resolves BotFather internal links to t.me URLs', () {
      final fields = botInfoFields({
        'bot_info': {
          'edit_commands_link': {
            '@type': 'internalLinkTypeBotStart',
            'bot_username': 'BotFather',
            'start_parameter': 'navo_bot-commands',
            'autostart': false,
          },
          'edit_settings_link': {
            '@type': 'internalLinkTypeBotStart',
            'bot_username': 'BotFather',
            'start_parameter': 'navo_bot',
            'autostart': false,
          },
          'edit_description_media_link': null,
        },
      });
      expect(
        fields.editCommandsLink,
        'https://t.me/BotFather?start=navo_bot-commands',
      );
      expect(fields.editSettingsLink, 'https://t.me/BotFather?start=navo_bot');
      expect(fields.editDescriptionMediaLink, isNull);
    });
  });

  group('botFatherDeepLink', () {
    test('constructs official-style deep links', () {
      expect(
        botFatherDeepLink('navo_bot', 'commands'),
        'https://t.me/BotFather?start=navo_bot-commands',
      );
      expect(
        botFatherDeepLink('navo_bot'),
        'https://t.me/BotFather?start=navo_bot',
      );
      expect(botFatherDeepLink(''), 'https://t.me/BotFather');
    });
  });

  group('request builders', () {
    const botId = 123456789;

    test('setBotName uses default language', () {
      expect(botSetNameRequest(botId, 'New Name'), {
        '@type': 'setBotName',
        'bot_user_id': botId,
        'language_code': '',
        'name': 'New Name',
      });
    });

    test('setBotInfoShortDescription uses default language', () {
      expect(botSetShortDescriptionRequest(botId, 'about'), {
        '@type': 'setBotInfoShortDescription',
        'bot_user_id': botId,
        'language_code': '',
        'short_description': 'about',
      });
    });

    test('setBotInfoDescription uses default language', () {
      expect(botSetDescriptionRequest(botId, 'long'), {
        '@type': 'setBotInfoDescription',
        'bot_user_id': botId,
        'language_code': '',
        'description': 'long',
      });
    });

    test('setBotProfilePhoto static / video / delete', () {
      expect(botSetProfilePhotoRequest(botId, photoPath: '/tmp/a.jpg'), {
        '@type': 'setBotProfilePhoto',
        'bot_user_id': botId,
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': '/tmp/a.jpg'},
        },
      });
      expect(botSetProfilePhotoRequest(botId, videoPath: '/tmp/a.mp4'), {
        '@type': 'setBotProfilePhoto',
        'bot_user_id': botId,
        'photo': {
          '@type': 'inputChatPhotoAnimation',
          'animation': {'@type': 'inputFileLocal', 'path': '/tmp/a.mp4'},
          'main_frame_timestamp': 0.0,
        },
      });
      expect(botSetProfilePhotoRequest(botId), {
        '@type': 'setBotProfilePhoto',
        'bot_user_id': botId,
        'photo': null,
      });
    });

    test('username toggle and reorder', () {
      expect(botToggleUsernameRequest(botId, 'old_name', isActive: true), {
        '@type': 'toggleBotUsernameIsActive',
        'bot_user_id': botId,
        'username': 'old_name',
        'is_active': true,
      });
      expect(botReorderUsernamesRequest(botId, ['b', 'a']), {
        '@type': 'reorderBotActiveUsernames',
        'bot_user_id': botId,
        'usernames': ['b', 'a'],
      });
    });

    test('getters use default language', () {
      expect(botGetNameRequest(botId), {
        '@type': 'getBotName',
        'bot_user_id': botId,
        'language_code': '',
      });
      expect(botGetShortDescriptionRequest(botId), {
        '@type': 'getBotInfoShortDescription',
        'bot_user_id': botId,
        'language_code': '',
      });
      expect(botGetDescriptionRequest(botId), {
        '@type': 'getBotInfoDescription',
        'bot_user_id': botId,
        'language_code': '',
      });
    });
  });
}
