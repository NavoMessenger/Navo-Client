import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/gift/local_gift_style_store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'ordered rich body renders once and embedded button remains actionable',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final button = MessageButton(
        text: 'Get resource',
        type: 'inlineKeyboardButtonTypeUrl',
        url: 'https://example.com',
        style: 'buttonStylePrimary',
      );
      MessageButton? pressed;
      TdFileRef? opened;
      final poster = TdFileRef(id: 0);
      final message = ChatMessage(
        id: 1,
        date: 1,
        isOutgoing: false,
        contentType: 'messageRichMessage',
        text: 'FLATTENED SUMMARY',
        richBlocks: [
          RichMessageBlock(
            photo: MediaAttachment(image: poster, width: 600, height: 1600),
          ),
          const RichMessageBlock(text: 'Title'),
          const RichMessageBlock.table([
            [
              RichMessageTableCell(text: 'Size'),
              RichMessageTableCell(text: '15 GB'),
            ],
            [
              RichMessageTableCell(text: 'Storage'),
              RichMessageTableCell(text: 'Cloud'),
            ],
          ]),
          const RichMessageBlock(
            text: 'Synopsis',
            entities: [
              MessageTextEntity(
                offset: 0,
                length: 8,
                type: 'textEntityTypeBlockQuote',
              ),
            ],
          ),
          RichMessageBlock(buttons: [button]),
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
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 400,
                  child: MessageBubble(
                    message: message,
                    peerTitle: 'Channel',
                    isGroup: false,
                    isChannel: true,
                    animationsActive: false,
                    onButtonTap: (_, b) => pressed = b,
                    onOpenRichImage: (_, image) => opened = image,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('FLATTENED SUMMARY'), findsNothing);
      final photo = find.byKey(const ValueKey(('rich-photo', 1, 0)));
      expect(photo, findsOneWidget);
      final size = tester.getSize(photo);
      expect(size.height, lessThanOrEqualTo(chatMediaMaxHeight(size.width)));
      expect(size.height / size.width, lessThan(1600 / 600));
      await tester.tap(photo);
      expect(opened, same(poster));
      final table = find.byType(Table);
      expect(table, findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Title')).dy,
        lessThan(tester.getTopLeft(table).dy),
      );
      expect(
        tester.getTopLeft(table).dy,
        lessThan(tester.getTopLeft(find.text('Synopsis')).dy),
      );
      await tester.ensureVisible(find.text('Get resource'));
      await tester.tap(find.text('Get resource'));
      expect(pressed, same(button));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
}
