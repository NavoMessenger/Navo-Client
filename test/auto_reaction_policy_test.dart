import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/auto_reaction_controller.dart';

void main() {
  test(
    'group sender policy accepts administrators and this-group identity',
    () {
      const user = {'@type': 'messageSenderUser', 'user_id': 42};
      const ownGroup = {'@type': 'messageSenderChat', 'chat_id': -100};
      const otherChannel = {'@type': 'messageSenderChat', 'chat_id': -200};
      expect(
        isAutoReactionGroupSender(
          -100,
          user,
          memberStatus: 'chatMemberStatusCreator',
        ),
        isTrue,
      );
      expect(
        isAutoReactionGroupSender(
          -100,
          user,
          memberStatus: 'chatMemberStatusAdministrator',
        ),
        isTrue,
      );
      expect(
        isAutoReactionGroupSender(
          -100,
          user,
          memberStatus: 'chatMemberStatusMember',
        ),
        isFalse,
      );
      expect(
        isAutoReactionGroupSender(-100, ownGroup, memberStatus: null),
        isTrue,
      );
      expect(
        isAutoReactionGroupSender(-100, otherChannel, memberStatus: null),
        isFalse,
      );
    },
  );

  test('skips service messages and already-chosen thumbs up', () {
    expect(isAutoReactionMessageContent('messageText'), isTrue);
    expect(isAutoReactionMessageContent('messagePhoto'), isTrue);
    expect(isAutoReactionMessageContent('messageChatAddMembers'), isFalse);
    expect(
      hasChosenThumbsUp({
        'interaction_info': {
          'reactions': {
            'reactions': [
              {
                'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
                'total_count': 2,
                'is_chosen': true,
              },
            ],
          },
        },
      }),
      isTrue,
    );
  });

  test('linked discussions and channel direct-message groups are excluded', () {
    expect(
      isAutoReactionOrdinaryGroup(
        {'is_direct_messages_group': false},
        {'linked_chat_id': 0},
      ),
      isTrue,
    );
    expect(
      isAutoReactionOrdinaryGroup(
        {'is_direct_messages_group': false},
        {'linked_chat_id': -200},
      ),
      isFalse,
    );
    expect(
      isAutoReactionOrdinaryGroup(
        {'is_direct_messages_group': true},
        {'linked_chat_id': 0},
      ),
      isFalse,
    );
    expect(isAutoReactionOrdinaryGroup({}, {}), isFalse);
    expect(
      isAutoReactionOrdinaryGroup({'is_direct_messages_group': false}, {}),
      isFalse,
    );
  });

  test(
    'new-message updates obey live window, exclusions, and deduplication',
    () {
      final update = <String, dynamic>{
        '@type': 'updateNewMessage',
        'message': {
          'id': 10,
          'chat_id': 20,
          'date': 100,
          'is_outgoing': false,
          'content': {'@type': 'messageText'},
        },
      };
      expect(isEligibleAutoReactionUpdate(update, 100, {}), isTrue);
      expect(isEligibleAutoReactionUpdate(update, 101, {}), isFalse);
      expect(isEligibleAutoReactionUpdate(update, 100, {20}), isFalse);
      final outgoing = {
        ...update,
        'message': {
          ...update['message'] as Map<String, dynamic>,
          'is_outgoing': true,
        },
      };
      expect(isEligibleAutoReactionUpdate(outgoing, 100, {}), isFalse);
      final seen = AutoReactionSeen(capacity: 2);
      expect(seen.add('0:20:10'), isTrue);
      expect(seen.add('0:20:10'), isFalse);
      expect(seen.add('0:20:11'), isTrue);
      expect(seen.add('0:20:12'), isTrue);
      expect(seen.add('0:20:10'), isTrue); // oldest key was evicted
      seen.clear();
      expect(seen.add('0:20:12'), isTrue);
    },
  );

  test('only available ordinary thumbs up is accepted', () {
    const available = {
      'top_reactions': [
        {
          'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
          'needs_premium': false,
        },
      ],
    };
    expect(hasAvailableThumbsUp(available), isTrue);
    expect(
      hasAvailableThumbsUp({
        ...available,
        'unavailability_reason': {
          '@type': 'reactionUnavailabilityReasonAnonymousAdministrator',
        },
      }),
      isFalse,
    );
    expect(hasAvailableThumbsUp({...available, 'are_tags': true}), isFalse);
    expect(
      hasAvailableThumbsUp({
        'top_reactions': [
          {
            'type': {'@type': 'reactionTypeEmoji', 'emoji': '❤️'},
          },
        ],
      }),
      isFalse,
    );
  });

  test('flood wait uses Telegram cooldown or a conservative default', () {
    expect(
      autoReactionFloodWait('Too Many Requests: retry after 42'),
      const Duration(seconds: 42),
    );
    expect(autoReactionFloodWait('FLOOD_WAIT_15'), const Duration(seconds: 15));
    expect(
      autoReactionFloodWait('Too Many Requests'),
      const Duration(seconds: 30),
    );
  });
}
