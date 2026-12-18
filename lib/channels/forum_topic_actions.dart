//
//  forum_topic_actions.dart
//
//  Shared topic context menu used by the topic browser rows and the thread
//  header: mark read/unread, mute, edit, pin, close, delete, copy link, and
//  General hide/show. Mobile shows a bottom sheet; desktop shows a popup
//  anchored at the cursor (long-press vs right-click entry points).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/navo_links.dart';
import '../components/app_icons.dart';
import '../components/adaptive_anchored_surface.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'forum_topic_controller.dart';
import 'forum_topic_edit_sheet.dart';

const _destructive = Color(0xFFFF6961);

class _TopicAction {
  const _TopicAction(
    this.labelKey,
    this.icon,
    this.handler, {
    this.destructive = false,
  });

  final String labelKey;
  final AppIconData icon;
  final Future<void> Function() handler;
  final bool destructive;
}

/// Shows the topic context menu. [anchor] is the global cursor rect on
/// desktop (null on mobile, which uses a bottom sheet).
Future<void> showForumTopicMenu(
  BuildContext context, {
  required Rect? anchor,
  required int chatId,
  required ForumTopicItem topic,
  required bool canManage,
  bool canEditOwn = false,
  VoidCallback? onChanged,
  VoidCallback? onDeleted,
}) async {
  final controller = ForumTopicController.shared;
  final isGeneral = topic.isGeneral;
  final canEdit = canManage || canEditOwn;
  final locallyUnread = controller.isLocallyUnread(chatId, topic.id);
  final hasUnread = topic.unreadCount > 0 || locallyUnread;
  final actions = <_TopicAction>[
    _TopicAction(
      hasUnread
          ? AppStringKeys.forumTopicMarkRead
          : AppStringKeys.forumTopicMarkUnread,
      HeroAppIcons.inbox,
      () async {
        if (hasUnread) {
          await controller.markRead(chatId, topic.id);
        } else {
          await controller.markUnread(chatId, topic.id);
        }
        onChanged?.call();
      },
    ),
    _TopicAction(
      topic.isMuted
          ? AppStringKeys.forumTopicUnmute
          : AppStringKeys.forumTopicMute,
      topic.isMuted ? HeroAppIcons.bellSlash : HeroAppIcons.bell,
      () async {
        if (!await controller.setMuted(chatId, topic.id, !topic.isMuted)) {
          if (!context.mounted) return;
          showToast(context, AppStringKeys.topicChatMuteFailed);
          return;
        }
        onChanged?.call();
      },
    ),
    if (canEdit) ...[
      _TopicAction(
        AppStringKeys.forumTopicEdit,
        HeroAppIcons.penToSquare,
        () async {
          final saved = await showForumTopicEditSheet(
            context,
            chatId: chatId,
            topic: topic,
          );
          if (saved) onChanged?.call();
        },
      ),
    ],
    if (canManage) ...[
      if (!isGeneral)
        _TopicAction(
          topic.isPinned
              ? AppStringKeys.forumTopicUnpin
              : AppStringKeys.forumTopicPin,
          HeroAppIcons.star,
          () async {
            if (!await controller.setPinned(
              chatId,
              topic.id,
              !topic.isPinned,
            )) {
              if (!context.mounted) return;
              showToast(context, AppStringKeys.topicChatSetPinnedFailed);
              return;
            }
            onChanged?.call();
          },
        ),
      if (isGeneral)
        _TopicAction(
          topic.isHidden
              ? AppStringKeys.forumTopicShowGeneral
              : AppStringKeys.forumTopicHideGeneral,
          topic.isHidden ? HeroAppIcons.eye : HeroAppIcons.eyeSlash,
          () async {
            if (!await controller.setGeneralHidden(chatId, !topic.isHidden)) {
              if (!context.mounted) return;
              showToast(context, AppStringKeys.forumTopicEditFailed);
              return;
            }
            onChanged?.call();
          },
        ),
    ],
    if (canEdit) ...[
      if (!isGeneral)
        _TopicAction(
          topic.isClosed
              ? AppStringKeys.forumTopicReopen
              : AppStringKeys.forumTopicClose,
          topic.isClosed ? HeroAppIcons.rotate : HeroAppIcons.lock,
          () async {
            if (!await controller.setClosed(
              chatId,
              topic.id,
              !topic.isClosed,
            )) {
              if (!context.mounted) return;
              showToast(context, AppStringKeys.forumTopicEditFailed);
              return;
            }
            onChanged?.call();
          },
        ),
      if (!isGeneral)
        _TopicAction(
          AppStringKeys.forumTopicDelete,
          HeroAppIcons.trash,
          () async {
            final ok = await confirmDialog(
              context,
              title: AppStringKeys.forumTopicDelete,
              message: AppStrings.t(AppStringKeys.forumTopicDeleteConfirm, {
                'value1': topic.name,
              }),
              confirmText: AppStringKeys.forumTopicDelete,
              destructive: true,
            );
            if (ok != true) return;
            if (!await controller.deleteTopic(chatId, topic.id)) {
              if (!context.mounted) return;
              showToast(context, AppStringKeys.forumTopicDeleteFailed);
              return;
            }
            onDeleted?.call();
            onChanged?.call();
          },
          destructive: true,
        ),
    ],
    _TopicAction(AppStringKeys.forumTopicCopyLink, HeroAppIcons.link, () async {
      final link = await controller.topicLink(chatId, topic.id);
      if (link == null || link.isEmpty) {
        if (!context.mounted) return;
        showToast(context, AppStringKeys.forumTopicEditFailed);
        return;
      }
      await Clipboard.setData(ClipboardData(text: NavoLinks.share(link)));
      if (context.mounted) {
        showToast(context, AppStringKeys.forumTopicLinkCopied);
      }
    }),
  ];

  if (anchor == null) {
    await showGlassSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Text(
                topic.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.bodyLarge(
                  sheetContext.colors.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
            for (final action in actions)
              _sheetActionTile(sheetContext, action),
          ],
        ),
      ),
    );
    return;
  }

  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _DesktopTopicMenu(
      anchor: anchor,
      title: topic.name,
      actions: actions,
      onClose: () => entry.remove(),
    ),
  );
  overlay.insert(entry);
}

