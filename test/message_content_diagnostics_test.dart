import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/message_content_diagnostics.dart';

void main() {
  test('schema summaries exclude text, ids, tokens, URLs and callback data', () {
    final summary = MessageContentDiagnostics.describe(
      {
        '@type': 'messageGame',
        'game': {
          '@type': 'game',
          'id': 123456789,
          'title': 'PRIVATE TITLE',
          'text': {
            '@type': 'formattedText',
            'text': 'PRIVATE MESSAGE',
            'entities': [],
          },
          'description': 'https://private.invalid/token',
        },
      },
      {
        '@type': 'replyMarkupInlineKeyboard',
        'rows': [
          [
            {
              'text': 'PRIVATE BUTTON',
              'type': {
                '@type': 'inlineKeyboardButtonTypeCallbackGame',
                'data': 'SECRET DATA',
              },
            },
          ],
        ],
      },
    );
    expect(
      summary,
      'formattedText,game,inlineKeyboardButtonTypeCallbackGame,messageGame,replyMarkupInlineKeyboard',
    );
    for (final secret in [
      'PRIVATE',
      'SECRET',
      '123456789',
      'https:',
      'token',
    ]) {
      expect(summary, isNot(contains(secret)));
    }
  });
  test(
    'unsupported content is distinguished from unsupported nested blocks',
    () {
      expect(
        MessageContentDiagnostics.describe({
          '@type': 'messageUnsupported',
        }, null),
        'messageUnsupported',
      );
      expect(
        MessageContentDiagnostics.describe({
          '@type': 'messageRichMessage',
          'message': {
            '@type': 'richMessage',
            'blocks': [
              {'@type': 'pageBlockUnsupported'},
            ],
          },
        }, null),
        'messageRichMessage,pageBlockUnsupported,richMessage',
      );
    },
  );
}
