import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

ChatSummary summary({
  required String title,
  required String message,
  required int messageId,
  int unread = 0,
  bool muted = false,
  String draft = '',
}) => ChatSummary(
  id: 42,
  title: title,
  lastMessage: message,
  lastMessageId: messageId,
  date: messageId,
  unreadCount: unread,
  order: 1,
  isMuted: muted,
  draftText: draft,
);

void main() {
  test('field projection preserves unrelated list metadata', () {
    final target = summary(
      title: 'Original title',
      message: 'Rendered preview',
      messageId: 99,
      unread: 4,
      muted: true,
      draft: 'local draft',
    );
    final source = summary(
      title: 'Default title from a partial object',
      message: '',
      messageId: 0,
      unread: 1,
    );

    TDParse.applyChatSummaryFields(target, source, {'unread_count'});

    expect(target.unreadCount, 1);
    expect(target.title, 'Original title');
    expect(target.lastMessage, 'Rendered preview');
    expect(target.lastMessageId, 99);
    expect(target.isMuted, isTrue);
    expect(target.draftText, 'local draft');
  });

  test(
    'latest message and draft changes update their complete projections',
    () {
      final target = summary(
        title: 'chat',
        message: 'old',
        messageId: 1,
        draft: 'old draft',
      );
      final source = summary(
        title: 'chat',
        message: 'new message',
        messageId: 2,
        draft: 'new draft',
      );

      TDParse.applyChatSummaryFields(target, source, {
        'last_message',
        'draft_message',
      });

      expect(target.lastMessage, 'new message');
      expect(target.lastMessageId, 2);
      expect(target.draftText, 'new draft');
    },
  );
}
