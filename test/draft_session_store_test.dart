import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/draft_session_store.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('account and topic kinds isolate drafts and sent tombstones', () {
    final a = DraftSessionStore.forScope(101, 'forum');
    final b = DraftSessionStore.forScope(102, 'forum');
    final comments = DraftSessionStore.forScope(101, 'comments');
    a.put(1, 8, text: 'topic A');
    a.put(1, 9, text: 'topic B');
    b.put(1, 8, text: 'other account');
    comments.put(1, 8, text: 'discussion');
    a.markSent(1, 8);
    expect(a.get(1, 9)?.text, 'topic B');
    expect(b.get(1, 8)?.text, 'other account');
    expect(comments.get(1, 8)?.text, 'discussion');
    expect(b.shouldRejectRemoteNonEmpty(1, 8), isFalse);
    expect(a.shouldRejectRemoteNonEmpty(1, 8), isTrue);
  });

  setUp(() {
    DraftSessionStore.shared.clear(1, 0);
    DraftSessionStore.shared.clear(2, 0);
    DraftSessionStore.shared.clear(1, 99);
  });

  test('session store round-trips chat draft', () {
    DraftSessionStore.shared.put(1, 0, text: 'hello');
    final entry = DraftSessionStore.shared.get(1, 0);
    expect(entry?.text, 'hello');
    expect(entry?.isEmpty, isFalse);
  });

  test('empty text clears session entry', () {
    DraftSessionStore.shared.put(1, 0, text: 'x');
    DraftSessionStore.shared.put(1, 0, text: '  ');
    expect(DraftSessionStore.shared.get(1, 0), isNull);
  });

  test('reply-only draft stays in session', () {
    DraftSessionStore.shared.put(
      1,
      0,
      text: '',
      replyMessageId: 42,
      replySender: 'Alice',
      replyPreview: 'original',
    );
    final entry = DraftSessionStore.shared.get(1, 0);
    expect(entry, isNotNull);
    expect(entry!.hasReply, isTrue);
    expect(entry.replyMessageId, 42);
    expect(entry.replySender, 'Alice');
  });

  test('reply plus text round-trips', () {
    DraftSessionStore.shared.put(
      1,
      0,
      text: '@Alice hi',
      replyMessageId: 7,
      replySender: 'Alice',
      replyPreview: 'hello world',
      mentions: const [DraftSessionMention(text: '@Alice', userId: 9)],
    );
    final entry = DraftSessionStore.shared.get(1, 0)!;
    expect(entry.text, '@Alice hi');
    expect(entry.replyMessageId, 7);
    expect(entry.mentions.single.userId, 9);
  });

  test('threads are isolated', () {
    DraftSessionStore.shared.put(1, 0, text: 'main');
    DraftSessionStore.shared.put(1, 99, text: 'topic');
    expect(DraftSessionStore.shared.get(1, 0)?.text, 'main');
    expect(DraftSessionStore.shared.get(1, 99)?.text, 'topic');
  });

  test('sent draft tombstone rejects stale remote content', () {
    DraftSessionStore.shared.put(1, 0, text: 'already sent');
    DraftSessionStore.shared.markSent(1, 0);

    expect(DraftSessionStore.shared.get(1, 0), isNull);
    expect(DraftSessionStore.shared.shouldRejectRemoteNonEmpty(1, 0), isTrue);

    DraftSessionStore.shared.acknowledgeRemoteClear(1, 0);
    expect(DraftSessionStore.shared.shouldRejectRemoteNonEmpty(1, 0), isTrue);
  });

  test('new local typing supersedes a sent draft tombstone', () {
    DraftSessionStore.shared.markSent(1, 0);
    DraftSessionStore.shared.put(1, 0, text: 'new draft');

    expect(DraftSessionStore.shared.shouldRejectRemoteNonEmpty(1, 0), isFalse);
    expect(DraftSessionStore.shared.get(1, 0)?.text, 'new draft');
  });

  test('a distinct remote draft is allowed during the stale-update window', () {
    DraftSessionStore.shared.put(2, 0, text: 'sent text');
    DraftSessionStore.shared.markSent(2, 0);
    expect(
      DraftSessionStore.shared.shouldRejectRemoteNonEmpty(
        2,
        0,
        text: 'sent text',
      ),
      isTrue,
    );
    expect(
      DraftSessionStore.shared.shouldRejectRemoteNonEmpty(
        2,
        0,
        text: 'new text from another device',
      ),
      isFalse,
    );
  });

  test('server date keeps old drafts blocked and admits a newer draft', () {
    final store = DraftSessionStore.forScope(103, 'chat');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    store.put(3, 0, text: 'sent', serverDate: now - 10);
    store.markSent(3, 0);

    expect(
      store.shouldRejectRemoteNonEmpty(
        3,
        0,
        text: 'sent',
        remoteDate: now - 60,
      ),
      isTrue,
    );
    expect(
      store.shouldRejectRemoteNonEmpty(
        3,
        0,
        text: 'new remote draft',
        remoteDate: now + 2,
      ),
      isFalse,
    );
  });

  test('draftComposerText never returns list ellipsis', () {
    final replyOnly = {
      '@type': 'draftMessage',
      'reply_to': {'@type': 'inputMessageReplyToMessage', 'message_id': 7},
      'content': {
        '@type': 'draftMessageContentText',
        'text': {'@type': 'formattedText', 'text': ''},
      },
    };
    expect(TDParse.draftComposerText(replyOnly), '');
    expect(TDParse.draftText(replyOnly), '…');
  });
}
