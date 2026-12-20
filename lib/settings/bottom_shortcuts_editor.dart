//
//  bottom_shortcuts_editor.dart
//
//  Settings page to configure bottom-bar shortcut slots (excludes Messages).
//

import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app/bottom_tab_destinations.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/theme_controller.dart';
import 'package:navo/components/navo_glass_components.dart';

class BottomShortcutsEditor extends StatelessWidget {
  const BottomShortcutsEditor({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final c = context.colors;
    final shortcuts = theme.bottomShortcuts;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.bottomShortcutsTitle),
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.bottomShortcutsHint),
                      style: AppTextStyle.caption(c.textTertiary),
                    ),
                    const SizedBox(height: 12),
                    _PreviewBar(shortcutIds: shortcuts),
                    const SizedBox(height: 20),
                    _sectionHeader(
                      context,
                      AppStrings.t(AppStringKeys.bottomShortcutsCurrent),
                    ),
                    _list(context, theme, shortcuts, wide: false),
                    const SizedBox(height: 20),
                    _sectionHeader(
                      context,
                      AppStrings.t(AppStringKeys.wideShortcutsTitle),
                    ),
                    Text(
                      AppStrings.t(AppStringKeys.wideShortcutsHint),
                      style: AppTextStyle.caption(c.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    _list(context, theme, theme.wideShortcuts, wide: true),
                    const SizedBox(height: 20),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStrings.t(
                            AppStringKeys.bottomShortcutsResetDefault,
                          ),
                          onTap: theme.resetBottomShortcuts,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context,
    ThemeController theme,
    List<String> ids, {
    required bool wide,
  }) {
    void save(List<String> next) {
      if (wide) {
        theme.wideShortcuts = next;
      } else {
        theme.bottomShortcuts = next;
      }
    }

    final canAdd = wide
        ? ids.length + theme.bottomShortcuts.length <
              BottomTabIds.allShortcutIds.length
        : ids.length < BottomTabIds.maxShortcuts;
    return SettingsCard(
      children: [
        for (var i = 0; i < ids.length; i++) ...[
          if (i != 0) const InsetDivider(leadingInset: 16),
          _ShortcutTile(
            id: ids[i],
            index: i,
            total: ids.length,
            onMove: (from, to) {
              final next = List.of(ids);
              next.insert(to, next.removeAt(from));
              save(next);
            },
            onRemove: () => save(List.of(ids)..removeAt(i)),
            onReplace: () =>
                pickDestination(context, replacing: ids[i], wide: wide),
          ),
        ],
        if (canAdd) ...[
          if (ids.isNotEmpty) const InsetDivider(leadingInset: 16),
          SettingsRow(
            title: AppStrings.t(AppStringKeys.bottomShortcutAdd),
            onTap: () => pickDestination(context, wide: wide),
          ),
        ],
      ],
    );
  }

  Widget _sectionHeader(BuildContext context, String title) => NavoSectionLabel(
    title: Text(title),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  /// Shows the destination picker and applies the selection to prefs.
  static Future<void> pickDestination(
    BuildContext context, {
    String? replacing,
    bool wide = false,
  }) async {
    final theme = context.read<ThemeController>();
    final taken = {...theme.bottomShortcuts, if (wide) ...theme.wideShortcuts};
    if (replacing != null) taken.remove(replacing);
    final selected = await showGlassSheet<String>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      showDragHandle: true,
      builder: (ctx) {
        final c = ctx.colors;
        Widget group(String title, BottomTabDestinationGroup g) {
          final items = BottomTabCatalog.all.where((d) => d.group == g);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(title, style: AppTextStyle.caption(c.textTertiary)),
              ),
              for (final dest in items)
                ListTile(
                  shape: DesktopRowStyle.shape,
                  enabled: !taken.contains(dest.id),
                  leading: AppIcon(dest.icon, color: c.textPrimary),
                  title: Text(AppStrings.t(dest.labelKey)),
                  trailing: taken.contains(dest.id)
                      ? AppIcon(
                          HeroAppIcons.check,
                          color: context.colors.action,
                        )
                      : null,
                  onTap: taken.contains(dest.id)
                      ? null
                      : () => Navigator.pop(ctx, dest.id),
                ),
            ],
          );
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                group(
                  AppStrings.t(AppStringKeys.bottomShortcutGroupChat),
                  BottomTabDestinationGroup.chat,
                ),
                group(
                  AppStrings.t(AppStringKeys.bottomShortcutGroupTools),
                  BottomTabDestinationGroup.tools,
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null || !context.mounted) return;
    final next = List.of(wide ? theme.wideShortcuts : theme.bottomShortcuts);
    final limit = wide
        ? BottomTabIds.allShortcutIds.length
        : BottomTabIds.maxShortcuts;
    if (replacing != null) {
      final idx = next.indexOf(replacing);
      if (idx >= 0) {
        next[idx] = selected;
      } else if (next.length < limit) {
        next.add(selected);
      }
    } else if (next.length < limit && !next.contains(selected)) {
      next.add(selected);
    }
    if (wide) {
      theme.wideShortcuts = next;
    } else {
      theme.bottomShortcuts = next;
    }
  }
}

class _PreviewBar extends StatelessWidget {
  const _PreviewBar({required this.shortcutIds});
  final List<String> shortcutIds;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final items = <({AppIconData icon, String label})>[
      (
        icon: HeroAppIcons.solidMessage,
        label: AppStrings.t(AppStringKeys.tabMessages),
      ),
      for (final id in shortcutIds)
        if (BottomTabCatalog.resolve(id) case final dest?)
          (icon: dest.icon, label: AppStrings.t(dest.labelKey)),
    ];
    return glassPanel(
      context,
      semantic: GlassSemantic.navigation,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Row(
        children: [
          for (final item in items)
            Expanded(
              child: Column(
                children: [
                  AppIcon(item.icon, size: 20, color: context.colors.action),
                  const SizedBox(height: 4),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.tiny(c.textSecondary),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({
    required this.id,
    required this.index,
    required this.total,
    required this.onMove,
    required this.onRemove,
    required this.onReplace,
  });

  final String id;
  final int index;
  final int total;
  final void Function(int from, int to) onMove;
  final VoidCallback onRemove;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final dest = BottomTabCatalog.resolve(id);
    if (dest == null) return const SizedBox.shrink();
    final c = context.colors;
    return ListTile(
      leading: AppIcon(dest.icon, color: c.textPrimary),
      title: Text(AppStrings.t(dest.labelKey)),
      trailing: NavoActionRow(
        mainAxisSize: MainAxisSize.min,
        children: [
          NavoGlassIconButton(
            tooltip: AppStrings.t(AppStringKeys.bottomShortcutMoveUp),
            onPressed: index > 0 ? () => onMove(index, index - 1) : null,
            icon: AppIcon(HeroAppIcons.chevronUp, color: c.textSecondary),
          ),
          NavoGlassIconButton(
            tooltip: AppStrings.t(AppStringKeys.bottomShortcutMoveDown),
            onPressed: index < total - 1
                ? () => onMove(index, index + 1)
                : null,
            icon: AppIcon(HeroAppIcons.chevronDown, color: c.textSecondary),
          ),
          NavoGlassIconButton(
            tooltip: AppStrings.t(AppStringKeys.bottomShortcutReplace),
            onPressed: onReplace,
            icon: AppIcon(HeroAppIcons.arrowsRotate, color: c.textSecondary),
          ),
          NavoGlassIconButton(
            tooltip: AppStrings.t(AppStringKeys.bottomShortcutRemove),
            onPressed: onRemove,
            icon: AppIcon(HeroAppIcons.trash, color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}
