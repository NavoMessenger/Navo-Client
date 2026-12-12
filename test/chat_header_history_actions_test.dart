import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_header_history_actions.dart';

void main() {
  ChatHeaderHistoryActions actions(
    Map<String, dynamic> chat, {
    bool wholeChat = true,
    bool sponsored = false,
    bool group = false,
    bool member = false,
    bool secret = false,
  }) => ChatHeaderHistoryActions.fromChat(
    chat,
    wholeChat: wholeChat,
    sponsored: sponsored,
    isGroup: group,
    isMember: member,
    isSecret: secret,
  );

  const privateChat = {
    'has_protected_content': false,
    'can_be_deleted_only_for_self': true,
    'can_be_deleted_for_all_users': true,
  };

  test('private chat offers clear, delete, export and optional revoke', () {
    final result = actions(privateChat);
    expect(result.canClearForSelf, isTrue);
    expect(result.canRevoke, isTrue);
    expect(result.canDelete, isTrue);
    expect(result.canLeave, isFalse);
    expect(result.canExport, isTrue);
  });

  test('joined protected channel only offers leave in the history section', () {
    final result = actions(
      {'has_protected_content': true, 'can_be_deleted_for_all_users': true},
      group: true,
      member: true,
    );
    expect(result.canLeave, isTrue);
    expect(result.canClear, isFalse);
    expect(result.canDelete, isFalse);
    expect(result.canExport, isFalse);
  });

  test('topic and sponsored views suppress whole-chat history operations', () {
    for (final result in [
      actions(privateChat, wholeChat: false),
      actions(privateChat, sponsored: true, group: true, member: true),
    ]) {
      expect(result.canClear, isFalse);
      expect(result.canDelete, isFalse);
      expect(result.canLeave, isFalse);
      expect(result.canExport, isFalse);
    }
  });

  test('secret chat history remains unavailable for export', () {
    expect(actions(privateChat, secret: true).canExport, isFalse);
  });
}
