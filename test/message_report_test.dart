import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/message_report.dart';

void main() {
  test('builds the exact reportChat request for the current step', () {
    const draft = MessageReportDraft(
      messageIds: [11, 22],
      optionId: 'spam-child',
      text: 'details',
    );

    expect(draft.toRequest(-1001), {
      '@type': 'reportChat',
      'chat_id': -1001,
      'option_id': 'spam-child',
      'message_ids': [11, 22],
      'text': 'details',
    });
  });

  test('parses server options in their original order and wording', () {
    final step =
        parseMessageReportStep({
              '@type': 'reportChatResultOptionRequired',
              'title': 'WHAT IS WRONG?',
              'options': [
                {'@type': 'reportOption', 'id': 'a', 'text': 'First reason'},
                {'@type': 'reportOption', 'id': 'b', 'text': 'Second reason'},
              ],
            })
            as MessageReportOptionsRequired;

    expect(step.title, 'WHAT IS WRONG?');
    expect(step.options.map((option) => option.id), ['a', 'b']);
    expect(step.options.map((option) => option.text), [
      'First reason',
      'Second reason',
    ]);
  });

  test('parses text, message-selection, and completion steps', () {
    final required =
        parseMessageReportStep({
              '@type': 'reportChatResultTextRequired',
              'option_id': 'other',
              'is_optional': false,
            })
            as MessageReportTextRequired;
    expect(required.optionId, 'other');
    expect(required.isOptional, isFalse);

    expect(
      parseMessageReportStep({'@type': 'reportChatResultMessagesRequired'}),
      isA<MessageReportMessagesRequired>(),
    );
    expect(
      parseMessageReportStep({'@type': 'reportChatResultOk'}),
      isA<MessageReportComplete>(),
    );
  });

  test('draft keeps selected reason while reported messages change', () {
    const draft = MessageReportDraft(
      messageIds: [11],
      optionId: 'copyright',
      text: 'original work',
    );
    final updated = draft.copyWith(messageIds: [11, 22, 33]);

    expect(updated.messageIds, [11, 22, 33]);
    expect(updated.optionId, 'copyright');
    expect(updated.text, 'original work');
  });

  test('unknown response is not treated as a successful report', () {
    expect(() => parseMessageReportStep({'@type': 'ok'}), throwsStateError);
  });

  test(
    'view model submits one step without choosing an option itself',
    () async {
      final requests = <Map<String, dynamic>>[];
      final model = ChatViewModel(
        chatId: -1001,
        title: 'Report test',
        markReadOnOpen: false,
        conversationQuery: (request, _, _) async {
          requests.add(request);
          return {
            '@type': 'reportChatResultOptionRequired',
            'title': 'Choose',
            'options': [
              {'@type': 'reportOption', 'id': 'spam', 'text': 'Spam'},
            ],
          };
        },
      );
      addTearDown(model.dispose);

      final step = await model.submitMessageReport(
        const MessageReportDraft(messageIds: [77]),
      );

      expect(step, isA<MessageReportOptionsRequired>());
      expect(requests, hasLength(1));
      expect(requests.single['option_id'], '');
      expect(requests.single['message_ids'], [77]);
    },
  );
}
