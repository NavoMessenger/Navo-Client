import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/inline_emoji_paragraph.dart';

void main() {
  testWidgets('long text reuses line layout when emoji playback changes', (
    tester,
  ) async {
    final probeKey = GlobalKey();
    const span = WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: SizedBox.shrink(),
    );
    final text = TextSpan(
      style: const TextStyle(fontSize: 16),
      children: [
        for (var i = 0; i < 70; i++) ...[
          span,
          const TextSpan(
            text: ' a long channel post with many inline emoji and links.\n',
          ),
        ],
      ],
    );
    var admitted = false;
    var glyphSize = 20.0;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return _LayoutProbe(
                  key: probeKey,
                  child: InlineEmojiParagraph(
                    text: text,
                    occurrences: [
                      for (var i = 0; i < 70; i++)
                        InlineEmojiPaintOccurrence(
                          customEmojiId: i,
                          size: glyphSize,
                          thumbnail: null,
                          fallbackText: '🙂',
                          admitted: admitted,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final render = tester.renderObject<_RenderLayoutProbe>(
      find.byKey(probeKey),
    );
    final layouts = render.layouts;
    final height = render.size.height;
    expect(height, greaterThan(1000));

    for (var i = 0; i < 5; i++) {
      update(() => admitted = !admitted);
      await tester.pump();
    }
    expect(render.layouts, layouts);
    expect(render.size.height, height);

    update(() => glyphSize = 32);
    await tester.pump();
    expect(render.layouts, greaterThan(layouts));
    expect(render.size.height, greaterThan(height));
  });

  testWidgets('batch paragraph matches RichText placeholder layout', (
    tester,
  ) async {
    const style = TextStyle(fontSize: 16, height: 1.25);
    const occurrence = InlineEmojiPaintOccurrence(
      customEmojiId: 1,
      size: 20,
      thumbnail: null,
    );
    const marker = InlineEmojiPlaceholder(
      customEmojiId: 1,
      size: 20,
      thumbnail: null,
    );
    const span = TextSpan(
      style: style,
      children: [
        TextSpan(text: 'before '),
        WidgetSpan(alignment: PlaceholderAlignment.middle, child: marker),
        TextSpan(text: ' after wrapping text'),
      ],
    );
    final batchKey = GlobalKey();
    final richKey = GlobalKey();

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 140,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InlineEmojiParagraph(
                  key: batchKey,
                  text: span,
                  occurrences: const [occurrence],
                ),
                RichText(key: richKey, text: span),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final batch = tester.getSize(find.byKey(batchKey));
    final rich = tester.getSize(find.byKey(richKey));
    expect(batch.width, closeTo(rich.width, 0.01));
    expect(batch.height, closeTo(rich.height, 0.01));
    expect(find.byType(InlineEmojiPlaceholder), findsOneWidget);
  });

  testWidgets('batch paragraph keeps text span gestures', (tester) async {
    var taps = 0;
    final recognizer = TapGestureRecognizer()..onTap = () => taps++;
    addTearDown(recognizer.dispose);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineEmojiParagraph(
            key: key,
            text: TextSpan(
              style: const TextStyle(fontSize: 18),
              children: [TextSpan(text: 'tap me', recognizer: recognizer)],
            ),
            occurrences: const [],
          ),
        ),
      ),
    );

    await tester.tapAt(
      tester.getTopLeft(find.byKey(key)) + const Offset(10, 10),
    );
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('batch paragraph dispatches custom emoji taps by occurrence', (
    tester,
  ) async {
    int? tappedId;
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineEmojiParagraph(
            key: key,
            text: const TextSpan(
              style: TextStyle(fontSize: 18),
              children: [
                TextSpan(text: 'x'),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: InlineEmojiPlaceholder(
                    customEmojiId: 77,
                    size: 24,
                    thumbnail: null,
                  ),
                ),
              ],
            ),
            occurrences: const [
              InlineEmojiPaintOccurrence(
                customEmojiId: 77,
                size: 24,
                thumbnail: null,
              ),
            ],
            onOpenCustomEmoji: (id) => tappedId = id,
          ),
        ),
      ),
    );
    await tester.pump();

    final paragraph = tester.widget<InlineEmojiParagraph>(find.byKey(key));
    expect(paragraph.occurrences.single.customEmojiId, 77);
    final renderBox = tester.renderObject<RenderBox>(find.byKey(key));
    final topLeft = renderBox.localToGlobal(Offset.zero);
    await tester.tapAt(topLeft + Offset(renderBox.size.width - 8, 12));
    await tester.pump();

    expect(tappedId, 77);
  });
}

class _LayoutProbe extends SingleChildRenderObjectWidget {
  const _LayoutProbe({super.key, required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLayoutProbe();
}

class _RenderLayoutProbe extends RenderProxyBox {
  int layouts = 0;
  @override
  void performLayout() {
    layouts++;
    super.performLayout();
  }
}
