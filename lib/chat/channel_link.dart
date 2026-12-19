import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

int channelChatId(int channelId) => -1000000000000 - channelId;

/// Resolve `/c/<id>` without joining, sending a read receipt or targeting a post.
Future<Map<String, dynamic>?> resolveChannelLink(
  int channelId, {
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
  required bool Function() current,
}) async {
  final expected = channelChatId(channelId);
  if (!current()) return null;
  Map<String, dynamic> chat;
  try {
    chat = await query({
      '@type': 'createSupergroupChat',
      'supergroup_id': channelId,
      'force': false,
    });
  } on TdError catch (error) {
    if (!current()) return null;
    if (error.code != 400 || error.message != 'Chat info not found') rethrow;
    // createSupergroupChat requires existing peer information. TDLib's
    // message-link resolver can load an unknown channel by ID, even if
    // post 1 is absent. Only use the resolved chat, never the message.
    final info = await query({
      '@type': 'getMessageLinkInfo',
      'url': 'https://t.me/c/$channelId/1',
    });
    if (!current() || info.int64('chat_id') != expected) return null;
    chat = await query({'@type': 'getChat', 'chat_id': expected});
  }
  return current() && chat.int64('id') == expected ? chat : null;
}
