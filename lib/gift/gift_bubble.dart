//
//  gift_bubble.dart
//
//  Chat bubble card for gift-related message content types.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/telegram_rich_text.dart';
import '../components/app_icons.dart';
import '../chat/message_bubble_chrome.dart';
import '../l10n/app_localizations.dart';
import '../premium/premium_gift_detail_view.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'gift_models.dart';
import 'gift_sticker_view.dart';
import 'upgraded_gift_detail_view.dart';

class GiftBubble extends StatelessWidget {
  const GiftBubble({
    super.key,
    required this.message,
    required this.outgoing,
    this.maxWidth = 260,
    this.senderHeader,
    this.active = true,
    this.footer,
  });

  final ChatMessage message;
  final bool outgoing;
  final double maxWidth;
  final bool active;
  final Widget? footer;

  /// Optional sender name / title row rendered inside the gift card (incoming
  /// group messages). Media-style bubbles keep it above instead.
  final Widget? senderHeader;

  Future<void> _openDetail(BuildContext context) async {
    final gift = message.gift;
    if (gift == null) return;
    if (gift.isPremiumGift) {
      await openPremiumGiftDetail(context, gift: gift);
      if (!context.mounted) return;
      return;
    }
    var received = ReceivedGiftItem(
      receivedGiftId: gift.receivedGiftId,
      date: message.date,
      text: gift.text,
      textEntities: gift.textEntities,
      isPrivate: gift.isPrivate,
      isSaved: gift.isSaved,
      starCount: gift.starCount,
      sticker: gift.sticker,
      canToggleSaved: gift.receivedGiftId.isNotEmpty,
      senderUserId: outgoing ? null : message.senderId,
      isUpgraded: gift.isUpgradedGift,
      upgradedGiftName: gift.upgradedGiftName,
      upgradedGiftTitle: gift.upgradedGiftTitle,
      upgradedGiftNumber: gift.upgradedGiftNumber,
    );
    if (gift.receivedGiftId.isNotEmpty) {
      try {
        final raw = await TdClient.shared.query({
          '@type': 'getReceivedGift',
          'received_gift_id': gift.receivedGiftId,
        });
        received = GiftParse.receivedGift(raw) ?? received;
      } catch (_) {}
    }
    if (!context.mounted) return;
    unawaited(
      openReceivedGiftDetail(
        context,
        gift: received,
        isOwner: outgoing || gift.receivedGiftId.isNotEmpty,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final gift = message.gift;
    final palette = c.outgoingBubble;
    final bg = outgoing
        ? palette.fill
        : Color.alphaBlend(
            context.colors.action.withValues(alpha: 0.10),
            c.bubbleIncoming,
          );
    final primary = outgoing ? palette.primary : c.textPrimary;
    final secondary = outgoing ? palette.secondary : c.textSecondary;
    final accent = outgoing ? palette.status : context.colors.action;

    String title;
    String? subtitle;
    if (gift == null) {
      title = AppStrings.t(AppStringKeys.tdMessageGift);
    } else if (gift.isPremiumGift) {
      title = AppStrings.t(AppStringKeys.giftBubblePremium);
      if (gift.monthCount > 0) {
        subtitle = AppStrings.t(
          AppStringKeys.giftPreviewPremiumMonths,
        ).replaceAll('{count}', '${gift.monthCount}');
      } else if (gift.dayCount > 0) {
        subtitle = AppStrings.t(
          AppStringKeys.premiumGiftDays,
        ).replaceAll('{count}', '${gift.dayCount}');
      }
    } else if (gift.isStarsGift) {
      title = AppStrings.t(AppStringKeys.giftBubbleStars);
      if (gift.starCount > 0) {
        subtitle = AppStrings.t(
          AppStringKeys.giftPreviewStars,
        ).replaceAll('{count}', '${gift.starCount}');
      }
    } else if (gift.kind == 'messageGiftedTon') {
      title = AppStrings.t(AppStringKeys.giftBubbleTon);
    } else if (gift.kind == 'messageUpgradedGift') {
      title = gift.upgradedGiftTitle.isNotEmpty
          ? (gift.upgradedGiftNumber > 0
                ? '${gift.upgradedGiftTitle} #${gift.upgradedGiftNumber}'
                : gift.upgradedGiftTitle)
          : AppStrings.t(AppStringKeys.giftBubbleUpgraded);
    } else {
      title = AppStrings.t(AppStringKeys.giftBubbleRegular);
    }

    final text = gift?.text ?? '';
    final starCount = gift?.starCount ?? 0;
    final sticker = gift?.sticker;
    final tappable =
        gift != null &&
        (gift.isPremiumGift ||
            gift.isUpgradedGift && gift.upgradedGiftName.isNotEmpty ||
            gift.isRegularGift ||
            gift.receivedGiftId.isNotEmpty ||
            gift.sticker != null);

    final card = Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: outgoing
            ? messageSurfaceBorder(
                brightness: Theme.of(context).brightness,
                color: palette.border,
                width: 0.6,
              )
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (senderHeader != null) ...[
            senderHeader!,
            const SizedBox(height: 8),
          ],
          if (sticker != null && sticker.hasVisual)
            GiftStickerView(media: sticker, size: 112, active: active)
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: AppIcon(HeroAppIcons.solidStar, size: 40, color: accent),
            ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyle.body(primary, weight: AppTextWeight.bold),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(secondary),
            ),
          ],
          if (starCount > 0 && !(gift?.isPremiumGift ?? false)) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon(HeroAppIcons.solidStar, size: 14, color: accent),
                const SizedBox(width: 4),
                Text(
                  '$starCount',
                  style: AppTextStyle.callout(
                    primary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ],
            ),
          ],
          if (text.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            TelegramRichText(
              text: text,
              entities: gift?.textEntities ?? const [],
              chatId: message.chatId,
              animationsActive: active,
              style: AppTextStyle.callout(secondary).copyWith(height: 1.35),
            ),
          ],
          if (footer != null) footer!,
        ],
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: tappable
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_openDetail(context)),
              child: card,
            )
          : card,
    );
  }
}