Widget _sheetActionTile(BuildContext context, _TopicAction action) {
  final c = context.colors;
  return ListTile(
    leading: AppIcon(
      action.icon,
      size: 22,
      color: action.destructive ? _destructive : c.textPrimary,
    ),
    title: Text(
      AppStrings.t(action.labelKey),
      style: AppTextStyle.bodyLarge(
        action.destructive ? _destructive : c.textPrimary,
      ),
    ),
    onTap: () {
      Navigator.of(context).pop();
      unawaited(action.handler());
    },
  );
}

class _DesktopTopicMenu extends StatelessWidget {
  const _DesktopTopicMenu({
    required this.anchor,
    required this.title,
    required this.actions,
    required this.onClose,
  });

  final Rect anchor;
  final String title;
  final List<_TopicAction> actions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const menuWidth = 220.0;
    const itemHeight = 40.0;
    final height = 44.0 + actions.length * itemHeight + 8;
    final size = MediaQuery.sizeOf(context);
    final media = MediaQuery.of(context);
    final geometry = AnchoredSurfaceGeometry.resolve(
      viewport: Offset.zero & size,
      anchor: anchor,
      desiredSize: Size(menuWidth, height),
      safeInsets: EdgeInsets.fromLTRB(
        media.padding.left,
        media.padding.top,
        media.padding.right,
        media.padding.bottom,
      ),
      edgePadding: const EdgeInsets.all(4),
      gap: 4,
      preferredDirection: AnchoredVerticalDirection.below,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onClose,
          ),
        ),
        Positioned(
          left: geometry.rect.left,
          top: geometry.rect.top,
          width: geometry.rect.width,
          height: geometry.rect.height,
          child: glassCard(
            borderRadius: BorderRadius.circular(10),
            child: Material(
              type: MaterialType.transparency,
              child: SingleChildScrollView(
                primary: false,
                physics: const ClampingScrollPhysics(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(
                            c.textTertiary,
                            weight: AppTextWeight.medium,
                          ),
                        ),
                      ),
                      for (final action in actions)
                        DesktopClickable(
                          onTap: () {
                            onClose();
                            unawaited(action.handler());
                          },
                          child: SizedBox(
                            height: itemHeight,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Row(
                                children: [
                                  AppIcon(
                                    action.icon,
                                    size: 18,
                                    color: action.destructive
                                        ? _destructive
                                        : c.textPrimary,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      AppStrings.t(action.labelKey),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.callout(
                                        action.destructive
                                            ? _destructive
                                            : c.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
