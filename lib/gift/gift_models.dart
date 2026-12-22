//
//  gift_models.dart
//
//  Parsing helpers for Telegram Star Gifts (message content, catalog,
//  received gifts on a profile).
//

import '../l10n/app_localizations.dart';
import '../l10n/telegram_text.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';

class GiftStickerMedia {
  const GiftStickerMedia({
    this.image,
    this.animated,
    this.videoSticker,
    this.width,
    this.height,
  });

  final TdFileRef? image;
  final TdFileRef? animated;
  final TdFileRef? videoSticker;
  final int? width;
  final int? height;

  bool get hasVisual =>
      image != null || animated != null || videoSticker != null;
}

class MessageGiftInfo {
  const MessageGiftInfo({
    required this.kind,
    this.giftId = 0,
    this.starCount = 0,
    this.text = '',
    this.textEntities = const [],
    this.receivedGiftId = '',
    this.isPrivate = false,
    this.isSaved = false,
    this.sticker,
    this.monthCount = 0,
    this.dayCount = 0,
    this.premiumGiftCode = '',
    this.isUnclaimed = false,
    this.isFromGiveaway = false,
    this.gifterUserId = 0,
    this.receiverUserId = 0,
    this.upgradedGiftName = '',
    this.upgradedGiftTitle = '',
    this.upgradedGiftNumber = 0,
  });

  /// messageGift / messageUpgradedGift / messageGiftedPremium /
  /// messageGiftedStars / messageGiftedTon / messagePremiumGiftCode /
  /// messageRefundedUpgradedGift
  final String kind;
  final int giftId;
  final int starCount;
  final String text;
  final List<MessageTextEntity> textEntities;
  final String receivedGiftId;
  final bool isPrivate;
  final bool isSaved;
  final GiftStickerMedia? sticker;
  final int monthCount;
  final int dayCount;
  final String premiumGiftCode;

  /// The giveaway had no chosen winner for this prize. This says nothing
  /// about activation, which only checkPremiumGiftCode can establish.
  final bool isUnclaimed;
  final bool isFromGiveaway;
  final int gifterUserId;
  final int receiverUserId;
  final String upgradedGiftName;
  final String upgradedGiftTitle;
  final int upgradedGiftNumber;

  bool get isRegularGift =>
      kind == 'messageGift' || kind == 'messageUpgradedGift';

  bool get isUpgradedGift => kind == 'messageUpgradedGift';

  bool get isPremiumGift =>
      kind == 'messageGiftedPremium' || kind == 'messagePremiumGiftCode';

  bool get isStarsGift => kind == 'messageGiftedStars';

  bool get isPremiumGiftCode => kind == 'messagePremiumGiftCode';
}

class AvailableGiftItem {
  const AvailableGiftItem({
    required this.id,
    required this.starCount,
    this.title = '',
    this.sticker,
    this.isPremium = false,
    this.isLimited = false,
    this.isBirthday = false,
    this.hasColors = false,
    this.upgradeStarCount = 0,
    this.upgradeVariantCount = 0,
    this.remainingCount,
    this.totalCount,
  });

  final int id;
  final int starCount;

  /// Display name from the `availableGift` wrapper (used for search).
  final String title;
  final GiftStickerMedia? sticker;
  final bool isPremium;
  final bool isLimited;
  final bool isBirthday;

  /// True if unique variants can customize name / profile colors.
  final bool hasColors;
  final int upgradeStarCount;

  /// Number of upgrade variants (0 = cannot be turned into a collectible).
  final int upgradeVariantCount;
  final int? remainingCount;
  final int? totalCount;

  /// Collectible gifts are the premium / limited / upgradable ones shown on
  /// the "典藏品" tab — they can be upgraded into unique collectibles.
  bool get isCollectible => isPremium || isLimited || upgradeVariantCount > 0;
}

