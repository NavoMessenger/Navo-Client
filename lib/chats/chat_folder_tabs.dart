//
//  chat_folder_tabs.dart
//
//  Folder navigation for the chat list: horizontal top bar (default / mobile)
//  or a vertical side rail on wide desktop when the user opts in.
//

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/ui_components.dart';
import '../tdlib/chat_folder_payload.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'chat_list_view_model.dart';

class ChatFolderTabs extends StatelessWidget {
  const ChatFolderTabs({
    super.key,
    required this.filters,
    required this.selected,
    required this.onSelect,
    this.onEditFolders,
    this.onLongPressFolder,
    this.axis = Axis.horizontal,
    this.integratedTopChrome = false,
  });

  final List<ChatFilterOption> filters;
  final ChatFilterOption selected;
  final ValueChanged<ChatFilterOption> onSelect;
  final VoidCallback? onEditFolders;
  final ValueChanged<ChatFilterOption>? onLongPressFolder;
  final Axis axis;

  /// The mobile chat-list header owns the shared glass/background. Keep this
  /// row transparent so the title bar and folders read as one navigation
  /// surface instead of two stacked cards.
  final bool integratedTopChrome;

  @override
  Widget build(BuildContext context) {
    if (axis == Axis.vertical) return _buildVertical(context);
    return _buildHorizontal(context);
  }

