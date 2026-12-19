import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_text_selection_sheet.dart';
import 'package:navo/chat/telegram_rich_text.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  testWidgets('message selection sheet uses one native editable host', (
    tester,
  ) async {
    final message = ChatMessage(
      id: 42,
      isOutgoing: false,
      text: '中文消息 with emoji 🙂\n第二行 t.me/News @Alice https://navo.social/Bob',
      date: 1,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(body: MessageTextSelectionSheet(message: message)),
      ),
    );

    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      message.text,
    );
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(EditableText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection-only rich text uses one native selection host', (
    tester,
  ) async {
    const text = '正文\n引用内容\n后续链接 https://example.com';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: const Scaffold(
          body: TelegramRichText(
            text: text,
            entities: [
              MessageTextEntity(
                offset: 3,
                length: 4,
                type: 'textEntityTypeBlockQuote',
              ),
            ],
            selectable: true,
            selectionOnly: true,
          ),
        ),
      ),
    );

    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.byType(SelectableText).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
