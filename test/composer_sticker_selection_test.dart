import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_media_picker.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/chat/sticker_item.dart';
import 'package:navo/chat/sticker_preview.dart';
import 'package:navo/chat/sticker_store.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  for (final format in [
    'stickerFormatTgs',
    'stickerFormatWebm',
    'stickerFormatWebp',
  ]) {
    test('picker preserves the completed file snapshot for $format', () {
      final sticker = parseStickers([
        {
          'sticker': {
            'id': 101,
            'local': {
              'path': '/cached/sticker',
              'is_downloading_completed': true,
            },
          },
          'format': {'@type': format},
        },
      ]).single;
      expect(sticker.file?.id, 101);
      expect(sticker.file?.localPath, '/cached/sticker');
      expect(sticker.file?.localIsCompleted, isTrue);
      if (format == 'stickerFormatWebp') {
        expect(identical(sticker.thumb, sticker.file), isTrue);
      }
    });
  }

  for (final remoteId in [null, '', 'remote-sticker']) {
    test('parsed sticker uses a usable input file, remoteId=$remoteId', () {
      final sticker = parseStickers([
        {
          'sticker': {
            'id': 101,
            if (remoteId != null) 'remote': {'id': remoteId},
          },
          'width': 512,
          'height': 512,
          'emoji': '🙂',
          'format': {'@type': 'stickerFormatWebp'},
        },
      ]).single;
      // Keep the wire shape compatible with pinned TDLib, whose
      // inputMessageSticker.sticker is inputSticker, not InputFile.
      final content = sticker.inputMessageContent;
      expect(content['@type'], 'inputMessageSticker');
      expect(content['emoji'], '🙂');
      final input = content['sticker'] as Map<String, dynamic>;
      expect(input['@type'], 'inputSticker');
      expect(input['width'], 512);
      expect(input['height'], 512);
      expect(content.containsKey('width'), isFalse);
      expect(
        input['sticker'],
        remoteId == null || remoteId.isEmpty
            ? {'@type': 'inputFileId', 'id': 101}
            : {'@type': 'inputFileRemote', 'id': remoteId},
      );
    });
  }

  testWidgets('thumbnail retry control does not consume sticker selection', (
    tester,
  ) async {
    final sent = <int>[];
    final sticker = StickerItem(
      id: 101,
      width: 512,
      height: 512,
      emoji: '🙂',
      thumb: TdFileRef(id: 101),
    );
    Widget app() => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: ComposerMediaPicker(
            chatId: 1,
            initialTab: ComposerMediaPickerTab.stickers,
            onInsertEmoji: (_) {},
            onInsertCustomEmoji: (_, _) {},
            onSendSticker: (item) => sent.add(item.id),
            onSendGif: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(app());
    await tester.pump();
    StickerStore.shared.packs = [
      StickerPack(
        id: -2,
        title: 'Favorites',
        stickers: [sticker],
        loaded: true,
      ),
    ];
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.descendant(
        of: find.byType(StickerPreview).last,
        matching: find.byIcon(NavoGlyph.arrowsRotate),
      ),
      findsOneWidget,
    );
    // The preview deliberately ignores pointers; tap its cell's center.
    await tester.tapAt(tester.getCenter(find.byType(StickerPreview).last));
    await tester.pump();
    expect(sent, [101]);
    await tester.pumpWidget(const SizedBox());
    StickerStore.shared.reset();
  });
}
