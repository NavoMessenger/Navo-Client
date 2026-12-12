import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  group('resolveChatInitialOpenMode', () {
    ChatInitialOpenMode resolve({
      int unread = 0,
      bool latest = false,
      bool thread = false,
      bool threadScopedUnread = false,
      int? target,
    }) => resolveChatInitialOpenMode(
      openAtLatest: latest,
      isThread: thread,
      useThreadUnreadState: threadScopedUnread,
      unreadCount: unread,
      initialMessageId: target,
    );

    test('no unread and 1–5 unread open at latest', () {
      expect(resolve(), ChatInitialOpenMode.latest);
      expect(resolve(unread: 1), ChatInitialOpenMode.latest);
      expect(resolve(unread: 5), ChatInitialOpenMode.latest);
    });

    test('six or more unread open at the unread boundary', () {
      expect(resolve(unread: 6), ChatInitialOpenMode.unreadBoundary);
      expect(resolve(unread: 22), ChatInitialOpenMode.unreadBoundary);
      expect(resolve(unread: 100), ChatInitialOpenMode.unreadBoundary);
    });

    test('settings, threads and explicit targets take precedence', () {
      expect(resolve(unread: 100, latest: true), ChatInitialOpenMode.latest);
      expect(resolve(unread: 100, thread: true), ChatInitialOpenMode.latest);
      expect(
        resolve(unread: 100, target: 123),
        ChatInitialOpenMode.messageTarget,
      );
    });

    test('forum and channel-DM topics use only their own unread snapshot', () {
      expect(
        resolve(thread: true, threadScopedUnread: true),
        ChatInitialOpenMode.latest,
      );
      expect(
        resolve(unread: 1, thread: true, threadScopedUnread: true),
        ChatInitialOpenMode.unreadBoundary,
      );
      expect(
        resolve(
          unread: 100,
          latest: true,
          thread: true,
          threadScopedUnread: true,
        ),
        ChatInitialOpenMode.latest,
      );
    });
  });
}
