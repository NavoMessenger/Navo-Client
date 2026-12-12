import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/animated_sticker_view.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/gift/gift_models.dart';
import 'package:navo/gift/gift_sticker_view.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  testWidgets('once-per-visibility gift configures one-shot TGS playback', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GiftStickerView(
          media: GiftStickerMedia(animated: TdFileRef(id: 9001)),
          active: false,
          playbackMode: GiftPlaybackMode.oncePerVisibility,
        ),
      ),
    );

    final sticker = tester.widget<AnimatedStickerView>(
      find.byType(AnimatedStickerView),
    );
    expect(sticker.loop, isFalse);
    expect(sticker.lazyLoad, isTrue);
    expect(sticker.active, isFalse);
  });

  testWidgets('detail gift keeps looping playback', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GiftStickerView(
          media: GiftStickerMedia(animated: TdFileRef(id: 9002)),
          active: false,
          playbackMode: GiftPlaybackMode.loop,
        ),
      ),
    );

    expect(
      tester.widget<AnimatedStickerView>(find.byType(AnimatedStickerView)).loop,
      isTrue,
    );
  });

  for (final animated in [true, false]) {
    testWidgets(
      '${animated ? 'TGS' : 'WebM'} gift without thumbnail is not blank while waiting',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: GiftStickerView(
              media: GiftStickerMedia(
                animated: animated ? TdFileRef(id: 9101) : null,
                videoSticker: animated ? null : TdFileRef(id: 9102),
              ),
              active: false,
            ),
          ),
        );

        expect(find.byType(AppIcon), findsOneWidget);
      },
    );
  }
}
