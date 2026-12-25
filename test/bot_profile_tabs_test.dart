import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/profile/peer_profile/profile_actions_bar.dart';
import 'package:navo/components/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/profile_api_collection_tab.dart';
import 'package:navo/profile/peer_profile/profile_tab_presence.dart';

void main() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('bot controls are reachable on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        final layout = profileActionLayoutFor(
          mode: PeerProfileMode.bot,
          isMember: true,
          isMuted: false,
        );
        final taps = <ProfileActionKind>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width:
                    platform == TargetPlatform.android ||
                        platform == TargetPlatform.iOS
                    ? 320
                    : 720,
                child: ProfileActionsBar(
                  actions: layout.primary,
                  circular: true,
                  onAction: taps.add,
                ),
              ),
            ),
          ),
        );
        final icons = find.byType(AppIcon);
        expect(icons, findsNWidgets(4));
        for (var i = 0; i < 4; i++) {
          await tester.tap(icons.at(i));
          await tester.pump();
        }
        expect(taps, layout.primary.map((action) => action.kind));
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
  test(
    'similar bots resolve user_ids once in server order despite partial failures',
    () async {
      final requests = <int>[];
      final rows = await resolveSimilarBots(
        {
          'user_ids': ['30', 20, 10, 30],
        },
        (id) async {
          requests.add(id);
          if (id == 20) throw StateError('gone');
          return {
            'id': id,
            'first_name': 'Bot $id',
            'type': {'@type': 'userTypeBot'},
          };
        },
      );
      expect(requests, [30, 20, 10]);
      expect(rows.map((row) => row['first_name']), ['Bot 30', 'Bot 10']);
    },
  );
  test(
    'bot controls reflect mute and block state and retain extra actions',
    () {
      for (final enabled in [false, true]) {
        final layout = profileActionLayoutFor(
          mode: PeerProfileMode.bot,
          isMember: true,
          isMuted: enabled,
          isBlocked: enabled,
          canJoinGroups: enabled,
          canPromote: true,
          canRefreshListing: enabled,
        );
        expect(layout.primary.map((item) => item.kind), [
          enabled ? ProfileActionKind.unmute : ProfileActionKind.mute,
          ProfileActionKind.search,
          enabled ? ProfileActionKind.unblock : ProfileActionKind.stop,
          ProfileActionKind.more,
        ]);
        expect(layout.overflow.map((item) => item.kind), [
          ProfileActionKind.message,
          if (enabled) ProfileActionKind.addToGroupOrChannel,
          ProfileActionKind.share,
          enabled
              ? ProfileActionKind.refreshListing
              : ProfileActionKind.promote,
          ProfileActionKind.botPrivacy,
          ProfileActionKind.report,
        ]);
      }
    },
  );
  test(
    'bot previews and common groups work before private chat loads',
    () async {
      final present = await probeProfileTabs(
        mode: PeerProfileMode.bot,
        chatId: 0,
        userId: 42,
        allowGroupsInCommon: true,
        groupsInCommonCount: 2,
        hasBotPreviews: true,
      );
      expect(present, {
        PeerProfileTabKind.botPreviews,
        PeerProfileTabKind.groupsInCommon,
      });
      final tabs = profileTabsFor(
        mode: PeerProfileMode.bot,
        showGroupsInCommon: true,
      );
      expect(
        filterProfileTabs(tabs, {
          ...present,
          PeerProfileTabKind.media,
        }).map((t) => t.kind),
        [
          PeerProfileTabKind.botPreviews,
          PeerProfileTabKind.media,
          PeerProfileTabKind.groupsInCommon,
        ],
      );
    },
  );

  test('empty bot does not advertise previews or groups', () async {
    expect(
      await probeProfileTabs(
        mode: PeerProfileMode.bot,
        chatId: 0,
        userId: 42,
        allowGroupsInCommon: true,
        hasBotPreviews: false,
      ),
      isEmpty,
    );
    expect(BotMediaPreview.fromResponse({'previews': []}), isEmpty);
  });

  test(
    'mixed bot gallery opens selected video and keeps full photos in order',
    () {
      final previews = BotMediaPreview.fromResponse({
        'previews': [
          {
            'content': {
              '@type': 'storyContentPhoto',
              'photo': {
                'sizes': [
                  {
                    'width': 360,
                    'height': 510,
                    'photo': {'id': 11},
                  },
                  {
                    'width': 1080,
                    'height': 1920,
                    'photo': {'id': 12},
                  },
                ],
              },
            },
          },
          {
            'content': {'@type': 'storyContentUnsupported'},
          },
          {
            'content': {
              '@type': 'storyContentVideo',
              'video': {
                'video': {'id': 13},
                'duration': 4.3,
                'thumbnail': {
                  'file': {'id': 14},
                },
              },
            },
          },
          {
            'content': {
              '@type': 'storyContentVideo',
              'alternative_video': {
                'video': {'id': 15},
              },
            },
          },
        ],
      });
      expect(previews, hasLength(3));
      expect(previews.first.tile.image?.id, 11);
      final viewer = BotPreviewGrid(previews: previews).viewerAt(1);
      expect(viewer.startIndex, 1);
      expect(viewer.items.map((image) => image.id), [12, 14, 0]);
      expect(viewer.videos!.map((video) => video?.file.id), [null, 13, 15]);
      expect(viewer.videos![1]!.message.videoDuration, 5);
    },
  );

  testWidgets('phone grid has three tappable video tiles per row', (
    tester,
  ) async {
    final previews = BotMediaPreview.fromResponse({
      'previews': [
        for (var id = 1; id <= 4; id++)
          {
            'content': {
              '@type': 'storyContentVideo',
              'video': {
                'video': {'id': id},
                'duration': 5,
              },
            },
          },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 375, child: BotPreviewGrid(previews: previews)),
        ),
      ),
    );
    final tiles = find.byType(InkWell);
    expect(tiles, findsNWidgets(4));
    expect(find.text('00:05'), findsNWidgets(4));
    expect(
      tester.getTopLeft(tiles.at(2)).dy,
      tester.getTopLeft(tiles.first).dy,
    );
    expect(
      tester.getTopLeft(tiles.last).dy,
      greaterThan(tester.getTopLeft(tiles.first).dy),
    );
    expect(
      tester.widgetList<InkWell>(tiles).every((tile) => tile.onTap != null),
      isTrue,
    );
  });
}
