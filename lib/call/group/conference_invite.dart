import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../components/navo_glass_components.dart';
import '../../components/navo_glass_dialog.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import 'group_call_manager.dart' show GroupCallQuery;

/// Independent calls require TDLib packet encryption/decryption hooks missing
/// from our native engines. Do not route these invites through joinVideoChat.
Future<void> openConferenceInvite(
  BuildContext context,
  String inviteLink, {
  required int clientId,
}) {
  final td = TdClient.shared;
  final slot = td.activeSlot;
  return showConferencePreview(
    context,
    inviteLink,
    clientId: clientId,
    current: () => td.isClientActiveForSlot(slot, clientId),
    accountChanges: td.onActiveClientChanged,
    query: td.queryTo,
  );
}

@visibleForTesting
Future<void> showConferencePreview(
  BuildContext context,
  String inviteLink, {
  required int clientId,
  required bool Function() current,
  required Stream<int> accountChanges,
  required GroupCallQuery query,
}) async {
  if (!context.mounted || !current()) return;
  bool valid = true;
  bool active() => valid && context.mounted && current();
  final sub = accountChanges.listen((client) {
    if (client != clientId || !current()) valid = false;
  });
  final zh = AppLocalizations.of(context).locale.languageCode == 'zh';
  try {
    if (inviteLink.trim().isEmpty) throw const FormatException();
    final result = await query({
      '@type': 'getGroupCallParticipants',
      'input_group_call': {'@type': 'inputGroupCallLink', 'link': inviteLink},
      'limit': 5,
    }, clientId);
    if (!active()) return;
    final count = result.integer('total_count');
    if (count == null || count < 0) throw const FormatException();
    final names = await Future.wait(
      (result.objects('participant_ids') ?? <TdObject>[]).take(5).map((
        sender,
      ) async {
        final user = sender.type == 'messageSenderUser';
        final field = user ? 'user_id' : 'chat_id';
        final id = sender.int64(field);
        if (!active() ||
            id == null ||
            id == 0 ||
            (!user && sender.type != 'messageSenderChat')) {
          return '';
        }
        try {
          final peer = await query({
            '@type': user ? 'getUser' : 'getChat',
            field: id,
          }, clientId);
          return user ? TDParse.userName(peer) : peer.str('title') ?? '';
        } catch (_) {
          return '';
        }
      }),
    );
    if (!context.mounted || !active()) return;
    final copy = await showNavoGlassDialog<bool>(
      context: context,
      builder: (dialog) => StreamBuilder<int>(
        stream: accountChanges,
        builder: (c, _) {
          if (!active()) {
            return NavoGlassDialog(
              content: Text(zh ? '账号已切换' : 'Account changed'),
              actions: [CloseButton(onPressed: () => Navigator.pop(c))],
            );
          }
          final l = AppLocalizations.of(c);
          return NavoGlassDialog(
            title: Text(zh ? '会议邀请' : 'Conference invitation'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(zh ? '当前参会人数 $count' : 'Participants · $count'),
                for (final name in names.where((s) => s.isNotEmpty))
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                Text(
                  zh
                      ? '此版本暂不支持加入端到端加密会议。你可以复制邀请链接，在支持会议的 Telegram 客户端中打开。'
                      : 'This version cannot join end-to-end encrypted conferences. Copy the invitation and open it in a Telegram client that supports them.',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(l.t('groupCallCancel')),
              ),
              NavoGlassButton(
                prominent: true,
                onPressed: () => Navigator.pop(c, true),
                child: Text(l.t('groupCallCopyLink')),
              ),
            ],
          );
        },
      ),
    );
    if (copy != true || !active()) return;
    final url = await query({
      '@type': 'getInternalLink',
      'type': {'@type': 'internalLinkTypeGroupCall', 'invite_link': inviteLink},
      'is_http': true,
    }, clientId);
    if (!active()) return;
    final link = url.str('url') ?? '';
    if (link.isEmpty) throw const FormatException();
    await Clipboard.setData(ClipboardData(text: link));
    if (context.mounted && active()) {
      showToast(context, 'channelManagementInviteCopied');
    }
  } catch (_) {
    if (context.mounted && active()) {
      showToast(
        context,
        zh
            ? '无法读取会议邀请，请检查链接或稍后重试。'
            : 'Could not load the invitation. Check the link or try again later.',
      );
    }
  } finally {
    unawaited(sub.cancel());
  }
}
