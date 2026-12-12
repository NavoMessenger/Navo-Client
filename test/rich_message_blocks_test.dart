import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> plain(String text) => {
  '@type': 'richTextPlain',
  'text': text,
};
Map<String, dynamic> paragraph(String text) => {
  '@type': 'pageBlockParagraph',
  'text': plain(text),
};
void main() {
  test(
    'rich message preserves photo, text, table, expandable quote and button order',
    () {
      final content = <String, dynamic>{
        '@type': 'messageRichMessage',
        'message': {
          'blocks': [
            {
              '@type': 'pageBlockPhoto',
              'photo': {
                'sizes': [
                  {
                    'width': 600,
                    'height': 800,
                    'photo': {'id': 123},
                  },
                ],
              },
            },
            {'@type': 'pageBlockSectionHeading', 'text': plain('Title 😀')},
            paragraph('Rating'),
            {
              '@type': 'pageBlockTable',
              'cells': [
                [
                  {'text': plain('Size'), 'is_header': false},
                  {'text': plain('15 GB')},
                ],
                [
                  {'text': plain('Storage')},
                  {'text': plain('Cloud')},
                ],
              ],
            },
            {
              '@type': 'pageBlockExpandableBlockQuote',
              'blocks': [paragraph('Synopsis')],
              'credit': null,
            },
            paragraph('#movie'),
            {
              '@type': 'pageBlockButtonRow',
              'buttons': [
                {
                  'text': plain('Get resource'),
                  'style': {'@type': 'buttonStylePrimary'},
                  'type': {
                    '@type': 'inlineKeyboardButtonTypeUrl',
                    'url': 'https://example.com/resource',
                  },
                },
              ],
            },
          ],
        },
      };
      final blocks = TDParse.richMessageBlocks(content);
      expect(blocks, hasLength(7));
      expect(blocks[0].photo?.image?.id, 123);
      expect(blocks[0].photo?.width, 600);
      expect(blocks[1].text, 'Title 😀');
      expect(blocks[1].entities.single.type, 'textEntityTypeBold');
      expect(blocks[1].entities.single.length, 'Title 😀'.length);
      expect(blocks[2].text, 'Rating');
      expect(blocks[3].tableRows.first.first.isHeader, isFalse);
      expect(blocks[4].text, 'Synopsis');
      expect(blocks[4].entities.single.type, 'textEntityTypeBlockQuote');
      expect(blocks[5].text, '#movie');
      expect(blocks[6].buttons.single.style, 'buttonStylePrimary');
      expect(blocks[6].buttons.single.url, 'https://example.com/resource');
      expect(TDParse.messageText(content), contains('Synopsis'));
    },
  );
  test(
    'cover preserves embedded photo and table caption stays with its table',
    () {
      final blocks = TDParse.richMessageBlocks({
        '@type': 'messageRichMessage',
        'message': {
          'blocks': [
            {'@type': 'pageBlockCover', 'cover': paragraph('Cover')},
            {
              '@type': 'pageBlockTable',
              'cells': [
                [
                  {'text': plain('Value')},
                ],
              ],
              'caption': {'text': plain('Caption')},
            },
            paragraph('After'),
          ],
        },
      });
      expect(blocks.map((b) => b.text), ['Cover', '', 'After']);
      expect(blocks[1].caption, 'Caption');
    },
  );
}
