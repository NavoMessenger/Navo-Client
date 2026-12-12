import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/conversation_session_controller.dart';

void main() {
  const scope = ConversationScope(accountId: 'account', clientId: 1, chatId: 7);

  test('late target completion cannot commit after a newer command', () async {
    final session = ConversationSessionController()..changeScope(scope);
    final pending = Completer<ConversationLoadResult>();
    final loaded = <int>{2};
    late bool Function() stillCurrent;
    session.dataSource = ConversationSessionDataSource(
      rowForMessage: (id) => loaded.contains(id) ? id : null,
      loadMessage: (id, current) {
        stillCurrent = current;
        return pending.future;
      },
      loadLatest: (_) async => ConversationLoadResult.ready,
      needsLatestWindow: () => false,
      latestCommitted: () {},
    );
    final old = session.requestMessage(1);
    expect(session.phase, ConversationPhase.waitingData);
    final current = session.requestMessage(2);
    expect(stillCurrent(), isFalse);
    pending.complete(ConversationLoadResult.ready);
    expect(await old, isFalse);
    expect(session.command!.rowId, 2);
    session.commitLayout(
      ViewportExposure(
        version: session.version,
        rows: const [ConversationAnchor(2, 0)],
        messageIds: const [2],
        atLatest: false,
        atOldest: false,
      ),
      landed: true,
    );
    expect(await current, isTrue);
    session.dispose();
  });

  test('failed latest request preserves a readable history anchor', () async {
    final session = ConversationSessionController()..changeScope(scope);
    final opening = session.dispatch(ConversationIntent.message, rowId: 5);
    session.commitLayout(
      ViewportExposure(
        version: session.version,
        rows: const [ConversationAnchor(5, 24)],
        messageIds: const [5],
        atLatest: false,
        atOldest: false,
      ),
      landed: true,
    );
    expect(await opening, isTrue);
    session.dataSource = ConversationSessionDataSource(
      rowForMessage: (id) => id,
      loadMessage: (_, _) async => ConversationLoadResult.ready,
      loadLatest: (_) async => ConversationLoadResult.transientFailure,
      needsLatestWindow: () => true,
      latestCommitted: () => fail('must not commit failed latest window'),
    );
    expect(await session.requestLatest(), isFalse);
    expect(session.hasReadableContent, isTrue);
    expect(session.followingLatest, isFalse);
    expect(session.exposure!.rows.single.offset, 24);
    expect(session.failedCommand!.intent, ConversationIntent.latest);
    session.dispose();
  });

  test(
    'scope cancellation and user scroll reject hidden old exposure',
    () async {
      final session = ConversationSessionController()..changeScope(scope);
      final opening = session.dispatch(
        ConversationIntent.message,
        rowId: 5,
        awaitingData: true,
      );
      final old = ViewportExposure(
        version: session.version,
        rows: const [ConversationAnchor(5, 0)],
        messageIds: const [5],
        atLatest: true,
        atOldest: false,
      );
      session.changeScope(
        const ConversationScope(accountId: 'other', clientId: 2, chatId: 7),
      );
      expect(await opening, isFalse);
      session.commitLayout(old, landed: true);
      expect(session.visible.value, isNull);
      expect(session.hasReadableContent, isFalse);
      session.dispose();
    },
  );
}
