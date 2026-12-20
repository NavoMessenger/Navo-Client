//
//  chat_action_bar_strip.dart
//
//  Official-style stranger DM action strip driven by TDLib chat.action_bar.
//  Visual chrome matches the floating pinned-message bar.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'package:navo/theme/glass_surface_style.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../theme/app_theme.dart';
import 'add_contact_sheet.dart';
import 'chat_view_model.dart';
import 'manage_user_sheet.dart';

class ChatActionBarStrip extends StatelessWidget {
  const ChatActionBarStrip({super.key, required this.vm, this.onLeave});

  final ChatViewModel vm;
  final VoidCallback? onLeave;

  Future<void> _onAddContact(BuildContext context) async {
    await showAddContactSheet(context, vm: vm);
  }

  Future<void> _onBlock(BuildContext context) async {
    final result = await showManageUserSheet(context, peerName: vm.peerTitle);
    if (result == null || !context.mounted) return;
    final shouldLeave = await vm.actionBarBlockPeer(
      reportSpam: result.reportSpam,
      deleteChat: result.deleteChat,
    );
    if (!context.mounted) return;
    if (shouldLeave) {
      final leave = onLeave;
      if (leave != null) {
        leave();
        return;
      }
      // A split-pane chat is hosted by a Navigator containing exactly one
      // root route. Popping it removes the last history entry and crashes the
      // Navigator; standalone chats may still return normally.
      final navigator = Navigator.of(context);
      if (navigator.canPop()) navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bar = vm.chatActionBar;
    if (bar == null) return const SizedBox.shrink();
    final c = context.colors;

    Widget? left;
    Widget? right;

    if (bar.showAddContact) {
      left = _TextAction(
        label: AppStringKeys.chatActionBarAddContact.l10n(context),
        color: c.textPrimary,
        onTap: () => unawaited(_onAddContact(context)),
      );
    } else if (bar.showSharePhone) {
      left = _TextAction(
        label: AppStringKeys.chatActionBarSharePhone.l10n(context),
        color: c.textPrimary,
        onTap: () => unawaited(vm.actionBarSharePhoneNumber()),
      );
    } else if (bar.isReportSpamOnly) {
      left = _TextAction(
        label: AppStringKeys.chatActionBarReportSpam.l10n(context),
        color: c.textPrimary,
        onTap: () => unawaited(vm.actionBarReportSpam()),
      );
    }

    if (bar.showBlock) {
      right = _TextAction(
        label: AppStringKeys.chatActionBarBlock.l10n(context),
        color: context.colors.danger,
        onTap: () => unawaited(_onBlock(context)),
      );
    } else if (bar.showReport && !bar.isReportSpamOnly && left != null) {
      right = _TextAction(
        label: AppStringKeys.chatActionBarReport.l10n(context),
        color: context.colors.danger,
        onTap: () => unawaited(vm.actionBarReportSpam()),
      );
    }

    if (left == null && right == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: glassSurface(
        semantic: GlassSemantic.notice,
        showShadow: true,
        height: 48,
        borderRadius: BorderRadius.circular(AppRadius.card),
        padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
        child: Row(
          children: [
            if (left != null)
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: left,
                ),
              ),
            if (right != null) ...[
              if (left != null) const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: right,
                ),
              ),
            ] else if (left != null)
              const Spacer(),
            glassIconButton(
              icon: HeroAppIcons.xmark,
              onTap: () => unawaited(vm.dismissChatActionBar()),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              size: 36,
            ),
          ],
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body(
          color,
          weight: AppTextWeight.semibold,
        ).copyWith(height: 1.2),
      ),
    );
  }
}
