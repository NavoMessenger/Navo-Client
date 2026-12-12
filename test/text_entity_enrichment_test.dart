import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/text_entity_enrichment.dart';

Map<String, dynamic> entity(
  String type,
  int offset,
  int length, {
  int? unixTime,
}) => {
  '@type': 'textEntity',
  'offset': offset,
  'length': length,
  'type': {'@type': type, 'unix_time': ?unixTime},
};

void main() {
  test('normalizes an explicit date entity for an outgoing message', () {
    final result = mergeDetectedTextEntities(const [], [
      entity('textEntityTypeDateTime', 8, 16, unixTime: 1_800_000_000),
    ]);

    expect(result, hasLength(1));
    expect(result.single['type']['@type'], 'textEntityTypeDateTime');
    expect(result.single['type']['unix_time'], 1_800_000_000);
    expect(result.single['type'].containsKey('formatting_type'), isFalse);
  });

  test('keeps a detected date nested inside explicit bold formatting', () {
    final result = mergeDetectedTextEntities(
      [entity('textEntityTypeBold', 0, 24)],
      [entity('textEntityTypeDateTime', 8, 16, unixTime: 1_800_000_000)],
    );

    expect(result.map((e) => e['type']['@type']), [
      'textEntityTypeBold',
      'textEntityTypeDateTime',
    ]);
  });

  test('does not duplicate or overlap competing semantic entities', () {
    final date = entity(
      'textEntityTypeDateTime',
      0,
      10,
      unixTime: 1_800_000_000,
    );
    expect(mergeDetectedTextEntities([date], [date]), hasLength(1));
    expect(
      mergeDetectedTextEntities(
        [entity('textEntityTypeTextUrl', 0, 10)],
        [date],
      ),
      hasLength(1),
    );
  });
}
