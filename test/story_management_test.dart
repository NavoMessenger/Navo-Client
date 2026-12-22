import 'package:flutter_test/flutter_test.dart';
import 'package:navo/moments/story_management.dart';

void main() {
  final original = <String, dynamic>{
    '@type': 'story',
    'poster_chat_id': -3,
    'id': 5,
    'can_be_edited': true,
    'can_be_deleted': true,
    'can_set_privacy_settings': false,
    'caption': {'text': 'old', 'entities': []},
    'content': {
      '@type': 'storyContentVideo',
      'video': {'duration': 11},
    },
    'can_toggle_is_posted_to_chat_page': true,
    'is_posted_to_chat_page': false,
  };
  test('posting settings use verified entitlement and duration options', () {
    expect(storyPeriods(false), [86400]);
    expect(storyPeriods(true), [21600, 43200, 86400, 172800]);
  });
  test(
    'story editing retains media and areas, original text links and sender',
    () {
      final q = storyMutation(
        original,
        Map.of(original),
        StoryCommand.caption,
        caption: {'text': '@user t.me/user', 'entities': []},
      );
      expect(q?['@type'], 'editStory');
      expect(q?['caption']['text'], '@user t.me/user');
      expect(q?['story_poster_chat_id'], -3);
      expect(q?['content'], isNull);
      expect(q?['areas'], isNull);
      expect(
        storyMutation(original, original, StoryCommand.cover, cover: 11.1),
        isNull,
      );
      expect(
        storyMutation(
          original,
          original,
          StoryCommand.cover,
          cover: 2.5,
        )?['cover_frame_timestamp'],
        2.5,
      );
      expect(
        storyMutation(
          original,
          original,
          StoryCommand.profile,
        )?['is_posted_to_chat_page'],
        true,
      );
    },
  );
  test(
    'refuse stale captions, lost rights, mismatched IDs, visibility changes, and active edits',
    () {
      for (final delta in [
        {'can_be_edited': false},
        {'poster_chat_id': -9},
        {'id': 7},
        {'is_being_edited': true},
        {
          'caption': {'text': 'new'},
        },
      ]) {
        expect(
          storyMutation(
            original,
            {...original, ...delta},
            StoryCommand.caption,
            caption: {'text': 'a'},
          ),
          isNull,
        );
      }
      expect(
        storyMutation(original, {
          ...original,
          'is_posted_to_chat_page': true,
        }, StoryCommand.profile),
        isNull,
      );
      expect(
        storyMutation(original, {
          ...original,
          'can_be_deleted': false,
        }, StoryCommand.delete),
        isNull,
      );
      expect(
        storyMutation(
          original,
          original,
          StoryCommand.privacy,
          privacy: {'@type': 'storyPrivacySettingsEveryone'},
        ),
        isNull,
      );
      final me = {
        ...original,
        'can_set_privacy_settings': true,
        'poster_chat_id': 101,
      };
      expect(
        storyMutation(
          me,
          me,
          StoryCommand.privacy,
          privacy: {'@type': 'storyPrivacySettingsCloseFriends'},
        )?['@type'],
        'setStoryPrivacySettings',
      );
    },
  );
}