class ReceivedGiftItem {
  const ReceivedGiftItem({
    required this.receivedGiftId,
    required this.date,
    this.text = '',
    this.textEntities = const [],
    this.isPrivate = false,
    this.isSaved = false,
    this.isPinned = false,
    this.starCount = 0,
    this.senderUserId,
    this.senderChatId,
    this.sticker,
    this.canToggleSaved = false,
    this.canBeUpgraded = false,
    this.canBeTransferred = false,
    this.isUpgraded = false,
    this.upgradedGiftName = '',
    this.upgradedGiftTitle = '',
    this.upgradedGiftNumber = 0,
    this.upgradedGiftId = 0,
    this.modelCustomEmojiId = 0,
    this.symbolCustomEmojiId = 0,
    this.symbolSticker,
    this.centerColor,
    this.edgeColor,
    this.symbolColor,
    this.sellStarCount = 0,
    this.transferStarCount = 0,
    this.prepaidUpgradeStarCount = 0,
    this.nextTransferDate = 0,
    this.dropOriginalDetailsStarCount = 0,
    this.tonCoinCentCount = 0,
  });

  final String receivedGiftId;
  final int date;
  final String text;
  final List<MessageTextEntity> textEntities;
  final bool isPrivate;
  final bool isSaved;
  final bool isPinned;
  final int starCount;
  final int? senderUserId;
  final int? senderChatId;
  final GiftStickerMedia? sticker;
  final bool canToggleSaved;
  final bool canBeUpgraded;
  final bool canBeTransferred;
  final bool isUpgraded;
  final String upgradedGiftName;
  final String upgradedGiftTitle;
  final int upgradedGiftNumber;
  final int upgradedGiftId;
  final int modelCustomEmojiId;

  /// Collectible gift backdrop / symbol pattern (upgraded gifts only).
  final int symbolCustomEmojiId;
  final GiftStickerMedia? symbolSticker;
  final int? centerColor;
  final int? edgeColor;
  final int? symbolColor;
  final int sellStarCount;
  final int transferStarCount;
  final int prepaidUpgradeStarCount;
  final int nextTransferDate;
  final int dropOriginalDetailsStarCount;

  /// Gift resale price in toncoin cents (1/100 TON), from
  /// [giftResalePriceTon]. 0 if not priced in TON.
  final int tonCoinCentCount;

  ReceivedGiftItem copyWith({bool? isSaved, bool? isPinned}) {
    return ReceivedGiftItem(
      receivedGiftId: receivedGiftId,
      date: date,
      text: text,
      textEntities: textEntities,
      isPrivate: isPrivate,
      isSaved: isSaved ?? this.isSaved,
      isPinned: isPinned ?? this.isPinned,
      starCount: starCount,
      senderUserId: senderUserId,
      senderChatId: senderChatId,
      sticker: sticker,
      canToggleSaved: canToggleSaved,
      canBeUpgraded: canBeUpgraded,
      canBeTransferred: canBeTransferred,
      isUpgraded: isUpgraded,
      upgradedGiftName: upgradedGiftName,
      upgradedGiftTitle: upgradedGiftTitle,
      upgradedGiftNumber: upgradedGiftNumber,
      upgradedGiftId: upgradedGiftId,
      modelCustomEmojiId: modelCustomEmojiId,
      symbolCustomEmojiId: symbolCustomEmojiId,
      symbolSticker: symbolSticker,
      centerColor: centerColor,
      edgeColor: edgeColor,
      symbolColor: symbolColor,
      sellStarCount: sellStarCount,
      transferStarCount: transferStarCount,
      prepaidUpgradeStarCount: prepaidUpgradeStarCount,
      nextTransferDate: nextTransferDate,
      dropOriginalDetailsStarCount: dropOriginalDetailsStarCount,
      tonCoinCentCount: tonCoinCentCount,
    );
  }
}

class GiftParse {
  GiftParse._();

  static bool isGiftContentType(String? type) {
    switch (type) {
      case 'messageGift':
      case 'messagePremiumGiftCode':
      case 'messageGiftedPremium':
      case 'messageGiftedStars':
      case 'messageGiftedTon':
      case 'messageGiftedGrams':
      case 'messageUpgradedGift':
      case 'messageRefundedUpgradedGift':
        return true;
      default:
        return false;
    }
  }

