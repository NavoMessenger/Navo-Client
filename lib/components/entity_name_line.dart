//
//  entity_name_line.dart
//
//  Official-style peer title row: name + scam/fake / brand emoji / verified /
//  custom emoji status (else Premium star). Badges stay immediately after the
//  truncated name (not pushed to the trailing edge of the row).
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/custom_emoji.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';

/// Name + Telegram badges in official order.
class EntityNameLine extends StatelessWidget {
  const EntityNameLine({
    super.key,
    required this.name,
    this.nameStyle,
    this.isPremium = false,
    this.emojiStatusId = 0,
    this.isVerified = false,
    this.isScam = false,
    this.isFake = false,
    this.brandEmojiId = 0,
    this.showEmojiStatus = true,
    this.badgeSize = 16,
    this.emojiStatusSize,
    this.onEmojiStatusTap,
    this.animateEmojiStatus = false,
    this.loopEmojiStatus = true,
    this.emojiStatusIsGift = false,
    this.trailing,
  });

  final String name;
  final TextStyle? nameStyle;
  final bool isPremium;
  final int emojiStatusId;
  final bool isVerified;
  final bool isScam;
  final bool isFake;
  final int brandEmojiId;

  /// When false, skip custom emoji status (fall back to Premium star).
  final bool showEmojiStatus;
  final double badgeSize;
  final double? emojiStatusSize;

  /// Official: tap the status emoji beside a profile name for details.
  final VoidCallback? onEmojiStatusTap;

  /// Animate status TGS even at small badge sizes (list / header).
  final bool animateEmojiStatus;

  /// When false the status emoji plays once and stops at the final frame.
  final bool loopEmojiStatus;

  /// Routes worn collectible status animations through the gift-specific
  /// native-lottie cache and diagnostic category.
  final bool emojiStatusIsGift;

  /// Extra trailing widgets (forum chevron, set-status control, etc.).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style =
        nameStyle ??
        TextStyle(
          fontSize: AppTextSize.bodyLarge,
          fontWeight: FontWeight.w500,
          color: c.textPrimary,
        );
    final emojiSize = emojiStatusSize ?? badgeSize + 2;
    final showStatus = showEmojiStatus && emojiStatusId != 0;
    final showStar = isPremium && !showStatus;
    final showBrand = brandEmojiId != 0;
    final showVerified = isVerified && !showBrand && !isScam && !isFake;

    final badges = <Widget>[];
    var reserved = 0.0;

    void addGapAnd(Widget child, double width) {
      badges.add(const SizedBox(width: 4));
      badges.add(child);
      reserved += 4 + width;
    }

    double tagWidth(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(
            const TextStyle(
              fontSize: AppTextSize.tiny,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width.ceilToDouble() + 12;
      painter.dispose();
      return width;
    }

    if (isScam) {
      addGapAnd(
        _tag(
          AppStrings.t(AppStringKeys.entityBadgeScam),
          context.colors.danger,
        ),
        tagWidth(AppStrings.t(AppStringKeys.entityBadgeScam)),
      );
    } else if (isFake) {
      addGapAnd(
        _tag(
          AppStrings.t(AppStringKeys.entityBadgeFake),
          context.colors.danger,
        ),
        tagWidth(AppStrings.t(AppStringKeys.entityBadgeFake)),
      );
    } else if (showBrand) {
      addGapAnd(CustomEmojiView(id: brandEmojiId, size: emojiSize), emojiSize);
    } else if (showVerified) {
      addGapAnd(
        Icon(Icons.verified, size: badgeSize, color: c.linkBlue),
        badgeSize,
      );
    }

    if (showStatus) {
      final emoji = CustomEmojiView(
        id: emojiStatusId,
        size: emojiSize,
        forceAnimate: animateEmojiStatus,
        loop: loopEmojiStatus,
        gift: emojiStatusIsGift,
      );
      final status = onEmojiStatusTap == null
          ? emoji
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onEmojiStatusTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: emoji,
              ),
            );
      addGapAnd(status, emojiSize + (onEmojiStatusTap == null ? 0 : 4));
    } else if (showStar) {
      addGapAnd(
        AppIcon(
          HeroAppIcons.solidStar,
          size: badgeSize - 1,
          color: const Color(0xFFE6A817),
        ),
        badgeSize,
      );
    }

    if (trailing != null) {
      badges.add(trailing!);
      reserved += 18;
    }

    // LayoutBuilder + ConstrainedBox keeps badges glued to the name while
    // still allowing ellipsis when the row is tight (Flexible alone expands
    // the Text box and shoves badges to the trailing edge).
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxName = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - reserved).clamp(0.0, double.infinity)
            : double.infinity;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxName),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: style,
              ),
            ),
            ...badges,
          ],
        );
      },
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.55), width: 0.8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppTextSize.tiny,
          fontWeight: FontWeight.w700,
          height: 1.1,
          color: color,
        ),
      ),
    );
  }
}
