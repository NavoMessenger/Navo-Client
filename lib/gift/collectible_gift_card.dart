//
//  collectible_gift_card.dart
//
//  Official-style upgraded gift tile: colored backdrop + faint symbol
//  pattern, model sticker, diagonal #number ribbon, star-price pill.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chat/custom_emoji.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../tdlib/json_helpers.dart';
import '../theme/app_theme.dart';
import 'gift_backdrop.dart';
import 'gift_models.dart';
import 'gift_sticker_view.dart';

/// Data for [CollectibleGiftCard], usually from `upgradedGift` JSON.
class CollectibleGiftCardData {
  const CollectibleGiftCardData({
    required this.name,
    required this.title,
    required this.number,
    this.modelCustomEmojiId = 0,
    this.modelSticker,
    this.symbolCustomEmojiId = 0,
    this.symbolSticker,
    this.centerColor,
    this.edgeColor,
    this.symbolColor,
    this.starCount = 0,
    this.tonCoinCentCount = 0,
    this.owned = false,
    this.gift,
  });

  final String name;
  final String title;
  final int number;
  final int modelCustomEmojiId;
  final GiftStickerMedia? modelSticker;
  final int symbolCustomEmojiId;
  final GiftStickerMedia? symbolSticker;
  final int? centerColor;
  final int? edgeColor;
  final int? symbolColor;
  final int starCount;
  final int tonCoinCentCount;
  final bool owned;
  final Map<String, dynamic>? gift;

  CollectibleGiftCardData copyWith({
    Map<String, dynamic>? gift,
    int? centerColor,
    int? edgeColor,
    int? symbolColor,
    int? symbolCustomEmojiId,
    GiftStickerMedia? symbolSticker,
    int? modelCustomEmojiId,
    GiftStickerMedia? modelSticker,
    int? starCount,
    int? tonCoinCentCount,
    bool? owned,
  }) {
    return CollectibleGiftCardData(
      name: name,
      title: title,
      number: number,
      modelCustomEmojiId: modelCustomEmojiId ?? this.modelCustomEmojiId,
      modelSticker: modelSticker ?? this.modelSticker,
      symbolCustomEmojiId: symbolCustomEmojiId ?? this.symbolCustomEmojiId,
      symbolSticker: symbolSticker ?? this.symbolSticker,
      centerColor: centerColor ?? this.centerColor,
      edgeColor: edgeColor ?? this.edgeColor,
      symbolColor: symbolColor ?? this.symbolColor,
      starCount: starCount ?? this.starCount,
      tonCoinCentCount: tonCoinCentCount ?? this.tonCoinCentCount,
      owned: owned ?? this.owned,
      gift: gift ?? this.gift,
    );
  }

  /// Parse `upgradedGift` (or giftForResale.gift) map.
  static CollectibleGiftCardData? fromUpgradedGift(
    Map<String, dynamic> gift, {
    bool owned = false,
    int starCount = 0,
  }) {
    final name = gift.str('name')?.trim() ?? '';
    if (name.isEmpty) return null;
    final title = gift.str('title')?.trim() ?? '';
    final modelId =
        gift.obj('model')?.int64('custom_emoji_id') ??
        gift
            .obj('model')
            ?.obj('sticker')
            ?.obj('full_type')
            ?.int64('custom_emoji_id') ??
        0;
    final symbolId =
        gift
            .obj('symbol')
            ?.obj('sticker')
            ?.obj('full_type')
            ?.int64('custom_emoji_id') ??
        gift.obj('symbol')?.int64('custom_emoji_id') ??
        0;
    final colors = gift.obj('backdrop')?.obj('colors');
    final resale = gift.obj('resale_parameters');
    final price = starCount > 0
        ? starCount
        : (resale?.int64('star_count') ?? resale?.integer('star_count') ?? 0);
    final tonPrice =
        resale?.int64('toncoin_cent_count') ??
        resale?.integer('toncoin_cent_count') ??
        0;
    return CollectibleGiftCardData(
      name: name,
      title: title.isNotEmpty ? title : name,
      number: gift.integer('number') ?? 0,
      modelCustomEmojiId: modelId,
      modelSticker: GiftParse.uniqueGiftSticker(gift),
      symbolCustomEmojiId: symbolId,
      symbolSticker: GiftParse.stickerMedia(gift.obj('symbol')?.obj('sticker')),
      centerColor: colors?.integer('center_color'),
      edgeColor: colors?.integer('edge_color'),
      symbolColor: colors?.integer('symbol_color'),
      starCount: price,
      tonCoinCentCount: tonPrice,
      owned: owned,
      gift: Map<String, dynamic>.from(gift),
    );
  }

  /// Merge colors/price from a freshly fetched upgraded gift onto a stub tile.
  CollectibleGiftCardData enrichFromGift(Map<String, dynamic> gift) {
    final parsed = fromUpgradedGift(gift, owned: owned, starCount: starCount);
    if (parsed == null) return this;
    return parsed.copyWith(
      owned: owned,
      starCount: starCount > 0 ? starCount : parsed.starCount,
    );
  }
}

class CollectibleGiftCard extends StatelessWidget {
  const CollectibleGiftCard({
    super.key,
    required this.data,
    this.onTap,
    this.showPreviewBadge = false,
    this.previewLabel = '',
    this.active = true,
    this.static = false,
    this.loop = true,
    this.playbackMode,
  });