  static String previewText(Map<String, dynamic> content) {
    final info = messageGiftInfo(content);
    if (info == null) {
      return telegramText(AppStringKeys.tdMessageGift);
    }
    if (info.isPremiumGift) {
      final months = info.monthCount;
      if (months > 0) {
        return AppStrings.t(
          AppStringKeys.giftPreviewPremiumMonths,
        ).replaceAll('{count}', '$months');
      }
      return AppStrings.t(AppStringKeys.giftPreviewPremium);
    }
    if (info.isStarsGift || info.kind == 'messageGiftedTon') {
      if (info.starCount > 0) {
        return AppStrings.t(
          AppStringKeys.giftPreviewStars,
        ).replaceAll('{count}', '${info.starCount}');
      }
      return telegramText(AppStringKeys.tdMessageGift);
    }
    if (info.isUpgradedGift && info.upgradedGiftTitle.isNotEmpty) {
      final n = info.upgradedGiftNumber;
      return n > 0 ? '${info.upgradedGiftTitle} #$n' : info.upgradedGiftTitle;
    }
    if (info.starCount > 0) {
      return AppStrings.t(
        AppStringKeys.giftPreviewStars,
      ).replaceAll('{count}', '${info.starCount}');
    }
    return telegramText(AppStringKeys.tdMessageGift);
  }

  static MessageGiftInfo? messageGiftInfo(Map<String, dynamic>? content) {
    if (content == null) return null;
    final type = content.type;
    if (!isGiftContentType(type)) return null;

    switch (type) {
      case 'messageGift':
        final gift = content.obj('gift');
        return MessageGiftInfo(
          kind: type!,
          giftId: gift?.int64('id') ?? 0,
          starCount:
              gift?.int64('star_count') ?? gift?.integer('star_count') ?? 0,
          text: content.obj('text')?.str('text') ?? '',
          textEntities: TDParse.textEntities(content.obj('text')),
          receivedGiftId: content.str('received_gift_id') ?? '',
          isPrivate: content.boolean('is_private') ?? false,
          isSaved: content.boolean('is_saved') ?? false,
          sticker: stickerMedia(gift?.obj('sticker')),
        );
      case 'messageUpgradedGift':
        final gift = content.obj('gift');
        return MessageGiftInfo(
          kind: type!,
          text: content.obj('text')?.str('text') ?? '',
          textEntities: TDParse.textEntities(content.obj('text')),
          receivedGiftId: content.str('received_gift_id') ?? '',
          isPrivate: content.boolean('is_private') ?? false,
          isSaved: content.boolean('is_saved') ?? false,
          sticker: uniqueGiftSticker(gift),
          upgradedGiftName: gift?.str('name')?.trim() ?? '',
          upgradedGiftTitle: gift?.str('title')?.trim() ?? '',
          upgradedGiftNumber: gift?.integer('number') ?? 0,
        );
      case 'messageGiftedPremium':
        return MessageGiftInfo(
          kind: type!,
          gifterUserId: content.int64('gifter_user_id') ?? 0,
          receiverUserId: content.int64('receiver_user_id') ?? 0,
          monthCount: content.integer('month_count') ?? 0,
          dayCount: content.integer('day_count') ?? 0,
          starCount:
              content.int64('star_count') ?? content.integer('star_count') ?? 0,
          text: content.obj('text')?.str('text') ?? '',
          textEntities: TDParse.textEntities(content.obj('text')),
        );
      case 'messageGiftedStars':
      case 'messageGiftedTon':
      case 'messageGiftedGrams':
        return MessageGiftInfo(
          kind: type == 'messageGiftedGrams' ? 'messageGiftedTon' : type!,
          starCount:
              content.int64('star_count') ??
              content.integer('star_count') ??
              content.int64('ton_amount') ??
              content.integer('ton_amount') ??
              content.int64('gram_amount') ??
              0,
          text: content.obj('text')?.str('text') ?? '',
          textEntities: TDParse.textEntities(content.obj('text')),
        );
      case 'messagePremiumGiftCode':
        return MessageGiftInfo(
          kind: type!,
          premiumGiftCode: content.str('code') ?? '',
          isUnclaimed: content.boolean('is_unclaimed') ?? false,
          isFromGiveaway: content.boolean('is_from_giveaway') ?? false,
          monthCount: content.integer('month_count') ?? 0,
          dayCount: content.integer('day_count') ?? 0,
          sticker: stickerMedia(content.obj('sticker')),
          text: content.obj('text')?.str('text') ?? '',
          textEntities: TDParse.textEntities(content.obj('text')),
        );
      case 'messageRefundedUpgradedGift':
        return MessageGiftInfo(kind: type!);
      default:
        return MessageGiftInfo(kind: type ?? 'messageGift');
    }
  }

