//
//  chat_scroll_overlays.dart
//
//  Floating controls over the chat transcript: jump-to-bottom with an optional
//  unread badge, plus official-style next-mention / next-reaction buttons.
//

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../theme/app_theme.dart';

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
    const size = AppMetric.hitTarget + 4;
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
              Positioned(
                top: 0,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.colors.action,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    boxShadow: appElevation(context),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: AppTextStyle.tiny(
                      context.colors.onAction,
                      weight: AppTextWeight.bold,
                    ).copyWith(height: 1),
                  ),
                ),
              ),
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
    const size = AppMetric.hitTarget + 4;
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
              Positioned(
                top: 0,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.colors.action,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    boxShadow: appElevation(context),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: AppTextStyle.tiny(
                      context.colors.onAction,
                      weight: AppTextWeight.bold,
                    ).copyWith(height: 1),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
