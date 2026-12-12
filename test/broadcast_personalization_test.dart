import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_gateway.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'l10n_completeness_test.dart' show localeTables;

void main() {
  test('UTF-16 offsets remain correct after repeated variables and emoji', () {
    final result = personalizeBroadcast(
      {
        'text': '😀 {{name}} - {{name}}!',
        'entities': [
          {
            'offset': 3,
            'length': 8,
            'type': {'@type': 'textEntityTypeBold'},
          },
          {
            'offset': 14,
            'length': 8,
            'type': {'@type': 'textEntityTypeItalic'},
          },
          {
            'offset': 0,
            'length': 23,
            'type': {'@type': 'textEntityTypeUnderline'},
          },
        ],
      },
      '李😀',
      'Hello',
    );
    expect(result['text'], '😀 李😀 - 李😀!');
    final e = result['entities'] as List;
    expect(e[0]['offset'], 3);
    expect(e[0]['length'], 3);
    expect(e[1]['offset'], 9);
    expect(e[1]['length'], 3);
    expect(e[2]['length'], 13);
  });
  test('names are inserted literally without interpreting markup or links', () {
    const name = '*Alice* [x](https://example.com)';
    final result = personalizeBroadcast(
      {'text': 'Hi {{name}}', 'entities': []},
      name,
      'Hello',
    );
    expect(result['text'], 'Hi $name');
    expect(result['entities'], isEmpty);
  });
  test('missing names use the captured fallback greeting', () {
    final result = personalizeBroadcast(
      {'text': '{{name}}!', 'entities': []},
      '  ',
      'friend',
    );
    expect(result['text'], 'friend!');
  });
  test('entities after and spanning the variable adjust correctly', () {
    final result = personalizeBroadcast(
      {
        'text': 'Hi {{name}} link',
        'entities': [
          {
            'offset': 0,
            'length': 11,
            'type': {'@type': 'textEntityTypeBold'},
          },
          {
            'offset': 12,
            'length': 4,
            'type': {
              '@type': 'textEntityTypeTextUrl',
              'url': 'https://example.com',
            },
          },
        ],
      },
      'A',
      'Hello',
    );
    expect(result['text'], 'Hi A link');
    expect((result['entities'] as List)[0]['length'], 4);
    expect((result['entities'] as List)[1]['offset'], 5);
    expect(
      (result['entities'] as List)[1]['type']['url'],
      'https://example.com',
    );
  });
  test(
    'Markdown parser protects only the variable, not the message formatting',
    () async {
      Map<String, dynamic>? request;
      final gateway = TdBroadcastGateway(
        execute: (r) {
          request = r;
          return {
            '@type': 'formattedText',
            'text': 'Hi {{name}}',
            'entities': [],
          };
        },
      );
      await gateway.parse('*Hi {{name}}*');
      expect(request!['text'], '*Hi NAVOBROADCASTNAMEPLACEHOLDER*');
    },
  );
  test(
    'broadcast strings exist and are nonempty in every supported language',
    () {
      final source = localeTables['en']!.keys
          .where((k) => k.startsWith('broadcast'))
          .toSet();
      expect(source, isNotEmpty);
      for (final entry in localeTables.entries) {
        expect(
          entry.value.keys.where((k) => k.startsWith('broadcast')).toSet(),
          source,
        );
        for (final key in source) {
          expect(entry.value[key]!.trim(), isNotEmpty);
        }
      }
    },
  );
  test(
    'variables inside code spans retain formatting without escape characters',
    () async {
      final gateway = TdBroadcastGateway(
        execute: (r) {
          final plain = (r['text'] as String).replaceAll('`', '');
          return {
            '@type': 'formattedText',
            'text': plain,
            'entities': [
              {
                'offset': 0,
                'length': plain.length,
                'type': {'@type': 'textEntityTypeCode'},
              },
            ],
          };
        },
      );
      final parsed = await gateway.parse('`{{name}}`');
      final personalized = personalizeBroadcast(parsed, 'Alice', 'Hello');
      expect(personalized['text'], 'Alice');
      expect((personalized['entities'] as List).single['length'], 5);
    },
  );
}
