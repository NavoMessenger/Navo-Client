import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  testWidgets('channel verification changes update only its visible row', (
    tester,
  ) async {
    final store = TelegramEntityStore.shared;
    store.clearSlot(0);
    final model = ChatListViewModel();
    final row = ChatSummary(
      id: -1001,
      title: 'Channel',
      lastMessage: '',
      lastMessageId: 1,
      date: 1,
      unreadCount: 0,
      order: 1,
      isMuted: false,
      kind: ChatKind.channel,
    );
    model.seedSummaryForTesting(row);
    store.putForSlot(0, TelegramEntityType.chat, -1001, {
      'id': -1001,
      'title': 'Channel',
      'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1},
    });
    var structuralNotifications = 0;
    model.structuralGeneration.addListener(() => structuralNotifications++);
    store.putForSlot(0, TelegramEntityType.supergroup, 1, {
      'id': 1,
      'is_verified': true,
      'is_forum': false,
    });
    await tester.pump();
    expect(row.isVerified, isTrue);
    store.putForSlot(0, TelegramEntityType.supergroup, 1, {
      'id': 1,
      'is_verified': false,
      'is_forum': false,
    });
    await tester.pump();
    expect(row.isVerified, isFalse);
    expect(structuralNotifications, 0);
    expect(model.chatVersion(row.id), 2);
    model.dispose();
    store.clearSlot(0);
  });

  testWidgets('background account entity cannot change active chat badges', (
    tester,
  ) async {
    final store = TelegramEntityStore.shared;
    final client = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (_, _) async => {},
    );
    final model = ChatListViewModel(client: client);
    final row = ChatSummary(
      id: 1,
      title: 'Alice',
      lastMessage: '',
      lastMessageId: 1,
      date: 1,
      unreadCount: 0,
      order: 1,
      isMuted: false,
      peerUserId: 7,
    );
    model.seedSummaryForTesting(row);
    store.putForSlot(1, TelegramEntityType.user, 7, {
      'id': 7,
      'is_premium': true,
    });
    await tester.pump();
    expect(row.peerIsPremium, isFalse);
    model.dispose();
    store.clearSlot(1);
  });
}
