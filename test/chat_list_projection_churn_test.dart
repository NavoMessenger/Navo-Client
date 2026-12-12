import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/thermal_work_metrics.dart';
import 'package:navo/chats/chat_list_perf.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  testWidgets(
    'rank bursts coalesce at the next frame and dispose cancels work',
    (tester) async {
      final store = ChatStateStore.shared..resetForTesting();
      store.seedChat({
        '@type': 'chat',
        'id': 2,
        'title': '2',
        'positions': [
          {
            'list': {'@type': 'chatListMain'},
            'order': 8,
          },
        ],
      }, accountSlot: 0);
      final model = ChatListViewModel();
      for (var id = 1; id <= 2; id++) {
        model.seedSummaryForTesting(
          ChatSummary(
            id: id,
            title: '$id',
            lastMessage: '',
            order: 10 - id,
            lastMessageId: id,
            date: 1,
            unreadCount: 0,
            isMuted: false,
          ),
        );
      }
      model.publishProjectionForTesting();
      ThermalWorkMetrics.shared.drain();
      for (var order = 20; order < 70; order++) {
        store.applyUpdateForTesting({
          '@type': 'updateChatPosition',
          'chat_id': 2,
          'position': {
            'list': {'@type': 'chatListMain'},
            'order': order,
          },
        }, accountSlot: 0);
      }
      await tester.idle();
      expect(model.chats.map((chat) => chat.id), [1, 2]);
      await tester.pump(const Duration(milliseconds: 8));
      expect(model.chats.map((chat) => chat.id), [2, 1]);
      expect(
        ThermalWorkMetrics.shared.drain()['work_chatListResorts_delta'],
        1,
      );
      store.applyUpdateForTesting({
        '@type': 'updateChatPosition',
        'chat_id': 2,
        'position': {
          'list': {'@type': 'chatListMain'},
          'order': 100,
        },
      }, accountSlot: 0);
      await tester.idle();
      model.dispose();
      store.resetForTesting();
      await tester.pump(const Duration(milliseconds: 8));
      expect(
        ThermalWorkMetrics.shared.drain()['work_chatListResorts_delta'],
        0,
      );
    },
  );

  testWidgets(
    'failed short-list hydration does not create an idle refresh loop',
    (tester) async {
      ChatListPerf.reset();
      final model = ChatListViewModel();
      model.seedSummaryForTesting(
        ChatSummary(
          id: 100,
          title: 'idle',
          lastMessage: '',
          order: 1,
          lastMessageId: 1,
          date: 1,
          unreadCount: 0,
          isMuted: false,
        ),
      );
      model.publishProjectionForTesting();
      ThermalWorkMetrics.shared.drain();
      var notifications = 0;
      model.addListener(() => notifications++);
      await tester.pump(const Duration(minutes: 1));
      final work = ThermalWorkMetrics.shared.drain();
      expect(work['work_chatListResorts_delta'], lessThanOrEqualTo(2));
      expect(work['work_chatListNotifications_delta'], 0);
      expect(notifications, 0);
      await tester.pump(const Duration(minutes: 1));
      expect(
        ThermalWorkMetrics.shared.drain()['work_chatListResorts_delta'],
        0,
      );
      final loads = ChatListPerf.interactiveLoads;
      model.loadMoreIfNeeded();
      await tester.pump(const Duration(seconds: 1));
      expect(
        ChatListPerf.interactiveLoads,
        loads + 1,
        reason: 'explicit viewport demand can retry a failed read',
      );
      await tester.pump(const Duration(minutes: 1));
      expect(
        ThermalWorkMetrics.shared.drain()['work_chatListResorts_delta'],
        lessThanOrEqualTo(1),
      );
      await tester.pump(const Duration(minutes: 1));
      expect(
        ThermalWorkMetrics.shared.drain()['work_chatListResorts_delta'],
        0,
      );
      model.dispose();
    },
  );

  test('order updates only rebuild rows when rendered content changes', () {
    final model = ChatListViewModel();
    final a = ChatSummary(
      id: 1,
      title: 'a',
      lastMessage: 'one',
      order: 200,
      lastMessageId: 1,
      date: 1,
      unreadCount: 0,
      isMuted: false,
    );
    final b = ChatSummary(
      id: 2,
      title: 'b',
      lastMessage: 'two',
      order: 100,
      lastMessageId: 2,
      date: 1,
      unreadCount: 0,
      isMuted: false,
    );
    model.seedSummaryForTesting(a);
    model.seedSummaryForTesting(b);
    model.publishProjectionForTesting();
    final aVersion = model.chatVersion(1);
    final bVersion = model.chatVersion(2);
    final folders = model.folderPresentationGeneration.value;
    final structure = model.structuralGeneration.value;
    model.mutateSummaryForTesting(1, (chat) => chat.order = 201);
    model.publishProjectionForTesting();
    expect(model.structuralGeneration.value, structure);
    expect(model.chatVersion(1), aVersion);
    model.mutateSummaryForTesting(2, (chat) => chat.order = 300);
    model.publishProjectionForTesting();
    expect(model.chats.map((c) => c.id), [2, 1]);
    expect(model.structuralGeneration.value, structure + 1);
    expect(model.chatVersion(1), aVersion);
    expect(model.chatVersion(2), bVersion);
    expect(model.folderPresentationGeneration.value, folders);
    model.mutateSummaryForTesting(2, (chat) {
      chat.lastMessage = 'new message';
      chat.unreadCount = 3;
    });
    model.publishProjectionForTesting();
    expect(model.chatVersion(2), bVersion + 1);
    expect(model.chatVersion(1), aVersion);
    model.dispose();
  });

  test('projection grows only by explicit viewport demand', () {
    var limit = extendChatListProjectionLimit(
      current: 0,
      requested: 36,
      maximum: 10000,
    );
    expect(limit, 36);
    limit = extendChatListProjectionLimit(
      current: limit,
      requested: 100,
      maximum: 10000,
    );
    expect(limit, 136);
    expect(
      extendChatListProjectionLimit(
        current: 9990,
        requested: 100,
        maximum: 10000,
      ),
      10000,
    );
  });

  test('one row update does not fingerprint the full loaded list', () {
    final model = ChatListViewModel();
    for (var id = 1; id <= 1000; id++) {
      model.seedSummaryForTesting(
        ChatSummary(
          id: id,
          title: 'chat $id',
          lastMessage: 'message',
          order: 2000 - id,
          lastMessageId: id,
          date: 1,
          unreadCount: 0,
          isMuted: false,
        ),
      );
    }
    model.publishProjectionForTesting();
    ChatListPerf.rowFingerprintComputations = 0;

    model.mutateSummaryForTesting(500, (chat) {
      chat.lastMessage = 'changed';
      chat.unreadCount = 1;
    });
    model.publishProjectionForTesting();

    expect(ChatListPerf.rowFingerprintComputations, lessThanOrEqualTo(2));
    expect(model.lastChangedChatIds, {500});
    model.dispose();
  });
}
