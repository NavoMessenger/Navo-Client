import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/draft_session_store.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  ChatViewModel model(int id) =>
      ChatViewModel(chatId: id, title: 'chat', markReadOnOpen: false);
  test('remote send clears cached draft and cannot resurrect on reopen', () {
    final first = model(901);
    first.applyRemoteDraftForTesting(
      TDParse.draftMessagePayload(text: 'sent on macOS'),
    );
    expect(first.draft, 'sent on macOS');
    first.applyRemoteDraftForTesting(null);
    expect(first.draft, isEmpty);
    first.mirrorDraftForLeave();
    first.dispose();
    final reopened = model(901);
    reopened.applyRemoteDraftForTesting(null, authoritative: false);
    expect(reopened.draft, isEmpty);
    reopened.dispose();
  });
  test('late old draft after an acknowledged clear cannot resurrect', () {
    final vm = model(909);
    final old = TDParse.draftMessagePayload(text: 'sent text');
    vm.setDraft('sent text');
    vm.clearDraftIfUnchanged('sent text', syncRemote: true);
    vm.applyRemoteDraftForTesting(null);
    vm.applyRemoteDraftForTesting(old);
    expect(vm.draft, isEmpty);
    vm.setDraft('new text');
    vm.applyRemoteDraftForTesting(old);
    expect(vm.draft, 'new text');
    vm.dispose();
  });
  test('opening snapshot retains session text until a live clear arrives', () {
    final first = model(902);
    first.applyRemoteDraftForTesting(
      TDParse.draftMessagePayload(text: 'session'),
    );
    first.dispose();
    final reopened = model(902);
    reopened.applyRemoteDraftForTesting(null, authoritative: false);
    expect(reopened.draft, 'session');
    reopened.applyRemoteDraftForTesting(null);
    expect(reopened.draft, isEmpty);
    reopened.dispose();
  });
  test('remote clear does not erase new typing awaiting debounce', () {
    final vm = model(903);
    vm.applyRemoteDraftForTesting(TDParse.draftMessagePayload(text: 'old'));
    vm.setDraft('new local text');
    vm.applyRemoteDraftForTesting(null);
    expect(vm.draft, 'new local text');
    vm.dispose();
  });

  test(
    'remote change waits for composition and applies after cancellation',
    () async {
      final vm = model(904);
      vm.setComposerComposing(true);
      vm.applyRemoteDraftForTesting(
        TDParse.draftMessagePayload(text: 'remote'),
      );
      expect(vm.draft, isEmpty);
      vm.setComposerComposing(false);
      await Future<void>.delayed(Duration.zero);
      expect(vm.draft, 'remote');
      vm.dispose();
    },
  );
  test('local commit supersedes deferred remote clear', () async {
    final vm = model(905);
    vm.setComposerComposing(true);
    vm.applyRemoteDraftForTesting(null);
    vm.setComposerComposing(false);
    vm.setDraft('中文');
    await Future<void>.delayed(Duration.zero);
    expect(vm.draft, '中文');
    vm.dispose();
  });
  test('deferred draft cannot notify disposed model', () async {
    final vm = model(906);
    vm.setComposerComposing(true);
    vm.applyRemoteDraftForTesting(TDParse.draftMessagePayload(text: 'remote'));
    vm.setComposerComposing(false);
    vm.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  testWidgets(
    'older save acknowledgement cannot unlock a newer local revision',
    (tester) async {
      final writes = <Completer<Map<String, dynamic>>>[];
      final vm = ChatViewModel(
        chatId: 907,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (request, clientId, timeout) {
          final completion = Completer<Map<String, dynamic>>();
          writes.add(completion);
          return completion.future;
        },
      );
      vm.setDraft('first');
      await tester.pump(const Duration(milliseconds: 751));
      vm.setDraft('second');
      await tester.pump(const Duration(milliseconds: 751));
      expect(writes, hasLength(1));
      writes.first.complete({'@type': 'ok'});
      await tester.pump();
      expect(writes, hasLength(2));
      vm.applyRemoteDraftForTesting(null);
      expect(vm.draft, 'second');
      writes.last.complete({'@type': 'ok'});
      await tester.pump();
      expect(vm.draft, 'second');
      vm.applyRemoteDraftForTesting(null);
      expect(vm.draft, isEmpty);
      vm.dispose();
    },
  );

  testWidgets(
    'send-time clear is committed after an in-flight non-empty draft',
    (tester) async {
      final requests = <Map<String, dynamic>>[];
      final writes = <Completer<Map<String, dynamic>>>[];
      final vm = ChatViewModel(
        chatId: 908,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (request, clientId, timeout) {
          requests.add(Map<String, dynamic>.from(request));
          final completion = Completer<Map<String, dynamic>>();
          writes.add(completion);
          return completion.future;
        },
      );
      addTearDown(vm.dispose);

      vm.setDraft('send me');
      await tester.pump(const Duration(milliseconds: 751));
      expect(writes, hasLength(1));
      expect(requests.single['draft_message'], isNotNull);

      vm.clearDraftIfUnchanged('send me');
      await tester.pump();
      expect(writes, hasLength(1));

      writes.first.complete({'@type': 'ok'});
      await tester.pump();
      expect(writes, hasLength(2));
      expect(requests.last['@type'], 'setChatDraftMessage');
      expect(requests.last['draft_message'], isNull);

      writes.last.complete({'@type': 'ok'});
      await tester.pump();
      expect(vm.draft, isEmpty);
    },
  );

  testWidgets(
    'authoritative remote clear wins after the same draft write completes',
    (tester) async {
      final requests = <Map<String, dynamic>>[];
      final writes = <Completer<Map<String, dynamic>>>[];
      final vm = ChatViewModel(
        chatId: 910,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (request, clientId, timeout) {
          requests.add(Map<String, dynamic>.from(request));
          final completion = Completer<Map<String, dynamic>>();
          writes.add(completion);
          return completion.future;
        },
      );
      addTearDown(vm.dispose);
      final remote = TDParse.draftMessagePayload(
        text: 'shared draft',
        dateSeconds: 100,
      );
      vm.applyRemoteDraftForTesting(remote);
      vm.setDraft('shared draft');
      await tester.pump(const Duration(milliseconds: 751));
      expect(writes, hasLength(1));

      vm.applyRemoteDraftForTesting(null);
      expect(vm.draft, 'shared draft');
      writes.single.complete({'@type': 'ok'});
      await tester.pump();

      expect(vm.draft, isEmpty);
      expect(writes, hasLength(2));
      expect(requests.last['draft_message'], isNull);
      writes.last.complete({'@type': 'ok'});
      await tester.pump();
    },
  );

  testWidgets('new local text supersedes a deferred remote clear', (
    tester,
  ) async {
    final writes = <Completer<Map<String, dynamic>>>[];
    final vm = ChatViewModel(
      chatId: 911,
      title: 'chat',
      markReadOnOpen: false,
      conversationQuery: (request, clientId, timeout) {
        final completion = Completer<Map<String, dynamic>>();
        writes.add(completion);
        return completion.future;
      },
    );
    addTearDown(vm.dispose);
    vm.applyRemoteDraftForTesting(
      TDParse.draftMessagePayload(text: 'old', dateSeconds: 100),
    );
    vm.setDraft('new local text');
    await tester.pump(const Duration(milliseconds: 751));
    vm.applyRemoteDraftForTesting(null);
    expect(vm.draft, 'new local text');

    writes.single.complete({'@type': 'ok'});
    await tester.pump();
    expect(vm.draft, 'new local text');
  });

  test('draft remote write queue continues after a failed mutation', () async {
    final queue = DraftRemoteWriteQueue();
    final events = <String>[];
    final first = queue.enqueue<void>(() async {
      events.add('first');
      throw StateError('failed');
    });
    final second = queue.enqueue<void>(() async {
      events.add('second');
    });

    await expectLater(first, throwsStateError);
    await second;
    expect(events, ['first', 'second']);
  });

  test('overlapping chat views share one draft write order', () async {
    final coordinator = DraftRemoteWriteCoordinator();
    const scope = (
      clientId: 7,
      chatId: 42,
      messageThreadId: 0,
      directMessages: false,
    );
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final events = <String>[];
    final first = coordinator.enqueue<void>(scope, () async {
      events.add('old-view-save');
      firstStarted.complete();
      await releaseFirst.future;
    });
    await firstStarted.future;
    final clear = coordinator.enqueue<void>(scope, () async {
      events.add('new-view-clear');
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['old-view-save']);
    releaseFirst.complete();
    await Future.wait([first, clear]);
    expect(events, ['old-view-save', 'new-view-clear']);
  });

  testWidgets('clear retries after a view is disposed', (tester) async {
    final coordinator = DraftRemoteWriteCoordinator();
    const scope = (
      clientId: 31,
      chatId: 91,
      messageThreadId: 7,
      directMessages: false,
    );
    final store = DraftSessionStore.forScope(31, 'forum');
    final revision = store.markSent(91, 7);
    var attempts = 0;
    final clear = coordinator.clearWithRetry(
      scope,
      () async {
        attempts++;
        if (attempts == 1) throw StateError('offline');
      },
      () => store.revision(91, 7) == revision,
      initialDelay: const Duration(milliseconds: 1),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    await clear;
    expect(attempts, 2);
  });

  testWidgets('new typing cancels a pending clear retry', (tester) async {
    final coordinator = DraftRemoteWriteCoordinator();
    const scope = (
      clientId: 32,
      chatId: 91,
      messageThreadId: 7,
      directMessages: true,
    );
    final store = DraftSessionStore.forScope(32, 'direct');
    final revision = store.markSent(91, 7);
    var attempts = 0;
    final clear = coordinator.clearWithRetry(
      scope,
      () async {
        attempts++;
        throw StateError('offline');
      },
      () => store.revision(91, 7) == revision,
      initialDelay: const Duration(milliseconds: 1),
    );
    await tester.pump();
    store.put(91, 7, text: 'new draft');
    await tester.pump(const Duration(milliseconds: 2));
    await clear;
    expect(attempts, 1);
  });

  testWidgets('forum and direct-message clears target their own topics', (
    tester,
  ) async {
    for (final (forum, direct) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      final requests = <Map<String, dynamic>>[];
      final vm = ChatViewModel(
        chatId: direct
            ? 921
            : forum
            ? 922
            : 920,
        title: 'topic',
        markReadOnOpen: false,
        messageThreadId: 77,
        directMessagesTopic: direct,
        conversationQuery: (request, clientId, timeout) async {
          requests.add(Map<String, dynamic>.from(request));
          return {'@type': 'ok'};
        },
      );
      vm.isForum = forum;
      vm.setDraft('caption');
      await tester.pump(const Duration(milliseconds: 751));
      vm.clearDraftIfUnchanged('caption');
      await tester.pump();
      final clear = requests.last;
      expect(clear['@type'], 'setChatDraftMessage');
      expect(
        clear['chat_id'],
        direct
            ? 921
            : forum
            ? 922
            : 920,
      );
      expect(clear['draft_message'], isNull);
      expect(clear['topic_id'], {
        '@type': direct
            ? 'messageTopicDirectMessages'
            : forum
            ? 'messageTopicForum'
            : 'messageTopicThread',
        direct
                ? 'direct_messages_chat_topic_id'
                : forum
                ? 'forum_topic_id'
                : 'message_thread_id':
            77,
      });
      vm.dispose();
    }
  });
}
