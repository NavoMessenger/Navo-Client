import 'json_helpers.dart';

class ChatFolderFacts {
  const ChatFolderFacts({
    required this.isPrivate,
    required this.isContact,
    required this.isBot,
    required this.isGroup,
    required this.isChannel,
    required this.isMuted,
    required this.isRead,
    required this.isArchived,
  });

  final bool isPrivate;
  final bool isContact;
  final bool isBot;
  final bool isGroup;
  final bool isChannel;
  final bool isMuted;
  final bool isRead;
  final bool isArchived;
}

bool matchesChatFolderRules(
  Map<String, dynamic> folder,
  ChatFolderFacts facts,
) {
  if ((folder.boolean('exclude_muted') ?? false) && facts.isMuted) return false;
  if ((folder.boolean('exclude_read') ?? false) && facts.isRead) return false;
  if ((folder.boolean('exclude_archived') ?? false) && facts.isArchived) {
    return false;
  }
  if (facts.isBot && (folder.boolean('include_bots') ?? false)) return true;
  if (facts.isGroup && (folder.boolean('include_groups') ?? false)) return true;
  if (facts.isChannel && (folder.boolean('include_channels') ?? false)) {
    return true;
  }
  if (facts.isPrivate && !facts.isBot) {
    if (facts.isContact && (folder.boolean('include_contacts') ?? false)) {
      return true;
    }
    if (!facts.isContact && (folder.boolean('include_non_contacts') ?? false)) {
      return true;
    }
  }
  return false;
}
