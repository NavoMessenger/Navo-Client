import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_text_selection.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('selection returns visible text and hidden link target', () {
    const text = '查看官网';
    const entities = [
      MessageTextEntity(
        offset: 2,
        length: 2,
        type: 'textEntityTypeTextUrl',
        url: 'https://example.com',
      ),
    ];
    final selection = messageTextSelection(text, entities, 0, text.length);
    expect(selection.text, text);
    expect(selection.linkTargets, ['https://example.com']);
  });

  test('selection normalises bare URLs and keeps order without duplicates', () {
    const text = 'a.example.com b.example.com a.example.com';
    final selection = messageTextSelection(text, const [], 0, text.length);
    expect(selection.linkTargets, [
      'https://a.example.com',
      'https://b.example.com',
    ]);
  });

  test('partial selection still reports an intersecting link', () {
    const text = 'https://example.com';
    const entities = [
      MessageTextEntity(offset: 0, length: 19, type: 'textEntityTypeUrl'),
    ];
    final selection = messageTextSelection(text, entities, 4, 10);
    expect(selection.text, 's://ex');
    expect(selection.linkTargets, ['https://example.com']);
  });
}
