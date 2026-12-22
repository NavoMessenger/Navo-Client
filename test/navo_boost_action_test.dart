import 'package:flutter_test/flutter_test.dart';
import 'package:navo/boost/boost_actions.dart';
import 'package:navo/giveaway/giveaway_orders.dart';

void main() {
  const creator = {'@type': 'chatMemberStatusCreator'};
  const mod = {
    '@type': 'chatMemberStatusAdministrator',
    'rights': {'can_change_info': true},
  };
  const level = {
    'can_enable_automatic_translation': true,
    'can_set_emoji_status': true,
    'can_set_custom_emoji_sticker_set': true,
    'can_disable_sponsored_messages': true,
    'story_per_day_count': 3,
  };
  test('perks follow exact chat kind, level and admin rights', () {
    expect(
      boostActions(creator, level, true),
      containsAll([
        BoostAction.translation,
        BoostAction.sponsored,
        BoostAction.status,
        BoostAction.story,
      ]),
    );
    expect(boostActions(mod, level, true), [
      BoostAction.status,
      BoostAction.translation,
    ]);
    expect(boostActions(mod, level, false), [
      BoostAction.status,
      BoostAction.emojiSet,
    ]);
    expect(boostActions(creator, {}, false), isEmpty);
    expect(
      boostActions({'@type': 'chatMemberStatusMember'}, level, true),
      isEmpty,
    );
  });
  test(
    'targeted codes match the exact server offer and do not create giveaways',
    () {
      const option = GiveawayOffer(
        winners: 2,
        months: 3,
        currency: 'USD',
        amount: 1899,
      );
      final purpose = boostGiftInvoice(-100, option, [3, 2])['purpose'];
      expect(purpose['@type'], 'telegramPaymentPurposePremiumGiftCodes');
      expect(purpose['user_ids'], [2, 3]);
      expect(purpose['boosted_chat_id'], -100);
      expect(purpose['amount'], 1899);
      expect(
        () => boostGiftInvoice(-100, option, [2, 2]),
        throwsFormatException,
      );
      expect(() => boostGiftInvoice(-100, option, [1]), throwsFormatException);
      expect(
        () => boostGiftInvoice(
          -100,
          const GiveawayOffer(stars: 100, winners: 1),
          [1],
        ),
        throwsFormatException,
      );
    },
  );
}
