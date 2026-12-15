import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/moments/discovery/rank.dart';
import 'package:navo/moments/discovery/rule.dart';
import 'package:navo/moments/discovery/store.dart';
import 'package:sqlite3/sqlite3.dart';

DiscoveryRule _rule(int n, {bool series = false}) => DiscoveryRule(
  id: '${series ? 'series' : 'rule'}:$n',
  title: 'Show $n',
  created: n,
  sources: series ? const {-10} : const {},
);

Candidate _candidate(
  int chat,
  int id, {
  bool seen = false,
  bool series = false,
  bool followed = false,
  int views = 0,
}) => (
  chat: chat,
  id: id,
  date: 1000,
  views: views,
  interest: 0,
  seen: seen,
  followed: followed,
  series: series,
);

Json _progress(int position, {int rewind = 0, int updated = 1}) => {
  'position': position,
  'duration': 100,
  'watched': position == 100,
  'updated': updated,
  'rewind': rewind,
};

Json _record(String id, int version, Json? data) => {
  'id': id,
  'version': version,
  'deleted': data == null,
  'data': data ?? <String, dynamic>{},
};

Json _reply({
  int epoch = 1,
  int cursor = 0,
  List<Json> records = const [],
  List<Json> results = const [],
  bool reset = false,
}) => {
  'epoch': epoch,
  'cursor': cursor,
  'records': records,
  'results': results,
  'reset': reset,
  'more': false,
};

Json _singleChange(Json request) => (request['changes'] as List).single as Json;

