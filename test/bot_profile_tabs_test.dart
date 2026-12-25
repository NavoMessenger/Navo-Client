import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/profile_api_collection_tab.dart';
import 'package:navo/profile/peer_profile/profile_tab_presence.dart';

void main() {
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
