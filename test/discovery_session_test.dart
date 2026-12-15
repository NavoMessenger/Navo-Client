import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/conversation_history_repository.dart';
import 'package:navo/moments/discovery/discovery.dart';
import 'package:navo/moments/discovery/rank.dart';
import 'package:navo/moments/discovery/rule.dart';
import 'package:navo/moments/discovery/store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:sqlite3/sqlite3.dart';

Json msg(int id, {String text = 'test', int sender = 8}) => {
  '@type': 'message',
  'id': id,
  'chat_id': -10,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': sender},
  'date': 1000 + id,
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DiscoverySession s;
  late DiscoveryStore store;
  late ChatSummary source;
  late DiscoveryRule r;
  late bool current;
  late List<Json> calls;
  late Future<Json> Function(Json) answer;
  setUp(() {
    current = true;
    calls = [];
    store = DiscoveryStore(sqlite3.openInMemory(), '1');
    r = DiscoveryRule(id: 'rule:a', title: 'test', created: 1);
    store.put(r.id, r.data);
    source = ChatSummary(
      id: -10,
      title: 'muted',
      lastMessage: '',
      lastMessageId: 500,
      date: 0,
      unreadCount: 500,
      order: 0,
      isMuted: true,
      kind: ChatKind.group,
    );
    answer = (request) async => {
      'messages': [msg(500, text: 'other'), msg(498), msg(490, text: 'old')],
    };
    Future<Json> read(Json request) async {
      calls.add(request);
      return answer(request);
    }

    s =
        DiscoverySession(
            0,
            1,
            store,
            () => current,
            () {},
            read: read,
            repository: ConversationHistoryRepository(
              query: (request, client, timeout) => read(request),
            ),
          )
          ..filtersReady = true
          ..active = [r];
    s.sources[source.id] = source;
  });
  tearDown(() => s.close());

  test(
    'muted group catch-up reads history only, same message produces one durable reminder',
    () async {
      store.set('alert:rule:a', 1);
      store.saveBatch(-10, [], {}, through: 490);
      for (var i = 0; i < 2; i++) {
        await s.catchUp(source, [r], s.revision, null);
      }
      expect(store.hits().single.id, 498);
      expect(store.checked(-10), 500);
      expect(store.db.select('SELECT * FROM alerts'), hasLength(1));
      expect(calls.map((c) => c['@type']), ['getChatHistory']);
      expect(source.unreadCount, 500);
      expect(source.isMuted, isTrue);
    },
  );
  test(
    'a gap and interrupted page never advance checked and a retry resumes',
    () async {
      store.saveBatch(-10, [], {}, through: 490);
      store.noteLatest(-10, 500);
      // This source was already indexed before the gap. A newly created rule
      // would also preview the older matching row at the previous boundary.
      store.set('indexed:rule:a:-10', 1);
      var fails = true;
      answer = (request) async {
        if (request['from_message_id'] == 0) {
          return {
            'messages': [msg(500), msg(499)],
          };
        }
        if (fails) throw StateError('offline');
        return {
          'messages': [msg(498), msg(490)],
        };
      };
      await expectLater(s.catchUp(source, [r], 0, null), throwsStateError);
      expect(store.checked(-10), 490);
      fails = false;
      await s.catchUp(source, [r], 0, null);
      expect(store.checked(-10), 500);
      expect(store.hits().map((h) => h.id), [500, 499, 498]);
    },
  );
  test(
    'deletion wins over delayed history and releases newest cursor',
    () async {
      store.saveBatch(-10, [], {}, through: 490);
      store.noteLatest(-10, 500);
      final page = Completer<Json>();
      answer = (_) => page.future;
      final checking = s.catchUp(source, [r], 0, null);
      s.update({
        '@type': 'updateDeleteMessages',
        'chat_id': -10,
        'message_ids': [500],
      });
      page.complete({
        'messages': [msg(500), msg(490)],
      });
      await checking;
      expect(store.latest(-10), 490);
      expect(store.hits(), isEmpty);
    },
  );
  test(
    'blocked, secret media, protected and disappearing messages excluded',
    () async {
      s.blockedSenders.add(8);
      expect(s.sample(-10, msg(498)), isNull);
      for (final field in [
        {'has_protected_content': true},
        {'can_be_saved': false},
        {
          'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
        },
        {'is_content_secret': true},
      ]) {
        expect(s.sample(-10, {...msg(1, sender: 9), ...field}), isNull);
      }
      expect(s.sample(-10, msg(499, sender: 9)), isNotNull);
    },
  );
  test(
    'first offline catch-up spans short pages back to rule activation',
    () async {
      store.set('since:rule:a', 1497000);
      store.set('alert:rule:a', 1);
      answer = (request) async => {
        'messages': request['from_message_id'] == 0
            ? [msg(500)]
            : [msg(498), msg(496, text: 'older')],
      };
      await s.catchUp(source, [r], 0, null);
      expect(store.checked(-10), 500);
      expect(store.hits().map((h) => h.id), [500, 498]);
      expect(store.db.select('SELECT * FROM alerts'), hasLength(2));
    },
  );
  test(
    'topic learning crosses sources but stays local and respects blocks',
    () {
      final message = TDParse.message(msg(498, text: '夜景摄影 lightroom'))!;
      Map<String, int> weights() => {
        for (final row in store.db.select(
          "SELECT * FROM local WHERE k LIKE 'topic:%'",
        ))
          row['k'] as String: row['v'] as int,
      };
      s.blockedSenders.add(8);
      s.dwell(-10, 498, message: message, feed: false);
      s.dwell(123, 498, message: message, feed: false);
      expect(weights(), isEmpty);
      s.blockedSenders.clear();
      s.dwell(-10, 498, message: message, feed: false);
      final learned = weights();
      expect(sharedInterest('摄影教程', learned), greaterThan(0));
      expect(sharedInterest('Lightroom tips', learned), greaterThan(0));
      expect(sharedInterest('landscapes', learned), 0);
      expect(store.get('seen:-10:498'), 0);
      s.dwell(-10, 498, message: message, feed: false);
      expect(weights(), learned);
      s.dwell(-10, 498, message: message, feed: false, action: true);
      expect(
        sharedInterest('摄影', weights()),
        greaterThan(sharedInterest('摄影', learned)),
      );
      expect(store.exportFile(), isNot(contains('topic:')));
      s.resetInterest();
      expect(weights(), isEmpty);
    },
  );
  test('no late write after switching accounts', () async {
    final future = s.index(-10, [msg(498)], [r], 0, null, through: 500);
    current = false;
    expect(await future, isFalse);
    expect(store.hits(), isEmpty);
    expect(store.checked(-10), 0);
  });
  test(
    'pause keeps episodes but no longer overrides normal video position',
    () async {
      final series = DiscoveryRule(
        id: 'series:a',
        title: 'test',
        created: 1,
        sources: {-10},
      );
      s.active = [series];
      await s.index(-10, [msg(498)], [series], 0, null);
      expect(s.tracks(-10, 498), isTrue);
      s.progress(-10, 498, 10000, 50000);
      s.active = [];
      s.progress(-10, 498, 30000, 50000);
      expect(s.tracks(-10, 498), isFalse);
      expect(s.playback(-10, 498)?['position'], 10000);
    },
  );
  test(
    'remote pauses preserve hits, changing the term schedules a rescan',
    () async {
      store.db.execute("UPDATE items SET op=NULL,version=1");
      store.set('indexed:rule:a:-10', 1);
      await s.index(-10, [msg(498)], [r], 0, null);
      void merge(int version, Json data) => store.apply(store.request(), {
        'epoch': 1,
        'cursor': version,
        'records': [
          {'id': r.id, 'version': version, 'data': data, 'deleted': false},
        ],
        'results': [],
      });
      merge(2, {...r.data, 'paused': true});
      expect(store.hits(), hasLength(1));
      merge(3, {...r.data, 'title': 'other'});
      expect(store.hits(), isEmpty);
      expect(store.get('indexed:rule:a:-10'), 0);
    },
  );
  test('nonmember and channel DMs fail closed', () async {
    for (final dm in [true, false]) {
      answer = (q) async => q['@type'] == 'getChat'
          ? {
              'id': -10,
              'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 8},
            }
          : {
              'status': {
                '@type': dm ? 'chatMemberStatusMember' : 'chatMemberStatusLeft',
              },
              'is_direct_messages_group': dm,
            };
      expect(await s.verify(-10), isNull);
      expect(s.sources, isEmpty);
    }
  });
}
