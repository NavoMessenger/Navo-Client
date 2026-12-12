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
      'messageLocation' => basicMessages,
      'messageVenue' => basicMessages,
      'messageAudio' => audios,
      'messageDocument' => documents,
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
