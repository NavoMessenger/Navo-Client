//
//  message_delete_options_sheet.dart
//
//  Message delete dialogs aligned with official Telegram:
//  centered confirm (optional "delete for everyone" checkbox) +
//  supergroup admin combinable actions.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/ui_components.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

bool canRevokeChatHistoryForBoth(ChatSummary chat) {
  return chat.kind == ChatKind.privateChat &&
      !chat.isSavedMessages &&
      !chat.peerIsBot &&
      !chat.peerIsDeleted &&
      chat.peerUserId != null &&
      chat.peerUserId != 777000;
}

/// Combined admin delete actions, each independently toggleable.
class MessageDeleteSelections {
  const MessageDeleteSelections({
    this.reportSpam = false,
    this.deleteAllMessages = false,
    this.deleteAllReactions = false,
    this.banUser = false,
    this.bannedByCommunity = false,
  });

  final bool reportSpam;
  final bool deleteAllMessages;
  final bool deleteAllReactions;
  final bool banUser;
  final bool bannedByCommunity;
}

/// Centered delete confirmation.
/// Returns true = delete for everyone, false = delete for me only,
/// null = canceled. [checkboxLabel] null hides the checkbox.
Future<bool?> showMessageDeleteConfirm(
  BuildContext context, {
  required int messageCount,
  String? checkboxLabel,
}) {
  var deleteForEveryone = false;
  final question = messageCount == 1
      ? AppStrings.t(AppStringKeys.chatDeleteSingleMessageQuestion)
      : AppStrings.t(AppStringKeys.chatDeleteSelectedMessagesConfirmation, {
          'value1': messageCount,
        });
  return showGlassDialog<bool>(
    context: context,
    title: question,
    content: checkboxLabel == null
        ? null
        : StatefulBuilder(
            builder: (context, setDialogState) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _DeleteCheckRow(
                label: checkboxLabel,
                value: deleteForEveryone,
                onTap: () => setDialogState(
                  () => deleteForEveryone = !deleteForEveryone,
                ),
              ),
            ),
          ),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.chatDelete),
        emphasized: true,
        onTap: () => Navigator.of(ctx).pop(deleteForEveryone),
      ),
    ],
  );
}

/// Clear-history confirmation aligned with Telegram's private-chat dialog.
/// Returns true to revoke the history for both participants, false to clear
/// only for the current account, and null when canceled.
Future<bool?> showClearHistoryConfirm(
  BuildContext context, {
  required bool canRevokeForBoth,
  bool removeChat = false,
}) {
  var revokeForBoth = false;
  return showGlassDialog<bool>(
    context: context,
    title: AppStrings.t(
      removeChat
          ? AppStringKeys.chatListDeleteChatQuestion
          : AppStringKeys.chatInfoClearHistoryQuestion,
    ),
    message: AppStrings.t(
      removeChat
          ? AppStringKeys.chatMenuDeleteConfirmation
          : AppStringKeys.chatInfoClearHistoryDescription,
    ),
    content: canRevokeForBoth
        ? StatefulBuilder(
            builder: (context, setDialogState) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _DeleteCheckRow(
                label: AppStrings.t(AppStringKeys.chatInfoClearForEveryone),
                value: revokeForBoth,
                onTap: () =>
                    setDialogState(() => revokeForBoth = !revokeForBoth),
              ),
            ),
          )
        : null,
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(
          removeChat
              ? AppStringKeys.chatListDeleteChat
              : AppStringKeys.chatInfoClear,
        ),
        destructive: true,
        onTap: () => Navigator.of(ctx).pop(revokeForBoth),
      ),
    ],
  );
}

Future<MessageDeleteSelections?> showMessageDeleteAdminSheet(
  BuildContext context, {
  required int messageCount,
  required String senderName,
  required bool showReportSpam,
  required bool canDeleteAllFromSender,
  required bool canBanSender,
  required bool canShowCommunityBan,
}) {
  return showGlassSheet<MessageDeleteSelections>(
    context: context,
    isDismissible: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: _MessageDeleteAdminSheet(
        messageCount: messageCount,
        senderName: senderName,
        showReportSpam: showReportSpam,
        canDeleteAllFromSender: canDeleteAllFromSender,
        canBanSender: canBanSender,
        canShowCommunityBan: canShowCommunityBan,
        hosted: true,
      ),
    ),
  );
}

Widget _deleteSheetChrome(BuildContext context, {required Widget child}) {
  return Center(
    child: Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: glassSurface(
          semantic: GlassSemantic.overlay,
          blur: GlassBlur.thick,
          showShadow: true,
          width: (MediaQuery.sizeOf(context).width - 36).clamp(280.0, 420.0),
          borderRadius: BorderRadius.circular(AppRadius.sheet),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: child,
        ),
      ),
    ),
  );
}

