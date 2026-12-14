import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  late TelegramEntityStore store;
  late int slot;
  late List<Completer<Map<String, dynamic>>> responses;
  setUp(() {
    slot = 0;
    responses = [];
    store = TelegramEntityStore.forTesting(
      activeSlot: () => slot,
      query: (_) {
        final response = Completer<Map<String, dynamic>>();
        responses.add(response);
        return response.future;
      },
    );
  });
  tearDown(() => store.dispose());

  void group(int count, {int account = 0}) => store.applyUpdateForTesting({
    '@type': 'updateSupergroup',
    'supergroup': {'id': 1, 'member_count': count},
  }, accountSlot: account);

  test(
    'chat checkpoints survive live changes, null fields and stale responses',
    () async {
      const chat = TelegramEntityType.chat;
      store.put(chat, 44, {'id': 44, 'unread_count': 5, 'theme': 'day'});
      final checkpoint = store.chatCheckpoint(44);
      final read = store.getChat(44, force: true);
      final patch = <String, dynamic>{
        'id': 44,
        'unread_count': 5,
        'theme': null,
        'last_message': {'id': 8},
      };
      store.put(chat, 44, patch);
      final revision = store.revision(chat, 44);
      final weight = store.estimatedRetainedBytes;
      store.put(chat, 44, patch);
      expect(store.revision(chat, 44), revision);
      expect(store.estimatedRetainedBytes, weight);
      final incoming = <String, dynamic>{
        'id': 44,
        'unread_count': 2,
        'theme': 'old',
        'last_message': {'id': 4},
      };
      final merged = store.mergeChatResponse(44, incoming, checkpoint);
      expect(merged, {...patch, 'unread_count': 2});
      responses.single.complete(incoming);
      expect(await read, merged);
      store.clearSlot(0);
      expect(store.chatCheckpoint(44), isEmpty);
      expect(store.revision(chat, 44), 0);
      expect(store.estimatedRetainedBytes, 0);
    },
  );

  test('base/full info share latest known count and allow decreases', () async {
    group(100);
    final pending = store.getSupergroupFullInfo(1);
    group(120);
    responses.single.complete({'member_count': 100, 'description': 'bio'});
    await pending;
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 120);
    group(119);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 119);
    group(0);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 119);
  });

  test('full info can provide and update count when base count is unknown', () {
    group(0);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), isNull);
    store.applyUpdateForTesting({
      '@type': 'updateSupergroupFullInfo',
      'supergroup_id': 1,
      'supergroup_full_info': {'member_count': 5000},
    }, accountSlot: 0);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 5000);
    store.applyUpdateForTesting({
      '@type': 'updateSupergroupFullInfo',
      'supergroup_id': 1,
      'supergroup_full_info': {'member_count': 4998},
    }, accountSlot: 0);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 4998);
  });

  test(
    'complete basic group list is fallback, newer total takes precedence',
    () async {
      final pending = store.getBasicGroupFullInfo(2);
      store.applyUpdateForTesting({
        '@type': 'updateBasicGroup',
        'basic_group': {'id': 2, 'member_count': 8},
      }, accountSlot: 0);
      responses.single.complete({
        'members': [{}, {}, {}],
      });
      await pending;
      expect(store.memberCount(TelegramEntityType.basicGroup, 2), 8);
    },
  );

  test('new live entity wins over late query', () async {
    final pending = store.getSupergroup(1);
    store.applyUpdateForTesting({
      '@type': 'updateSupergroup',
      'supergroup': {
        'id': 1,
        'member_count': 12,
        'usernames': {'editable_username': 'new'},
      },
    }, accountSlot: 0);
    responses.single.complete({
      'id': 1,
      'member_count': 10,
      'usernames': {'editable_username': 'old'},
    });
    final result = await pending;
    expect(result['member_count'], 12);
    expect(result['usernames'], {'editable_username': 'new'});
  });

  test(
    'status patch survives full user response without losing name',
    () async {
      final pending = store.getUser(7);
      store.applyUpdateForTesting({
        '@type': 'updateUserStatus',
        'user_id': 7,
        'status': {'@type': 'userStatusOnline'},
      }, accountSlot: 0);
      responses.single.complete({
        'id': 7,
        'first_name': 'Alice',
        'status': {'@type': 'userStatusOffline'},
      });
      final user = await pending;
      expect(user['first_name'], 'Alice');
      expect(user['status'], {'@type': 'userStatusOnline'});
      expect(user.containsKey('navo_partial'), isFalse);
    },
  );

  test(
    'status-only cache still requests complete user and caches online count',
    () async {
      store.applyUpdateForTesting({
        '@type': 'updateUserStatus',
        'user_id': 7,
        'status': {'@type': 'userStatusOnline'},
      }, accountSlot: 0);
      final pending = store.getUser(7);
      expect(responses, hasLength(1));
      responses.single.complete({'id': 7, 'first_name': 'Alice'});
      await pending;
      store.applyUpdateForTesting({
        '@type': 'updateChatOnlineMemberCount',
        'chat_id': 8,
        'online_member_count': 15,
      }, accountSlot: 0);
      expect(store.onlineMemberCount(8), 15);
    },
  );

  test(
    'full-info refresh shares the in-flight request and keeps live bio',
    () async {
      store.put(TelegramEntityType.supergroupFullInfo, 1, {
        'member_count': 10,
        'description': 'old',
      });
      final first = store.getSupergroupFullInfo(1, force: true);
      final second = store.getSupergroupFullInfo(1, force: true);
      expect(responses, hasLength(1));
      store.applyUpdateForTesting({
        '@type': 'updateSupergroupFullInfo',
        'supergroup_id': 1,
        'supergroup_full_info': {'member_count': 11, 'description': 'new'},
      }, accountSlot: 0);
      responses.single.complete({'member_count': 10, 'description': 'old'});
      expect((await first)['description'], 'new');
      expect((await second)['member_count'], 11);
    },
  );

  test('account switch and clear invalidate late results', () async {
    final pending = store.getSupergroup(1);
    group(80, account: 1);
    slot = 1;
    responses.single.complete({'id': 1, 'member_count': 10});
    await pending;
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 80);
    slot = 0;
    expect(store.memberCount(TelegramEntityType.supergroup, 1), 10);
    final full = store.getSupergroupFullInfo(1);
    store.clearSlot(0);
    responses.last.complete({'member_count': 999});
    await full;
    expect(store.cached(TelegramEntityType.supergroupFullInfo, 1), isNull);
    expect(store.memberCount(TelegramEntityType.supergroup, 1), isNull);
  });

  test(
    'queries single flight and scope notifications by account and entity',
    () async {
      final changes = <TelegramEntityChange>[];
      final sub = store.changes.listen(changes.add);
      final a = store.getUser(1);
      final b = store.getUser(1);
      expect(responses, hasLength(1));
      responses.single.complete({'id': 1, 'first_name': 'Alice'});
      await Future.wait([a, b]);
      await Future<void>.delayed(Duration.zero);
      expect(changes, hasLength(1));
      expect(changes.single.accountSlot, 0);
      final revision = store.revision(TelegramEntityType.user, 1);
      group(2);
      expect(store.revision(TelegramEntityType.user, 1), revision);
      store.applyUpdateForTesting({
        '@type': 'updateUserStatus',
        'user_id': 1,
        'status': {'@type': 'userStatusOnline'},
      }, accountSlot: 0);
      await Future<void>.delayed(Duration.zero);
      expect(store.updateForChange(changes.last)?['@type'], 'updateUserStatus');
      await sub.cancel();
    },
  );
}
