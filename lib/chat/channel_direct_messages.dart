//
//  channel_direct_messages.dart
//
//  Channel direct messages (Direct Messages for Channels): resolves the
//  channel's direct messages group and opens it, from the channel profile,
//  the in-channel 💬 button, or `t.me/<channel>?direct` links.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../components/toast.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

/// Resolves the direct messages group chat id for a channel; 0 when the
/// channel hasn't enabled direct messages or the chat isn't a channel.
Future<int> resolveChannelDirectMessagesChatId(int chatId) async {
  final chat = await TdClient.shared.query({
    '@type': 'getChat',
    'chat_id': chatId,
  });
  final type = chat.obj('type');
  if (type?.type != 'chatTypeSupergroup') return 0;
  final supergroupId = type?.int64('supergroup_id') ?? 0;
  if (supergroupId == 0) return 0;
  final supergroup = await TdClient.shared.query({
    '@type': 'getSupergroup',
    'supergroup_id': supergroupId,
  });
  if (!(supergroup.boolean('has_direct_messages_group') ?? false)) return 0;
  final full = await TdClient.shared.query({
    '@type': 'getSupergroupFullInfo',
    'supergroup_id': supergroupId,
  });
  return full.int64('direct_messages_chat_id') ?? 0;
}

/// Opens the direct messages chat for [chatId] (a channel). Shows a toast when
/// the channel hasn't enabled direct messages or resolution fails.
Future<void> openChannelDirectMessages(
  BuildContext context, {
  required int chatId,
  required String title,
}) async {
  int dmChatId;
  try {
    dmChatId = await resolveChannelDirectMessagesChatId(chatId);
  } catch (_) {
    dmChatId = 0;
  }
  if (!context.mounted) return;
  if (dmChatId == 0) {
    showToast(context, AppStrings.t(AppStringKeys.channelDmNotEnabled));
    return;
  }
  NavoRouter.openChatById(context, chatId: dmChatId, title: title);
}
