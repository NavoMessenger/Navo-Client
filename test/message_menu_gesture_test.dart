import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_action_menu.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_content_sections.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    final desktop =
        platform == TargetPlatform.macOS || platform == TargetPlatform.windows;
    for (final secondary in [false, if (desktop) true]) {
      testWidgets('message body menu once on $platform secondary=$secondary', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        addTearDown(theme.dispose);
        final calls = <Rect?>[];
        final message =
            ChatMessage(
                id: 1,
                isOutgoing: false,
                date: 1,
                contentType: 'messageText',
                text: 'Normal message body with a link https://example.org',
              )
              ..replyToPreview = 'Quoted message'
              ..replyToMessageId = 42;
        var replyOpened = false;
        var imageOpened = false;
        Future<void> show(ChatMessage message) => tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: Scaffold(
                body: MessageBubble(
                  message: message,
                  peerTitle: 'Chat',
                  isGroup: false,
                  onOpenImage: (_) => imageOpened = true,
                  onOpenReply: (_) => replyOpened = true,
                  onLongPress: (m, rect, source, [selected]) {
                    expect(m, same(message));
                    expect(source, MessageActionSource.normal);
                    calls.add(rect);
                  },
                ),
              ),
            ),
          ),
        );
        Future<void> checkMenu(Offset point, {bool hold = false}) async {
          calls.clear();
          final press = await tester.startGesture(
            point,
            kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
            buttons: secondary ? kSecondaryMouseButton : kPrimaryButton,
          );
          if (!secondary || hold) {
            await tester.pump(
              kLongPressTimeout + const Duration(milliseconds: 100),
            );
          }
          await press.up();
          await tester.pumpAndSettle();
          expect(calls, hasLength(1));
          if (secondary) expect(calls.single?.topLeft, point);
        }

        await show(message);
        final body = find.byType(MessageTextContent);
        final quote = find.byType(MessageReplyContent);
        await tester.tap(quote);
        await tester.pump();
        expect(replyOpened, isTrue);
        expect(calls, isEmpty);
        await checkMenu(tester.getCenter(body), hold: true);
        await checkMenu(tester.getCenter(quote));

        await show(
          ChatMessage(
            id: 2,
            isOutgoing: false,
            date: 1,
            contentType: 'messagePhoto',
            image: TdFileRef(id: 0),
            imageWidth: 240,
            imageHeight: 120,
            text: 'Photo caption with a link https://example.org',
          ),
        );
        final caption = tester.getRect(body);
        final imageCenter = caption.topCenter - const Offset(0, 60);
        await tester.tapAt(imageCenter);
        await tester.pump();
        expect(imageOpened, isTrue);
        await checkMenu(imageCenter);
        await checkMenu(caption.center);
        await tester.pumpWidget(const SizedBox());
      }, variant: TargetPlatformVariant({platform}));
    }
  }

  for (final selectable in [false, true]) {
    testWidgets('command tap and drag with selectable=$selectable', (
      tester,
    ) async {
      final menus = <Offset?>[];
      final commands = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Center(
              child: MessageTextContent(
                text: '/start',
                entities: const [
                  MessageTextEntity(
                    offset: 0,
                    length: 6,
                    type: 'textEntityTypeBotCommand',
                  ),
                ],
                color: Colors.black,
                linkColor: Colors.blue,
                selectable: selectable,
                onMessageMenu: menus.add,
                onBotCommandTap: commands.add,
              ),
            ),
          ),
        ),
      );
      final body = find.byType(MessageTextContent);
      await tester.tap(body);
      await tester.pump();
      expect(commands, ['/start']);
      expect(menus, isEmpty);
      await tester.drag(body, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(menus, isEmpty);
      if (selectable) {
        final center = tester.getCenter(body);
        final drag = await tester.startGesture(
          tester.getTopLeft(body) + const Offset(2, 8),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(22, 0));
        await tester.pump();
        await drag.moveBy(const Offset(22, 0));
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          tester
              .state<EditableTextState>(find.byType(EditableText))
              .textEditingValue
              .selection
              .isCollapsed,
          isFalse,
        );
        expect(menus, isEmpty);
        final click = await tester.startGesture(
          center,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await click.up();
        await tester.pumpAndSettle();
        expect(menus, [center]);
        expect(commands, ['/start']);
      }
    });
  }
}
