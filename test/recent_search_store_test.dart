import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/recent_search_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const key = '${RecentSearchStore.prefsPrefix}0';
Future<List<dynamic>> saved([int slot = 0]) async => jsonDecode(
  (await SharedPreferences.getInstance()).getString(
    '${RecentSearchStore.prefsPrefix}$slot',
  )!,
);
RecentSearchStore store(
  RecentSearchQuery query, {
  int slot = 0,
  bool Function()? valid,
}) => RecentSearchStore(
  accountSlot: slot,
  query: query,
  isValid: valid ?? () => true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({key: '[3,2,1]'}));

  test(
    'official offline query, legacy v1 backup and ordering are preserved',
    () async {
      final requests = <Map<String, dynamic>>[];
      final recent = store((r) async {
        requests.add(r);
        return {
          '@type': 'chats',
          'chat_ids': [4, 3],
        };
      });
      expect(await recent.load(), [4, 3, 2, 1]);
      expect(requests.single, {
        '@type': 'searchRecentlyFoundChats',
        'query': '',
        'type_filter': null,
        'limit': 30,
      });
      expect(await saved(), [4, 3, 2, 1]);
    },
  );

  test(
    'cold reopen with empty TDLib restores old backup oldest first',
    () async {
      final requests = <Map<String, dynamic>>[];
      final restored = Completer<void>();
      final recent = store((r) async {
        requests.add(r);
        if (r['@type'] == 'searchRecentlyFoundChats') {
          return {'@type': 'chats', 'chat_ids': []};
        }
        if (r['chat_id'] == 3) restored.complete();
        return {'@type': 'ok'};
      });
      expect(await recent.load(), [3, 2, 1]);
      await restored.future;
      expect(requests.skip(1).map((r) => r['chat_id']), [1, 2, 3]);
      expect(await saved(), [3, 2, 1]);
    },
  );

  test(
    'offline queries do not erase IDs even when no chats can be enriched',
    () async {
      final recent = store((_) async => throw StateError('offline'));
      final ids = await recent.load();
      final rendered = await Future.wait(ids.map((_) async => null));
      expect(rendered.whereType<int>(), isEmpty);
      expect(await saved(), [3, 2, 1]);
      expect(await recent.add(4), [4, 3, 2, 1]);
      final reopened = store((_) async => throw StateError('offline'));
      expect(await reopened.load(), [4, 3, 2, 1]);
    },
  );

  test(
    'fresh store after replacement sees old preferences without migration',
    () async {
      final first = store((_) async => {'@type': 'ok'});
      await first.add(5);
      final prefs = await SharedPreferences.getInstance();
      final disk = <String, Object>{key: prefs.getString(key)!};
      // Recreate plugin state as a restarted/new application process, retaining
      // the exact stored key and value from the previous application.
      SharedPreferences.setMockInitialValues(disk);
      final upgraded = store(
        (_) async => throw StateError('TDLib unavailable'),
      );
      expect(await upgraded.load(), [5, 3, 2, 1]);
    },
  );

  test(
    'simultaneous adds from different views serialize without losing IDs',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      final entered = Completer<void>();
      final first = store((_) {
        entered.complete();
        return gate.future;
      });
      final second = store((_) async => {'@type': 'ok'});
      final a = first.add(4);
      await entered.future;
      final b = second.add(5);
      gate.complete({'@type': 'ok'});
      await Future.wait([a, b]);
      expect(await saved(), [5, 4, 3, 2, 1]);
      await second.add(3);
      expect(await saved(), [3, 5, 4, 2, 1]);
    },
  );

  test(
    'partial hydration never affects removal of a different persisted ID',
    () async {
      final recent = store((_) async => {'@type': 'ok'});
      expect(await recent.remove(2), [3, 1]);
      expect(await saved(), [3, 1]);
      expect(await recent.clear(), isEmpty);
      expect(await saved(), isEmpty);
    },
  );

  test(
    'failed remove and clear keep complete backup, queue remains usable',
    () async {
      var fail = true;
      final recent = store(
        (_) async => fail ? {'@type': 'error', 'code': 500} : {'@type': 'ok'},
      );
      await expectLater(recent.remove(2), throwsStateError);
      await expectLater(recent.clear(), throwsStateError);
      expect(await saved(), [3, 2, 1]);
      fail = false;
      await recent.remove(1);
      expect(await saved(), [3, 2]);
    },
  );

  test('clear queued during loading cancels old restoration', () async {
    final gate = Completer<Map<String, dynamic>>();
    final entered = Completer<void>();
    final requests = <String>[];
    final recent = store((r) async {
      requests.add(r['@type'] as String);
      if (r['@type'] == 'searchRecentlyFoundChats') {
        if (entered.isCompleted) return {'@type': 'chats', 'chat_ids': []};
        entered.complete();
        return gate.future;
      }
      return {'@type': 'ok'};
    });
    final loading = recent.load();
    await entered.future;
    final clear = recent.clear();
    gate.complete({'@type': 'chats', 'chat_ids': []});
    await loading;
    await clear;
    // A barrier load waits for any queued restore before inspecting its result.
    expect(await recent.load(), isEmpty);
    expect(requests.where((type) => type == 'addRecentlyFoundChat'), isEmpty);
    expect(await saved(), isEmpty);
  });

  test(
    'clear during an active restoration cancels the remaining entries',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      final entered = Completer<void>();
      final replayed = <int>[];
      final recent = store((r) async {
        if (r['@type'] == 'searchRecentlyFoundChats') {
          return {'@type': 'chats', 'chat_ids': []};
        }
        if (r['@type'] == 'addRecentlyFoundChat') {
          replayed.add(r['chat_id'] as int);
          entered.complete();
          return gate.future;
        }
        return {'@type': 'ok'};
      });
      await recent.load();
      await entered.future;
      final clearing = recent.clear();
      gate.complete({'@type': 'ok'});
      await clearing;
      expect(replayed, [1]);
      expect(await saved(), isEmpty);
    },
  );

  test(
    'account switch retains origin key and does not block another account',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      final entered = Completer<void>();
      final account0 = store((_) {
        entered.complete();
        return gate.future;
      });
      final account1 = store((_) async => {'@type': 'ok'}, slot: 1);
      final old = account0.add(4);
      await entered.future;
      await account1.add(99);
      expect(await saved(1), [99]);
      gate.complete({'@type': 'ok'});
      await old;
      expect(await saved(), [4, 3, 2, 1]);
      expect(await saved(1), [99]);
    },
  );

  test(
    'replaced client cannot commit late query results to its old slot',
    () async {
      var valid = true;
      final gate = Completer<Map<String, dynamic>>();
      final entered = Completer<void>();
      final recent = store((_) {
        entered.complete();
        return gate.future;
      }, valid: () => valid);
      final loading = recent.load();
      await entered.future;
      valid = false;
      gate.complete({
        '@type': 'chats',
        'chat_ids': [123],
      });
      await expectLater(loading, throwsStateError);
      expect(await saved(), [3, 2, 1]);
    },
  );

  test(
    'limit and dedup retain negative chat IDs and accept legacy strings',
    () async {
      SharedPreferences.setMockInitialValues({
        key: jsonEncode([
          '-1001',
          -1001,
          0,
          ...List.generate(35, (i) => i + 1),
        ]),
      });
      final recent = store((_) async => throw StateError('offline'));
      final ids = await recent.load();
      expect(ids.length, 30);
      expect(ids.first, -1001);
      expect(ids.last, 29);
    },
  );
}
