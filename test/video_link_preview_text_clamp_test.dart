import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/gift/local_gift_style_store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final title = List.filled(18, '很长的视频标题 Long video title').join(' ');
  final description = List.generate(
    20,
    (i) => '第 ${i + 1} 行：详细视频介绍，保留完整原文。',
  ).join('\n');
  late ThemeController theme;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    theme = ThemeController(await SharedPreferences.getInstance());
  });
  tearDown(() => theme.dispose());

  Future<MessageLinkPreview> mount(
    WidgetTester tester, {
    required double width,
    required String type,
    bool cachedVideo = false,
    double scale = 1,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final preview = MessageLinkPreview(
      url: 'https://example.com/video',
      displayUrl: '',
      siteName: 'YouTube',
      title: title,
      description: description,
      type: type,
      video: cachedVideo ? TdFileRef(id: 500) : null,
    );
    final message = ChatMessage(
      id: 101,
      isOutgoing: false,
      text: 'Video link',
      date: 1,
      linkPreview: preview,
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: MessageBubble(
                message: message,
                peerTitle: 'Preview',
                isGroup: false,
                animationsActive: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return preview;
  }

  void expectClamped(WidgetTester tester, MessageLinkPreview preview) {
    final titleWidget = tester.widget<Text>(find.text(title));
    expect(titleWidget.maxLines, 4);
    expect(titleWidget.overflow, TextOverflow.ellipsis);
    final titleRender = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(title), matching: find.byType(RichText)),
    );
    expect(titleRender.didExceedMaxLines, isTrue);
    final descriptionRender = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == description,
      ),
    );
    expect(descriptionRender.maxLines, 5);
    expect(descriptionRender.overflow, TextOverflow.ellipsis);
    expect(descriptionRender.didExceedMaxLines, isTrue);
    final visibleLines = descriptionRender
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: description.length),
        )
        .map((b) => b.top.toStringAsFixed(2))
        .toSet();
    expect(visibleLines.length, lessThanOrEqualTo(5));
    expect(preview.title, title);
    expect(
      preview.description,
      description,
      reason: 'only layout is shortened, source text remains complete',
    );
    expect(tester.takeException(), isNull);
  }

  for (final width in [360.0, 1000.0]) {
    testWidgets(
      'cached video details ellipsize at mobile/desktop width $width',
      (tester) async {
        final preview = await mount(
          tester,
          width: width,
          type: 'linkPreviewTypeVideo',
          cachedVideo: true,
        );
        expectClamped(tester, preview);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      'YouTube embedded player details clamp without a cached video at width $width',
      (tester) async {
        final preview = await mount(
          tester,
          width: width,
          type: 'linkPreviewTypeEmbeddedVideoPlayer',
        );
        expectClamped(tester, preview);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('large text retains the five-line video description limit', (
    tester,
  ) async {
    final preview = await mount(
      tester,
      width: 360,
      type: 'linkPreviewTypeExternalVideo',
      scale: 1.5,
    );
    expectClamped(tester, preview);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('ordinary article previews retain their existing text policy', (
    tester,
  ) async {
    await mount(tester, width: 1000, type: 'linkPreviewTypeArticle');
    expect(tester.widget<Text>(find.text(title)).maxLines, isNull);
    final content = tester.widget<MessageTextContent>(
      find.byWidgetPredicate(
        (w) => w is MessageTextContent && w.text == description,
      ),
    );
    expect(content.maxLines, isNull);
    expect(content.overflow, TextOverflow.clip);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
