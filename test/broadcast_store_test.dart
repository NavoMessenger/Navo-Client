import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'package:navo/broadcast/broadcast_store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late BroadcastStore store;
  BroadcastTask task(String id, int slot, {int owner = 42}) => BroadcastTask(
    id: id,
    slot: slot,
    userId: owner,
    accountName: 'Test',
    kind: BroadcastKind.private,
  );
  setUp(() {
    root = Directory.systemTemp.createTempSync('navo-broadcast-store-');
    store = BroadcastStore(
      sqlite3.open('${root.path}/db.sqlite'),
      Directory('${root.path}/images'),
    );
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });
  test('database reopen pauses work and preserves submission identity', () {
    final t = task('a', 1)..state = BroadcastTaskState.running;
    t.recipients.add(
      BroadcastRecipient(
        BroadcastTarget(chatId: 100, title: 'A'),
        state: BroadcastRecipientState.sending,
        messageId: -100,
        sendingId: 8,
      ),
    );
    store.save(t);
    store.close();
    store = BroadcastStore(
      sqlite3.open('${root.path}/db.sqlite'),
      Directory('${root.path}/images'),
    );
    store.recover();
    final saved = store.task('a')!;
    expect(saved.state, BroadcastTaskState.paused);
    expect(saved.recipients.single.state, BroadcastRecipientState.uncertain);
    expect(saved.recipients.single.messageId, -100);
    expect(saved.recipients.single.sendingId, 8);
  });
  test('recovery does not alter known outcomes or cancelled work', () {
    final t = task('a', 1)..state = BroadcastTaskState.cancelled;
    t.recipients.addAll([
      BroadcastRecipient(
        BroadcastTarget(chatId: 100, title: 'A'),
        state: BroadcastRecipientState.sent,
        messageId: 1,
      ),
      BroadcastRecipient(
        BroadcastTarget(chatId: 101, title: 'B'),
        state: BroadcastRecipientState.cancelled,
      ),
    ]);
    store.save(t);
    store.recover();
    expect(store.task('a')!.state, BroadcastTaskState.cancelled);
    expect(store.task('a')!.recipients.map((r) => r.state), [
      BroadcastRecipientState.sent,
      BroadcastRecipientState.cancelled,
    ]);
  });
  test('account slots and Telegram identities are isolated', () {
    store.save(task('a', 1));
    store.save(task('b', 2));
    store.save(task('c', 1, owner: 99));
    expect(store.tasks(1, 42).single.id, 'a');
    expect(store.tasks(2, 42).single.id, 'b');
    expect(store.tasks(1, 99).single.id, 'c');
    store.clearSlot(1);
    expect(store.allTasks().single.id, 'b');
  });
  test('late writes cannot resurrect a removed account', () {
    final t = task('a', 1);
    store.save(t);
    store.clearSlot(1);
    expect(() => store.save(t), throwsStateError);
    expect(
      () => store.saveRecord('template', 1, 42, 'template', {'photo': null}),
      throwsStateError,
    );
    expect(store.allTasks(), isEmpty);
  });
  test(
    'shared image survives until last task or template reference is deleted',
    () {
      final source = File('${root.path}/source.png')
        ..writeAsBytesSync([1, 2, 3]);
      final photo = store.importPhoto(source.path);
      final t = task('a', 1)..photo = photo;
      store.save(t);
      store.saveRecord('template', 1, 42, 'template', {
        'id': 'template',
        'photo': photo,
      });
      source.deleteSync();
      expect(File(photo).readAsBytesSync(), [1, 2, 3]);
      store.delete('a');
      expect(File(photo).existsSync(), true);
      store.delete('template');
      expect(File(photo).existsSync(), false);
    },
  );
  test('crash leftovers are reclaimed but attached files remain', () {
    final file = File('${root.path}/photo')..writeAsBytesSync([7]);
    final referenced = store.importPhoto(file.path),
        abandoned = store.importPhoto(file.path);
    store.save(task('a', 1)..photo = referenced);
    store.recover();
    expect(File(referenced).existsSync(), true);
    expect(File(abandoned).existsSync(), false);
  });
  test('recent contact checks success, account and 24-hour boundary', () {
    final now = DateTime(2026, 10, 22, 10);
    final t = task('a', 1);
    t.recipients.add(
      BroadcastRecipient(
        BroadcastTarget(chatId: 100, title: 'A'),
        state: BroadcastRecipientState.sent,
        sentAt: now.subtract(const Duration(hours: 23)).millisecondsSinceEpoch,
      ),
    );
    store.save(t);
    expect(store.contactedRecently(1, 42, 100, now), true);
    expect(store.contactedRecently(2, 42, 100, now), false);
    expect(store.contactedRecently(1, 99, 100, now), false);
    expect(
      store.contactedRecently(1, 42, 100, now.add(const Duration(hours: 2))),
      false,
    );
  });
  test('transaction rollback preserves previous task', () {
    store.save(task('a', 1));
    expect(
      () => store.transaction(() {
        store.saveRecord('a', 1, 42, 'task', task('changed', 1).toJson());
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(store.task('a')!.id, 'a');
  });
  test('template edits do not mutate draft content snapshots', () {
    store.saveRecord('t', 1, 42, 'template', {
      'source': 'Original',
      'photo': null,
    });
    final t = task('a', 1)
      ..source = store.records(1, 42, 'template').single['source'] as String;
    store.save(t);
    store.saveRecord('t', 1, 42, 'template', {
      'source': 'Changed',
      'photo': null,
    });
    expect(store.task('a')!.source, 'Original');
  });
  test('updating one outcome writes only its row and the task header', () {
    final t = task('large', 1);
    t.recipients = List.generate(
      100,
      (i) => BroadcastRecipient(
        BroadcastTarget(chatId: i + 100, title: 'Peer $i'),
      ),
    );
    store.save(t);
    final before =
        store.db.select('SELECT total_changes() AS n').single['n'] as int;
    t.recipients[50].state = BroadcastRecipientState.sent;
    store.save(t);
    final after =
        store.db.select('SELECT total_changes() AS n').single['n'] as int;
    expect(after - before, 2);
    expect(store.task('large')!.recipients.length, 100);
    store.delete('large');
    expect(store.db.select('SELECT * FROM broadcast_recipients'), isEmpty);
  });
  test('older local snapshots migrate with pending message IDs intact', () {
    final t = task('legacy', 1)..state = BroadcastTaskState.running;
    t.recipients.add(
      BroadcastRecipient(
        BroadcastTarget(chatId: 10, title: 'Peer'),
        state: BroadcastRecipientState.sending,
        messageId: -123,
        sendingId: 8,
      ),
    );
    store.saveRecord(t.id, 1, 42, 'task', t.toJson());
    store.close();
    store = BroadcastStore(
      sqlite3.open('${root.path}/db.sqlite'),
      Directory('${root.path}/images'),
    );
    store.recover();
    expect(store.task('legacy')!.recipients.single.messageId, -123);
    expect(
      store.task('legacy')!.recipients.single.state,
      BroadcastRecipientState.uncertain,
    );
  });
  test('summary counts match outcomes without hydrating recipients', () {
    final t = task('summary', 1)..title = 'Campaign';
    t.recipients = [
      for (final state in BroadcastRecipientState.values)
        BroadcastRecipient(
          BroadcastTarget(chatId: state.index + 100, title: 'Peer'),
          state: state,
        ),
    ];
    store.save(t);
    store.save(task('other', 2));
    final summary = store.summaries(1, 42).single;
    expect(summary.task.title, 'Campaign');
    expect(summary.task.recipients, isEmpty);
    expect(summary.total, BroadcastRecipientState.values.length);
    expect(summary.sent, 1);
    expect(summary.settled, summary.total - 2);
    expect(store.summaries(1, 99), isEmpty);
  });
}