  final CollectibleGiftCardData data;
  final VoidCallback? onTap;
  final bool showPreviewBadge;
  final String previewLabel;

  /// When false the sticker / emoji animations are paused (gift-list
  /// visibility gating). Static backdrop and overlays are unaffected.
  final bool active;

  /// Explicit static fallback for reduced-motion/export/measurement paths.
  final bool static;
  final bool loop;
  final GiftPlaybackMode? playbackMode;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = AppMotion.reduced(context);
    final mode =
        playbackMode ??
        (static
            ? GiftPlaybackMode.static
            : loop
            ? GiftPlaybackMode.loop
            : GiftPlaybackMode.oncePerVisibility);
    final renderStatic = mode == GiftPlaybackMode.static || reduceMotion;
    final shouldLoop = mode == GiftPlaybackMode.loop;
    final center = giftTdRgb(
      data.centerColor,
      fallback: const Color(0xFF5A6B7D),
    );
    final edge = giftTdRgb(data.edgeColor, fallback: center);
    final symbolTint = giftTdRgb(
      data.symbolColor,
      fallback: Colors.white,
    ).withValues(alpha: 0.28);

    return DesktopClickable(
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.35),
                  radius: 1.15,
                  colors: [center, edge],
                ),
              ),
            ),
            if (data.symbolCustomEmojiId != 0 || data.symbolSticker != null)
              _CardSymbolPattern(
                emojiId: data.symbolCustomEmojiId,
                sticker: data.symbolSticker,
                tint: symbolTint,
                active: active,
                static: renderStatic,
                loop: shouldLoop,
                playbackMode: mode,
              ),
            Center(
              child: data.modelCustomEmojiId != 0
                  ? CustomEmojiView(
                      id: data.modelCustomEmojiId,
                      size: 56,
                      active: active,
                      lazyLoad: true,
                      static: renderStatic,
                      gift: true,
                      loop: shouldLoop,
                      playbackMode: mode,
                    )
                  : GiftStickerView(
                      media: data.modelSticker,
                      size: 56,
                      active: active,
                      static: renderStatic,
                      loop: shouldLoop,
                      playbackMode: mode,
                    ),
            ),
            if (data.number > 0)
              Positioned(
                top: -6,
                right: -34,
                child: Transform.rotate(
                  angle: math.pi / 4,
                  child: Container(
                    width: 96,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    color: Colors.black.withValues(alpha: 0.38),
                    alignment: Alignment.center,
                    child: Text(
                      '#${data.number}',
                      style: const TextStyle(
                        fontSize: AppTextSize.tiny,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
            if (data.starCount > 0)
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(AppRadius.sheet),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppIcon(
                          HeroAppIcons.solidStar,
                          size: 12,
                          color: Color(0xFFFFD54F),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${data.starCount}',
                          style: const TextStyle(
                            fontSize: AppTextSize.caption,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            height: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (data.starCount == 0 && data.tonCoinCentCount > 0)
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(AppRadius.sheet),
                    ),
                    child: Text(
                      _formatTon(data.tonCoinCentCount),
                      style: const TextStyle(
                        fontSize: AppTextSize.caption,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
            if (showPreviewBadge && previewLabel.isNotEmpty)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(AppRadius.small),
                  ),
                  child: Text(
                    previewLabel,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CardSymbolPattern extends StatelessWidget {
  const _CardSymbolPattern({
    required this.emojiId,
    required this.sticker,
    required this.tint,
    required this.active,
    required this.static,
    required this.loop,
    required this.playbackMode,
  });

  final int emojiId;
  final GiftStickerMedia? sticker;
  final Color tint;
  final bool active;
  final bool static;
  final bool loop;
  final GiftPlaybackMode playbackMode;

  static const _spots = <Alignment>[
    Alignment(-0.85, -0.75),
    Alignment(0.05, -0.82),
    Alignment(0.78, -0.55),
    Alignment(-0.72, -0.05),
    Alignment(0.82, 0.05),
    Alignment(-0.55, 0.65),
    Alignment(0.15, 0.78),
    Alignment(0.75, 0.62),
    Alignment(-0.15, 0.15),
    Alignment(0.45, -0.2),
  ];

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ColorFiltered(
        colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < _spots.length; i++)
              Align(
                alignment: _spots[i],
                child: Opacity(
                  opacity: 0.55 - (i % 3) * 0.08,
                  child: emojiId != 0
                      ? CustomEmojiView(
                          id: emojiId,
                          size: 18 + (i % 3) * 3.0,
                          active: active,
                          forceAnimate: true,
                          static: static,
                          gift: true,
                          loop: loop,
                          playbackMode: playbackMode,
                        )
                      : GiftStickerView(
                          media: sticker,
                          size: 18 + (i % 3) * 3.0,
                          active: active,
                          static: static,
                          loop: loop,
                          playbackMode: playbackMode,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Format toncoin cents (1/100 TON) as a compact string, e.g. "5.25 TON".
String _formatTon(int cents) {
  final ton = cents / 100.0;
  if (ton == ton.roundToDouble()) {
    return '${ton.round()} TON';
  }
  return '${ton.toStringAsFixed(2)} TON';
}
