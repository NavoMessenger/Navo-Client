import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_body_layout.dart';
import 'package:navo/chat/message_content_sections.dart';
import 'package:navo/chat/message_forward_header.dart';
import 'package:navo/chat/message_metadata_updates.dart';
import 'package:navo/chat/message_presentation.dart';
import 'package:navo/chat/message_sender_header.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/moments/moments_view.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget host(
  Widget child, {
  double width = 200,
  TextDirection direction = TextDirection.ltr,
}) => MaterialApp(
  theme: ThemeData(extensions: [AppColors.light]),
  home: Directionality(
    textDirection: direction,
    child: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

void main() {
  testWidgets('forward source and signature wrap within a narrow bubble', (
    tester,
  ) async {
    const source = '学长网络｜日本·加拿大·真家宽·三网优化 节点vps';
    const signature = 'Long forwarded author signature on a narrow screen';
    final message = ChatMessage(id: 1, text: '', date: 1, isOutgoing: false)
      ..forwardOrigin = source
      ..forwardFromChatId = -1001
      ..forwardAuthorSignature = signature;
    ChatMessage? opened;
    await tester.pumpWidget(
      host(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: MessageForwardHeader(
            message: message,
            outgoing: false,
            onOpen: (value) => opened = value,
          ),
        ),
        width: 140,
      ),
    );

    final sourceText = find.textContaining(source);
    for (final finder in [sourceText, find.text(signature)]) {
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(boxes.last.top, greaterThan(boxes.first.top));
    }
    await tester.tap(sourceText);
    expect(opened, same(message));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sender and via-bot names retain all lines at narrow widths', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    const sender = 'A deliberately long sender display name';
    const bot = 'AReallyLongBotUsername';
    final message = ChatMessage(
      id: 1,
      text: '',
      date: 1,
      isOutgoing: false,
      senderName: sender,
    )..viaBotUsername = bot;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: host(MessageSenderHeader(message: message), width: 120),
      ),
    );

    final name = find.text(sender);
    final via = find.text('via @$bot');
    expect(tester.getRect(via).top, greaterThan(tester.getRect(name).bottom));
    for (final finder in [name, via]) {
      expect(
        tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
        isFalse,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    theme.dispose();
  });

  testWidgets('Moments keeps long channel, author and quote names visible', (
    tester,
  ) async {
    const channel = 'A long channel name to show in the Moments feed';
    const author = 'A different long signed author display name';
    const quote = 'A third long name of the author being quoted';
    final post = ChannelPost(
      channel: ChatSummary(
        id: -1001,
        title: channel,
        lastMessage: '',
        lastMessageId: 1,
        date: 1700000000,
        unreadCount: 0,
        order: 0,
        isMuted: false,
      ),
      message: ChatMessage(id: 1, text: '', date: 1700000000, isOutgoing: false)
        ..replyToMessageId = 2
        ..replyToSender = quote
        ..replyToPreview = 'Quoted text',
      authorName: author,
    );
    await tester.pumpWidget(
      host(
        SingleChildScrollView(
          child: ChannelPostRow(
            post: post,
            meName: '',
            showInlineReply: false,
            showInlineComments: false,
          ),
        ),
        width: 200,
      ),
    );

    for (final name in [channel, author, quote]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(name));
      expect(paragraph.didExceedMaxLines, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('nested message scope applies user and system scaling once', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'chatFontScale': 1.2});
    final theme = ThemeController(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: host(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: MessageTypographyScope(
              child: MessageTypographyScope(
                child: MessageTextContent(
                  text: 'body',
                  color: Colors.black,
                  linkColor: Colors.blue,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText).first,
    );
    expect(paragraph.textScaler.scale(16), closeTo(16 * 1.2 * 1.4, .001));
    await tester.pumpWidget(const SizedBox());
    theme.dispose();
  });

  for (final scale in [1.0, 1.4]) {
    testWidgets('shared text and caption pixel baseline $scale', (
      tester,
    ) async {
      Widget meta() => const MessageMeta(
        message: MessageMetaSnapshot(
          id: 1,
          date: 1,
          viewCount: 2200,
          isEdited: true,
          isSending: false,
          isFailed: false,
        ),
        outgoing: false,
        color: Colors.grey,
        isRead: false,
      );
      final message = ChatMessage(
        id: 1,
        text: 'Same caption\nshort',
        date: 1,
        isOutgoing: false,
      );
      Widget caption() => MessageCaptionContent(
        message: message,
        outgoing: false,
        selectable: false,
        chatTitle: '',
        metadata: meta(),
      );
      await tester.pumpWidget(
        host(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: RepaintBoundary(
              key: const ValueKey('baseline'),
              child: ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(11),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MessageTextContent(
                        text: message.text,
                        color: Colors.black,
                        linkColor: Colors.blue,
                        footer: meta(),
                      ),
                      const SizedBox(height: 16),
                      const SizedBox(
                        height: 70,
                        child: ColoredBox(color: Color(0xffafcfdf)),
                      ),
                      caption(),
                      const SizedBox(height: 16),
                      const SizedBox(
                        height: 70,
                        child: Row(
                          children: [
                            Expanded(
                              child: ColoredBox(
                                color: Color(0xffafcfdf),
                                child: SizedBox.expand(),
                              ),
                            ),
                            SizedBox(width: 1),
                            Expanded(
                              child: ColoredBox(
                                color: Color(0xffcfdfaf),
                                child: SizedBox.expand(),
                              ),
                            ),
                          ],
                        ),
                      ),
                      caption(),
                    ],
                  ),
                ),
              ),
            ),
          ),
          width: 320,
        ),
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('baseline')),
        matchesGoldenFile('goldens/message_content_$scale.png'),
      );
    });
  }
  for (final entry in [('abcdefghij\nx', true), ('abcdefghij', false)]) {
    testWidgets(
      'full-width paragraph only wraps footer when necessary: ${entry.$2}',
      (tester) async {
        await tester.pumpWidget(
          host(
            MessageTextContent(
              text: entry.$1,
              color: Colors.black,
              linkColor: Colors.blue,
              footer: const SizedBox(
                key: ValueKey('meta'),
                width: 40,
                height: 16,
              ),
            ),
          ),
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.byType(RichText).first,
        );
        final textRect = tester.getRect(find.byType(RichText).first);
        final metaRect = tester.getRect(find.byKey(const ValueKey('meta')));
        expect(paragraph.constraints.maxWidth, 200);
        expect(metaRect.right, closeTo(200, .1));
        expect(metaRect.top < textRect.bottom, entry.$2);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('RTL last line and block endings never overlap metadata', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        MessageTextContent(
          text: 'مرحبا بالعالم',
          color: Colors.black,
          linkColor: Colors.blue,
          footer: const SizedBox(key: ValueKey('meta'), width: 80, height: 18),
        ),
        direction: TextDirection.rtl,
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText).first,
    );
    final origin = tester.getTopLeft(find.byType(RichText).first);
    final footer = tester.getRect(find.byKey(const ValueKey('meta')));
    for (final box in paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 13),
    )) {
      expect(box.toRect().shift(origin).overlaps(footer), isFalse);
    }
  });

  testWidgets('caption translation owns exactly one metadata region', (
    tester,
  ) async {
    final message =
        ChatMessage(id: 1, text: 'original caption', date: 1, isOutgoing: false)
          ..translationText = 'translated caption'
          ..autoTranslated = true
          ..showOriginal = false;
    await tester.pumpWidget(
      host(
        MessageCaptionContent(
          message: message,
          outgoing: false,
          selectable: false,
          chatTitle: '',
          metadata: const Text('TIME'),
        ),
      ),
    );
    expect(
      find.textContaining('original caption', findRichText: true),
      findsNothing,
    );
    expect(
      find.textContaining('translated caption', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('TIME'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long signature, views and status fit narrow scaled metadata', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: MessageMeta(
            message: const MessageMetaSnapshot(
              id: 1,
              date: 1,
              viewCount: 1234567,
              isEdited: true,
              isSending: true,
              isFailed: false,
              senderTitle: '很长的频道签名 Long channel signature',
            ),
            outgoing: true,
            color: Colors.black,
            isRead: false,
            isChannel: true,
            maxWidth: 180,
          ),
        ),
        width: 180,
      ),
    );
    expect(find.text('1.2M'), findsOneWidget);
    final signature = tester.renderObject<RenderParagraph>(
      find.text('很长的频道签名 Long channel signature'),
    );
    expect(signature.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'metadata notifications are frame batched and ignore other rows',
    (tester) async {
      final message = ChatMessage(id: 1, text: '', date: 1, isOutgoing: false);
      final updates = MessageMetadataUpdates(
        lookup: (_) => message,
        isRead: (_) => false,
      );
      var builds = 0;
      await tester.pumpWidget(
        host(
          MessageMetadataRegion(
            message: message,
            updates: updates,
            builder: (m) {
              builds++;
              return Text('${m.viewCount}');
            },
          ),
        ),
      );
      message.viewCount = 12;
      updates.changed(1);
      updates.changed(1);
      updates.changed(2);
      await tester.pump();
      expect(builds, 2);
      expect(find.text('12'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      updates.dispose();
    },
  );

  testWidgets('reaction flow gives unused last row to metadata', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        MessageBodyLayout(
          body: MessageReactionWrap(
            children: List.generate(
              3,
              (i) =>
                  SizedBox(key: ValueKey('reaction$i'), width: 80, height: 24),
            ),
          ),
          footer: const SizedBox(key: ValueKey('meta'), width: 50, height: 16),
        ),
      ),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('meta'))).bottom,
      tester.getRect(find.byKey(const ValueKey('reaction2'))).bottom,
    );
  });
}
