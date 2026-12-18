import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/link_handler.dart';
import 'package:navo/components/photo_avatar.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_content_sections.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/gift/local_gift_style_store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'all video card surfaces play while inner links and drag selection retain their actions',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      const mention = '@preview_bot';
      const description = 'Contact $mention for support';
      final message = ChatMessage(
        id: 906,
        chatId: -10055,
        isOutgoing: false,
        text: 'https://example.com/video',
        date: 1,
        linkPreview: MessageLinkPreview(
          url: 'https://example.com/video',
          displayUrl: 'example.com/video',
          siteName: 'FxTwitter',
          title: 'Preview video',
          description: description,
          video: TdFileRef(id: 500),
          image: TdFileRef(id: 0),
          imageWidth: 360,
          imageHeight: 640,
          descriptionEntities: const [
            MessageTextEntity(
              offset: 8,
              length: 12,
              type: 'textEntityTypeMention',
            ),
          ],
        ),
      );
      var plays = 0;
      var selection = '';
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
              body: MessageBubble(
                message: message,
                peerTitle: 'Preview',
                isGroup: false,
                animationsActive: false,
                onTextSelectionChanged: (value) => selection = value ?? '',
                onPlayVideo: (m) {
                  expect(m, same(message));
                  plays++;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final before = Map.of(TelegramLinkDiagnostics.debugSnapshot);
      await tester.tap(find.text('FxTwitter'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 1);
      await tester.tap(find.text('Preview video'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 2);
      await tester.tap(find.byType(TDImage));
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 3);
      await tester.tapAt(
        tester.getRect(find.byType(TDImage)).topLeft + const Offset(8, 8),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 4);
      final card = tester.getRect(
        find.byKey(ValueKey(('link-preview', message.id))),
      );
      await tester.tapAt(card.bottomRight - const Offset(8, 8));
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 5);
      final paragraph = find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == 'Contact navo.social/preview_bot for support',
      );
      final render = tester.renderObject<RenderParagraph>(paragraph);
      Offset textPoint(int start, int end) {
        final box = render
            .getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: end),
            )
            .first;
        return render.localToGlobal(
          Offset(box.left + 2, (box.top + box.bottom) / 2),
        );
      }

      await tester.tapAt(textPoint(0, 4));
      await tester.pump(const Duration(milliseconds: 350));
      expect(plays, 6);
      expect(TelegramLinkDiagnostics.debugSnapshot, before);
      await tester.tapAt(
        textPoint(
          description.indexOf(mention),
          description.indexOf(mention) + 'navo.social/preview_bot'.length,
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        plays,
        6,
        reason: 'an explicit link must not also start preview playback',
      );
      expect(
        TelegramLinkDiagnostics.debugSnapshot['public_username'],
        (before['public_username'] ?? 0) + 1,
      );
      final drag = await tester.startGesture(
        textPoint(0, 1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(25, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await drag.moveBy(const Offset(40, 0));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        plays,
        6,
        reason: 'dragging selects text without launching playback',
      );
      expect(selection, isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      theme.dispose();
    },
  );

  testWidgets(
    'preview video taps play the original message without opening its URL',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final video = TdFileRef(id: 500);
      final message = ChatMessage(
        id: 904,
        chatId: -10055,
        isOutgoing: false,
        text: 'https://example.com/video',
        date: 1,
        linkPreview: MessageLinkPreview(
          url: 'https://example.com/video',
          displayUrl: '',
          siteName: 'FxTwitter',
          title: 'Video',
          description: '',
          video: video,
          imageWidth: 360,
          imageHeight: 640,
          videoDuration: 4,
        ),
      );
      final semantics = tester.ensureSemantics();
      ChatMessage? played;
      final before = Map.of(TelegramLinkDiagnostics.debugSnapshot);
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
              body: MessageBubble(
                message: message,
                peerTitle: 'Preview',
                isGroup: true,
                onPlayVideo: (m) => played = m,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final play = find.byKey(ValueKey(('link-preview', message.id)));
      expect(play, findsOneWidget);
      await tester.tap(play);
      await tester.pump();
      expect(identical(played, message), isTrue);
      expect(played!.playbackVideo, same(video));
      expect(played!.playbackWidth, 360);
      expect(played!.playbackDuration, 4);
      played = null;
      final previewNode = tester.getSemantics(play);
      tester.binding.renderViews.single.owner!.semanticsOwner!.performAction(
        previewNode.id,
        SemanticsAction.tap,
      );
      await tester.pump();
      expect(
        played,
        same(message),
        reason: 'native accessibility activation uses the same playback action',
      );
      expect(TelegramLinkDiagnostics.debugSnapshot, before);
      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
      theme.dispose();
    },
  );

  testWidgets('desktop message mention dispatches the Telegram link handler', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final before =
        TelegramLinkDiagnostics.debugSnapshot['public_username'] ?? 0;
    final message = ChatMessage(
      id: 901,
      isOutgoing: false,
      text: '@xxx',
      date: 1,
    );
    late StateSetter rebuildParent;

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
          home: StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = setState;
              return Scaffold(
                body: MessageBubble(
                  message: message,
                  peerTitle: 'link test',
                  isGroup: false,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    rebuildParent(() {});
    await tester.pump();

    final editable = find.descendant(
      of: find.byType(SelectableText).first,
      matching: find.byType(EditableText),
    );
    expect(editable, findsOneWidget);
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;
    final endpoints = renderEditable.getEndpointsForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    final linkCenter = renderEditable.localToGlobal(
      Offset(
        (endpoints.first.point.dx + endpoints.last.point.dx) / 2,
        endpoints.first.point.dy - 4,
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: linkCenter);
    await gesture.down(linkCenter);
    await gesture.up();
    await tester.pump();

    expect(
      TelegramLinkDiagnostics.debugSnapshot['public_username'],
      before + 1,
    );
  });

  testWidgets('active desktop selection survives a parent rebuild', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final message = ChatMessage(
      id: 904,
      isOutgoing: false,
      text: 'select this message',
      date: 1,
    );
    late StateSetter rebuildParent;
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
          home: StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = setState;
              return Scaffold(
                body: MessageBubble(
                  message: message,
                  peerTitle: 'selection test',
                  isGroup: false,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    Finder editable() => find.descendant(
      of: find.byType(SelectableText).first,
      matching: find.byType(EditableText),
    );
    final before = tester.widget<EditableText>(editable());
    tester
        .state<EditableTextState>(editable())
        .userUpdateTextEditingValue(
          before.controller.value.copyWith(
            selection: const TextSelection(baseOffset: 0, extentOffset: 6),
          ),
          SelectionChangedCause.drag,
        );
    await tester.pump();

    rebuildParent(() {});
    await tester.pump();

    expect(
      tester.widget<EditableText>(editable()).controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 6),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('mixed BotFather message keeps every link tappable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    const mention = '@sample_bot';
    const telegramUrl = 'https://t.me/sample_bot';
    const externalUrl = 'https://core.telegram.org/bots/api';
    const token = '123456:TEST_TOKEN';
    const text =
        'Done! You will find it at $telegramUrl.\n\n'
        'Use this token to access the HTTP API:\n$token\n'
        'Keep your token secure.\n\n'
        'Contact $mention or see $externalUrl';
    MessageTextEntity entity(String value, String type) => MessageTextEntity(
      offset: text.indexOf(value),
      length: value.length,
      type: type,
    );
    final message = ChatMessage(
      id: 902,
      isOutgoing: false,
      text: text,
      date: 1,
      textEntities: <MessageTextEntity>[
        entity(telegramUrl, 'textEntityTypeUrl'),
        entity(token, 'textEntityTypeCode'),
        entity(mention, 'textEntityTypeMention'),
        entity(externalUrl, 'textEntityTypeUrl'),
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
            body: SizedBox(
              width: 900,
              child: MessageBubble(
                message: message,
                peerTitle: 'BotFather',
                isGroup: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final editable = find.descendant(
      of: find.byType(SelectableText).first,
      matching: find.byType(EditableText),
    );
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;

    Future<void> tapText(String value) async {
      const shown = 'navo.social/sample_bot';
      final visible = text.replaceAll(telegramUrl, 'https://$shown').replaceAll(mention,shown);
      final start = value == mention ? visible.lastIndexOf(shown) :
          visible.indexOf(value == telegramUrl ? 'https://$shown' : value);
      expect(start, greaterThanOrEqualTo(0));
      final endpoints = renderEditable.getEndpointsForSelection(
        TextSelection(baseOffset: start, extentOffset: start + value.length),
      );
      final point = renderEditable.localToGlobal(
        Offset(endpoints.first.point.dx + 8, endpoints.first.point.dy - 4),
      );
      await tester.tapAt(point);
      await tester.pump();
    }

    final before = TelegramLinkDiagnostics.debugSnapshot;
    await tapText(mention);
    expect(
      TelegramLinkDiagnostics.debugSnapshot['public_username'],
      (before['public_username'] ?? 0) + 1,
      reason: 'mention entity must dispatch',
    );
    await tapText(externalUrl);
    expect(
      TelegramLinkDiagnostics.debugSnapshot['in_app_web'],
      (before['in_app_web'] ?? 0) + 1,
      reason: 'ordinary HTTPS entity must dispatch',
    );
    await tapText(telegramUrl);

    expect(
      TelegramLinkDiagnostics.debugSnapshot['public_username'],
      (before['public_username'] ?? 0) + 2,
    );
    expect(
      TelegramLinkDiagnostics.debugSnapshot['in_app_web'],
      (before['in_app_web'] ?? 0) + 1,
    );
  });

  testWidgets('links inside a Telegram preview beat the card tap target', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    const mention = '@preview_bot';
    const description = 'Contact $mention for support';
    final message = ChatMessage(
      id: 903,
      isOutgoing: false,
      text: 'https://example.com',
      date: 1,
      linkPreview: MessageLinkPreview(
        url: 'https://example.com',
        displayUrl: 'example.com',
        siteName: 'Telegram',
        title: 'Preview',
        description: description,
        descriptionEntities: <MessageTextEntity>[
          MessageTextEntity(
            offset: description.indexOf(mention),
            length: mention.length,
            type: 'textEntityTypeMention',
          ),
        ],
      ),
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
            body: MessageBubble(
              message: message,
              peerTitle: 'BotFather',
              isGroup: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final selectable = find.byType(SelectableText);
    expect(selectable, findsNWidgets(2));
    final editable = find.descendant(
      of: selectable.last,
      matching: find.byType(EditableText),
    );
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;
    final start = description.indexOf(mention);
    final endpoint = renderEditable.getEndpointsForSelection(
      TextSelection(baseOffset: start, extentOffset: start + mention.length),
    );
    final point = renderEditable.localToGlobal(
      Offset(endpoint.first.point.dx + 8, endpoint.first.point.dy - 4),
    );
    final before = TelegramLinkDiagnostics.debugSnapshot;
    await tester.tapAt(point);
    await tester.pump();

    expect(
      TelegramLinkDiagnostics.debugSnapshot['public_username'],
      (before['public_username'] ?? 0) + 1,
    );
    expect(
      TelegramLinkDiagnostics.debugSnapshot['in_app_web'],
      before['in_app_web'],
      reason: 'the parent preview URL must not steal the inner link tap',
    );
  });

  testWidgets('text, media and album captions share all link taps', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    const mention = '@sample_bot';
    const themeUrl = 'https://t.me/addtheme/NahidaModern';
    const caption = '$mention $themeUrl';
    final message = ChatMessage(
      id: 905,
      isOutgoing: false,
      text: caption,
      date: 1,
      contentType: 'messagePhoto',
      textEntities: const <MessageTextEntity>[
        MessageTextEntity(
          offset: 0,
          length: mention.length,
          type: 'textEntityTypeMention',
        ),
        MessageTextEntity(
          offset: mention.length + 1,
          length: themeUrl.length,
          type: 'textEntityTypeUrl',
        ),
      ],
    );

    Widget captionSurface(Key key) => MessageCaptionContent(
      key: key,
      message: message,
      outgoing: false,
      selectable: false,
      chatTitle: 'caption test',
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
            body: Column(
              children: [
                MessageTextContent(
                  key: const ValueKey('plain-text-message'),
                  text: caption,
                  entities: message.textEntities,
                  color: Colors.black,
                  linkColor: Colors.blue,
                ),
                captionSurface(const ValueKey('single-media-caption')),
                captionSurface(const ValueKey('media-album-caption')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Future<void> tapEntity(Key surfaceKey, String value) async {
      final rich = find.descendant(
        of: find.byKey(surfaceKey),
        matching: find.byType(RichText),
      );
      final render = tester.renderObject<RenderParagraph>(rich);
      final start = caption.indexOf(value);
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + value.length),
      );
      final point = render.localToGlobal(boxes.first.toRect().center);
      await tester.tapAt(point);
      await tester.pump();
    }

    final before = TelegramLinkDiagnostics.debugSnapshot;
    await tapEntity(const ValueKey('plain-text-message'), mention);
    await tapEntity(const ValueKey('plain-text-message'), themeUrl);
    await tapEntity(const ValueKey('single-media-caption'), mention);
    await tapEntity(const ValueKey('single-media-caption'), themeUrl);
    await tapEntity(const ValueKey('media-album-caption'), mention);
    await tapEntity(const ValueKey('media-album-caption'), themeUrl);

    expect(
      TelegramLinkDiagnostics.debugSnapshot['public_username'],
      (before['public_username'] ?? 0) + 3,
    );
    expect(
      TelegramLinkDiagnostics.debugSnapshot['telegram_external'],
      (before['telegram_external'] ?? 0) + 3,
    );
  });
}
