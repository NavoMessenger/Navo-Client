import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/visual_resource_admission.dart';
import 'package:navo/chat/animated_sticker_view.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/chat/inline_emoji_paragraph.dart';
import 'package:navo/chat/inline_emoji_playback_coordinator.dart';
import 'package:navo/chat/telegram_rich_text.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'mixed rich text keeps its wrapping when emoji playback changes',
    (tester) async {
      final admission = VisualResourceAdmission.shared;
      admission.setOpen(false);
      addTearDown(() => admission.setOpen(true));
      addTearDown(CustomEmojiCenter.shared.reset);
      CustomEmojiCenter.shared.seedForTesting(
        123,
        CustomEmojiSticker(
          file: TdFileRef(id: 123),
          thumb: TdFileRef(id: 0),
          isTgs: true,
        ),
      );
      const text =
          '1 Follow the registration instructions carefully.\n'
          'Use the suggested address format.\n'
          'Keep the __Host- prefix when setting cookies.';
      final entities = [
        const MessageTextEntity(
          type: 'textEntityTypeCustomEmoji',
          offset: 0,
          length: 1,
          customEmojiId: 123,
        ),
        MessageTextEntity(
          type: 'textEntityTypeCode',
          offset: text.indexOf('__Host-'),
          length: '__Host-'.length,
        ),
      ];
      final playback = ValueNotifier(true);
      addTearDown(playback.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              child: ValueListenableBuilder(
                valueListenable: playback,
                builder: (_, active, _) => TelegramRichText(
                  text: text,
                  entities: entities,
                  style: const TextStyle(fontSize: 16),
                  animationsActive: active,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final emoji = find.byType(CustomEmojiView);
      final paragraph = find.ancestor(
        of: emoji,
        matching: find.byType(RichText),
      );
      final render = tester.renderObject<RenderParagraph>(paragraph);
      List<Rect> lineRects() => render
          .getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: text.length),
          )
          .map((box) => box.toRect())
          .toList();
      final originalSize = render.size;
      final originalLines = lineRects();
      expect(tester.getSize(emoji), const Size.square(20));
      expect(originalLines, isNotEmpty);

      for (final active in [false, true, false]) {
        playback.value = active;
        await tester.pumpAndSettle();
        expect(tester.widget<CustomEmojiView>(emoji).static, !active);
        expect(tester.getSize(emoji), const Size.square(20));
        expect(render.size, originalSize);
        expect(lineRects(), originalLines);
      }
    },
  );

  testWidgets('dense rich text admits every visible custom emoji', (
    tester,
  ) async {
    final coordinator = InlineEmojiPlaybackCoordinator();
    addTearDown(coordinator.dispose);
    addTearDown(CustomEmojiCenter.shared.reset);

    for (var id = 1; id <= 10; id++) {
      CustomEmojiCenter.shared.seedForTesting(
        id,
        CustomEmojiSticker(file: TdFileRef(id: id), isTgs: true),
      );
    }
    final entities = <MessageTextEntity>[
      for (var index = 0; index < 10; index++)
        MessageTextEntity(
          offset: index,
          length: 1,
          type: 'textEntityTypeCustomEmoji',
          customEmojiId: index + 1,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: Scaffold(
          body: InlineEmojiPlaybackScope(
            coordinator: coordinator,
            child: TelegramRichText(text: 'abcdefghij', entities: entities),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(InlineEmojiParagraph), findsOneWidget);
    expect(find.byType(CustomEmojiView), findsNothing);
    expect(find.byType(AnimatedStickerView), findsNothing);
    expect(coordinator.admittedCount, 10);
    expect(coordinator.admittedSourceCount, 10);
    expect(coordinator.staticFallbackCount, 0);
  });

  testWidgets('shared paragraph requests metadata and keeps fallback glyph', (
    tester,
  ) async {
    addTearDown(CustomEmojiCenter.shared.reset);
    CustomEmojiCenter.shared.reset();
    late int queuedDuringFrame;
    tester.binding.addPostFrameCallback((_) {
      queuedDuringFrame = CustomEmojiCenter.shared.pendingStickerCount;
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: const Scaffold(
          body: TelegramRichText(
            text: '🥳',
            entities: [
              MessageTextEntity(
                offset: 0,
                length: 2,
                type: 'textEntityTypeCustomEmoji',
                customEmojiId: 991,
              ),
            ],
          ),
        ),
      ),
    );

    final paragraph = tester.widget<InlineEmojiParagraph>(
      find.byType(InlineEmojiParagraph),
    );
    expect(queuedDuringFrame, 1);
    expect(CustomEmojiCenter.shared.pendingStickerCount, 0);
    expect(paragraph.occurrences.single.fallbackText, '🥳');
    expect(find.byType(CustomEmojiView), findsNothing);
  });
}
