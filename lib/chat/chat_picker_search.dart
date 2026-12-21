import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'chat_send_permissions.dart';
import 'telegram_link_parser.dart';

typedef PickerQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

/// Only public peer addresses are candidates for searchPublicChat. User
/// message text and private invitations are never passed through this helper.
String? publicUsernameQuery(String input) =>
    TelegramLinkParser.normalizeUsername(input) ??
    TelegramLinkParser.parse(input)?.username;

String pickerQuery(String input) {
  final text = input.trim();
  final match = RegExp(
    r'^(?:https?://)?(?:www\.)?(?:navo\.social|t\.me|telegram\.me)/([a-zA-Z0-9_]+)(?:[/?#].*)?$',
    caseSensitive: false,
  ).firstMatch(text);
  return (match?.group(1) ?? text.replaceFirst(RegExp(r'^@+'), '')).trim();
}

/// Each source can render without waiting for a slow or unavailable network.
/// Contact IDs are users, not necessarily existing chats.
Future<void> searchPickerTargets(
  String input, {
  required PickerQuery query,
  required bool Function() current,
  bool existingChatsOnly = false,
  required Future<void> Function(List<int> ids, bool contacts) append,
}) async {
  final term = pickerQuery(input);
  if (term.isEmpty) return;
  final chatIds = <int>{};
  Future<void> source(String method, {bool contacts = false}) async {
    if (!current()) return;
    final response = await query({
      '@type': method,
      'query': term,
      if (method != 'searchPublicChats') 'limit': 100,
    });
    if (!current()) return;
    final ids =
        response.int64Array(contacts ? 'user_ids' : 'chat_ids') ??
        const <int>[];
    await append(contacts ? ids : ids.where(chatIds.add).toList(), contacts);
  }

  Future<void> exactUsername() async {
    if (!current()) return;
    try {
      final chat = await query({'@type': 'searchPublicChat', 'username': term});
      final id = chat.int64('id');
      if (current() && id != null && chatIds.add(id)) await append([id], false);
    } on TdError catch (error) {
      if (error.code != 400 && error.code != 404) rethrow;
    }
  }

  await Future.wait([
    if (!existingChatsOnly &&
        input.trim() != term &&
        RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{3,31}$').hasMatch(term))
      exactUsername(),
    source('searchChats'),
    if (!existingChatsOnly) source('searchContacts', contacts: true),
    source('searchChatsOnServer'),
    if (!existingChatsOnly && term.length >= 3) source('searchPublicChats'),
  ]);
}

Future<bool> canForwardToChat(
  Map<String, dynamic> chat,
  PickerQuery query,
) async {
  final type = chat.obj('type');
  final channel = type?.boolean('is_channel') == true;
  final superId = type?.int64('supergroup_id');
  final basicId = type?.int64('basic_group_id');
  if (superId == null && basicId == null) return true;
  final group = await query(
    superId != null
        ? {'@type': 'getSupergroup', 'supergroup_id': superId}
        : {'@type': 'getBasicGroup', 'basic_group_id': basicId},
  );
  final status = group.obj('status');
  switch (status?.type) {
    case 'chatMemberStatusCreator':
      return status?['is_member'] != false;
    case 'chatMemberStatusAdministrator':
      return !channel ||
          status?.obj('rights')?.boolean('can_post_messages') == true;
    case 'chatMemberStatusBanned':
    case 'chatMemberStatusLeft':
      return false;
    case 'chatMemberStatusRestricted':
      if (status?.boolean('is_member') == false) return false;
  }
  if (channel ||
      group['is_channel'] == true ||
      group['is_broadcast_group'] == true ||
      group['is_direct_messages_group'] == true ||
      (status?.type != 'chatMemberStatusMember' &&
          status?.type != 'chatMemberStatusRestricted'))
    return false;
  if (ChatSendPermissions.fromTd(
    status?.obj('permissions') ?? chat.obj('permissions'),
  ).any)
    return true;
  return superId != null &&
      await GroupBoostAccess.exempts(group, query, allowPaid: true);
}

/// Read the requested prefix, extending TDLib only when its local list is short.
Future<({List<int> ids, bool more})> pickerChatPage(
  PickerQuery query,
  String type,
  int limit, {
  int previousCount = 0,
}) async {
  final list = {'@type': type};
  Future<List<int>> read() async =>
      (await query({
        '@type': 'getChats',
        'chat_list': list,
        'limit': limit,
      })).int64Array('chat_ids') ??
      const [];
  var ids = await read();
  if (ids.length >= limit) return (ids: ids, more: true);
  var more = true;
  try {
    await query({
      '@type': 'loadChats',
      'chat_list': list,
      'limit': (limit - ids.length).clamp(1, 100),
    });
  } on TdError catch (e) {
    if (e.code != 404) {
      if (ids.length > previousCount) return (ids: ids, more: true);
      rethrow;
    }
    more = false;
  }
  ids = await read();
  if (more && ids.length <= previousCount) {
    throw StateError('Chat list did not advance');
  }
  return (ids: ids, more: more || ids.length >= limit);
}