Widget _deleteSheetHeader(BuildContext context, {required int messageCount}) {
  final c = context.colors;
  return Row(
    children: [
      glassIconButton(
        icon: HeroAppIcons.xmark,
        onTap: () => Navigator.of(context).pop(),
        size: 32,
        iconSize: 18,
      ),
      Expanded(
        child: Text(
          AppStrings.t(AppStringKeys.chatDeleteMessagesCountTitle, {
            'value1': messageCount,
          }),
          textAlign: TextAlign.center,
          style: AppTextStyle.title(
            c.textPrimary,
            weight: AppTextWeight.bold,
          ).copyWith(decoration: TextDecoration.none),
        ),
      ),
      const SizedBox(width: 32),
    ],
  );
}

Widget _deleteCancelButton(
  BuildContext context, {
  required VoidCallback onTap,
}) {
  final c = context.colors;
  return GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.searchFill,
        borderRadius: BorderRadius.circular(AppRadius.sheet),
      ),
      child: Text(
        AppStrings.t(AppStringKeys.countryPickerCancel),
        style: AppTextStyle.title(
          c.textPrimary,
          weight: AppTextWeight.semibold,
        ).copyWith(decoration: TextDecoration.none),
      ),
    ),
  );
}

Widget _deleteConfirmButton(
  BuildContext context, {
  required VoidCallback onTap,
}) {
  return GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.colors.action,
        borderRadius: BorderRadius.circular(AppRadius.sheet),
      ),
      child: Text(
        AppStrings.t(AppStringKeys.chatDelete),
        style: AppTextStyle.title(
          context.colors.onAction,
          weight: AppTextWeight.bold,
        ).copyWith(decoration: TextDecoration.none),
      ),
    ),
  );
}

class _MessageDeleteConfirm extends StatefulWidget {
  const _MessageDeleteConfirm({
    required this.messageCount,
    required this.checkboxLabel,
  });

  final int messageCount;
  final String? checkboxLabel;

  @override
  State<_MessageDeleteConfirm> createState() => _MessageDeleteConfirmState();
}

