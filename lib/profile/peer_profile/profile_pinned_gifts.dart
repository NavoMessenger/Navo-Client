//
//  profile_pinned_gifts.dart
//
//  Official-style upgraded gifts pinned around the profile avatar.
//

import 'package:flutter/material.dart';

import '../../chat/custom_emoji.dart';
import '../../components/desktop.dart';
import '../../gift/gift_models.dart';
import '../../gift/gift_sticker_view.dart';
import '../../theme/app_theme.dart';

/// Mirrors Telegram's profile-cover eligibility rules: only upgraded gifts
/// saved to the profile and pinned to the top are decorations. The currently
/// worn collectible is omitted because it is already rendered by the name.
List<ReceivedGiftItem> selectProfilePinnedGifts(
  Iterable<ReceivedGiftItem> gifts, {
  int wornUpgradedGiftId = 0,
  int maxCount = 6,
}) {
  final result = <ReceivedGiftItem>[];
  final ids = <Object>{};
  for (final gift in gifts) {
    // setPinnedGifts accepts only upgraded gifts saved on the profile, so
    // is_pinned is authoritative. Some older TDLib payloads don't expose
    // is_saved to viewers of another user's profile.
    if (!gift.isPinned || !gift.isUpgraded) continue;
    if (wornUpgradedGiftId != 0 && gift.upgradedGiftId == wornUpgradedGiftId) {
      continue;
    }
    if (gift.modelCustomEmojiId == 0 && !(gift.sticker?.hasVisual ?? false)) {
      continue;
    }
    final identity = gift.upgradedGiftId != 0
        ? gift.upgradedGiftId
        : gift.upgradedGiftName.isNotEmpty
        ? gift.upgradedGiftName
        : gift.receivedGiftId;
    if (identity == '' || !ids.add(identity)) continue;
    result.add(gift);
    if (result.length >= maxCount) break;
  }
  return result;
}

class ProfilePinnedGiftsOverlay extends StatelessWidget {
  const ProfilePinnedGiftsOverlay({
    super.key,
    required this.gifts,
    required this.avatarRect,
    this.onGiftTap,
  });

  final List<ReceivedGiftItem> gifts;
  final Rect? avatarRect;
  final ValueChanged<ReceivedGiftItem>? onGiftTap;

  @override
  Widget build(BuildContext context) {
    final avatar = avatarRect;
    if (avatar == null || gifts.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final positions = profilePinnedGiftCenters(
          avatar: avatar,
          width: width,
          count: gifts.length,
        );
        return Stack(
          children: [
            for (var i = 0; i < positions.length; i++)
              Positioned(
                left: positions[i].dx - 24,
                top: positions[i].dy - 24,
                width: 48,
                height: 48,
                child: _ProfilePinnedGift(
                  gift: gifts[i],
                  onTap: onGiftTap == null ? null : () => onGiftTap!(gifts[i]),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Port of the six full-expand slots in Telegram Android ProfileGiftsView.
/// Keeping this pure also makes the cover geometry independently testable.
List<Offset> profilePinnedGiftCenters({
  required Rect avatar,
  required double width,
  required int count,
}) {
  if (count <= 0 || width <= 0) return const [];
  const minimumAvatar = 96.0;
  final avatarWidth = avatar.width < minimumAvatar
      ? minimumAvatar
      : avatar.width;
  final avatarHeight = avatar.height < minimumAvatar
      ? minimumAvatar
      : avatar.height;
  final avatarLeft = avatar.left < (width - minimumAvatar) / 2
      ? avatar.left
      : (width - minimumAvatar) / 2;
  final avatarTop = avatar.top > 0 ? avatar.top : 0.0;
  final centerX = avatarLeft + avatarWidth / 2;
  final centerY = avatarTop + avatarHeight / 2;

  final slots = <Offset>[
    Offset(centerX / 2 - 20, centerY - 13),
    Offset(centerX * 2 / 3 - 6, avatarTop - 4),
    Offset(centerX * 2 / 3 - 12, avatarTop + avatarHeight - 16),
    Offset(centerX * 1.5 + 20, centerY - 13),
    Offset(centerX * 4 / 3 + 12, avatarTop - 4),
    Offset(centerX * 4 / 3 + 12, avatarTop + avatarHeight - 16),
  ];
  final visible = count.clamp(0, slots.length);
  final order = switch (visible) {
    1 => const [3],
    2 => const [0, 3],
    3 => const [1, 2, 3],
    4 => const [1, 2, 3, 4],
    5 => const [0, 1, 2, 3, 4],
    _ => const [0, 1, 2, 3, 4, 5],
  };
  return [for (final index in order) slots[index]];
}

class _ProfilePinnedGift extends StatelessWidget {
  const _ProfilePinnedGift({required this.gift, this.onTap});

  final ReceivedGiftItem gift;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final center = Color(0xFF000000 | (gift.centerColor ?? 0x5C779B));
    // Pinned gifts already carry their model sticker document. Telegram's
    // native clients render that document directly and only fall back to a
    // custom-emoji lookup when no document is available.
    final model = gift.sticker?.hasVisual ?? false
        ? GiftStickerView(media: gift.sticker, size: 28)
        : CustomEmojiView(
            id: gift.modelCustomEmojiId,
            size: 28,
            lazyLoad: true,
            gift: true,
          );
    return Semantics(
      button: onTap != null,
      label: gift.upgradedGiftTitle,
      child: DesktopClickable(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                center.withValues(alpha: 0.72),
                center.withValues(alpha: 0),
              ],
            ),
          ),
          child: Center(child: model),
        ),
      ),
    );
  }
}
