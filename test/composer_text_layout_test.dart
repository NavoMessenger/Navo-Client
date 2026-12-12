import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_text_layout.dart';

void main() {
  final font = Platform.environment['NAVO_TEST_FONT'];
  setUpAll(() async {
    if (font == null) return;
    final loader = FontLoader('ComposerTestFont')
      ..addFont(
        Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
      );
    await loader.load();
  });
  for (final caption in [false, true]) {
    for (final scale in [1.0, 1.4]) {
      testWidgets('line and caret centered caption=$caption scale=$scale', (
        tester,
      ) async {
        final style = TextStyle(
          fontFamily: font == null ? null : 'ComposerTestFont',
          fontSize: caption ? 15 : 17,
          height: caption ? 1.25 : 1.35,
        );
        final controller = TextEditingController();
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 320,
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 4,
                      textAlignVertical: TextAlignVertical.center,
                      style: style,
                      strutStyle: ComposerTextLayout.strut(style),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: true,
                        fillColor: const Color(0xffdce9df),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                        hintText: '发送消息...',
                        hintStyle: style,
                        contentPadding: caption
                            ? ComposerTextLayout.captionPadding
                            : ComposerTextLayout.padding,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        for (final text in ['', '然后去引流', 'Hello world', '中文 English']) {
          controller.text = text;
          await tester.pump();
          final editable = tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable;
          final caret = editable.getLocalRectForCaret(
            const TextPosition(offset: 0),
          );
          expect(
            (editable.localToGlobal(caret.center).dy -
                    tester.getRect(find.byType(TextField)).center.dy)
                .abs(),
            lessThanOrEqualTo(1),
          );
          expect(tester.takeException(), isNull);
        }
        if (font != null) {
          await expectLater(
            find.byType(TextField),
            matchesGoldenFile(
              'goldens/composer_${caption ? "caption" : "chat"}_$scale.png',
            ),
          );
        }
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
    }
  }

  for (final scale in [0.8, 1.0, 1.4]) {
    testWidgets(
      'chat caret stays centered in the 40px composer at scale=$scale',
      (tester) async {
        final style = TextStyle(
          fontFamily: font == null ? null : 'ComposerTestFont',
          fontSize: 16,
          height: 1.35,
        );
        final controller = TextEditingController(text: '你好啊。');
        const rowKey = ValueKey('composer-row');
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    key: rowKey,
                    width: 320,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 40),
                            child: TextField(
                              controller: controller,
                              minLines: 1,
                              maxLines: 4,
                              textAlignVertical: TextAlignVertical.center,
                              style: style,
                              strutStyle: ComposerTextLayout.strut(style),
                              decoration: InputDecoration(
                                isCollapsed: true,
                                contentPadding: ComposerTextLayout.paddingFor(
                                  TextScaler.linear(scale),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 40, height: 40),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final editable = tester
            .state<EditableTextState>(find.byType(EditableText))
            .renderEditable;
        final caret = editable.getLocalRectForCaret(
          const TextPosition(offset: 0),
        );
        final caretCenter = editable.localToGlobal(caret.center).dy;
        final rowCenter = tester.getRect(find.byKey(rowKey)).center.dy;
        expect((caretCenter - rowCenter).abs(), lessThanOrEqualTo(1));
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }
}
