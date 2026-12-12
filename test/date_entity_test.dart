import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/date_entity_actions.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('zh_CN');
  });

  group('date entity unix_time', () {
    test('textEntities keeps unix_time for textEntityTypeDateTime', () {
      final entities = TDParse.textEntities({
        '@type': 'formattedText',
        'text': 'Meet on Jul 30',
        'entities': [
          {
            '@type': 'textEntity',
            'offset': 8,
            'length': 6,
            'type': {
              '@type': 'textEntityTypeDateTime',
              'unix_time': 1753838820,
              'formatting_type': {
                '@type': 'dateTimeFormattingTypeAbsolute',
              },
            },
          },
        ],
      });

      expect(entities, hasLength(1));
      expect(entities.single.type, 'textEntityTypeDateTime');
      expect(entities.single.isDateTime, isTrue);
      expect(entities.single.unixTime, 1753838820);
    });

    test('message parse preserves date entity unix_time', () {
      final message = TDParse.message({
        '@type': 'message',
        'id': 42,
        'date': 1,
        'is_outgoing': true,
        'content': {
          '@type': 'messageText',
          'text': {
            '@type': 'formattedText',
            'text': '2026年7月30日 09:27',
            'entities': [
              {
                '@type': 'textEntity',
                'offset': 0,
                'length': 16,
                'type': {
                  '@type': 'textEntityTypeDateTime',
                  'unix_time': 1753838820,
                },
              },
            ],
          },
        },
      });

      expect(message, isNotNull);
      expect(message!.textEntities.single.unixTime, 1753838820);
      expect(message.textEntities.single.isDateTime, isTrue);
    });

    test('composer send payload keeps the explicit date entity', () {
      final input = buildComposerInputMessageText(
        text: '2026年10月1日 09:30',
        entities: const [
          {
            '@type': 'textEntity',
            'offset': 0,
            'length': 16,
            'type': {
              '@type': 'textEntityTypeDateTime',
              'unix_time': 1790818200,
              'formatting_type': {
                '@type': 'dateTimeFormattingTypeAbsolute',
                'time_precision': {'@type': 'dateTimePartPrecisionShort'},
                'date_precision': {'@type': 'dateTimePartPrecisionLong'},
                'show_day_of_week': false,
              },
            },
          },
        ],
      );

      final formatted = input['text'] as Map<String, dynamic>;
      final entities = formatted['entities'] as List<Map<String, dynamic>>;
      expect(formatted['@type'], 'formattedText');
      expect(entities.single['type']['@type'], 'textEntityTypeDateTime');
      expect(entities.single['type']['unix_time'], 1790818200);
    });
  });

  group('date entity header', () {
    test('formats date-only without clock', () {
      final when = DateTime(2026, 7, 30);
      expect(dateEntityIncludeTime(when), isFalse);
      expect(formatDateEntityHeader(when, 'zh_CN'), contains('2026'));
      expect(formatDateEntityHeader(when, 'zh_CN'), isNot(contains(':')));
    });

    test('formats date with time', () {
      final when = DateTime(2026, 7, 30, 9, 27);
      expect(dateEntityIncludeTime(when), isTrue);
      final header = formatDateEntityHeader(when, 'zh_CN');
      expect(header, contains('2026'));
      expect(header, contains('09:27'));
    });
  });
}
