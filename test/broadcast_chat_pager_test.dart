import 'dart:async';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_chat_pager.dart';
import 'package:navo/broadcast/broadcast_gateway.dart';
import 'package:navo/broadcast/broadcast_models.dart';

void main() {
  test(
    '1000 chats load in pages, reuse metadata, and never exceed four reads',
    () async {
      var active = 0, maximum = 0, chatReads = 0, userReads = 0;
      Future<Map<String, dynamic>> query(Map<String, dynamic> r) async {
        active++;
        maximum = max(maximum, active);
        await Future<void>.delayed(Duration.zero);
        try {
          return switch (r['@type']) {
            'getMe' => {'id': 42},
            'getChats' => {
              'chat_ids': List.generate(
                min(1000, r['limit'] as int),
                (i) => 100 + i,
              ),
            },
            'getChat' => () {
              chatReads++;
              return {
                'id': r['chat_id'],
                'title': 'Peer',
                'type': {'@type': 'chatTypePrivate', 'user_id': r['chat_id']},
              };
            }(),
            'getUser' => () {
              userReads++;
              return {
                'type': {'@type': 'userTypeRegular'},
              };
            }(),
            _ => throw StateError('unexpected'),
          };
        } finally {
          active--;
        }
      }

      final pager = BroadcastChatPager(
        query: query,
        kind: BroadcastKind.private,
      );
      addTearDown(pager.dispose);
      await pager.load();
      expect(pager.rows.length, 100);
      expect(chatReads, 100);
      expect(userReads, 100);
      expect(maximum, lessThanOrEqualTo(4));
      await pager.load(more: true);
      expect(pager.rows.length, 200);
      expect(chatReads, 200);
      expect(userReads, 200);
      expect(maximum, lessThanOrEqualTo(4));
      await pager.load();
      expect(chatReads, 200);
      expect(userReads, 200);
    },
  );
  test(
    'old folder response cannot replace the newest selection list',
    () async {
      final old = Completer<Map<String, dynamic>>();
      final pager = BroadcastChatPager(
        kind: BroadcastKind.channel,
        query: (r) async {
          if (r['@type'] == 'getMe') return {'id': 42};
          if (r['@type'] == 'getChats') {
            if ((r['chat_list'] as Map)['chat_folder_id'] == 1) {
              return old.future;
            }
            return {
              'chat_ids': [2],
            };
          }
          if (r['@type'] == 'loadChats') {
            throw BroadcastError('done', code: 404);
          }
          return {
            'id': 2,
            'title': 'New folder',
            'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
          };
        },
      );
      addTearDown(pager.dispose);
      final first = pager.load(folderId: 1);
      await Future<void>.delayed(Duration.zero);
      await pager.load(folderId: 2);
      old.complete({
        'chat_ids': [1],
      });
      await first;
      expect(pager.rows.single['title'], 'New folder');
      expect(pager.folder, 2);
      expect(pager.loading, false);
    },
  );
  test('account changes discard pending results', () async {
    var current = true;
    final ids = Completer<Map<String, dynamic>>();
    final pager = BroadcastChatPager(
      kind: BroadcastKind.private,
      isCurrent: () => current,
      query: (r) async => r['@type'] == 'getMe' ? {'id': 42} : ids.future,
    );
    addTearDown(pager.dispose);
    final load = pager.load();
    await Future<void>.delayed(Duration.zero);
    current = false;
    ids.complete({
      'chat_ids': [1],
    });
    await load;
    expect(pager.rows, isEmpty);
  });
  test('unverified forum metadata remains explicitly marked', () async {
    final pager = BroadcastChatPager(
      kind: BroadcastKind.group,
      query: (r) async {
        return switch (r['@type']) {
          'getMe' => {'id': 42},
          'getChats' => {
            'chat_ids': [1],
          },
          'getChat' => {
            'id': 1,
            'type': {
              '@type': 'chatTypeSupergroup',
              'supergroup_id': 1,
              'is_channel': false,
            },
          },
          'getSupergroup' => throw BroadcastError('unavailable', code: 500),
          'loadChats' => throw BroadcastError('done', code: 404),
          _ => throw StateError('unexpected'),
        };
      },
    );
    addTearDown(pager.dispose);
    await pager.load();
    expect(pager.rows.single['broadcast_metadata_error'], true);
    pager.rememberForum(1, true);
    await pager.load();
    expect(pager.rows.single['broadcast_metadata_error'], isNull);
    expect(pager.rows.single['broadcast_is_forum'], true);
  });
  for (final kind in BroadcastKind.values) {
    test(
      'main, archive and custom folders respect ${kind.name} destinations',
      () async {
        final chats = <int, Map<String, dynamic>>{
          10: {
            'id': 10,
            'type': {'@type': 'chatTypePrivate', 'user_id': 10},
          },
          11: {
            'id': 11,
            'type': {'@type': 'chatTypePrivate', 'user_id': 11},
          },
          12: {
            'id': 12,
            'type': {'@type': 'chatTypePrivate', 'user_id': 12},
          },
          42: {
            'id': 42,
            'type': {'@type': 'chatTypePrivate', 'user_id': 42},
          },
          13: {
            'id': 13,
            'type': {'@type': 'chatTypeSecret', 'user_id': 13},
          },
          -20: {
            'id': -20,
            'type': {'@type': 'chatTypeBasicGroup'},
          },
          -21: {
            'id': -21,
            'type': {
              '@type': 'chatTypeSupergroup',
              'supergroup_id': 21,
              'is_channel': false,
            },
          },
          -30: {
            'id': -30,
            'type': {
              '@type': 'chatTypeSupergroup',
              'supergroup_id': 30,
              'is_channel': true,
            },
          },
        };
        final pager = BroadcastChatPager(
          kind: kind,
          query: (r) async {
            switch (r['@type']) {
              case 'getMe':
                return {'id': 42};
              case 'getChats':
                final list = r['chat_list'] as Map;
                final ids = list['@type'] == 'chatListArchive'
                    ? [10, -20]
                    : switch (list['chat_folder_id']) {
                        1 => [10],
                        2 => [-20, -21],
                        3 => [-30],
                        4 => [11, 12, 42, 13],
                        _ => chats.keys.toList(),
                      };
                return {'chat_ids': ids};
              case 'loadChats':
                throw BroadcastError('done', code: 404);
              case 'getChat':
                return chats[r['chat_id']]!;
              case 'getUser':
                return {
                  'type': {
                    '@type': r['user_id'] == 11
                        ? 'userTypeBot'
                        : r['user_id'] == 12
                        ? 'userTypeDeleted'
                        : 'userTypeRegular',
                  },
                };
              case 'getSupergroup':
                return {'is_forum': r['supergroup_id'] == 21};
              default:
                throw StateError('Unexpected request');
            }
          },
        );
        addTearDown(pager.dispose);
        List<int> ids() => pager.rows.map((r) => r['id'] as int).toList();
        await pager.load();
        expect(ids(), switch (kind) {
          BroadcastKind.private => [10],
          BroadcastKind.group => [-20, -21],
          BroadcastKind.channel => [-30],
        });
        await pager.load(folderId: -1);
        expect(ids(), switch (kind) {
          BroadcastKind.private => [10],
          BroadcastKind.group => [-20],
          BroadcastKind.channel => <int>[],
        });
        for (final folder in [1, 2, 3, 4]) {
          await pager.load(folderId: folder);
          expect(pager.failure, isEmpty);
          expect(
            ids(),
            folder == 1 && kind == BroadcastKind.private
                ? [10]
                : folder == 2 && kind == BroadcastKind.group
                ? [-20, -21]
                : folder == 3 && kind == BroadcastKind.channel
                ? [-30]
                : <int>[],
          );
        }
      },
    );
  }
}
