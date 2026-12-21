//
//  chat_scroll_overlays.dart
//
//  Floating controls over the chat transcript: jump-to-bottom with an optional
//  unread badge, plus official-style next-mention / next-reaction buttons.
//

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/modern_ui.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';

const _jumpButtonSize = AppMetric.hitTarget + 4;

class _ChatJumpBadge extends StatelessWidget {
  const _ChatJumpBadge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final label = context.select<ThemeController, String>(
      (theme) => theme.unreadBadgeOverflowMode.format(count),
    );
    final colors = context.colors;
    return Container(
      // Keep long exact counts inside the 16px gutter without moving the button.
      constraints: const BoxConstraints(
        minWidth: 22,
        maxWidth: _jumpButtonSize + 2 * AppSpacing.lg,
      ),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: colors.action,
        borderRadius: BorderRadius.circular(AppRadius.control),
        boxShadow: appElevation(context),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          maxLines: 1,
          semanticsLabel: '$count',
          style: AppTextStyle.tiny(
            colors.onAction,
            weight: AppTextWeight.bold,
          ).copyWith(height: 1),
        ),
      ),
    );
  }
}

/// Circular control that scrolls the transcript back to the newest message.
/// When [badgeCount] > 0, shows an unread pill above the button.
class ChatJumpToBottomButton extends StatelessWidget {
  const ChatJumpToBottomButton({
    super.key,
    required this.onTap,
    this.badgeCount = 0,
  });

  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const size = _jumpButtonSize;
    final showBadge = badgeCount > 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: showBadge ? size + 14 : size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            Positioned(
              bottom: 0,
              child: glassSurface(
                semantic: GlassSemantic.control,
                width: size,
                height: size,
                showShadow: false,
                borderRadius: BorderRadius.circular(size / 2),
                child: AppIcon(
                  HeroAppIcons.angleDown,
                  size: AppIconSize.nav,
                  color: c.textSecondary,
                ),
              ),
            ),
            if (showBadge)
              Positioned(top: 0, child: _ChatJumpBadge(badgeCount)),
          ],
        ),
      ),
    );
  }
}

/// Official-style circular control for jumping to the next unread @mention
/// or unread reaction. Optional [badgeCount] mirrors jump-to-bottom.
class ChatJumpToMentionButton extends StatelessWidget {
  const ChatJumpToMentionButton({
    super.key,
    required this.onTap,
    this.reaction = false,
    this.badgeCount = 0,
  });

  final VoidCallback onTap;

  /// When true, shows a heart instead of `@`.
  final bool reaction;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    const size = _jumpButtonSize;
    final showBadge = badgeCount > 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: showBadge ? size + 14 : size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            Positioned(
              bottom: 0,
              child: glassSurface(
                semantic: GlassSemantic.control,
                width: size,
                height: size,
                showShadow: false,
                borderRadius: BorderRadius.circular(size / 2),
                child: Center(
                  child: reaction
                      ? AppIcon(
                          HeroAppIcons.heart,
                          size: AppIconSize.nav,
                          color: context.colors.action,
                        )
                      : Text(
                          '@',
                          style: AppTextStyle.display(
                            context.colors.action,
                            weight: AppTextWeight.bold,
                          ).copyWith(height: 1),
                        ),
                ),
              ),
            ),
            if (showBadge)
              Positioned(top: 0, child: _ChatJumpBadge(badgeCount)),
          ],
        ),
      ),
    );
  }
}
