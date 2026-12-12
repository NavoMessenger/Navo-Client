import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/snapshot_retention.dart';
import 'package:navo/tdlib/td_read_cache.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  test(
    'entity byte eviction follows recency and releases matching read ownership',
    () {
      final reads = TdReadCache();
      final value = <String, dynamic>{
        'id': 1,
        'first_name': List.filled(200, 'x').join(),
      };
      final limit = snapshotRetentionBytes(value) * 2;
      final store = TelegramEntityStore.forTesting(
        activeSlot: () => 0,
        query: (_) async => {},
        maximumBytes: limit,
        onEvict: (slot, type, id) => reads.evictEntity(10, type.name, id),
      );
      for (var id = 1; id <= 3; id++) {
        final user = {...value, 'id': id};
        reads.ingest(10, {'@type': 'updateUser', 'user': user});
        if (id == 3) store.cached(TelegramEntityType.user, 1);
        store.put(TelegramEntityType.user, id, user);
      }
      expect(store.entryCount, 2);
      expect(store.estimatedRetainedBytes, lessThanOrEqualTo(limit));
      expect(store.cached(TelegramEntityType.user, 1), isNotNull);
      expect(reads.cached(10, {'@type': 'getUser', 'user_id': 2}), isNull);
      store.clearSlot(0);
      expect(store.estimatedRetainedBytes, 0);
      expect(reads.debugSnapshot['estimatedBytes'], 0);
    },
  );

  test(
    'snapshot weight accounts for nested payloads and bounds malformed graphs',
    () {
      final tiny = snapshotRetentionBytes({'id': 1});
      expect(
        snapshotRetentionBytes({
          'items': List.filled(100, {'id': 1}),
        }),
        greaterThan(tiny),
      );
      final cyclic = <String, dynamic>{};
      cyclic['self'] = cyclic;
      expect(
        snapshotRetentionBytes(cyclic),
        greaterThan(SnapshotRetention.bytes),
      );
    },
  );

  test(
    'byte admission evicts a cold heavy payload without evicting the latest small one',
    () {
      final cache = TdReadCache(maximumBytes: 3000);
      cache.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 1, 'first_name': List.filled(2000, 'x').join()},
      });
      cache.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 2, 'first_name': 'warm'},
      });
      expect(cache.cached(10, {'@type': 'getUser', 'user_id': 1}), isNull);
      expect(
        cache.cached(10, {'@type': 'getUser', 'user_id': 2})!['first_name'],
        'warm',
      );
      expect(cache.debugSnapshot['estimatedBytes'], lessThanOrEqualTo(3000));
      cache.clearClient(10);
      expect(cache.debugSnapshot['estimatedBytes'], 0);
    },
  );

  test(
    'eviction waits for a pending snapshot to merge newer live fields',
    () async {
      final cache = TdReadCache(maximumEntries: 2);
      final reply = Completer<Map<String, dynamic>>();
      final request = {'@type': 'getUser', 'user_id': 1};
      final pending = cache.read(10, request, () => reply.future);
      cache.ingest(10, {
        '@type': 'updateUserStatus',
        'user_id': 1,
        'status': {'@type': 'userStatusOnline'},
      });
      cache.evictEntity(10, 'user', 1);
      for (var id = 2; id <= 10; id++) {
        cache.ingest(10, {
          '@type': 'updateUser',
          'user': {'id': id},
        });
      }
      reply.complete({
        'id': 1,
        'first_name': 'fresh',
        'status': {'@type': 'userStatusOffline'},
      });
      expect((await pending)['status'], {'@type': 'userStatusOnline'});
      expect(cache.cached(10, request), isNull);
      expect(cache.debugSnapshot['deferredEvictions'], 0);
      expect(cache.debugSnapshot['entries'], lessThanOrEqualTo(2));
    },
  );

  test(
    'getMe alias protects live fields and cannot keep an invisible full snapshot',
    () async {
      final cache = TdReadCache(maximumEntries: 2);
      final reply = Completer<Map<String, dynamic>>();
      final pending = cache.read(10, {'@type': 'getMe'}, () => reply.future);
      cache.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 1, 'first_name': 'new'},
      });
      cache.evictEntity(10, 'user', 1);
      reply.complete({'id': 1, 'first_name': 'old'});
      expect((await pending)['first_name'], 'new');
      expect(cache.cached(10, {'@type': 'getMe'}), isNull);
      expect(cache.debugSnapshot['entries'], 0);
      expect(cache.debugSnapshot['estimatedBytes'], 0);
    },
  );

  test('entity eviction is account scoped', () {
    final cache = TdReadCache();
    for (final client in [10, 11]) {
      cache.ingest(client, {
        '@type': 'updateUser',
        'user': {'id': 1},
      });
    }
    cache.evictEntity(10, 'user', 1);
    expect(cache.cached(10, {'@type': 'getUser', 'user_id': 1}), isNull);
    expect(cache.cached(11, {'@type': 'getUser', 'user_id': 1}), isNotNull);
  });
}