  static GiftStickerMedia? stickerMedia(Map<String, dynamic>? sticker) {
    if (sticker == null) return null;
    final thumb = TDParse.fileRef(sticker.obj('thumbnail')?.obj('file'));
    final stickerFile = TDParse.fileRef(sticker.obj('sticker'));
    final w = sticker.integer('width');
    final h = sticker.integer('height');
    final fmt = sticker.obj('format')?.type;
    final isTgs = fmt == 'stickerFormatTgs';
    final isWebm = fmt == 'stickerFormatWebm';
    return GiftStickerMedia(
      image: (isTgs || isWebm) ? thumb : (stickerFile ?? thumb),
      animated: isTgs ? stickerFile : null,
      videoSticker: isWebm ? stickerFile : null,
      width: w,
      height: h,
    );
  }

  static GiftStickerMedia? uniqueGiftSticker(Map<String, dynamic>? unique) {
    if (unique == null) return null;
    final model = unique.obj('model')?.obj('sticker');
    return stickerMedia(model) ??
        stickerMedia(unique.obj('symbol')?.obj('sticker'));
  }

  static GiftStickerMedia? sentGiftSticker(Map<String, dynamic>? sentGift) {
    if (sentGift == null) return null;
    switch (sentGift.type) {
      case 'sentGiftRegular':
        return stickerMedia(sentGift.obj('gift')?.obj('sticker'));
      case 'sentGiftUpgraded':
        return uniqueGiftSticker(sentGift.obj('gift'));
      default:
        return stickerMedia(sentGift.obj('gift')?.obj('sticker')) ??
            uniqueGiftSticker(sentGift.obj('gift'));
    }
  }

  static int sentGiftStarCount(Map<String, dynamic>? sentGift) {
    if (sentGift == null) return 0;
    final gift = sentGift.obj('gift');
    return gift?.int64('star_count') ?? gift?.integer('star_count') ?? 0;
  }

  /// Parse toncoin_cent_count from a sent gift's resale_parameters.
  static int _parseTonPrice(Map<String, dynamic>? sentGift) {
    if (sentGift == null) return 0;
    final resale = sentGift.type == 'sentGiftUpgraded'
        ? sentGift.obj('gift')?.obj('resale_parameters')
        : null;
    if (resale == null) return 0;
    return resale.int64('toncoin_cent_count') ??
        resale.integer('toncoin_cent_count') ??
        0;
  }

  static AvailableGiftItem? availableGift(Map<String, dynamic> raw) {
    // availableGifts.gifts[] may be gift or availableGift wrappers.
    final gift = raw.obj('gift') ?? raw;
    final id = gift.int64('id');
    if (id == null || id == 0) return null;
    return AvailableGiftItem(
      id: id,
      title: raw.str('title')?.trim() ?? '',
      starCount: gift.int64('star_count') ?? gift.integer('star_count') ?? 0,
      sticker: stickerMedia(gift.obj('sticker')),
      isPremium: gift.boolean('is_premium') ?? false,
      isLimited: gift.boolean('is_limited') ?? false,
      isBirthday: gift.boolean('is_for_birthday') ?? false,
      hasColors: gift.boolean('has_colors') ?? false,
      upgradeStarCount:
          gift.int64('upgrade_star_count') ??
          gift.integer('upgrade_star_count') ??
          0,
      upgradeVariantCount: gift.integer('upgrade_variant_count') ?? 0,
      remainingCount: gift.integer('remaining_count'),
      totalCount: gift.integer('total_count'),
    );
  }

