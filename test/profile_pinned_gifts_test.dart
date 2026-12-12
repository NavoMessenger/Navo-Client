import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/gift/gift_models.dart';
import 'package:navo/gift/gift_sticker_view.dart';
import 'package:navo/premium/profile_accent_colors_store.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';
import 'package:navo/profile/peer_profile/profile_pinned_gifts.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:provider/provider.dart';

ReceivedGiftItem _gift(
  int id, {
  bool saved = true,
  bool pinned = true,
  bool upgraded = true,
}) {
  return ReceivedGiftItem(
    receivedGiftId: 'received-$id',
    date: id,
    isSaved: saved,
    isPinned: pinned,
    isUpgraded: upgraded,
    upgradedGiftId: id,
    upgradedGiftName: 'gift-$id',
    modelCustomEmojiId: 1000 + id,
  );
}

void main() {
  test('profile cover keeps pinned upgraded gifts across TDLib versions', () {
    final selected = selectProfilePinnedGifts([
      _gift(1),
      _gift(2, saved: false),
      _gift(3, pinned: false),
      _gift(4, upgraded: false),
      _gift(5),
    ]);

    // Older/viewer payloads can omit is_saved even though is_pinned already
    // guarantees that the server accepted the gift for the profile cover.
    expect(selected.map((gift) => gift.upgradedGiftId), [1, 2, 5]);
  });

  test('current TDLib receivedGift payload produces a cover model', () {
    final parsed = GiftParse.receivedGift({
      '@type': 'receivedGift',
      'received_gift_id': '',
      'date': 1,
      'is_saved': true,
      'is_pinned': true,
      'gift': {
        '@type': 'sentGiftUpgraded',
        'gift': {
          '@type': 'upgradedGift',
          'id': 777,
          'name': 'TestGift-1',
          'title': 'Test Gift',
          'number': 1,
          'model': {
            '@type': 'upgradedGiftModel',
            'sticker': {
              '@type': 'sticker',
              'width': 512,
              'height': 512,
              'format': {'@type': 'stickerFormatTgs'},
              'sticker': {'id': 99},
              'full_type': {
                '@type': 'stickerFullTypeCustomEmoji',
                'custom_emoji_id': 123456,
              },
            },
          },
        },
      },
    });

    expect(parsed, isNotNull);
    expect(parsed!.isPinned, isTrue);
    expect(parsed.isUpgraded, isTrue);
    expect(parsed.modelCustomEmojiId, 123456);
    expect(selectProfilePinnedGifts([parsed]), hasLength(1));
  });

  test('worn gift is deduplicated and cover is capped at six', () {
    final selected = selectProfilePinnedGifts(
      List.generate(8, (index) => _gift(index + 1)),
      wornUpgradedGiftId: 2,
    );

    expect(selected, hasLength(6));
    expect(selected.map((gift) => gift.upgradedGiftId), [1, 3, 4, 5, 6, 7]);
  });

  test('profile gift slots surround the avatar without collisions', () {
    final centers = profilePinnedGiftCenters(
      avatar: const Rect.fromLTWH(158, 72, 84, 84),
      width: 400,
      count: 6,
    );

    expect(centers, hasLength(6));
    expect(centers.toSet(), hasLength(6));
    expect(centers.where((point) => point.dx < 200), hasLength(3));
    expect(centers.where((point) => point.dx > 200), hasLength(3));
  });

  test('three mounted gifts use the official two-left one-right spread', () {
    final centers = profilePinnedGiftCenters(
      avatar: const Rect.fromLTWH(158, 72, 84, 84),
      width: 400,
      count: 3,
    );

    expect(centers.where((point) => point.dx < 200), hasLength(2));
    expect(centers.where((point) => point.dx > 200), hasLength(1));
  });

  testWidgets('profile header uses updateProfileAccentColors palette', (
    tester,
  ) async {
    final store = ProfileAccentColorsStore.shared;
    store.reset();
    store.applyUpdateForTest({
      '@type': 'updateProfileAccentColors',
      'colors': [
        {
          'id': 42,
          'light_theme_colors': {
            '@type': 'profileAccentColors',
            'palette_colors': [0xAABBCC],
            'background_colors': [0x8796A5, 0x708090],
            'story_colors': [0x112233, 0x445566],
          },
          'dark_theme_colors': {
            '@type': 'profileAccentColors',
            'palette_colors': [0x101820],
            'background_colors': [0x293442, 0x1F2833],
            'story_colors': [0x010203, 0x040506],
          },
        },
      ],
    });
    expect(store[42]!.darkColors, const [Color(0xFF293442), Color(0xFF1F2833)]);

    await tester.pumpWidget(
      ChangeNotifierProvider<ProfileAccentColorsStore>.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: PeerProfileShell(
              title: 'Profile palette',
              subtitle: '',
              photo: null,
              actions: const [],
              onAction: (_) {},
              infoRows: const [],
              tabs: const [],
              tabBuilder: (_, _) => const SizedBox.shrink(),
              profileAccentColorId: 42,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final gradients = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.gradient)
        .whereType<RadialGradient>();
    expect(
      gradients.any(
        (gradient) =>
            gradient.colors.first == const Color(0xFF708090) &&
            gradient.colors.last == const Color(0xFF8796A5),
      ),
      isTrue,
    );
    store.reset();
  });

  testWidgets('profile shell renders pinned gift model around avatar', (
    tester,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<ProfileAccentColorsStore>.value(
        value: ProfileAccentColorsStore.shared,
        child: MaterialApp(
          home: Scaffold(
            body: PeerProfileShell(
              title: 'Gift owner',
              subtitle: 'online',
              photo: null,
              actions: const [],
              onAction: (_) {},
              infoRows: const [],
              tabs: const [],
              tabBuilder: (_, _) => const SizedBox.shrink(),
              pinnedGifts: [_gift(7)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(ProfilePinnedGiftsOverlay), findsOneWidget);
    expect(
      tester
          .widgetList<CustomEmojiView>(find.byType(CustomEmojiView))
          .map((emoji) => emoji.id),
      contains(1007),
    );

    // Drain CustomEmojiCenter's one-shot failure retry in the test process.
    await tester.pump(const Duration(milliseconds: 800));
  });

  testWidgets('profile cover prefers model document over emoji lookup', (
    tester,
  ) async {
    final gift = ReceivedGiftItem(
      receivedGiftId: 'direct-model',
      date: 1,
      isSaved: true,
      isPinned: true,
      isUpgraded: true,
      upgradedGiftId: 77,
      modelCustomEmojiId: 987654,
      sticker: GiftStickerMedia(image: TdFileRef(id: 77)),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ProfileAccentColorsStore>.value(
        value: ProfileAccentColorsStore.shared,
        child: MaterialApp(
          home: Scaffold(
            body: PeerProfileShell(
              title: 'Gift owner',
              subtitle: '',
              photo: null,
              actions: const [],
              onAction: (_) {},
              infoRows: const [],
              tabs: const [],
              tabBuilder: (_, _) => const SizedBox.shrink(),
              pinnedGifts: [gift],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(GiftStickerView), findsOneWidget);
    expect(
      tester
          .widgetList<CustomEmojiView>(find.byType(CustomEmojiView))
          .where((emoji) => emoji.id == 987654),
      isEmpty,
    );
  });
}
