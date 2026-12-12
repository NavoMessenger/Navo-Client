import '../tdlib/json_helpers.dart';

class ChatHeaderHistoryActions {
  const ChatHeaderHistoryActions._({
    this.canClearForSelf = false,
    this.canRevoke = false,
    this.canLeave = false,
    this.canExport = false,
  });

  factory ChatHeaderHistoryActions.fromChat(
    Map<String, dynamic> chat, {
    required bool wholeChat,
    required bool sponsored,
    required bool isGroup,
    required bool isMember,
    required bool isSecret,
  }) {
    if (!wholeChat || sponsored) return const ChatHeaderHistoryActions._();
    return ChatHeaderHistoryActions._(
      canClearForSelf: chat.boolean('can_be_deleted_only_for_self') == true,
      canRevoke:
          !isGroup && chat.boolean('can_be_deleted_for_all_users') == true,
      canLeave: isGroup && isMember,
      canExport: !isSecret && chat.boolean('has_protected_content') == false,
    );
  }

  final bool canClearForSelf;
  final bool canRevoke;
  final bool canLeave;
  final bool canExport;

  bool get canClear => canClearForSelf || canRevoke;
  bool get canDelete => canClear && !canLeave;
}
