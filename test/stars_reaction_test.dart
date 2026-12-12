import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/available_reactions.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  group('paid (Stars) reaction parsing', () {
    test('reactionsFrom parses reactionTypePaid bucket', () {
      final message = {
        'interaction_info': {
          'reactions': {
            'reactions': [
              {
                'type': {'@type': 'reactionTypePaid'},
                'total_count': 12,
                'is_chosen': true,
                'recent_sender_ids': <Object>[],
              },
              {
                'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
                'total_count': 3,
                'is_chosen': false,
                'recent_sender_ids': <Object>[],
              },
            ],
            'paid_reactors': [
              {
                'sender_id': {
                  '@type': 'messageSenderUser',
                  'user_id': 1,
                },
                'star_count': 10,
                'is_top': true,
                'is_me': false,
                'is_anonymous': false,
              },
              {
                'sender_id': null,
                'star_count': 2,
                'is_top': false,
                'is_me': false,
                'is_anonymous': true,
              },
            ],
          },
        },
      };

      final reactions = TDParse.reactionsFrom(message);
      expect(reactions, hasLength(2));
      final paid = reactions[0];
      expect(paid.isPaid, isTrue);
      expect(paid.count, 12);
      expect(paid.chosen, isTrue);
      expect(paid.type, {'@type': 'reactionTypePaid'});
      expect(paid.paidReactors, hasLength(2));
      expect(paid.paidReactors[0].starCount, 10);
      expect(paid.paidReactors[0].senderId, 1);
      expect(paid.paidReactors[0].isTop, isTrue);
      expect(paid.paidReactors[1].isAnonymous, isTrue);
      expect(paid.paidReactors[1].senderId, 0);
      expect(reactions[1].emoji, '👍');
      expect(reactions[1].isPaid, isFalse);
    });

    test('mergeReactionBuckets keys paid separately and merges', () {
      const a = MessageReaction(
        isPaid: true,
        count: 5,
        chosen: true,
      );
      const b = MessageReaction(
        isPaid: true,
        count: 9,
        chosen: false,
      );
      const emojiA = MessageReaction(
        emoji: '👍',
        count: 2,
        chosen: true,
      );
      const emojiB = MessageReaction(
        emoji: '👍',
        count: 4,
        chosen: false,
      );
      final merged = TDParse.mergeReactionBuckets([a, b, emojiA, emojiB]);
      expect(merged, hasLength(2));
      final paid = merged.firstWhere((r) => r.isPaid);
      expect(paid.count, 9);
      expect(paid.chosen, isTrue);
      final emoji = merged.firstWhere((r) => r.emoji == '👍');
      expect(emoji.count, 4);
    });
  });

  group('paid availability scan', () {
    test('detects reactionTypePaid in any reaction list', () {
      expect(
        availableReactionsHavePaid({
          'top_reactions': [
            {'type': {'@type': 'reactionTypePaid'}},
          ],
        }),
        isTrue,
      );
      expect(
        availableReactionsHavePaid({
          'popular_reactions': [
            {'type': {'@type': 'reactionTypePaid'}},
          ],
        }),
        isTrue,
      );
    });

    test('returns false when paid is absent or fields missing', () {
      expect(
        availableReactionsHavePaid({
          'top_reactions': [
            {'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'}},
          ],
        }),
        isFalse,
      );
      expect(availableReactionsHavePaid(const {}), isFalse);
    });
  });
}
