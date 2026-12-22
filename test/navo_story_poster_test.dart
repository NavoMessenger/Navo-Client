import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_actions.dart';

void main() {
  test(
    'same temporary id for another posting identity never resolves our story',
    () {
      final event = {
        '@type': 'updateStoryPostSucceeded',
        'story': {'poster_chat_id': -3},
        'old_story_id': 50,
      };
      expect(communityBadgeStoryOutcome(event, 50, posterChatId: -4), isNull);
      expect(communityBadgeStoryOutcome(event, 50, posterChatId: -3), 'posted');
      expect(
        communityBadgeStoryOutcome(
          {
            '@type': 'updateStoryDeleted',
            'story_poster_chat_id': -3,
            'story_id': 50,
          },
          50,
          posterChatId: 42,
        ),
        isNull,
      );
    },
  );
}
