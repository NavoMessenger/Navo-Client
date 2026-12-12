import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_unread_cache.dart';

const mainList = {'@type': 'chatListMain'};
const archiveList = {'@type': 'chatListArchive'};
Map<String, dynamic> folder(int id) => {
  '@type': 'chatListFolder',
  'chat_folder_id': id,
};
Map<String, dynamic> unread(
  Map<String, dynamic> list,
  int count, {
  bool messages = false,
  int client = 10,
}) => {
  '@type': messages ? 'updateUnreadMessageCount' : 'updateUnreadChatCount',
  '@client_id': client,
  'chat_list': list,
  'unread_count': count + 100,
  'unread_unmuted_count': count,
};

void main() {
  test(
    'main, archive, overlapping folders and accounts retain independent totals',
    () {
      final cache = TdUnreadCache();
      cache.ingest(10, unread(mainList, 4));
      cache.ingest(10, unread(archiveList, 2));
      cache.ingest(10, unread(folder(1), 3));
      cache.ingest(10, unread(folder(2), 3));
      cache.ingest(20, unread(folder(1), 9));
      expect(cache.counts(10, mainList).chatCount, 4);
      expect(cache.counts(10, archiveList).chatCount, 2);
      expect(cache.counts(10, folder(1)).chatCount, 3);
      expect(cache.counts(10, folder(2)).chatCount, 3);
      expect(cache.counts(20, folder(1)).chatCount, 9);
    },
  );

  test('duplicates and read/mute/move aggregates replace rather than add', () {
    final cache = TdUnreadCache();
    for (final count in [5, 5, 4, 0, 2]) {
      cache.ingest(10, unread(folder(1), count));
      expect(cache.counts(10, folder(1)).chatCount, count);
    }
    cache.ingest(10, unread(folder(1), 30, messages: true));
    expect(cache.counts(10, folder(1)).chatCount, 2);
    expect(cache.counts(10, folder(1)).messageCount, 30);
    cache.ingest(10, unread(folder(1), -1));
    expect(cache.counts(10, folder(1)).chatCount, 0);
  });

  test(
    'live totals including unchanged values beat older snapshot per field',
    () {
      final cache = TdUnreadCache();
      cache.ingest(10, unread(mainList, 5));
      final checkpoint = cache.revision;
      cache.ingest(10, unread(mainList, 5));
      cache.ingest(10, unread(folder(1), 7));
      cache.ingest(10, unread(mainList, 9), checkpoint: checkpoint);
      cache.ingest(
        10,
        unread(mainList, 12, messages: true),
        checkpoint: checkpoint,
      );
      cache.ingest(10, unread(folder(1), 1), checkpoint: checkpoint);
      expect(cache.counts(10, mainList).chatCount, 5);
      expect(cache.counts(10, mainList).messageCount, 12);
      expect(cache.counts(10, folder(1)).chatCount, 7);
    },
  );

  test('manual unread chats are already included in the TDLib chat total', () {
    final cache = TdUnreadCache();
    cache.ingest(10, {
      ...unread(mainList, 4),
      'marked_as_unread_count': 2,
      'marked_as_unread_unmuted_count': 1,
    });
    expect(cache.counts(10, mainList).chatCount, 4);
  });

  test('deleted folders and closed clients cannot restore stale totals', () {
    final cache = TdUnreadCache();
    cache.ingest(10, unread(folder(1), 4));
    cache.ingest(10, unread(folder(2), 8));
    final generation = cache.generation(10);
    cache.retainFolders(10, {2});
    expect(cache.generation(10), greaterThan(generation));
    cache.ingest(10, unread(folder(1), 9));
    expect(cache.counts(10, folder(1)).chatCount, 0);
    expect(cache.counts(10, folder(2)).chatCount, 8);
    cache.removeClient(10);
    expect(cache.counts(10, folder(2)).chatCount, 0);
  });

  test(
    'snapshot refresh is single flight and cannot overwrite live events',
    () async {
      final result = Completer<Map<String, dynamic>>();
      var calls = 0;
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (request, id) {
          expect(request['@type'], 'getCurrentState');
          expect(id, 10);
          calls++;
          return result.future;
        },
      );
      final first = client.refreshUnreadCounts();
      final second = client.refreshUnreadCounts();
      expect(identical(first, second), isTrue);
      client.applyUpdateForTesting(unread(folder(1), 6));
      result.complete({
        '@type': 'updates',
        'updates': [unread(folder(1), 3), unread(mainList, 7)],
      });
      await first;
      expect(calls, 1);
      expect(client.unreadCountsForList(folder(1)).chatCount, 6);
      expect(client.unreadCountsForActiveSlot().chatCount, 7);
    },
  );

  test(
    'account switch during snapshot preserves the initiating account',
    () async {
      final result = Completer<Map<String, dynamic>>();
      final client = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (_, _) => result.future,
      );
      final pending = client.refreshUnreadCounts();
      client.activateForTesting(1);
      client.applyUpdateForTesting(unread(mainList, 9, client: 20));
      result.complete({
        'updates': [unread(mainList, 4)],
      });
      await pending;
      expect(client.unreadCountsForActiveSlot().chatCount, 9);
      expect(client.unreadCountsForSlot(0).chatCount, 4);
    },
  );

  test(
    'offline refresh keeps counts and the next refresh can recover',
    () async {
      var fail = true;
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          if (fail) throw StateError('offline');
          return {
            'updates': [unread(mainList, 2)],
          };
        },
      );
      client.applyUpdateForTesting(unread(mainList, 5));
      await client.refreshUnreadCounts();
      expect(client.unreadCountsForActiveSlot().chatCount, 5);
      fail = false;
      await client.refreshUnreadCounts();
      expect(client.unreadCountsForActiveSlot().chatCount, 2);
    },
  );
}
