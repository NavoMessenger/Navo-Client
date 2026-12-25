import 'package:flutter/foundation.dart';

import 'json_helpers.dart';

enum ChatPeerKind {
  privateChat,
  secret,
  basicGroup,
  supergroup,
  channel,
  unknown,
}

enum PeerUserKind { human, bot, deleted, system, selfUser, unknown }

enum MembershipState {
  creator,
  administrator,
  member,
  restricted,
  left,
  banned,
  unknown,
}

@immutable
class ChatCapabilities {
  const ChatCapabilities({
    this.canInviteUsers = false,
    this.canRestrictMembers = false,
    this.canPromoteMembers = false,
    this.canChangeInfo = false,
    this.canManageChat = false,
    this.canDeleteMessages = false,
    this.canManageAutoDelete = false,
    this.canViewMembers = false,
    this.canLeave = false,
  });

  final bool canInviteUsers;
  final bool canRestrictMembers;
  final bool canPromoteMembers;
  final bool canChangeInfo;
  final bool canManageChat;
  final bool canDeleteMessages;
  final bool canManageAutoDelete;
  final bool canViewMembers;
  final bool canLeave;

  bool get canManageGroup =>
      canManageChat || canChangeInfo || canRestrictMembers || canPromoteMembers;
}

@immutable
class MembershipDetails {
  const MembershipDetails({required this.state, required this.capabilities});

  const MembershipDetails.unknown()
    : state = MembershipState.unknown,
      capabilities = const ChatCapabilities();

  final MembershipState state;
  final ChatCapabilities capabilities;

  bool get isMember => switch (state) {
    MembershipState.creator => capabilities.canLeave,
    MembershipState.administrator || MembershipState.member => true,
    MembershipState.restricted => capabilities.canLeave,
    _ => false,
  };
}

abstract final class PeerDetailsParser {
  static ({bool voice, bool video}) privateCalls(Map<String, dynamic> full) {
    final voice =
        full.boolean('can_be_called') == true &&
        full.boolean('has_private_calls') != true;
    return (
      voice: voice,
      video: voice && full.boolean('supports_video_calls') == true,
    );
  }

  static ChatPeerKind chatKind(Map<String, dynamic>? chat) {
    final type = chat?.obj('type');
    return switch (type?.type) {
      'chatTypePrivate' => ChatPeerKind.privateChat,
      'chatTypeSecret' => ChatPeerKind.secret,
      'chatTypeBasicGroup' => ChatPeerKind.basicGroup,
      'chatTypeSupergroup' =>
        (type?.boolean('is_channel') ?? false)
            ? ChatPeerKind.channel
            : ChatPeerKind.supergroup,
      _ => ChatPeerKind.unknown,
    };
  }

  static PeerUserKind userKind(Map<String, dynamic>? user, {int? meId}) {
    final id = user?.int64('id');
    if (id != null && id == meId) return PeerUserKind.selfUser;
    return switch (user?.obj('type')?.type) {
      'userTypeBot' => PeerUserKind.bot,
      'userTypeDeleted' || 'userTypeUnknown' => PeerUserKind.deleted,
      'userTypeTelegramService' => PeerUserKind.system,
      'userTypeRegular' => PeerUserKind.human,
      _ => PeerUserKind.unknown,
    };
  }

  static String primaryUsername(Map<String, dynamic>? object) {
    final all = allActiveUsernames(object);
    return all.isNotEmpty ? all.first : '';
  }

  static List<String> allActiveUsernames(Map<String, dynamic>? object) {
    final usernames = object?.obj('usernames');
    final active = usernames?.strs('active_usernames') ?? const <String>[];
    final disabled = usernames?.strs('disabled_usernames') ?? const <String>[];
    final seen = {for (final name in disabled) name.trim().toLowerCase()};
    final result = <String>[];
    for (final value in active) {
      final name = value.trim();
      if (name.isNotEmpty && seen.add(name.toLowerCase())) result.add(name);
    }
    if (result.isEmpty && active.isEmpty) {
      final fallback =
          (usernames?.str('editable_username') ?? object?.str('username') ?? '')
              .trim();
      if (fallback.isNotEmpty && !seen.contains(fallback.toLowerCase())) {
        result.add(fallback);
      }
    }
    return result;
  }

  static MembershipDetails membership(
    Map<String, dynamic>? status, {
    bool defaultCanInvite = false,
    bool defaultCanChangeInfo = false,
    bool canGetMembers = true,
  }) {
    final type = status?.type;
    final rights = status?.obj('rights');
    final isCreator = type == 'chatMemberStatusCreator';
    final isAdmin = type == 'chatMemberStatusAdministrator';
    final isMember = type == 'chatMemberStatusMember';
    final isRestricted =
        type == 'chatMemberStatusRestricted' &&
        (status?.boolean('is_member') ?? false);

    final capabilities = ChatCapabilities(
      canInviteUsers: isCreator
          ? true
          : isAdmin
          ? rights?.boolean('can_invite_users') ?? false
          : isRestricted
          ? status?.obj('permissions')?.boolean('can_invite_users') == true
          : isMember && defaultCanInvite,
      canRestrictMembers: isCreator
          ? true
          : rights?.boolean('can_restrict_members') ?? false,
      canPromoteMembers: isCreator
          ? true
          : rights?.boolean('can_promote_members') ?? false,
      canChangeInfo: isCreator
          ? true
          : isAdmin
          ? rights?.boolean('can_change_info') ?? false
          : isRestricted
          ? status?.obj('permissions')?.boolean('can_change_info') == true
          : isMember && defaultCanChangeInfo,
      canManageChat: isCreator
          ? true
          : rights?.boolean('can_manage_chat') ?? false,
      canDeleteMessages: isCreator
          ? true
          : rights?.boolean('can_delete_messages') ?? false,
      canManageAutoDelete: isCreator
          ? true
          : (rights?.boolean('can_delete_messages') ?? false) ||
                (rights?.boolean('can_manage_chat') ?? false),
      canViewMembers:
          canGetMembers && (isCreator || isAdmin || isMember || isRestricted),
      canLeave:
          (isCreator && status?.boolean('is_member') != false) ||
          isAdmin ||
          isMember ||
          isRestricted,
    );

    final state = switch (type) {
      'chatMemberStatusCreator' => MembershipState.creator,
      'chatMemberStatusAdministrator' => MembershipState.administrator,
      'chatMemberStatusMember' => MembershipState.member,
      'chatMemberStatusRestricted' => MembershipState.restricted,
      'chatMemberStatusLeft' => MembershipState.left,
      'chatMemberStatusBanned' => MembershipState.banned,
      _ => MembershipState.unknown,
    };
    return MembershipDetails(state: state, capabilities: capabilities);
  }
}
