//
//  boost_models.dart
//
//  Typed models for the TDLib 1.8.65 chat boost objects (chatBoostStatus,
//  chatBoostSlot, chatBoostFeatures) used by the boost UI.
//

import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';

/// `chatBoostStatus` — the public boost state of a chat.
class BoostStatus {
  const BoostStatus({
    required this.boostUrl,
    required this.appliedSlotIds,
    required this.level,
    required this.boostCount,
    required this.currentLevelBoostCount,
    required this.nextLevelBoostCount,
    required this.giftCodeBoostCount,
    required this.premiumMemberCount,
    required this.premiumMemberPercentage,
    required this.prepaidGiveawayCount,
  });

  factory BoostStatus.fromJson(Map<String, dynamic> json) => BoostStatus(
    boostUrl: json.str('boost_url') ?? '',
    appliedSlotIds: json.int64Array('applied_slot_ids') ?? const <int>[],
    level: json.integer('level') ?? 0,
    boostCount: json.integer('boost_count') ?? 0,
    currentLevelBoostCount: json.integer('current_level_boost_count') ?? 0,
    nextLevelBoostCount: json.integer('next_level_boost_count') ?? 0,
    giftCodeBoostCount: json.integer('gift_code_boost_count') ?? 0,
    premiumMemberCount: json.integer('premium_member_count') ?? 0,
    premiumMemberPercentage: json.dbl('premium_member_percentage') ?? 0,
    prepaidGiveawayCount: json.objects('prepaid_giveaways')?.length ?? 0,
  );

  final String boostUrl;
  final List<int> appliedSlotIds;
  final int level;
  final int boostCount;
  final int currentLevelBoostCount;
  final int nextLevelBoostCount;
  final int giftCodeBoostCount;
  final int premiumMemberCount;
  final double premiumMemberPercentage;
  final int prepaidGiveawayCount;

  // TDLib reports cumulative thresholds, not the number of boosts earned
  // within the current level. Keep the level cost separate from the shortfall.
  bool canApply(int requiredForUnlock) =>
      !isMaxLevel || requiredForUnlock > appliedSlotIds.length;
  bool get isMaxLevel => nextLevelBoostCount <= currentLevelBoostCount;
  int get levelCost =>
      isMaxLevel ? 0 : nextLevelBoostCount - currentLevelBoostCount;
  int get remaining =>
      isMaxLevel ? 0 : (nextLevelBoostCount - boostCount).clamp(0, levelCost);
  double get progress => isMaxLevel ? 1 : (levelCost - remaining) / levelCost;
  String get premiumPercent => '${premiumMemberPercentage.toStringAsFixed(2)}%';
}

/// `chatBoostSlot` — one of the caller's premium boost slots.
class BoostSlot {
  const BoostSlot({
    required this.slotId,
    required this.boostedChatId,
    required this.startDate,
    required this.expirationDate,
    required this.cooldownUntilDate,
  });

  factory BoostSlot.fromJson(Map<String, dynamic> json) => BoostSlot(
    slotId: json.integer('slot_id') ?? 0,
    boostedChatId: json.int64('currently_boosted_chat_id') ?? 0,
    startDate: json.integer('start_date') ?? 0,
    expirationDate: json.integer('expiration_date') ?? 0,
    cooldownUntilDate: json.integer('cooldown_until_date') ?? 0,
  );

  final int slotId;
  final int boostedChatId;
  final int startDate;
  final int expirationDate;
  final int cooldownUntilDate;

  bool inCooldown(int now) => cooldownUntilDate > now;
  bool availableFor(int chatId, int now) =>
      boostedChatId != chatId && !inCooldown(now) && expirationDate > now;
}

/// A transfer is approved for a specific set of source chats. Read Telegram's
/// current assignments again after the dialog, which may stay open indefinitely.
/// Null means that confirmation was declined or the selection became stale.
Future<TdObject?> submitVerifiedBoost({
  required int chatId,
  required List<int> slotIds,
  required List<BoostSlot> displayed,
  required List<int> applied,
  required Future<TdObject> Function(TdObject) query,
  int requiredForUnlock = 0,
  required Future<bool> Function() confirmTransfer,
  required bool Function() current,
}) async {
  final sources = {
    for (final slot in displayed)
      if (slotIds.contains(slot.slotId)) slot.slotId: slot.boostedChatId,
  };
  if (sources.length != slotIds.length || sources.isEmpty) return null;
  Future<bool> verify() async {
    if (!current()) return false;
    final status = await query({
      '@type': 'getChatBoostStatus',
      'chat_id': chatId,
    });
    final ids = status.int64Array('applied_slot_ids');
    if (!current() ||
        status.type != 'chatBoostStatus' ||
        (status.integer('next_level_boost_count') == 0 &&
            requiredForUnlock <= applied.length) ||
        ids == null ||
        ids.length != applied.length ||
        !applied.every(ids.contains) ||
        ids.any(slotIds.contains)) {
      return false;
    }
    final result = await query({'@type': 'getAvailableChatBoostSlots'});
    if (result.type != 'chatBoostSlots' || !current()) return false;
    final slots = result.objects('slots') ?? const <TdObject>[];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final id in slotIds) {
      final matches = slots.where((s) => s.integer('slot_id') == id);
      if (matches.length != 1) return false;
      final row = matches.single;
      final owner = row.int64('currently_boosted_chat_id');
      if (owner != sources[id] ||
          owner == chatId ||
          (row.integer('cooldown_until_date') ?? now + 1) > now ||
          (row.integer('expiration_date') ?? 0) <= now) {
        return false;
      }
    }
    return true;
  }

  if (!await verify() || !current()) return null;
  if (sources.values.any((id) => id != 0)) {
    if (!await confirmTransfer() || !await verify() || !current()) return null;
  }
  return query({'@type': 'boostChat', 'chat_id': chatId, 'slot_ids': slotIds});
}