void main() {
  group('Discovery rules', () {
    test('free and Plus cap radar and series independently', () {
      final rules = [
        for (var i = 1; i <= 31; i++) _rule(i),
        for (var i = 1; i <= 101; i++) _rule(i, series: true),
      ];
      for (final plus in [false, true]) {
        final active = entitled(rules, plus, {});
        expect(active.where((r) => !r.series), hasLength(plus ? 30 : 3));
        expect(active.where((r) => r.series), hasLength(plus ? 100 : 3));
        expect(active.map((r) => r.id), isNot(contains('rule:1')));
        expect(active.map((r) => r.id), isNot(contains('series:1')));
      }
    });

    test('only extra conditions and multiple series sources require Plus', () {
      final simple = _rule(1).change({
        'exclude': 'ad',
        'sources': ['-10', '-11'],
        'blocked': ['-12'],
      });
      expect(simple.advanced, isFalse);
      expect(_rule(2, series: true).advanced, isFalse);
      for (final patch in <Json>[
        {'any': 'red'},
        {'all': 'blue'},
        {'regex': r'\d+'},
        {
          'senders': ['7'],
        },
        {'kind': 'messageVideo'},
        {
          'sources': ['-10', '-11'],
        },
      ]) {
        expect(
          _rule(2, series: true).change(patch).advanced,
          isTrue,
          reason: '$patch',
        );
      }
    });

    test(
      'matches title, all, any, source, sender, type and exclusions together',
      () async {
        final rule = _rule(1).change({
          'all': 'HD，字幕',
          'any': 'Final\n正片',
          'exclude': '预告, AD',
          'sources': ['-10'],
          'senders': ['7'],
          'kind': 'messageVideo',
        });
        final broad = _rule(2).change({
          'blocked': ['-11'],
        });
        const good = 'SHOW 1 HD 字幕 final';
        Sample row(
          int id,
          String text, {
          int chat = -10,
          int sender = 7,
          String kind = 'messageVideo',
        }) => Sample(chat, id, 100, sender, text, kind);
        final result = await matchSamples(
          [rule, broad],
          [
            row(1, good),
            row(2, 'Show 1 hd 正片 字幕'),
            row(3, 'HD 字幕 Final'),
            row(4, 'Show 1 HD Final'),
            row(5, 'Show 1 HD 字幕'),
            row(6, '$good 预告'),
            row(7, '$good ad'),
            row(8, good, sender: 8),
            row(9, good, kind: 'messageText'),
            row(10, '$good Show 2', chat: -11),
            row(11, 'Show 2', chat: -12),
          ],
          onTimeout: fail,
        );
        expect(result, {
          1: [rule.id],
          2: [rule.id],
          for (var i = 3; i <= 10; i++) i: <String>[],
          11: [broad.id],
        });
      },
    );

    test(
      'series candidates strip episode suffixes and preserve season order',
      () {
        expect(candidateTitle('群里热议 #Flutter，更新\n第二行', false), '#Flutter');
        for (final line in [
          '雪山 第 12 集',
          '雪山.EP12.mkv',
          '雪山 S01E12',
          '雪山 第12話',
          '雪山 제12화',
          '雪山 12회',
          '雪山 Episode 12',
          '雪山 Épisode 12',
          '雪山 Episodio 12',
          '雪山 Folge 12',
        ]) {
          expect(candidateTitle(line, true), '雪山');
          expect(episodeNumber(line), 10012);
        }
        expect(
          episodeNumber('雪山 s02e01'),
          greaterThan(episodeNumber('雪山 S01E99')!),
        );
        expect(episodeNumber('雪山 1080p'), isNull);
        expect(candidateTitle('雪山.mp4', true), '雪山');
      },
    );

    test(
      'quarantines only the slow regex and keeps the rest of the batch',
      () async {
        final slow = _rule(2).change({'title': 'a', 'regex': r'^(a+)+$'});
        final fast = _rule(3).change({'title': 'a', 'regex': r'^A+!$'});
        final quarantined = <String>[];
        final result = await matchSamples(
          [slow, _rule(1), fast],
          [
            Sample(-10, 1, 1, 7, '${'a' * 29}!', 'messageText'),
            const Sample(-10, 2, 1, 7, 'Show 1', 'messageText'),
          ],
          onTimeout: quarantined.add,
        );
        expect(quarantined, [slow.id]);
        expect(result, {
          1: [fast.id],
          2: ['rule:1'],
        });
      },
    );
  });

  group('Discovery recommendations', () {
    test('rotates sources when available and retains remaining candidates', () {
      final pool = [
        for (var id = 1; id <= 4; id++) _candidate(1, id, series: true),
        _candidate(2, 5, followed: true),
        _candidate(3, 6),
      ];
      final ranked = recommend(pool, 1000);
      expect(ranked.map((c) => c.chat), [1, 2, 3, 1, 1, 1]);
      expect(ranked, unorderedEquals(pool));
    });

    test('demotes seen items and compares views relative to each source', () {
      final ranked = recommend([
        _candidate(1, 1, seen: true, followed: true),
        _candidate(2, 2, views: 100000),
        _candidate(3, 3, views: 20),
        _candidate(3, 4, views: 1),
      ], 1000);
      expect(ranked.map((c) => c.id), [3, 2, 1, 4]);
      final unseen = _candidate(1, 5);
      expect(
        recommend([
          _candidate(1, 6, seen: true, followed: true),
          unseen,
        ], 1000).first,
        unseen,
      );
    });
  });

  group('Discovery store', () {
    late DiscoveryStore store;
    final rule = _rule(1);
    const sample = Sample(-10, 42, 1200, 7, 'Show 1 S02E08', 'messageVideo');

    setUp(() {
      store = DiscoveryStore(sqlite3.openInMemory(), '101');
      addTearDown(store.db.close);
    });

    test(
      'expiry keeps most recently used basic rules and renewal restores eligibility',
      () {
        for (final r in [
          for (var n = 1; n <= 4; n++) ...[_rule(n), _rule(n, series: true)],
          _rule(5).change({'paused': true}),
          _rule(6).change({'archived': true}),
          _rule(7).change({'all': 'HD'}),
          _rule(8, series: true).change({
            'sources': ['-10', '-11'],
          }),
        ]) {
          store.put(r.id, r.data);
        }
        store.set('used:rule:1', 100);
        store.set('used:series:2', 100);
        final before = store.exportFile();
        final plus = store.active(true).map((r) => r.id).toList();
        expect(plus, [
          'rule:1',
          'rule:7',
          'rule:4',
          'rule:3',
          'rule:2',
          'series:2',
          'series:8',
          'series:4',
          'series:3',
          'series:1',
        ]);
        expect(store.active(false).map((r) => r.id), [
          'rule:1',
          'rule:4',
          'rule:3',
          'series:2',
          'series:4',
          'series:3',
        ]);
        expect(store.active(true).map((r) => r.id), plus);
        expect(store.exportFile(), before);
      },
    );

    test(
      'batch retries deduplicate hits and alerts, hidden hits survive rescans',
      () {
        void scan() => store.saveBatch(
          -10,
          [sample],
          {
            42: [rule.id, rule.id, 'series:2'],
          },
          notifyAt: {42: 100},
        );
        scan();
        scan();
        expect(store.hits(), hasLength(2));
        expect(store.db.select('SELECT * FROM alerts'), hasLength(1));
        final seriesHit = store.hits(rule: 'series:2').single;
        expect(seriesHit.episode, 20008);
        store.hide(seriesHit);
        scan();
        expect(store.hits().single.rule, rule.id);
        store.saveBatch(-10, [sample], {}, only: {'series:2'});
        expect(store.hits().single.rule, rule.id);
        store.saveBatch(-10, [sample], {});
        expect(store.hits(), isEmpty);
      },
    );

    test('paging filters by enabled rule before limiting', () {
      for (var i = 1; i <= 65; i++) {
        store.saveBatch(
          -10,
          [Sample(-10, i, 1200 + i, 7, 'Show', 'messageText')],
          {
            i: [rule.id, 'series:2'],
          },
        );
      }
      expect(store.hits(rules: {rule.id}, limit: 50).last.id, 16);
      expect(store.hits(rule: rule.id, offset: 50), hasLength(15));
      expect(store.hits(rules: {}), isEmpty);
    });
    test(
      'repeat import keeps an automatically paused item without a draft',
      () {
        store.put(rule.id, rule.change({'paused': true}).data);
        store.restore({rule.id: rule.data});
        expect(store.rules.single.paused, isTrue);
      },
    );
    test('continue on the nearest unwatched episode of the same series', () {
      Hit hit(int n, String rule) =>
          (chat: -10, id: n, date: n, rule: rule, episode: n, origin: null);
      final list = [
        [hit(8, 'a')],
        [hit(3, 'b')],
        [hit(5, 'a')],
        [hit(2, 'a')],
      ];
      expect(resumeHits(list, {'progress:-10:2': _progress(90)})!.first.id, 2);
      expect(resumeHits(list, {'progress:-10:2': _progress(100)})!.first.id, 5);
      expect(resumeHits(list, {'progress:-10:8': _progress(100)})!.first.id, 8);
    });
    test('feed pages include older group hits, distinct across rules', () {
      for (var i = 1; i <= 110; i++) {
        store.saveBatch(
          -10,
          [Sample(-10, i, 1200 + i, 7, 'Show', 'messageText')],
          {
            i: [rule.id, 'series:2'],
          },
        );
      }
      store.saveBatch(
        -20,
        [sample],
        {
          42: [rule.id],
        },
      );
      expect(store.groupPage({-10}, {rule.id, 'series:2'}, 101).last, (
        -10,
        10,
      ));
      expect(
        store.groupPage({-10}, {rule.id, 'series:2'}, 200),
        hasLength(110),
      );
      expect(store.groupPage({-10}, {'rule:paused'}, 200), isEmpty);
      final tags = store.feedRules({(-10, 1), (-20, 42)});
      expect(tags[(-10, 1)], unorderedEquals([rule.id, 'series:2']));
      expect(tags[(-20, 42)], [rule.id]);
    });
    test('latest and out-of-order edits never skip unchecked messages', () {
      store.noteLatest(-10, 100);
      store.saveBatch(
        -10,
        [sample],
        {
          42: [rule.id],
        },
      );
      expect(store.checked(-10), 0);
      store.saveBatch(-10, [], {}, through: 40);
      store.saveBatch(-10, [], {}, through: 20);
      store.noteLatest(-10, 60);
      expect(store.checked(-10), 40);
      expect(
        store.db
            .select('SELECT latest FROM checks WHERE chat=-10')
            .single['latest'],
        100,
      );
      store.saveBatch(-10, [], {}, through: 100);
      expect(store.checked(-10), 100);
      expect(store.checked(-11), 0);
    });

    test(
      'message and source removal isolate identical message IDs by chat',
      () {
        for (final chat in [-10, -11]) {
          store.saveBatch(
            chat,
            [
              for (final id in [42, 43])
                Sample(chat, id, 100, 7, 'Show 1', 'messageText'),
            ],
            {
              42: [rule.id],
              43: [rule.id],
            },
            through: 43,
            notifyAt: {42: 1, 43: 1},
          );
        }
        store.remove(-10, 42);
        expect(store.hits().where((h) => h.chat == -10).single.id, 43);
        expect(store.checked(-10), 43);
        expect(store.db.select('SELECT * FROM alerts'), hasLength(3));
        store.remove(-10);
        expect(store.checked(-10), 0);
        expect(store.checked(-11), 43);
        expect(store.hits().map((h) => h.chat), [-11, -11]);
        expect(
          store.db.select('SELECT chat FROM alerts').map((r) => r['chat']),
          [-11, -11],
        );
      },
    );

    test(
      'playback preserves progress until an explicit rewind, including on restore',
      () {
        const id = 'progress:-10:42';
        final short = _progress(10, updated: 100);
        final far = _progress(90);
        final done = _progress(100);
        final restart = _progress(0, rewind: 10);
        expect(mergePlayback(far, short), far);
        expect(mergePlayback(short, far), far);
        expect(mergePlayback(done, far), done);
        expect(mergePlayback(done, restart), restart);
        expect(mergePlayback(restart, done), restart);
        store.put(id, done);
        store.restore({id: restart});
        store.restore({id: done});
        expect(store.item(id), restart);
      },
    );

    test(
      'backup refuses a different owner, schema or invalid rule before importing',
      () {
        String backup({String owner = '101', int schema = 1, Json? bad}) =>
            jsonEncode({
              'owner': owner,
              'schema': schema,
              'items': {rule.id: rule.data, 'series:2': ?bad},
            });
        final series = _rule(2, series: true).data;
        for (final source in [
          backup(owner: '102'),
          backup(schema: 2),
          backup(bad: rule.data),
          backup(
            bad: {
              ...series,
              'blocked': ['-10'],
            },
          ),
          backup(bad: {...series, 'regex': '['}),
        ]) {
          expect(
            () => store.restore(store.preview(source)),
            throwsFormatException,
          );
          expect(store.rules, isEmpty);
        }
        store.restore(store.preview(backup()));
        expect(store.item(rule.id), rule.data);
      },
    );

    test(
      'repeated restore saves one paused conflict and omits local-only data',
      () {
        store.put(rule.id, rule.data);
        store.set('seen:-10:42', 100);
        store.set('affinity:-10', 10);
        store.set('alert:${rule.id}', 1);
        store.saveBatch(
          -10,
          [sample],
          {
            42: [rule.id],
          },
        );
        final backup = store.exportFile();
        expect(jsonDecode(backup), {
          'schema': 1,
          'owner': '101',
          'items': {rule.id: rule.data},
        });
        final edited = rule.change({'title': 'Edited'}).data;
        store.put(rule.id, edited);
        store.restore(store.preview(backup));
        store.restore(store.preview(backup));
        expect(store.item(rule.id), edited);
        final draft = store.rules.singleWhere((r) => store.draft(r.id));
        expect(draft.data, {...rule.data, 'paused': true});
        expect(store.preview(store.exportFile()), {rule.id: edited});
        expect(store.active(true).single.id, rule.id);
      },
    );

    group('cloud reconciliation', () {
      void pullRule() {
        store.enableCloud();
        store.apply(
          store.request(),
          _reply(
            reset: true,
            cursor: 1,
            records: [_record(rule.id, 1, rule.data)],
          ),
        );
      }

      test(
        'first pull learns epoch before uploading and ack keeps a newer edit',
        () {
          store.put(rule.id, rule.data);
          store.enableCloud();
          final first = store.request();
          expect(first, {
            'epoch': 0,
            'after': 0,
            'clear': false,
            'changes': [],
          });
          store.apply(first, _reply(reset: true));
          final sent = store.request();
          expect(sent['epoch'], 1);
          final change = _singleChange(sent);
          expect(change['base'], 0);
          expect(change['data'], rule.data);
          expect(store.request(), sent);
          final edited = rule.change({'title': 'Second edit'}).data;
          store.put(rule.id, edited);
          final nextOp = _singleChange(store.request())['op'];
          expect(nextOp, isNot(change['op']));
          store.apply(
            sent,
            _reply(
              cursor: 1,
              results: [
                {
                  'id': rule.id,
                  'version': 1,
                  'op': change['op'],
                  'conflict': false,
                },
              ],
              records: [_record(rule.id, 1, rule.data)],
            ),
          );
          expect(store.item(rule.id), edited);
          final next = store.request();
          expect(next['after'], 1);
          expect(_singleChange(next), {
            ...change,
            'base': 1,
            'data': edited,
            'op': nextOp,
          });
          store.apply(
            next,
            _reply(
              cursor: 2,
              results: [
                {'id': rule.id, 'version': 2, 'op': nextOp, 'conflict': false},
              ],
              records: [_record(rule.id, 2, edited)],
            ),
          );
          expect(store.request()['changes'], isEmpty);
          expect(store.rules.single.data, edited);
        },
      );

      test('concurrent edits keep one active rule and a local draft', () {
        pullRule();
        final local = rule.change({'title': 'Offline'}).data;
        final remote = rule.change({'title': 'Other device'}).data;
        store.put(rule.id, local);
        final sent = store.request();
        final record = _record(rule.id, 2, remote);
        store.apply(
          sent,
          _reply(
            cursor: 2,
            results: [
              {...record, 'conflict': true, 'op': _singleChange(sent)['op']},
            ],
            records: [record],
          ),
        );
        expect(store.active(true).single.data, remote);
        final draft = store.rules.singleWhere((r) => store.draft(r.id));
        expect(draft.data, {...local, 'paused': true});
        expect(store.request()['changes'], isEmpty);
        expect(store.preview(store.exportFile()), {rule.id: remote});
      });

      test('a malformed record rolls back the entire incoming page', () {
        pullRule();
        final sent = store.request();
        final invalid = _reply(
          cursor: 3,
          records: [
            _record(rule.id, 2, null),
            _record('series:2', 3, rule.data),
          ],
        );
        expect(() => store.apply(sent, invalid), throwsFormatException);
        expect(store.request(), sent);
        expect(store.item(rule.id), rule.data);
      });

      test(
        'remote deletion beats a local edit and leaves one private paused draft',
        () {
          pullRule();
          store.saveBatch(
            -10,
            [sample],
            {
              42: [rule.id],
            },
          );
          final edited = rule.change({'title': 'Offline'}).data;
          store.put(rule.id, edited);
          final sent = store.request();
          final deleted = _record(rule.id, 2, null);
          store.apply(
            sent,
            _reply(
              cursor: 2,
              results: [
                {...deleted, 'conflict': true, 'op': _singleChange(sent)['op']},
              ],
              records: [deleted],
            ),
          );
          expect(store.item(rule.id), isNull);
          expect(store.hits(), isEmpty);
          final draft = store.rules.single;
          expect(draft.id, isNot(rule.id));
          expect(store.draft(draft.id), isTrue);
          expect(draft.data, {...edited, 'paused': true});
          store.restore({rule.id: edited});
          store.enableCloud();
          expect(store.rules.single.id, draft.id);
          expect(store.item(rule.id), isNull);
          expect(store.request()['changes'], isEmpty);
          expect(store.preview(store.exportFile()), isEmpty);
        },
      );

      test(
        'local deletion retries against the remote edit without reviving it',
        () {
          pullRule();
          store.put(rule.id, null);
          final sent = store.request();
          final change = _singleChange(sent);
          final edited = _record(
            rule.id,
            2,
            rule.change({'title': 'Other device'}).data,
          );
          store.apply(
            sent,
            _reply(
              cursor: 2,
              results: [
                {...edited, 'conflict': true, 'op': change['op']},
              ],
              records: [edited],
            ),
          );
          expect(store.rules, isEmpty);
          final retry = store.request();
          final deletion = _singleChange(retry);
          expect(deletion['op'], isNot(change['op']));
          expect(deletion['base'], 2);
          expect(deletion['deleted'], isTrue);
          expect(deletion['data'], isEmpty);
          store.apply(
            retry,
            _reply(
              cursor: 3,
              results: [
                {
                  'id': rule.id,
                  'version': 3,
                  'op': deletion['op'],
                  'conflict': false,
                },
              ],
              records: [_record(rule.id, 3, null)],
            ),
          );
          expect(store.request()['changes'], isEmpty);
          expect(store.rules, isEmpty);
        },
      );

      test(
        'epoch change disables sync without replaying pending local changes',
        () {
          pullRule();
          final edited = rule.change({'title': 'Local only'}).data;
          store.put(rule.id, edited);
          final sent = store.request();
          final original = _singleChange(sent);
          expect(original['base'], 1);
          expect(store.request(clear: true)['changes'], isEmpty);
          store.apply(sent, _reply(epoch: 2, reset: true));
          expect(store.get('sync'), 0);
          expect(store.request(), {
            'epoch': 2,
            'after': 0,
            'clear': false,
            'changes': [],
          });
          expect(store.item(rule.id), edited);
          store.enableCloud();
          expect(store.get('sync'), 1);
          final fresh = _singleChange(store.request());
          expect(fresh['base'], 0);
          expect(fresh['op'], isNot(original['op']));
          expect(fresh['data'], edited);
        },
      );
    });
  });
}
