import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  group('BotCommandOption.filterByPrefix', () {
    const commands = [
      BotCommandOption(command: 'start', description: 'Start'),
      BotCommandOption(command: 'settings', description: 'Settings'),
      BotCommandOption(command: 'help', description: 'Help'),
      BotCommandOption(command: 'Stop', description: 'Stop'),
    ];

    test('empty prefix returns all up to limit', () {
      final all = BotCommandOption.filterByPrefix(commands, '');
      expect(all.map((c) => c.command), [
        'start',
        'settings',
        'help',
        'Stop',
      ]);
      final limited = BotCommandOption.filterByPrefix(commands, '', limit: 2);
      expect(limited.length, 2);
    });

    test('filters case-insensitively by prefix', () {
      final st = BotCommandOption.filterByPrefix(commands, 'st');
      expect(st.map((c) => c.command), ['start', 'Stop']);
      final se = BotCommandOption.filterByPrefix(commands, 'se');
      expect(se.map((c) => c.command), ['settings']);
      final help = BotCommandOption.filterByPrefix(commands, 'HELP');
      expect(help.map((c) => c.command), ['help']);
    });

    test('no match returns empty', () {
      expect(BotCommandOption.filterByPrefix(commands, 'zzz'), isEmpty);
    });
  });

  group('BotCommandOption group semantics', () {
    test('showUsernameForChat matches official rules', () {
      // Private bot chat / single-bot basic group: bare command.
      expect(
        BotCommandOption.showUsernameForChat(
          isSupergroup: false,
          distinctBotCount: 1,
        ),
        isFalse,
      );
      // Multi-bot basic group: qualified.
      expect(
        BotCommandOption.showUsernameForChat(
          isSupergroup: false,
          distinctBotCount: 2,
        ),
        isTrue,
      );
      // Any supergroup: qualified even with a single bot.
      expect(
        BotCommandOption.showUsernameForChat(
          isSupergroup: true,
          distinctBotCount: 1,
        ),
        isTrue,
      );
    });

    test('formatCommand renders bare or @username forms', () {
      const cmd = BotCommandOption(
        command: 'start',
        description: 'Start',
        botUserId: 7,
        botUsername: 'examplebot',
      );
      expect(
        BotCommandOption.formatCommand(cmd, showUsername: false),
        '/start',
      );
      expect(
        BotCommandOption.formatCommand(cmd, showUsername: true),
        '/start@examplebot',
      );
      // Bot without a public username falls back to the bare command.
      const anonymous = BotCommandOption(
        command: 'help',
        description: 'Help',
        botUserId: 8,
      );
      expect(
        BotCommandOption.formatCommand(anonymous, showUsername: true),
        '/help',
      );
    });

    test('parseTdList flattens group bot_commands wrappers', () {
      final parsed = BotCommandOption.parseTdList([
        {
          'bot_user_id': 7,
          'commands': [
            {'command': 'start', 'description': 'Start'},
            {'command': 'stats', 'description': 'Stats'},
          ],
        },
        {
          'bot_user_id': 8,
          'commands': [
            {'command': 'help', 'description': 'Help'},
          ],
        },
      ]);
      expect(parsed.map((c) => c.command), ['start', 'stats', 'help']);
      expect(parsed.map((c) => c.botUserId), [7, 7, 8]);
    });

    test('parseTdList keeps private flat botCommand entries', () {
      final parsed = BotCommandOption.parseTdList([
        {'command': 'start', 'description': 'Start'},
        {'command': 'help', 'description': 'Help'},
      ]);
      expect(parsed.map((c) => c.command), ['start', 'help']);
      expect(parsed.every((c) => c.botUserId == null), isTrue);
    });

    test('parseTdList drops empty commands and null input', () {
      expect(
        BotCommandOption.parseTdList([
          {
            'bot_user_id': 7,
            'commands': [
              {'command': '  ', 'description': 'Blank'},
              {'command': 'ok', 'description': 'OK'},
            ],
          },
        ]).map((c) => c.command),
        ['ok'],
      );
      expect(BotCommandOption.parseTdList(null), isEmpty);
    });
  });
}
