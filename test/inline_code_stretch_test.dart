import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/telegram_rich_text.dart';
import 'package:navo/gift/local_gift_style_store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Finder codeChip() => find.byWidgetPredicate((w) {
    if (w is DecoratedBox) {
      final d = w.decoration;
      return d is BoxDecoration &&
          d.borderRadius == BorderRadius.circular(4) &&
          d.color != null &&
          d.color!.a > 0;
    }
    return false;
  });

  testWidgets('inline code chip stays compact inside text bubble', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final message = ChatMessage(
      id: 1,
      isOutgoing: false,
      text: '来自 @pppphhh8888 的红包',
      date: 1,
      textEntities: const [
        MessageTextEntity(
          offset: 3,
          length: 12,
          type: 'textEntityTypeCode',
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<LocalGiftStyleStore>.value(
            value: LocalGiftStyleStore.shared,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 800,
                child: MessageBubble(
                  message: message,
                  peerTitle: 'NavoMessenger',
                  isGroup: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Desktop now uses the same selectable paragraph as captions. Measure the
    // actual selected code range rather than requiring a separate Text widget.
    final state = tester.state<EditableTextState>(find.byType(EditableText).first);
    final boxes = state.renderEditable.getBoxesForSelection(
      const TextSelection(baseOffset: 3, extentOffset: 15));
    expect(boxes, isNotEmpty);
    final width = boxes.map((b) => b.right - b.left).reduce((a, b) => a + b);
    expect(width, greaterThan(0));
    expect(width, lessThan(260));
    expect(tester.takeException(), isNull);

  });

  testWidgets('inline code chip stays compact inside rich caption', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<LocalGiftStyleStore>.value(
            value: LocalGiftStyleStore.shared,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 800,
                child: TelegramRichText(
                  text: '最高：¥21.29\n领取榜：\n🥇 @pppphhh8888 ¥9.71💵\n🥈 @DB777666 ¥9.36💵',
                  entities: [
                    MessageTextEntity(
                      offset: 18,
                      length: 12,
                      type: 'textEntityTypeCode',
                    ),
                    MessageTextEntity(
                      offset: 42,
                      length: 11,
                      type: 'textEntityTypeCode',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chipBox = tester.renderObject<RenderBox>(find.text('@pppphhh8888'));
    debugPrint('caption chip width = ${chipBox.size.width}');
    expect(chipBox.size.width, lessThan(200));

    final chipChip = tester.renderObject<RenderBox>(codeChip().first);
    debugPrint('caption chip container width = ${chipChip.size.width}');
    expect(chipChip.size.width, lessThan(260));
  });
}
