import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_request_builders.dart';

void main() {
  test('poll request matches the current TDLib input poll schema', () {
    final poll = TdRequestBuilders.inputMessagePoll(
      question: 'Lunch?',
      options: const ['Rice', 'Noodles'],
    );

    expect(poll['@type'], 'inputMessagePoll');
    expect((poll['question'] as Map)['text'], 'Lunch?');
    expect(poll['is_anonymous'], isTrue);
    expect(poll['allows_multiple_answers'], isFalse);
    expect(poll['type'], {
      '@type': 'inputPollTypeRegular',
      'allow_adding_options': false,
    });

    final options = poll['options'] as List;
    expect(options, hasLength(2));
    expect(options.first, {
      '@type': 'inputPollOption',
      'text': {
        '@type': 'formattedText',
        'text': 'Rice',
        'entities': <Map<String, dynamic>>[],
      },
      'media': null,
    });
    expect(
      options.every((option) => (option as Map)['@type'] == 'inputPollOption'),
      isTrue,
    );
  });
}