/// A perk unlocked by a chat boost level, rendered from
/// `chatBoostLevelFeatures`. [count] carries per-day/per-count values when the
/// feature is a quantity (0 when the perk is a plain boolean).
class BoostPerk {
  const BoostPerk(this.titleKey, {this.count = 0});

  final String titleKey;
  final int count;
}

/// Perks available at a specific boost level.
class BoostLevelPerks {
  const BoostLevelPerks({required this.level, required this.perks});

  final int level;
  final List<BoostPerk> perks;

  bool get isEmpty => perks.isEmpty;
}

/// An individual boost of a chat (`chatBoost`), shown in the admin panel.
class ChatBoostEntry {
  const ChatBoostEntry({
    required this.id,
    required this.count,
    required this.sourceType,
    required this.userId,
    required this.giftCode,
    required this.starCount,
    required this.giveawayMessageId,
    required this.isUnclaimed,
    required this.startDate,
    required this.expirationDate,
  });

  factory ChatBoostEntry.fromJson(Map<String, dynamic> json) {
    final source = json.obj('source') ?? const <String, dynamic>{};
    return ChatBoostEntry(
      id: json.str('id') ?? '',
      count: json.integer('count') ?? 1,
      sourceType: source.type ?? '',
      userId: source.int64('user_id') ?? 0,
      giftCode: source.str('gift_code') ?? '',
      starCount: source.int64('star_count') ?? 0,
      giveawayMessageId: source.int64('giveaway_message_id') ?? 0,
      isUnclaimed: source.boolean('is_unclaimed') ?? false,
      startDate: json.integer('start_date') ?? 0,
      expirationDate: json.integer('expiration_date') ?? 0,
    );
  }

  final String id;
  final int count;
  final String sourceType;
  final int userId;
  final String giftCode;
  final int starCount;
  final int giveawayMessageId;
  final bool isUnclaimed;
  final int startDate;
  final int expirationDate;

  int get durationMonths => startDate > 0 && expirationDate > startDate
      ? ((expirationDate - startDate) / (30 * 86400)).round()
      : 0;
  bool get isPremium => sourceType == 'chatBoostSourcePremium';
  bool get isGiftCode => sourceType == 'chatBoostSourceGiftCode';
  bool get isGiveaway => sourceType == 'chatBoostSourceGiveaway';
}

/// Builds the human-readable perk list for one `chatBoostLevelFeatures`.
List<BoostLevelPerks> parseBoostLevelPerks(
  List<Map<String, dynamic>> features,
) {
  final result = <BoostLevelPerks>[];
  for (final raw in features) {
    final level = raw.integer('level') ?? 0;
    if (level <= 0) continue;
    final perks = <BoostPerk>[];

    final stories = raw.integer('story_per_day_count') ?? 0;
    if (stories > 0) {
      perks.add(BoostPerk(AppStringKeys.boostPerkStories, count: stories));
    }
    final emojiReactions = raw.integer('custom_emoji_reaction_count') ?? 0;
    if (emojiReactions > 0) {
      perks.add(
        BoostPerk(AppStringKeys.boostPerkEmojiReactions, count: emojiReactions),
      );
    }
    final titleColors = raw.integer('title_color_count') ?? 0;
    if (titleColors > 0) {
      perks.add(
        BoostPerk(AppStringKeys.boostPerkTitleColors, count: titleColors),
      );
    }
    final profileAccent = raw.integer('profile_accent_color_count') ?? 0;
    if (profileAccent > 0) {
      perks.add(
        BoostPerk(AppStringKeys.boostPerkProfileAccent, count: profileAccent),
      );
    }
    if (raw.boolean('can_set_profile_background_custom_emoji') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkProfileBackgroundEmoji));
    }
    final accentColors = raw.integer('accent_color_count') ?? 0;
    if (accentColors > 0) {
      perks.add(
        BoostPerk(AppStringKeys.boostPerkAccentColors, count: accentColors),
      );
    }
    if (raw.boolean('can_set_background_custom_emoji') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkChatBackgroundEmoji));
    }
    if (raw.boolean('can_set_emoji_status') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkEmojiStatus));
    }
    final chatThemes = raw.integer('chat_theme_background_count') ?? 0;
    if (chatThemes > 0) {
      perks.add(
        BoostPerk(
          AppStringKeys.boostPerkChatThemeBackgrounds,
          count: chatThemes,
        ),
      );
    }
    if (raw.boolean('can_set_custom_background') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkCustomBackgrounds));
    }
    if (raw.boolean('can_set_custom_emoji_sticker_set') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkCustomEmojiStickers));
    }
    if (raw.boolean('can_enable_automatic_translation') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkAutoTranslate));
    }
    if (raw.boolean('can_recognize_speech') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkVoiceToText));
    }
    if (raw.boolean('can_disable_sponsored_messages') ?? false) {
      perks.add(const BoostPerk(AppStringKeys.boostPerkNoSponsored));
    }

    if (perks.isNotEmpty) {
      result.add(BoostLevelPerks(level: level, perks: perks));
    }
  }
  return result;
}
