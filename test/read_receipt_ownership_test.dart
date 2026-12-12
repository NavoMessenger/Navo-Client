import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';

void main() {
  final store = ChatStateStore.shared;
  setUp(store.resetForTesting);
  tearDown(store.resetForTesting);

  test('receipt can rebase each field independently across settlements', () {
    store.seedChat({
      'id': 41,
      'unread_count': 2,
      'unread_mention_count': 2,
    }, accountSlot: 0);
    final receipt = store.applyOptimistic(
      41,
      ChatStatePatch({'unread_count': 0, 'unread_mention_count': 0}),
      accountSlot: 0,
    );
    final rebased = store.rebaseOptimisticField(receipt, 'unread_count', 1)!;
    expect(
      store.rebaseOptimisticField(receipt, 'unread_mention_count', 1),
      isNotNull,
    );
    expect(store.rebaseOptimisticField(rebased, 'unread_count', 2), isNotNull);
    expect(store.state(41, accountSlot: 0)!.unreadCount, 2);
    expect(store.state(41, accountSlot: 0)!.unreadMentionCount, 1);
  });

  test('late receipt cannot replace a newer field update', () {
    store.seedChat({'id': 41, 'unread_count': 2}, accountSlot: 0);
    final receipt = store.applyOptimistic(
      41,
      ChatStatePatch({'unread_count': 0}),
      accountSlot: 0,
    );
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 41,
      'last_read_inbox_message_id': 30,
      'unread_count': 1,
    }, accountSlot: 0);
    expect(store.rebaseOptimisticField(receipt, 'unread_count', 2), isNull);
    expect(store.state(41, accountSlot: 0)!.unreadCount, 1);
  });

  test('late receipt cannot replace a reset account slot', () {
    store.seedChat({'id': 41, 'unread_count': 2}, accountSlot: 0);
    final receipt = store.applyOptimistic(
      41,
      ChatStatePatch({'unread_count': 0}),
      accountSlot: 0,
    );
    store.clearSlot(0);
    store.seedChat({'id': 41, 'unread_count': 7}, accountSlot: 0);
    expect(store.rebaseOptimisticField(receipt, 'unread_count', 2), isNull);
    expect(store.state(41, accountSlot: 0)!.unreadCount, 7);
  });
}
