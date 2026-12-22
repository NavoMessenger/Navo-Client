import '../tdlib/json_helpers.dart';

/// Effective TDLib permissions for each independently restricted message type.
class ChatSendPermissions {
  const ChatSendPermissions({
    required this.basicMessages,
    required this.audios,
    required this.documents,
    required this.photos,
    required this.videos,
    required this.videoNotes,
    required this.voiceNotes,
    required this.polls,
    required this.otherMessages,
    required this.linkPreviews,
  });

  const ChatSendPermissions.all()
    : basicMessages = true,
      audios = true,
      documents = true,
      photos = true,
      videos = true,
      videoNotes = true,
      voiceNotes = true,
      polls = true,
      otherMessages = true,
      linkPreviews = true;

  const ChatSendPermissions.none()
    : basicMessages = false,
      audios = false,
      documents = false,
      photos = false,
      videos = false,
      videoNotes = false,
      voiceNotes = false,
      polls = false,
      otherMessages = false,
      linkPreviews = false;

  factory ChatSendPermissions.fromTd(
    Map<String, dynamic>? value, {
    ChatSendPermissions fallback = const ChatSendPermissions.all(),
  }) {
    if (value == null) return fallback;
    return ChatSendPermissions(
      basicMessages:
          value.boolean('can_send_basic_messages') ?? fallback.basicMessages,
      audios: value.boolean('can_send_audios') ?? fallback.audios,
      documents: value.boolean('can_send_documents') ?? fallback.documents,
      photos: value.boolean('can_send_photos') ?? fallback.photos,
      videos: value.boolean('can_send_videos') ?? fallback.videos,
      videoNotes: value.boolean('can_send_video_notes') ?? fallback.videoNotes,
      voiceNotes: value.boolean('can_send_voice_notes') ?? fallback.voiceNotes,
      polls: value.boolean('can_send_polls') ?? fallback.polls,
      otherMessages:
          value.boolean('can_send_other_messages') ?? fallback.otherMessages,
      linkPreviews:
          value.boolean('can_add_link_previews') ?? fallback.linkPreviews,
    );
  }

  final bool basicMessages;
  final bool audios;
  final bool documents;
  final bool photos;
  final bool videos;
  final bool videoNotes;
  final bool voiceNotes;
  final bool polls;
  final bool otherMessages;
  final bool linkPreviews;

  bool get any =>
      basicMessages ||
      audios ||
      documents ||
      photos ||
      videos ||
      videoNotes ||
      voiceNotes ||
      polls ||
      otherMessages;

  /// Maps TDLib message content to the permission that controls sending a
  /// copy of that content. Unknown sendable content is treated as "other".
  bool allowsContentType(String? contentType) {
    return switch (contentType) {
      'messageText' => basicMessages,
      'messageAnimatedEmoji' => basicMessages,
      'messageContact' => basicMessages,
      'messageGiveaway' => basicMessages,
      'messageGiveawayWinners' => basicMessages,
      'messageInvoice' => basicMessages,
      'messageLocation' || 'messageLiveLocation' => basicMessages,
      'messageVenue' => basicMessages,
      'messageAudio' => audios,
      'messageDocument' => documents,
      'messageStory' => photos && videos,
      'messagePhoto' => photos,
      'messageVideo' => videos,
      'messageVideoNote' => videoNotes,
      'messageVoiceNote' => voiceNotes,
      'messagePoll' => polls,
      'messageChecklist' => polls,
      _ => otherMessages,
    };
  }
}

/// A boost exempts ordinary members from group defaults only. It does not
/// override an individual restriction, allow posting as a channel or waive fees.
class GroupBoostAccess {
  const GroupBoostAccess({this.applied = 0, this.required = 0});
  factory GroupBoostAccess.fromFull(TdObject full) => GroupBoostAccess(
    applied: (full.integer('my_boost_count') ?? 0).clamp(0, 0x7fffffff),
    required: full.integer('unrestrict_boost_count') ?? 0,
  );
  final int applied;
  final int required;
  bool get enabled => required >= 1 && required <= 8;
  bool get unlocked => enabled && applied >= required;
  int get missing => enabled && !unlocked ? required - applied : 0;

  bool offersUnlock(ChatSendPermissions p, {required bool slowMode}) =>
      missing > 0 &&
      (slowMode ||
          !p.basicMessages ||
          !p.audios ||
          !p.documents ||
          !p.photos ||
          !p.videos ||
          !p.videoNotes ||
          !p.voiceNotes ||
          !p.polls ||
          !p.otherMessages ||
          !p.linkPreviews);

  static bool eligible(TdObject group) =>
      group.obj('status')?.type == 'chatMemberStatusMember' &&
      group['is_channel'] != true &&
      group['is_direct_messages_group'] != true &&
      group['is_broadcast_group'] != true;

  static Future<bool> exempts(
    TdObject group,
    Future<TdObject> Function(TdObject) query, {
    bool allowPaid = false,
  }) async {
    final id = group.int64('id');
    if (id == null || id <= 0 || !eligible(group)) return false;
    final full = await query({
      '@type': 'getSupergroupFullInfo',
      'supergroup_id': id,
    });
    return (allowPaid ||
            (full.int64('outgoing_paid_message_star_count') ?? 0) == 0) &&
        GroupBoostAccess.fromFull(full).unlocked;
  }
}

/// For send surfaces without a Stars confirmation flow. Re-query even for
/// existing conversations because the recipient may have changed their price.
Future<bool> canSendFreePrivateMessage(
  TdObject chat,
  Future<TdObject> Function(TdObject) query,
) async {
  final type = chat.obj('type');
  final id = type?.int64('user_id');
  if (chat.type != 'chat' ||
      type?.type != 'chatTypePrivate' ||
      id == null ||
      id <= 0 ||
      chat.int64('id') != id ||
      chat.obj('permissions')?['can_send_basic_messages'] == false ||
      (chat.int64('outgoing_paid_message_star_count') ?? 0) > 0)
    return false;
  final result = await query({
    '@type': 'canSendMessageToUser',
    'user_id': id,
    'only_local': false,
  });
  return result.type == 'canSendMessageToUserResultOk';
}
