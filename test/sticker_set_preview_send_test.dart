import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/sticker_set_detail_view.dart';
import 'package:navo/components/desktop.dart';

Map<String, dynamic> pack({bool custom = false, int count = 2}) => {
  'title': 'Preview pack',
  'name': 'PreviewPack',
  'is_installed': false,
  'sticker_type': {
    '@type': custom ? 'stickerTypeCustomEmoji' : 'stickerTypeRegular',
  },
  'stickers': [
    for (var id = 101; id < 101 + count; id++)
      {
        'sticker': {'id': id},
        'width': 512,
        'height': 512,
        'emoji': '🙂',
        'format': {'@type': 'stickerFormatWebm'},
        'full_type': {
          '@type': custom
              ? 'stickerFullTypeCustomEmoji'
              : 'stickerFullTypeRegular',
          if (custom) 'custom_emoji_id': id + 1000,
        },
      },
  ],
};

Future<void> openPreview(
  WidgetTester tester,
  StickerPreviewSender? sender, {
  bool custom = false,
  int count = 2,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => StickerSetDetailView(
                  setId: 7,
                  onSendSticker: sender,
                  setLoader: (_) async => pack(custom: custom, count: count),
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pack grid fits narrow and wide viewports', (tester) async {
    final tile = find.byKey(const ValueKey('sticker-preview-101'));
    await tester.binding.setSurfaceSize(const Size(320, 650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await openPreview(tester, null);
    expect(tester.getSize(tile).width, inInclusiveRange(60, 80));

    await tester.binding.setSurfaceSize(const Size(760, 650));
    await tester.pumpAndSettle();
    expect(tester.getSize(tile).width, inInclusiveRange(60, 80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('focused sticker can be sent with Enter', (tester) async {
    final sent = <int>[];
    await openPreview(tester, (sticker) {
      sent.add(sticker.id);
      return true;
    });
    final tile = find.byKey(const ValueKey('sticker-preview-102'));
    expect(tester.widget(tile), isA<DesktopClickable>());
    final focus = tester.widget<FocusableActionDetector>(
      find.descendant(of: tile, matching: find.byType(FocusableActionDetector)),
    );
    focus.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(sent, [102]);
    expect(find.byType(StickerSetDetailView), findsNothing);
  });

  testWidgets('long sticker packs build preview cells as they scroll', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await openPreview(tester, null, count: 100);

    final lastTile = find.byKey(const ValueKey('sticker-preview-200'));
    expect(lastTile, findsNothing);
    await tester.scrollUntilVisible(lastTile, 320);
    expect(lastTile, findsOneWidget);
  });

  testWidgets('selects the tapped sticker once and closes the preview', (
    tester,
  ) async {
    final sent = <int>[];
    await openPreview(tester, (sticker) {
      sent.add(sticker.id);
      return true;
    });
    await tester.tap(find.byKey(const ValueKey('sticker-preview-102')));
    await tester.tap(
      find.byKey(const ValueKey('sticker-preview-101')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(sent, [102]);
    expect(find.byType(StickerSetDetailView), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('rejected send leaves preview open and allows another attempt', (
    tester,
  ) async {
    var attempts = 0;
    await openPreview(tester, (_) {
      attempts++;
      return false;
    });
    await tester.tap(find.byKey(const ValueKey('sticker-preview-101')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('sticker-preview-101')));
    expect(attempts, 2);
    expect(find.byType(StickerSetDetailView), findsOneWidget);
  });

  testWidgets('preview without a chat sender remains browse only', (
    tester,
  ) async {
    await openPreview(tester, null);
    await tester.tap(find.byKey(const ValueKey('sticker-preview-101')));
    await tester.pump();
    expect(find.byType(StickerSetDetailView), findsOneWidget);
  });

  testWidgets('custom emoji packs do not send emoji as stickers', (
    tester,
  ) async {
    var sends = 0;
    await openPreview(tester, (_) {
      sends++;
      return true;
    }, custom: true);
    await tester.tap(find.byKey(const ValueKey('sticker-preview-101')));
    await tester.pump();
    expect(sends, 0);
    expect(find.byType(StickerSetDetailView), findsOneWidget);
  });
}
