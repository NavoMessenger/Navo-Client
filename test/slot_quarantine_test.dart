import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/slot_quarantine.dart';

void main() {
  test(
    'quarantine preserves offline discovery data on journal replay',
    () async {
      final root = await Directory.systemTemp.createTemp('navo-quarantine-');
      addTearDown(() => root.delete(recursive: true));
      final directory = await Directory(
        '${root.path}/discovery/7',
      ).create(recursive: true);
      await File('${directory.path}/state').writeAsString('local');
      final q = SlotQuarantine(root.path);
      final record = await q.stage(7, 'test');
      await q.finish(record);
      await q.finish(record);
      expect(
        await File(
          '${q.root.path}/${record['id']}.discovery/state',
        ).readAsString(),
        'local',
      );
    },
  );
  test(
    'authorization equality, not account equality, determines duplicates',
    () {
      expect(
        duplicateAuthorizationSlots(
          {1: 'userA:keyA', 2: 'userA:keyA', 3: 'userA:keyB', 4: 'userB:keyC'},
          activeSlot: 2,
          protectedSlots: {2},
        ),
        {1: 2},
      );
    },
  );
  test('pending login and recovery transaction slots remain protected', () {
    expect(
      duplicateAuthorizationSlots(
        {1: 'a', 2: 'a', 3: 'a'},
        activeSlot: 3,
        protectedSlots: {1, 3},
      ),
      {2: 3},
    );
  });
  test(
    'without active duplicate, retains protected or first original slot',
    () {
      expect(
        duplicateAuthorizationSlots(
          {5: 'a', 2: 'a', 3: 'b'},
          activeSlot: 9,
          protectedSlots: {5},
        ),
        {2: 5},
      );
      expect(
        duplicateAuthorizationSlots(
          {5: 'a', 2: 'a'},
          activeSlot: 9,
          protectedSlots: {},
        ),
        {5: 2},
      );
    },
  );

  test('isolate only cloud-backed recovery with a retained device session', () {
    const sessions = {
      1: (userId: 100, sessionId: 11, isRecovery: false),
      2: (userId: 100, sessionId: 12, isRecovery: true),
      3: (userId: 200, sessionId: 13, isRecovery: true),
      4: (userId: 100, sessionId: 14, isRecovery: false),
    };
    Map<int, String> plan(
      Set<String> cloud, {
      int active = 1,
      Set<int> protected = const {},
    }) => planHistoricalSlotQuarantine(
      sessions: sessions,
      emptyLoginSlots: {5, 6},
      verifiedCloudSessions: cloud,
      activeSlot: active,
      protectedSlots: {...protected, 6},
    );
    expect(plan({}), {5: 'abandoned_empty_login'});
    expect(plan({'100:12', '200:13'}), {
      2: 'backed_icloud_recovery',
      5: 'abandoned_empty_login',
    });
    expect(plan({'100:12'}, active: 2), {5: 'abandoned_empty_login'});
    expect(plan({'100:12'}, protected: {2, 5}), isEmpty);
    expect(plan({'200:12'}), {5: 'abandoned_empty_login'});
  });

  late Directory support;
  late SlotQuarantine quarantine;
  setUp(() async {
    support = await Directory.systemTemp.createTemp('navo-quarantine-test-');
    quarantine = SlotQuarantine(support.path);
  });
  tearDown(() async => support.delete(recursive: true));

  Future<File> data(int slot, String name) async {
    final file = File('${quarantine.sourcePath(slot)}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString('original-data', flush: true);
    return file;
  }

  test('journal precedes move and resumes after interruption', () async {
    final file = await data(7, 'td.binlog');
    await quarantine.stage(7, 'duplicate_authorization');
    expect(await file.exists(), isTrue);
    final restarted = SlotQuarantine(support.path);
    final pending = await restarted.pending();
    expect(pending.single['slot'], 7);
    await restarted.finish(pending.single);
    expect(await file.exists(), isFalse);
    expect(
      await File(
        '${quarantine.root.path}/${pending.single['id']}/td.binlog',
      ).readAsString(),
      'original-data',
    );
    expect(await restarted.pending(), isEmpty);
    await restarted.finish(pending.single);
  });
  test(
    'interruption after atomic directory move completes journal only',
    () async {
      await data(8, 'db.sqlite');
      final record = await quarantine.stage(8, 'backed_icloud_recovery');
      await Directory(
        quarantine.sourcePath(8),
      ).rename('${quarantine.root.path}/${record['id']}');
      await quarantine.finish(record);
      expect(await quarantine.pending(), isEmpty);
      expect(
        await File(
          '${quarantine.root.path}/${record['id']}/db.sqlite',
        ).readAsString(),
        'original-data',
      );
    },
  );
  test(
    'legacy slot zero quarantine never moves other account directories',
    () async {
      await data(0, 'td.binlog');
      await data(0, 'db.sqlite');
      final child = await data(11, 'td.binlog');
      final record = await quarantine.stage(0, 'duplicate_authorization');
      // Simulate interruption midway through moving slot zero files.
      final destination = Directory('${quarantine.root.path}/${record['id']}');
      await destination.create();
      await File(
        '${quarantine.sourcePath(0)}/td.binlog',
      ).rename('${destination.path}/td.binlog');
      await quarantine.finish(record);
      expect(await child.readAsString(), 'original-data');
      expect(
        await File('${destination.path}/td.binlog').readAsString(),
        'original-data',
      );
      expect(
        await File('${destination.path}/db.sqlite').readAsString(),
        'original-data',
      );
    },
  );
  test(
    'destination conflict preserves both copies and pending journal',
    () async {
      final original = await data(9, 'td.binlog');
      final record = await quarantine.stage(9, 'duplicate_authorization');
      await Directory('${quarantine.root.path}/${record['id']}').create();
      await expectLater(quarantine.finish(record), throwsStateError);
      expect(await original.readAsString(), 'original-data');
      expect(await quarantine.pending(), hasLength(1));
    },
  );
}
