import 'json_helpers.dart';
import 'td_client.dart';

typedef ChatMembershipQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

enum CurrentUserChatMembership { joined, notJoined, unavailable }

bool isJoinedMemberStatus(Map<String, dynamic>? status) {
  switch (status?.type) {
    case 'chatMemberStatusCreator':
    case 'chatMemberStatusAdministrator':
    case 'chatMemberStatusMember':
      return true;
    case 'chatMemberStatusRestricted':
      return status?.boolean('is_member') ?? false;
    case 'chatMemberStatusLeft':
    case 'chatMemberStatusBanned':
      return false;
  }
  return true;
}

Future<bool> isJoinedGroupOrChannelChat(
  int chatId, {
  Map<String, dynamic>? chat,
}) async {
  try {
    final raw =
        chat ??
        await TdClient.shared.query({'@type': 'getChat', 'chat_id': chatId});
    final type = raw.obj('type');
    switch (type?.type) {
      case 'chatTypeBasicGroup':
        final id = type?.int64('basic_group_id');
        if (id == null) return true;
        final group = await TdClient.shared.query({
          '@type': 'getBasicGroup',
          'basic_group_id': id,
        });
        return isJoinedMemberStatus(group.obj('status'));
      case 'chatTypeSupergroup':
        final id = type?.int64('supergroup_id');
        if (id == null) return true;
        final group = await TdClient.shared.query({
          '@type': 'getSupergroup',
          'supergroup_id': id,
        });
        // Channel DMs stay visible even when status is Left.
        if (group.boolean('is_direct_messages_group') == true) return true;
        return isJoinedMemberStatus(group.obj('status'));
    }
  } catch (_) {
    return true;
  }
  return true;
}

/// Strictly verifies the active account's own membership without asking for
/// the chat member list. Public chats are resolved first because an account
/// that hasn't joined them doesn't have their chat object in TDLib yet.
///
/// Unlike [isJoinedGroupOrChannelChat], this helper fails closed and is safe
/// for claim/permission gates: unknown objects never count as membership.
Future<CurrentUserChatMembership> verifyCurrentUserChatMembership({
  required int chatId,
  String username = '',
  ChatMembershipQuery? query,
}) async {
  final send = query ?? TdClient.shared.query;
  Map<String, dynamic> chat;
  try {
    chat = await send({'@type': 'getChat', 'chat_id': chatId});
  } on TdError catch (error) {
    if (error.code != 400) rethrow;
    final normalizedUsername = username.trim().replaceFirst('@', '');
    if (normalizedUsername.isEmpty) {
      return CurrentUserChatMembership.notJoined;
    }
    try {
      chat = await send({
        '@type': 'searchPublicChat',
        'username': normalizedUsername,
      });
    } on TdError catch (resolveError) {
      if (resolveError.code == 400) {
        return CurrentUserChatMembership.notJoined;
      }
      rethrow;
    }
  }

  final type = chat.obj('type');
  Map<String, dynamic>? status;
  switch (type?.type) {
    case 'chatTypeBasicGroup':
      final groupId = type?.int64('basic_group_id');
      if (groupId == null) return CurrentUserChatMembership.unavailable;
      final group = await send({
        '@type': 'getBasicGroup',
        'basic_group_id': groupId,
      });
      status = group.obj('status');
    case 'chatTypeSupergroup':
      final supergroupId = type?.int64('supergroup_id');
      if (supergroupId == null) return CurrentUserChatMembership.unavailable;
      final group = await send({
        '@type': 'getSupergroup',
        'supergroup_id': supergroupId,
      });
      status = group.obj('status');
    default:
      return CurrentUserChatMembership.unavailable;
  }

  return switch (status?.type) {
    'chatMemberStatusCreator' ||
    'chatMemberStatusAdministrator' ||
    'chatMemberStatusMember' => CurrentUserChatMembership.joined,
    'chatMemberStatusRestricted' =>
      (status?.boolean('is_member') ?? false)
          ? CurrentUserChatMembership.joined
          : CurrentUserChatMembership.notJoined,
    'chatMemberStatusLeft' ||
    'chatMemberStatusBanned' => CurrentUserChatMembership.notJoined,
    _ => CurrentUserChatMembership.unavailable,
  };
}
