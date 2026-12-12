import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/visual_resource_admission.dart';
import 'package:navo/chat/animated_sticker_view.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/chat/inline_animation_view.dart';
import 'package:navo/components/photo_avatar.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  setUp(() {
    // These tests inspect admission at the widget boundary; native/file loading
    // is covered separately by animated_sticker_visibility_recovery_test.
    VisualResourceAdmission.shared.setOpen(false);
    for (var id = 1; id <= 30; id++) {
      CustomEmojiCenter.shared.seedForTesting(
        id,
        CustomEmojiSticker(file: TdFileRef(id: id), isTgs: true),
      );
    }
  });
  tearDown(() {
    CustomEmojiCenter.shared.reset();
    VisualResourceAdmission.shared.setOpen(true);
  });

  bool active(WidgetTester tester, int id) => tester
      .widget<AnimatedStickerView>(
        find.descendant(
          of: find.byKey(ValueKey('emoji-$id'), skipOffstage: false),
          matching: find.byType(AnimatedStickerView, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .active;

  Widget emoji(int id) =>
      CustomEmojiView(key: ValueKey('emoji-$id'), id: id, size: 24);

  testWidgets('video avatars in cached rows pause and restore on scroll', (
    tester,
  ) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          cacheExtent: 1600,
          itemExtent: 80,
          itemCount: 20,
          itemBuilder: (_, index) => Center(
            child: PhotoAvatar(
              key: ValueKey('avatar-$index'),
              title: 'test',
              photo: TdFileRef(id: 0, animation: TdFileRef(id: 100 + index)),
            ),
          ),
        ),
      ),
    );
    bool playing(int index) => tester
        .widget<InlineAnimationView>(
          find.descendant(
            of: find.byKey(ValueKey('avatar-$index'), skipOffstage: false),
            matching: find.byType(InlineAnimationView, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .active;
    await tester.pump();
    await tester.pump();
    expect(playing(0), isTrue);
    expect(playing(9), isFalse);
    controller.jumpTo(600);
    await tester.pump();
    await tester.pump();
    expect(playing(0), isFalse);
    expect(playing(9), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('cached list badges stop outside the viewport and resume', (
    tester,
  ) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          cacheExtent: 1600,
          itemExtent: 80,
          itemCount: 30,
          itemBuilder: (_, index) => Center(child: emoji(index + 1)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(active(tester, 1), isTrue);
    expect(active(tester, 10), isFalse);
    controller.jumpTo(600);
    await tester.pump();
    await tester.pump();
    expect(active(tester, 1), isFalse);
    expect(active(tester, 10), isTrue);
    controller.jumpTo(0);
    await tester.pump();
    await tester.pump();
    expect(active(tester, 1), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets(
    'window-visible badge outside a clipped nested viewport is inactive',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 160,
              child: ListView.builder(
                cacheExtent: 1600,
                itemExtent: 80,
                itemCount: 12,
                itemBuilder: (_, index) => Center(child: emoji(index + 1)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(active(tester, 1), isTrue);
      expect(active(tester, 4), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('transparent overlay retains playback; opaque route stops it', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Center(child: emoji(1)),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(active(tester, 1), isTrue);
    navigator.currentState!.push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => const Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(height: 100),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(active(tester, 1), isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    navigator.currentState!.push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => const ColoredBox(color: Colors.white),
      ),
    );
    await tester.pump();
    await tester.pump();
    final hidden = tester.widget<AnimatedStickerView>(
      find.descendant(
        of: find.byKey(const ValueKey('emoji-1'), skipOffstage: false),
        matching: find.byType(AnimatedStickerView, skipOffstage: false),
        skipOffstage: false,
      ),
    );
    expect(hidden.active, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(active(tester, 1), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