  static ReceivedGiftItem? receivedGift(Map<String, dynamic> raw) {
    // received_gift_id is only filled for gifts owned by the current user.
    // Other users' walls still return receivedGift objects with an empty id —
    // dropping those made the Gifts tab look empty.
    final id = raw.str('received_gift_id') ?? '';
    final sent = raw.obj('gift');
    if (sent == null && id.isEmpty) return null;
    final sender = raw.obj('sender_id');
    int? senderUserId;
    int? senderChatId;
    switch (sender?.type) {
      case 'messageSenderUser':
        senderUserId = sender?.int64('user_id');
      case 'messageSenderChat':
        senderChatId = sender?.int64('chat_id');
    }
    final isUpgraded = sent?.type == 'sentGiftUpgraded';
    final unique = isUpgraded ? sent?.obj('gift') : null;
    final symbol = unique?.obj('symbol');
    final backdropColors = unique?.obj('backdrop')?.obj('colors');
    return ReceivedGiftItem(
      receivedGiftId: id,
      date: raw.integer('date') ?? 0,
      text: raw.obj('text')?.str('text') ?? '',
      textEntities: TDParse.textEntities(raw.obj('text')),
      isPrivate: raw.boolean('is_private') ?? false,
      isSaved: raw.boolean('is_saved') ?? false,
      isPinned: raw.boolean('is_pinned') ?? false,
      starCount: sentGiftStarCount(sent),
      senderUserId: senderUserId,
      senderChatId: senderChatId,
      sticker: sentGiftSticker(sent),
      canToggleSaved: true,
      canBeUpgraded: raw.boolean('can_be_upgraded') ?? false,
      canBeTransferred: raw.boolean('can_be_transferred') ?? false,
      isUpgraded: isUpgraded,
      upgradedGiftName: unique?.str('name')?.trim() ?? '',
      upgradedGiftTitle: unique?.str('title')?.trim() ?? '',
      upgradedGiftNumber:
          unique?.integer('number') ?? raw.integer('unique_gift_number') ?? 0,
      upgradedGiftId: unique?.int64('id') ?? 0,
      modelCustomEmojiId:
          unique?.obj('model')?.int64('custom_emoji_id') ??
          unique
              ?.obj('model')
              ?.obj('sticker')
              ?.obj('full_type')
              ?.int64('custom_emoji_id') ??
          0,
      symbolCustomEmojiId:
          symbol?.obj('sticker')?.obj('full_type')?.int64('custom_emoji_id') ??
          symbol?.int64('custom_emoji_id') ??
          0,
      symbolSticker: symbol == null
          ? null
          : GiftParse.stickerMedia(symbol.obj('sticker')),
      centerColor: backdropColors?.integer('center_color'),
      edgeColor: backdropColors?.integer('edge_color'),
      symbolColor: backdropColors?.integer('symbol_color'),
      sellStarCount:
          raw.int64('sell_star_count') ?? raw.integer('sell_star_count') ?? 0,
      transferStarCount:
          raw.int64('transfer_star_count') ??
          raw.integer('transfer_star_count') ??
          0,
      prepaidUpgradeStarCount:
          raw.int64('prepaid_upgrade_star_count') ??
          raw.integer('prepaid_upgrade_star_count') ??
          0,
      nextTransferDate: raw.integer('next_transfer_date') ?? 0,
      dropOriginalDetailsStarCount:
          raw.int64('drop_original_details_star_count') ??
          raw.integer('drop_original_details_star_count') ??
          0,
      tonCoinCentCount: _parseTonPrice(raw.obj('gift')),
    );
  }
}

class GiftFormat {
  GiftFormat._();

  /// Official-style compact star count: 950 → "950", 1500 → "1.5K",
  /// 2_400_000 → "2.4M".
  static String starCount(int count) {
    if (count >= 1000000000) return '${_trim(count / 1000000000)}B';
    if (count >= 1000000) return '${_trim(count / 1000000)}M';
    if (count >= 1000) return '${_trim(count / 1000)}K';
    return '$count';
  }

  static String _trim(double value) {
    final text = value.toStringAsFixed(1);
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }
}
