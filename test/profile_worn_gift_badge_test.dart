import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/premium/profile_accent_colors_store.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('profile header builds worn-gift badge with model emoji id', (
    tester,
  ) async {
    const modelEmojiId = 5228932931224887532;
    const symbolEmojiId = 5440687192718467343;

    await tester.pumpWidget(
      ChangeNotifierProvider<ProfileAccentColorsStore>.value(
        value: ProfileAccentColorsStore.shared,
        child: MaterialApp(
          home: Scaffold(
            body: PeerProfileShell(
              title: 'Pavel Durov',
              subtitle: '1 234 567 subscribers',
              photo: null,
              actions: const [],
              onAction: (_) {},
              infoRows: const [],
              tabs: const [],
              tabBuilder: (_, _) => const SizedBox.shrink(),
              emojiStatusId: modelEmojiId,
              emojiStatusIsCollectible: true,
              backdropCenterColor: 3553080,
              backdropEdgeColor: 921359,
              backdropSymbolColor: 7104616,
              backdropSymbolEmojiId: symbolEmojiId,
              profileAccentColorId: 15,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final emojiViews = tester
        .widgetList<CustomEmojiView>(find.byType(CustomEmojiView))
        .toList();
    final ids = emojiViews.map((e) => e.id).toList();
    // The worn-gift badge (model) and the backdrop symbol pattern both use
    // CustomEmojiView; the model id must be present in the header.
    expect(ids, contains(modelEmojiId));
    expect(ids, contains(symbolEmojiId));

    // Drain the emoji-center retry timers (TdClient is unavailable in tests,
    // so the sticker query fails and schedules a one-shot 400ms retry).
    await tester.pump(const Duration(milliseconds: 700));
  });
}
