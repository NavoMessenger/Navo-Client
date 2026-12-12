import 'package:flutter_test/flutter_test.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/profile_tab_presence.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('badges stay first even when Telegram selects gifts as primary', () {
    for (final mode in [PeerProfileMode.user, PeerProfileMode.myProfile]) {
      final tabs = profileTabsFor(mode: mode, showGifts: true);
      expect(tabs.first.kind, PeerProfileTabKind.badges);
      final prioritized = prioritizeProfileTab(tabs, 'profileTabGifts');
      expect(prioritized.first.kind, PeerProfileTabKind.badges);
      expect(prioritized[1].kind, PeerProfileTabKind.gifts);
      expect(prioritized.map((t) => t.kind).toSet().length, prioritized.length);
    }
    for (final mode in [PeerProfileMode.bot, PeerProfileMode.group, PeerProfileMode.channel]) {
      expect(profileTabsFor(mode: mode).map((t) => t.kind), isNot(contains(PeerProfileTabKind.badges)));
    }
  });

  test('filterProfileTabs drops empty gifts tab', () {
    final tabs = profileTabsFor(mode: PeerProfileMode.user, showGifts: true);
    expect(tabs.map((t) => t.kind), contains(PeerProfileTabKind.gifts));

    final withoutGifts = filterProfileTabs(tabs, {
      for (final t in tabs)
        if (t.kind != PeerProfileTabKind.gifts) t.kind,
    });
    expect(
      withoutGifts.map((t) => t.kind),
      isNot(contains(PeerProfileTabKind.gifts)),
    );
  });

  test('profileTabsFor user with gifts keeps tab order stable', () {
    final tabs = profileTabsFor(mode: PeerProfileMode.user, showGifts: true);
    final kinds = tabs.map((t) => t.kind).toList();
    expect(kinds, contains(PeerProfileTabKind.gifts));
    final again = profileTabsFor(mode: PeerProfileMode.user, showGifts: true);
    expect(again.map((t) => t.kind).toList(), kinds);
  });

  test('four peer kinds expose the official content-driven tab matrix', () {
    final user = profileTabsFor(
      mode: PeerProfileMode.user,
      showGifts: true,
      showGroupsInCommon: true,
    ).map((tab) => tab.kind).toList();
    expect(
      user,
      containsAllInOrder([
        PeerProfileTabKind.stories,
        PeerProfileTabKind.gifts,
        PeerProfileTabKind.media,
        PeerProfileTabKind.savedMessages,
        PeerProfileTabKind.polls,
        PeerProfileTabKind.groupsInCommon,
      ]),
    );

    final bot = profileTabsFor(
      mode: PeerProfileMode.bot,
      showGroupsInCommon: true,
    ).map((tab) => tab.kind).toList();
    expect(bot.first, PeerProfileTabKind.botPreviews);
    expect(bot, contains(PeerProfileTabKind.similarBots));
    expect(bot, isNot(contains(PeerProfileTabKind.gifts)));

    final group = profileTabsFor(
      mode: PeerProfileMode.group,
      canViewMembers: true,
      showGifts: true,
    ).map((tab) => tab.kind).toList();
    expect(
      group,
      containsAll([
        PeerProfileTabKind.members,
        PeerProfileTabKind.savedMessages,
        PeerProfileTabKind.polls,
      ]),
    );

    final channel = profileTabsFor(
      mode: PeerProfileMode.channel,
      canViewMembers: true,
      showGifts: true,
    ).map((tab) => tab.kind).toList();
    expect(channel, contains(PeerProfileTabKind.similarChannels));
  });

  test('local-only wall gifts keep the gifts tab visible', () {
    expect(
      shouldShowUserGiftsTab(
        allowGifts: true,
        mode: PeerProfileMode.myProfile,
        giftCount: 0,
        hasLocalWallGifts: true,
      ),
      isTrue,
    );
    expect(
      shouldShowUserGiftsTab(
        allowGifts: true,
        mode: PeerProfileMode.user,
        giftCount: 3,
        hasLocalWallGifts: false,
      ),
      isTrue,
    );
    expect(
      shouldShowUserGiftsTab(
        allowGifts: true,
        mode: PeerProfileMode.user,
        giftCount: 0,
        hasLocalWallGifts: false,
      ),
      isFalse,
    );
    expect(
      shouldShowUserGiftsTab(
        allowGifts: false,
        mode: PeerProfileMode.user,
        giftCount: 5,
        hasLocalWallGifts: true,
      ),
      isFalse,
    );
  });
}
