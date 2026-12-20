//
//  chat_folders_view.dart
//
//  Settings list for managing Telegram chat folders (reorder / edit / delete).
//

import '../components/navo_drag_feedback.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/split_layout.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/chat_folder_payload.dart';
import '../tdlib/json_helpers.dart';
import '../theme/glass_surface_style.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/theme_controller.dart';
import 'chat_folder_editor_view.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChatFoldersView extends StatefulWidget {
  const ChatFoldersView({
    super.key,
    this.showBackButton = true,
    this.changeTracker,
  });

  /// False when embedded as the settings split detail pane.
  final bool showBackButton;
  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<ChatFoldersView> createState() => _ChatFoldersViewState();
}

class _FolderRow {
  _FolderRow({
    required this.id,
    required this.title,
    required this.iconName,
    required this.colorId,
  });

  final int id;
  String title;
  String? iconName;
  int colorId;
}

class _ChatFoldersViewState extends State<ChatFoldersView> {
  final _client = TdClient.shared;
  final List<_FolderRow> _folders = [];
  StreamSubscription<Map<String, dynamic>>? _sub;
  var _loading = true;
  var _reordering = false;

  @override
  void initState() {
    super.initState();
    _sub = _client.subscribe().listen((update) {
      if (update.type == 'updateChatFolders' ||
          update.type == 'updateChatFolder') {
        if (!_loading && !_reordering) unawaited(_load());
      }
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      var infos = _client.latestChatFoldersUpdate;
      infos ??= await _client
          .subscribe()
          .firstWhere((u) => u.type == 'updateChatFolders')
          .timeout(const Duration(seconds: 3));
      final raw =
          infos.objects('chat_folders') ??
          infos.objects('chat_folder_infos') ??
          const <Map<String, dynamic>>[];
      final rows = <_FolderRow>[];
      for (final info in raw) {
        final id = info.integer('id') ?? info.integer('chat_folder_id');
        if (id == null) continue;
        final folder = info;
        final title = chatFolderDisplayTitle(folder);
        rows.add(
          _FolderRow(
            id: id,
            title: title.isNotEmpty ? title : (info.str('title') ?? '#$id'),
            iconName: chatFolderIconName(folder),
            colorId:
                folder.integer('color_id') ?? info.integer('color_id') ?? -1,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _folders
          ..clear()
          ..addAll(rows);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, AppStringKeys.chatFoldersLoadFailed);
    }
  }

  Future<void> _openEditor({int? folderId}) async {
    final changed = await NavoRouter.pushPage<bool>(
      context,
      ChatFolderEditorView(folderId: folderId),
    );
    if (changed == true) {
      widget.changeTracker?.record(
        folderId == null
            ? PresentationMutationKind.created
            : PresentationMutationKind.updated,
        folderId ?? 'new-folder',
        requiresReconcile: true,
      );
      unawaited(_load());
    }
  }

  Future<void> _delete(_FolderRow row) async {
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatFoldersDeleteTitle),
      message: AppStrings.t(AppStringKeys.chatFoldersDeleteMessage, {
        'value1': row.title,
      }),
      confirmText: AppStrings.t(AppStringKeys.chatListDeleteChat),
      destructive: true,
    );
    if (!ok) return;
    final index = _folders.indexWhere((f) => f.id == row.id);
    if (index < 0) return;
    setState(() => _folders.removeAt(index));
    try {
      await _client.query({
        '@type': 'deleteChatFolder',
        'chat_folder_id': row.id,
        'leave_chat_ids': const <int>[],
      });
      widget.changeTracker?.record(PresentationMutationKind.removed, row.id);
    } catch (e) {
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatFoldersDeleteFailed, {
          'value1': e.toString(),
        }),
      );
    }
  }

  Future<void> _onReorder(int oldIndex, int newIndex) async {
    setState(() {
      _reordering = true;
      final item = _folders.removeAt(oldIndex);
      _folders.insert(newIndex, item);
    });
    final order = [for (final f in _folders) f.id];
    try {
      await _client.query({
        '@type': 'reorderChatFolders',
        'chat_folder_ids': order,
        'main_chat_list_position': 0,
      });
      widget.changeTracker?.record(
        PresentationMutationKind.reordered,
        'folder-order',
      );
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatFoldersReorderFailed, {
            'value1': e.toString(),
          }),
        );
        unawaited(_load());
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final showLayoutChoice = isDesktopPlatform || usesSplitLayout(context);
    final page = Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: Column(
        children: [
          NavHeader(
            title: AppStrings.t(AppStringKeys.chatFoldersManageTitle),
            onBack: widget.showBackButton
                ? () => Navigator.of(context).pop()
                : null,
            automaticallyImplyBack: widget.showBackButton,
            trailing: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_openEditor()),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: AppIcon(
                  HeroAppIcons.plus,
                  size: 24,
                  color: c.textPrimary,
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                if (showLayoutChoice)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
                    child: _layoutCard(context, theme),
                  ),
                Expanded(child: _foldersBody(context, showLayoutChoice)),
              ],
            ),
          ),
        ],
      ),
    );

    if (!widget.showBackButton) return page;
    return ChatWallpaperLayer(child: page);
  }

  Widget _foldersBody(BuildContext context, bool showLayoutChoice) {
    final c = context.colors;
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_folders.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.chatInfoNoFolders),
              style: AppTextStyle.body(c.textSecondary),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => unawaited(_openEditor()),
              child: Text(AppStrings.t(AppStringKeys.chatInfoNewFolder)),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(12, showLayoutChoice ? 12 : 14, 12, 28),
      child: glassPanel(
        context,
        semantic: GlassSemantic.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.hardEdge,
        child: ReorderableListView.builder(
          proxyDecorator: navoReorderProxy,
          padding: EdgeInsets.zero,
          buildDefaultDragHandles: false,
          itemCount: _folders.length,
          onReorderStart: (index) {
            if (mounted) setState(() => _reordering = true);
          },
          onReorderEnd: (index) {
            if (mounted) setState(() => _reordering = false);
          },
          onReorderItem: (a, b) => unawaited(_onReorder(a, b)),
          itemBuilder: (context, index) {
            final row = _folders[index];
            final color = Color(chatFolderColorSpec(row.colorId).argb);
            final tile = Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    shape: DesktopRowStyle.shape,
                    contentPadding: const EdgeInsets.fromLTRB(14, 2, 8, 2),
                    leading: Icon(
                      chatFolderIconData(row.iconName),
                      size: 22,
                      color: row.colorId >= 0 ? color : c.textSecondary,
                    ),
                    title: Text(
                      row.title,
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                    subtitle: row.iconName == null
                        ? null
                        : Text(
                            row.iconName!,
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NavoGlassIconButton(
                          tooltip: AppStrings.t(
                            AppStringKeys.chatListDeleteChat,
                          ),
                          onPressed: () => unawaited(_delete(row)),
                          icon: AppIcon(
                            HeroAppIcons.trash,
                            size: 18,
                            color: context.colors.danger,
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            child: AppIcon(
                              HeroAppIcons.grip,
                              size: 18,
                              color: c.textTertiary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => unawaited(_openEditor(folderId: row.id)),
                  ),
                  if (index < _folders.length - 1)
                    const InsetDivider(leadingInset: 40),
                ],
              ),
            );
            if (isDesktopPlatform) {
              return KeyedSubtree(key: ValueKey(row.id), child: tile);
            }
            // 移动端：整行长按拖拽（官方行为）；右侧把手仍可即时拖拽。
            return ReorderableDelayedDragStartListener(
              key: ValueKey(row.id),
              index: index,
              child: tile,
            );
          },
        ),
      ),
    );
  }

  Widget _layoutCard(BuildContext context, ThemeController theme) {
    final c = context.colors;
    final selected = theme.chatFolderTabsPlacement;
    return glassPanel(
      context,
      semantic: GlassSemantic.card,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(AppStringKeys.chatFoldersLayout),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _layoutOption(
                    context,
                    label: AppStrings.t(AppStringKeys.chatFoldersLayoutTop),
                    selected: selected == ChatFolderTabsPlacement.top,
                    onTap: () => theme.chatFolderTabsPlacement =
                        ChatFolderTabsPlacement.top,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _layoutOption(
                    context,
                    label: AppStrings.t(AppStringKeys.chatFoldersLayoutSide),
                    selected: selected == ChatFolderTabsPlacement.side,
                    onTap: () => theme.chatFolderTabsPlacement =
                        ChatFolderTabsPlacement.side,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _layoutOption(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    final accent = context.colors.action;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.16)
              : surfaceFill(context, thick: true),
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.45)
                : surfaceBorder(context),
            width: AppMetric.divider,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: AppTextStyle.body(
            selected ? accent : c.textPrimary,
            weight: selected ? AppTextWeight.semibold : AppTextWeight.medium,
          ),
        ),
      ),
    );
  }
}
