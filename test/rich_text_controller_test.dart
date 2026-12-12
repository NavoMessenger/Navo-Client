import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/emoji_text_controller.dart';

void main() {
  group('EmojiTextEditingController rich text', () {
    test('toggles selected formatting into TDLib entities', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'hello world';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      controller.toggleFormat('textEntityTypeBold');

      final (text, entities) = controller.toFormatted();
      expect(text, 'hello world');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 5);
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});

      // toggleFormat collapses the caret to the end of the range.
      controller.toggleFormat('textEntityTypeBold', start: 0, end: 5);
      expect(controller.toFormatted().$2, isEmpty);
    });

    test('remaps formatting offsets across custom emoji fallback text', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'a ';
      controller.selection = const TextSelection.collapsed(offset: 2);
      controller.insertCustomEmoji(123, '🙂');
      controller.insertText(' b');
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      controller.toggleFormat('textEntityTypeItalic');

      final (text, entities) = controller.toFormatted();
      expect(text, 'a 🙂 b');
      expect(
        entities,
        contains(
          allOf([
            containsPair('offset', 2),
            containsPair('length', '🙂'.length),
            containsPair('type', {
              '@type': 'textEntityTypeCustomEmoji',
              'custom_emoji_id': '123',
            }),
          ]),
        ),
      );
      expect(
        entities,
        contains(
          allOf([
            containsPair('offset', 0),
            containsPair('length', text.length),
            containsPair('type', {'@type': 'textEntityTypeItalic'}),
          ]),
        ),
      );
    });

    test('shifts entity ranges when editing before formatted text', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'hello';
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 4,
      );
      controller.toggleFormat('textEntityTypeUnderline');
      controller.selection = const TextSelection.collapsed(offset: 0);
      controller.insertText('A');

      final (text, entities) = controller.toFormatted();
      expect(text, 'Ahello');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 2);
      expect(entities.single['length'], 3);
      expect(entities.single['type'], {'@type': 'textEntityTypeUnderline'});
    });

    test('applies formatting via explicit range after selection collapses', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'hello world';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      // Simulate context-menu click clearing the live selection first.
      controller.selection = const TextSelection.collapsed(offset: 5);
      controller.toggleFormat('textEntityTypeBold', start: 0, end: 5);

      final (text, entities) = controller.toFormatted();
      expect(text, 'hello world');
      expect(entities, hasLength(1));
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 5);
      expect(controller.selection.baseOffset, 5);
      expect(controller.selection.extentOffset, 5);
      expect(controller.selection.isCollapsed, isTrue);
    });

    test('applies text URL payload and clears selection formatting', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'open link here';
      controller.selection = const TextSelection(
        baseOffset: 5,
        extentOffset: 9,
      );
      controller.applyTextUrl('https://t.me');
      final (text, entities) = controller.toFormatted();
      expect(text, 'open link here');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 5);
      expect(entities.single['length'], 4);
      expect(entities.single['type'], {
        '@type': 'textEntityTypeTextUrl',
        'url': 'https://t.me',
      });

      controller.clearFormattingInSelection(start: 5, end: 9);
      expect(controller.toFormatted().$2, isEmpty);
    });

    test('applies date/time entity with unix payload', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.applyDateTime(unixTime: 1_700_000_000, label: '2023-11-14');
      final (text, entities) = controller.toFormatted();
      expect(text, '2023-11-14');
      expect(entities, hasLength(1));
      expect(entities.single['type']['@type'], 'textEntityTypeDateTime');
      expect(entities.single['type']['unix_time'], 1_700_000_000);
      expect(
        entities.single['type']['formatting_type']['@type'],
        'dateTimeFormattingTypeAbsolute',
      );
    });

    test('keeps selected date label unchanged in the outgoing entity', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = '日历测试';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      controller.applyDateTime(unixTime: 1_790_784_000, label: 'Sep 30, 2026');

      final (text, entities) = controller.toFormatted();
      expect(text, '日历测试');
      expect(entities, hasLength(1));
      final type = entities.single['type'] as Map<String, dynamic>;
      expect(type['@type'], 'textEntityTypeDateTime');
      expect(type['unix_time'], 1_790_784_000);
      expect(type.containsKey('formatting_type'), isFalse);
    });

    test('typing inside a formatted range extends the format', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'hello';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      controller.toggleFormat('textEntityTypeBold');
      controller.selection = const TextSelection.collapsed(offset: 2);
      controller.insertText('X');

      final (text, entities) = controller.toFormatted();
      expect(text, 'heXllo');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 6);
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});
    });

    test(
      'caret at the end of a formatted range extends; before it does not',
      () {
        final atEnd = EmojiTextEditingController();
        addTearDown(atEnd.dispose);
        atEnd.text = 'hello';
        atEnd.selection = const TextSelection(baseOffset: 1, extentOffset: 5);
        atEnd.toggleFormat('textEntityTypeBold');
        atEnd.selection = const TextSelection.collapsed(offset: 5);
        atEnd.insertText('!');
        expect(atEnd.toFormatted().$1, 'hello!');
        expect(atEnd.toFormatted().$2.single['offset'], 1);
        expect(atEnd.toFormatted().$2.single['length'], 5);

        final atStart = EmojiTextEditingController();
        addTearDown(atStart.dispose);
        atStart.text = 'hello';
        atStart.selection = const TextSelection(baseOffset: 1, extentOffset: 5);
        atStart.toggleFormat('textEntityTypeBold');
        atStart.selection = const TextSelection.collapsed(offset: 1);
        atStart.insertText('X');
        expect(atStart.toFormatted().$1, 'hXello');
        // 光标在实体开头：新字符不继承，实体整体后移。
        expect(atStart.toFormatted().$2.single['offset'], 2);
        expect(atStart.toFormatted().$2.single['length'], 4);
      },
    );

    test('backspacing inside a formatted range shrinks, never drops', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'hello';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      controller.toggleFormat('textEntityTypeBold');
      // 删除中间的 'l'（选区 [2,3) 替换为空）。
      controller.value = const TextEditingValue(
        text: 'helo',
        selection: TextSelection.collapsed(offset: 2),
      );

      final (text, entities) = controller.toFormatted();
      expect(text, 'helo');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 4);
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});
    });

    test('selection replace across format boundary splits correctly', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'ab cd';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      controller.toggleFormat('textEntityTypeBold');
      // 选中 [1,4)（'b c'，横跨加粗与纯文本）替换为 'X'。
      controller.value = const TextEditingValue(
        text: 'aXd',
        selection: TextSelection.collapsed(offset: 2),
      );

      final (text, entities) = controller.toFormatted();
      expect(text, 'aXd');
      // 加粗部分只剩 'aX'（新文本继承光标处样式），右侧 'c' 原本无格式。
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 2);
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});
    });

    test('IME composing inherits caret format and commits cleanly', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'ab';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      controller.toggleFormat('textEntityTypeBold');
      // 合成阶段：在加粗末尾输入拼音 "ni"。
      controller.value = const TextEditingValue(
        text: 'abni',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4),
      );
      expect(controller.toFormatted().$2.single['length'], 4);

      // 提交：合成区替换为最终汉字。
      controller.value = const TextEditingValue(
        text: 'ab你',
        selection: TextSelection.collapsed(offset: 3),
      );
      final (text, entities) = controller.toFormatted();
      expect(text, 'ab你');
      expect(entities, hasLength(1));
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 3);
      expect(entities.single['type'], {'@type': 'textEntityTypeBold'});
    });

    test('custom emoji adjacency edits keep offsets valid and prune codes', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      controller.text = 'a';
      controller.selection = const TextSelection.collapsed(offset: 1);
      controller.insertCustomEmoji(7, '👍');
      controller.selection = const TextSelection.collapsed(offset: 2);
      controller.insertText('b');

      expect(controller.toFormatted().$1, 'a👍b');
      // 退格删除 'b'，再删除表情本身：toFormatted 不再输出自定义表情实体。
      controller.value = const TextEditingValue(
        text: 'a\uE000',
        selection: TextSelection.collapsed(offset: 2),
      );
      controller.value = const TextEditingValue(
        text: 'a',
        selection: TextSelection.collapsed(offset: 1),
      );
      final (text, entities) = controller.toFormatted();
      expect(text, 'a');
      expect(
        entities.where(
          (e) => e['type']['@type'] == 'textEntityTypeCustomEmoji',
        ),
        isEmpty,
      );
    });
  });
}