class _MessageDeleteConfirmState extends State<_MessageDeleteConfirm> {
  bool _deleteForEveryone = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final question = widget.messageCount == 1
        ? AppStrings.t(AppStringKeys.chatDeleteSingleMessageQuestion)
        : AppStrings.t(AppStringKeys.chatDeleteSelectedMessagesConfirmation, {
            'value1': widget.messageCount,
          });
    return _deleteSheetChrome(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _deleteSheetHeader(context, messageCount: widget.messageCount),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              question,
              style: AppTextStyle.body(
                c.textPrimary,
              ).copyWith(height: 1.35, decoration: TextDecoration.none),
            ),
          ),
          if (widget.checkboxLabel != null) ...[
            const SizedBox(height: 10),
            glassCard(
              margin: EdgeInsets.zero,
              child: _DeleteCheckRow(
                label: widget.checkboxLabel!,
                value: _deleteForEveryone,
                onTap: () =>
                    setState(() => _deleteForEveryone = !_deleteForEveryone),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _deleteCancelButton(
                  context,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _deleteConfirmButton(
                  context,
                  onTap: () => Navigator.of(context).pop(_deleteForEveryone),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MessageDeleteAdminSheet extends StatefulWidget {
  const _MessageDeleteAdminSheet({
    required this.messageCount,
    required this.senderName,
    required this.showReportSpam,
    required this.canDeleteAllFromSender,
    required this.canBanSender,
    required this.canShowCommunityBan,
    this.hosted = false,
  });

  final int messageCount;
  final String senderName;
  final bool showReportSpam;
  final bool canDeleteAllFromSender;
  final bool canBanSender;
  final bool canShowCommunityBan;
  final bool hosted;

  @override
  State<_MessageDeleteAdminSheet> createState() =>
      _MessageDeleteAdminSheetState();
}

class _MessageDeleteAdminSheetState extends State<_MessageDeleteAdminSheet> {
  bool _reportSpam = false;
  bool _deleteAllExpanded = false;
  bool _deleteAllMessages = false;
  bool _deleteAllReactions = false;
  bool _banUser = false;
  bool _bannedByCommunity = false;

  int get _nestedSelected =>
      (_deleteAllMessages ? 1 : 0) + (_deleteAllReactions ? 1 : 0);

  MessageDeleteSelections get _selections => MessageDeleteSelections(
    reportSpam: _reportSpam,
    deleteAllMessages: _deleteAllMessages,
    deleteAllReactions: _deleteAllReactions,
    banUser: _banUser,
    bannedByCommunity: _bannedByCommunity,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _deleteSheetHeader(context, messageCount: widget.messageCount),
        const SizedBox(height: 14),
        glassCard(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              if (widget.showReportSpam)
                _DeleteCheckRow(
                  label: AppStrings.t(AppStringKeys.chatDeleteOptionReportSpam),
                  value: _reportSpam,
                  onTap: () => setState(() => _reportSpam = !_reportSpam),
                ),
              if (widget.canDeleteAllFromSender) ...[
                if (widget.showReportSpam) const InsetDivider(leadingInset: 52),
                _DeleteCheckRow(
                  label: AppStrings.t(
                    AppStringKeys.chatDeleteOptionDeleteAllFromSender,
                    {'value1': widget.senderName},
                  ),
                  value: _deleteAllMessages || _deleteAllReactions,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_nestedSelected/2',
                        style: AppTextStyle.callout(
                          c.textTertiary,
                        ).copyWith(decoration: TextDecoration.none),
                      ),
                      const SizedBox(width: 4),
                      AppIcon(
                        _deleteAllExpanded
                            ? HeroAppIcons.chevronUp
                            : HeroAppIcons.chevronDown,
                        size: 16,
                        color: c.textTertiary,
                      ),
                    ],
                  ),
                  onTap: () => setState(() {
                    if (!_deleteAllMessages && !_deleteAllReactions) {
                      // 首次选择时默认勾选全部子选项并展开。
                      _deleteAllMessages = true;
                      _deleteAllReactions = true;
                      _deleteAllExpanded = true;
                    } else {
                      _deleteAllExpanded = !_deleteAllExpanded;
                    }
                  }),
                ),
                if (_deleteAllExpanded) ...[
                  const InsetDivider(leadingInset: 68),
                  _DeleteCheckRow(
                    label: AppStrings.t(
                      AppStringKeys.chatDeleteOptionDeleteAllMessagesOfUser,
                    ),
                    value: _deleteAllMessages,
                    leadingPadding: 42,
                    onTap: () => setState(
                      () => _deleteAllMessages = !_deleteAllMessages,
                    ),
                  ),
                  const InsetDivider(leadingInset: 68),
                  _DeleteCheckRow(
                    label: AppStrings.t(
                      AppStringKeys.chatDeleteOptionDeleteAllReactions,
                    ),
                    value: _deleteAllReactions,
                    leadingPadding: 42,
                    onTap: () => setState(
                      () => _deleteAllReactions = !_deleteAllReactions,
                    ),
                  ),
                ],
              ],
              if (widget.canBanSender) ...[
                const InsetDivider(leadingInset: 52),
                _DeleteCheckRow(
                  label: AppStrings.t(AppStringKeys.chatDeleteOptionBanUser),
                  value: _banUser,
                  onTap: () => setState(() => _banUser = !_banUser),
                ),
              ],
            ],
          ),
        ),
        if (_banUser && widget.canBanSender) ...[
          if (widget.canShowCommunityBan) ...[
            const SizedBox(height: 12),
            glassCard(
              margin: EdgeInsets.zero,
              child: SettingsSwitchRow(
                title: AppStringKeys.chatDeleteBannedByCommunity,
                value: _bannedByCommunity,
                onChanged: (v) => setState(() => _bannedByCommunity = v),
              ),
            ),
          ],
          Padding(
            padding: EdgeInsets.fromLTRB(
              8,
              widget.canShowCommunityBan ? 8 : 12,
              8,
              0,
            ),
            child: Text(
              AppStrings.t(AppStringKeys.chatDeleteBanHint, {'value1': 1}),
              style: AppTextStyle.footnote(
                c.textTertiary,
              ).copyWith(height: 1.3, decoration: TextDecoration.none),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _deleteConfirmButton(
          context,
          onTap: () => Navigator.of(context).pop(_selections),
        ),
      ],
    );
    if (widget.hosted) return content;
    return _deleteSheetChrome(context, child: content);
  }
}

class _DeleteCheckRow extends StatelessWidget {
  const _DeleteCheckRow({
    required this.label,
    required this.value,
    required this.onTap,
    this.trailing,
    this.leadingPadding = 14,
  });

  final String label;
  final bool value;
  final VoidCallback onTap;
  final Widget? trailing;
  final double leadingPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(leadingPadding, 13, 14, 13),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? context.colors.action : Colors.transparent,
                border: Border.all(
                  color: value ? context.colors.action : c.textTertiary,
                  width: 2,
                ),
              ),
              child: value
                  ? AppIcon(
                      HeroAppIcons.check,
                      size: 14,
                      color: context.colors.onAction,
                    )
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: AppTextStyle.bodyLarge(
                  c.textPrimary,
                ).copyWith(height: 1.25, decoration: TextDecoration.none),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
