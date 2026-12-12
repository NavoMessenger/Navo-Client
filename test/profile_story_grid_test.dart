import 'package:flutter_test/flutter_test.dart';
import 'package:navo/moments/story_viewer_view.dart';
import 'package:navo/profile/peer_profile/profile_api_collection_tab.dart';

void main() {
  group('ProfileStoryTileModel', () {
    test('chooses the smallest photo size large enough for the grid', () {
      final story = ProfileStoryTileModel.fromTd({
        'id': 17,
        'caption': {'text': 'Lake'},
        'interaction_info': {'view_count': 2800000},
        'content': {
          '@type': 'storyContentPhoto',
          'photo': {
            'sizes': [
              {
                'width': 128,
                'height': 180,
                'photo': {'id': 1},
              },
              {
                'width': 512,
                'height': 720,
                'photo': {'id': 2},
              },
              {
                'width': 1024,
                'height': 1440,
                'photo': {'id': 3},
              },
            ],
          },
        },
      });

      expect(story.storyId, 17);
      expect(story.image?.id, 2);
      expect(story.width, 512);
      expect(story.height, 720);
      expect(story.isVideo, isFalse);
      expect(story.viewCount, 2800000);
      expect(story.caption, 'Lake');
    });

    test('keeps a minithumbnail-only photo as an instant placeholder', () {
      final story = ProfileStoryTileModel.fromTd({
        'id': 18,
        'content': {
          '@type': 'storyContentPhoto',
          'photo': {
            'minithumbnail': {'data': 'AQID'},
            'sizes': <Object>[],
          },
        },
      });

      expect(story.image?.id, 0);
      expect(story.image?.miniThumb, [1, 2, 3]);
      expect(story.viewCount, isNull);
    });

    test('uses alternative video cover without replacing primary duration', () {
      final story = ProfileStoryTileModel.fromTd({
        'id': 19,
        'interaction_info': {'view_count': 3600},
        'content': {
          '@type': 'storyContentVideo',
          'video': {'duration': 15.2, 'width': 720, 'height': 1280},
          'alternative_video': {
            'duration': 16.0,
            'width': 480,
            'height': 854,
            'thumbnail': {
              'file': {'id': 22},
            },
          },
        },
      });

      expect(story.isVideo, isTrue);
      expect(story.image?.id, 22);
      expect(story.durationSeconds, 16);
      expect(story.width, 720);
      expect(story.height, 1280);
      expect(story.viewCount, 3600);
    });
  });

  test('official grid geometry adapts from phones to wide panes', () {
    expect(profileStoryGridColumnCount(375), 3);
    expect(profileStoryGridColumnCount(600), 5);
    expect(profileStoryGridColumnCount(2000), 10);
  });

  test('story overlays use Telegram-style compact values', () {
    expect(profileStoryDurationLabel(16), '00:16');
    expect(profileStoryDurationLabel(3599), '59:59');
    expect(profileStoryDurationLabel(3661), '1:01:01');
    expect(profileStoryCompactCount(999), '999');
    expect(profileStoryCompactCount(3600), '3.6K');
    expect(profileStoryCompactCount(4200000), '4.2M');
  });

  test('short story pages continue until total count or cursor exhaustion', () {
    final first = <Map<String, dynamic>>[
      {'id': 100},
      {'id': 90},
    ];
    final currentTiles = first.map(ProfileStoryTileModel.fromTd).toList();
    final shortPage = mergeProfileStoryPage(
      currentItems: first,
      currentTiles: currentTiles,
      incoming: [
        {'id': 90},
        {'id': 80},
      ],
      cursor: 90,
      append: true,
      totalCount: 10,
    );

    expect(shortPage.items.map((story) => story['id']), [100, 90, 80]);
    expect(shortPage.hasMore, isTrue);

    final exhausted = mergeProfileStoryPage(
      currentItems: shortPage.items,
      currentTiles: shortPage.tiles,
      incoming: [
        {'id': 80},
      ],
      cursor: 80,
      append: true,
      totalCount: 10,
    );
    expect(exhausted.hasMore, isFalse);

    final reachedTotal = mergeProfileStoryPage(
      currentItems: first,
      currentTiles: currentTiles,
      incoming: [
        {'id': 80},
      ],
      cursor: 90,
      append: true,
      totalCount: 3,
    );
    expect(reachedTotal.hasMore, isFalse);
  });

  test('story viewer accepts an explicit starting item', () {
    const viewer = StoryViewerView(
      chatId: 42,
      storyIds: [10, 20, 30],
      initialIndex: 1,
    );
    expect(viewer.initialIndex, 1);
  });
}
