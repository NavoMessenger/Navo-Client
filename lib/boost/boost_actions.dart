import '../giveaway/giveaway_orders.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';

enum BoostAction {
  story(AppStringKeys.boostPerkStories),
  status(AppStringKeys.boostPerkEmojiStatus),
  emojiSet(AppStringKeys.boostPerkCustomEmojiStickers),
  translation(AppStringKeys.boostPerkAutoTranslate),
  sponsored(AppStringKeys.boostPerkNoSponsored);

  const BoostAction(this.label);
  final String label;
}

List<BoostAction> boostActions(TdObject? role, TdObject? level, bool channel) {
  final creator = role?.type == 'chatMemberStatusCreator';
  final rights = role?.obj('rights');
  if (!creator && role?.type != 'chatMemberStatusAdministrator')
    return const [];
  final edit = creator || rights?['can_change_info'] == true;
  return [
    if ((creator || rights?['can_post_stories'] == true) &&
        (level?.integer('story_per_day_count') ?? 0) > 0)
      BoostAction.story,
    if (edit && level?['can_set_emoji_status'] == true) BoostAction.status,
    if (edit && !channel && level?['can_set_custom_emoji_sticker_set'] == true)
      BoostAction.emojiSet,
    if (edit && channel && level?['can_enable_automatic_translation'] == true)
      BoostAction.translation,
    if (creator && channel && level?['can_disable_sponsored_messages'] == true)
      BoostAction.sponsored,
  ];
}

// An order is specific to the host, recipients and quote. Stable ordering also
// prevents a re-ordered selection from bypassing the pending invoice journal.
TdObject boostGiftInvoice(int host, GiveawayOffer offer, List<int> recipients) {
  if (host >= 0 ||
      recipients.isEmpty ||
      recipients.length != offer.winners ||
      recipients.toSet().length != recipients.length ||
      recipients.any((id) => id <= 0) ||
      offer.isPrepaid ||
      offer.stars != 0 ||
      offer.months <= 0 ||
      offer.amount <= 0 ||
      !RegExp(r'^[A-Z]{3}$').hasMatch(offer.currency) ||
      offer.currency == 'XTR') {
    throw const FormatException();
  }
  return {
    '@type': 'inputInvoiceTelegram',
    'purpose': {
      '@type': 'telegramPaymentPurposePremiumGiftCodes',
      'boosted_chat_id': host,
      'currency': offer.currency,
      'amount': offer.amount,
      'user_ids': recipients.toList()..sort(),
      'month_count': offer.months,
      'text': {'@type': 'formattedText', 'text': '', 'entities': <Object>[]},
    },
  };
}
