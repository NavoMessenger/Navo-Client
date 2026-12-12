import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('draftComposerText returns real text only (legacy shape)', () {
    final draft = {
      '@type': 'draftMessage',
      'input_message_text': {
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': 'hello draft'},
      },
    };
    expect(TDParse.draftComposerText(draft), 'hello draft');
    expect(TDParse.draftText(draft), 'hello draft');
  });

  test('draftComposerText reads current draftMessageContentText', () {
    final draft = {
      '@type': 'draftMessage',
      'content': {
        '@type': 'draftMessageContentText',
        'text': {'@type': 'formattedText', 'text': 'new api draft'},
      },
      'reply_to': {
        '@type': 'inputMessageReplyToMessage',
        'message_id': 7,
      },
    };
    expect(TDParse.draftComposerText(draft), 'new api draft');
    expect(TDParse.draftText(draft), 'new api draft');
  });

  test('reply-only draft: list shows marker, composer stays empty', () {
    final draft = {
      '@type': 'draftMessage',
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'chat_id': 1,
        'message_id': 2,
      },
      'content': {
        '@type': 'draftMessageContentText',
        'text': {'@type': 'formattedText', 'text': ''},
      },
    };
    expect(TDParse.draftComposerText(draft), '');
    expect(TDParse.draftText(draft), '…');
  });

  test('null draft yields empty for both helpers', () {
    expect(TDParse.draftComposerText(null), '');
    expect(TDParse.draftText(null), '');
  });

  test('whitespace-only draft text is preserved for composer', () {
    final draft = {
      '@type': 'draftMessage',
      'content': {
        '@type': 'draftMessageContentText',
        'text': {'@type': 'formattedText', 'text': '  '},
      },
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'message_id': 9,
      },
    };
    // trim is empty → list falls back to reply marker; composer keeps raw text.
    expect(TDParse.draftComposerText(draft), '  ');
    expect(TDParse.draftText(draft), '…');
  });

  test('draftMessagePayload uses content schema', () {
    final payload = TDParse.draftMessagePayload(
      text: 'hi',
      replyMessageId: 3,
    );
    expect(payload['@type'], 'draftMessage');
    expect(payload['content']?['@type'], 'draftMessageContentText');
    expect(payload['content']?['text']?['text'], 'hi');
    expect(payload['reply_to']?['message_id'], 3);
    expect(payload.containsKey('input_message_text'), isFalse);
  });

  test('draftTopicId is null for chat-level drafts', () {
    expect(TDParse.draftTopicId(0), isNull);
    expect(TDParse.draftTopicId(99)?['@type'], 'messageTopicThread');
    expect(TDParse.draftTopicId(99)?['message_thread_id'], 99);
  });
}