  Widget _buildHorizontal(BuildContext context) {
    final badgeMode = context.watch<ThemeController>().unreadBadgeMode;
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => false,
      _ => isDesktopPlatform,
    };
    final compactAndroid =
        integratedTopChrome &&
        defaultTargetPlatform == TargetPlatform.android &&
        !desktop;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.3);
    final barPaddingV = compactAndroid
        ? 0.0
        : desktop
        ? 6.0
        : (integratedTopChrome ? 4.0 : 8.0);
    final chipPaddingV = desktop ? 6.0 : (integratedTopChrome ? 6.0 : 7.0);
    // Text applies its own scaler. Android's compact row measures that exact
    // scaled size rather than scaling the font a second time.
    final fontSize = compactAndroid
        ? 15.0
        : (desktop ? 14.0 : 15.0) * textScale;
    final rowHeight = compactAndroid
        ? math.max(
            40.0,
            MediaQuery.textScalerOf(context).scale(fontSize) * 1.2 +
                chipPaddingV * 2,
          )
        : fontSize * 1.2 + chipPaddingV * 2;
    final editBtnSize = desktop ? 34.0 : 36.0;

    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        decoration: const BoxDecoration(color: Colors.transparent),
        child: Padding(
          padding: EdgeInsets.fromLTRB(4, barPaddingV, 4, barPaddingV),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: rowHeight,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: filters.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final filter = filters[index];
                        final isSelected = filter.folderId == selected.folderId;
                        final unread = filter.countFor(badgeMode);
                        return Align(
                          child: _FolderTabChip(
                            title: filter.title.l10n(context),
                            iconName: filter.iconName,
                            colorId: filter.colorId,
                            selected: isSelected,
                            unread: unread,
                            fontSize: fontSize,
                            paddingV: chipPaddingV,
                            topNavigation: true,
                            integratedTopChrome: integratedTopChrome,
                            hitHeight: compactAndroid ? rowHeight : null,
                            onTap: () => onSelect(filter),
                            onLongPress: () => onLongPressFolder?.call(filter),
                            onSecondaryTap: desktop
                                ? () => onLongPressFolder?.call(filter)
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (onEditFolders != null)
                _editFoldersButton(
                  context,
                  size: editBtnSize,
                  integratedTopChrome: integratedTopChrome,
                  hitSize: compactAndroid ? 40 : null,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVertical(BuildContext context) {
    final badgeMode = context.watch<ThemeController>().unreadBadgeMode;
    final desktop = isDesktopPlatform;
    // The desktop shell publishes the floating dock's occupied height through
    // MediaQuery.padding.bottom. Keep the entire rail content above that
    // reserved area, just as the adjacent chat list does, so the fixed folder
    // editor and the final scrollable folder cannot sit behind the dock.
    final bottomContentInset = MediaQuery.paddingOf(context).bottom;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.3);
    final fontSize = 11.0 * textScale;
    const railWidth = 72.0;

    return glassSurface(
      semantic: GlassSemantic.navigation,
      enableBlur: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(
              color: surfaceBorder(context),
              width: AppMetric.divider,
            ),
          ),
        ),
        child: SizedBox(
          width: railWidth,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomContentInset),
            child: Column(
              children: [
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                      itemCount: filters.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final filter = filters[index];
                        final isSelected = filter.folderId == selected.folderId;
                        final unread = filter.countFor(badgeMode);
                        return _FolderSideChip(
                          title: filter.title.l10n(context),
                          iconName: filter.iconName,
                          colorId: filter.colorId,
                          selected: isSelected,
                          unread: unread,
                          fontSize: fontSize,
                          onTap: () => onSelect(filter),
                          onLongPress: () => onLongPressFolder?.call(filter),
                          onSecondaryTap: desktop
                              ? () => onLongPressFolder?.call(filter)
                              : null,
                        );
                      },
                    ),
                  ),
                ),
                if (onEditFolders != null) ...[
                  Divider(
                    height: 1,
                    thickness: AppMetric.divider,
                    color: surfaceBorder(context),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Center(
                      child: _editFoldersButton(
                        context,
                        size: 36,
                        iconSize: 36,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Manage chat folders — horizontal sliders (official Telegram affordance).
  Widget _editFoldersButton(
    BuildContext context, {
    required double size,
    double? iconSize,
    bool integratedTopChrome = false,
    double? hitSize,
  }) {
    final c = context.colors;
    return GestureDetector(
      key: const ValueKey('chat-folder-edit-button'),
      behavior: HitTestBehavior.opaque,
      onTap: onEditFolders,
      child: SizedBox(
        width: hitSize ?? size,
        height: hitSize ?? size,
        child: Center(
          child: AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 160),
            ),
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: integratedTopChrome
                  ? surfaceFill(context, alpha: 0.34)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(13),
              border: integratedTopChrome
                  ? Border.all(
                      color: surfaceBorder(context, alpha: 0.28),
                      width: AppMetric.divider,
                    )
                  : null,
            ),
            child: Center(
              child: AppIcon(
                HeroAppIcons.sliders,
                size: iconSize ?? (isDesktopPlatform ? 18.0 : 20.0),
                color: c.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderTabChip extends StatelessWidget {
  const _FolderTabChip({
    required this.title,
    required this.selected,
    required this.unread,
    required this.fontSize,
    required this.paddingV,
    this.topNavigation = false,
    this.integratedTopChrome = false,
    this.hitHeight,
    required this.onTap,
    this.iconName,
    this.colorId = -1,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final String title;
  final String? iconName;
  final int colorId;
  final bool selected;
  final int unread;
  final double fontSize;
  final double paddingV;
  final bool topNavigation;
  final bool integratedTopChrome;
  final double? hitHeight;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = colorId >= 0
        ? Color(chatFolderColorSpec(colorId).argb)
        : AppTheme.brand;
    final fg = selected
        ? accent
        : (integratedTopChrome ? c.textSecondary : c.textPrimary);
    final bg = integratedTopChrome
        ? (selected ? accent.withValues(alpha: 0.12) : Colors.transparent)
        : topNavigation
        ? Colors.transparent
        : (selected ? accent.withValues(alpha: 0.16) : surfaceFill(context));
    final border = integratedTopChrome
        ? null
        : topNavigation
        ? Border(
            bottom: BorderSide(
              color: selected ? accent : Colors.transparent,
              width: 2,
            ),
          )
        : Border.all(
            color: selected
                ? accent.withValues(alpha: 0.45)
                : surfaceBorder(context),
            width: AppMetric.divider,
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      child: SizedBox(
        height: hitHeight,
        child: Center(
          heightFactor: 1,
          widthFactor: 1,
          child: AnimatedContainer(
            key: ValueKey('chat-folder-top-$colorId-$title'),
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 160),
            ),
            curve: Curves.easeOut,
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: paddingV),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: integratedTopChrome
                  ? BorderRadius.circular(13)
                  : topNavigation
                  ? BorderRadius.zero
                  : BorderRadius.circular(18),
              border: border,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (iconName != null && iconName!.isNotEmpty) ...[
                  Icon(
                    chatFolderIconData(iconName),
                    size: fontSize + 1,
                    color: fg,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  title,
                  style: AppTextStyle.footnote(
                    fg,
                    weight: selected
                        ? AppTextWeight.semibold
                        : AppTextWeight.medium,
                  ).copyWith(fontSize: fontSize, height: 1.2),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 6),
                  UnreadBadge(count: unread),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderSideChip extends StatelessWidget {
  const _FolderSideChip({
    required this.title,
    required this.selected,
    required this.unread,
    required this.fontSize,
    required this.onTap,
    this.iconName,
    this.colorId = -1,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final String title;
  final String? iconName;
  final int colorId;
  final bool selected;
  final int unread;
  final double fontSize;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = colorId >= 0
        ? Color(chatFolderColorSpec(colorId).argb)
        : AppTheme.brand;
    final fg = selected ? accent : c.textSecondary;
    final selectedFill = surfaceFill(context, thick: true);
    // Keep RGB stable when fading in; transparent black produces a gray flash.
    final bg = selected ? selectedFill : selectedFill.withValues(alpha: 0);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      child: AnimatedContainer(
        // Deselect immediately so rapid navigation never leaves several tiles
        // lit at once. Only the newly selected folder animates in.
        duration: selected
            ? AppMotion.duration(context, const Duration(milliseconds: 160))
            : Duration.zero,
        curve: Curves.easeOut,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  iconName != null && iconName!.isNotEmpty
                      ? chatFolderIconData(iconName)
                      : HeroAppIcons.comments.data,
                  size: 36,
                  color: fg,
                ),
                if (unread > 0)
                  Positioned(
                    right: -6,
                    top: -6,
                    child: UnreadBadge(count: unread),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(
                fg,
                weight: selected
                    ? AppTextWeight.semibold
                    : AppTextWeight.medium,
              ).copyWith(fontSize: fontSize, height: 1.15),
            ),
          ],
        ),
      ),
    );
  }
}
