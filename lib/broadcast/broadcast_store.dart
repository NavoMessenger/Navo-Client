import 'dart:convert';
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'broadcast_models.dart';

class BroadcastTaskSummary {
  BroadcastTaskSummary(this.task, this.counts);
  final BroadcastTask task;
  final Map<BroadcastRecipientState, int> counts;
  int get total => counts.values.fold(0, (a, b) => a + b);
  int get sent => counts[BroadcastRecipientState.sent] ?? 0;
  int get settled =>
      total -
      (counts[BroadcastRecipientState.pending] ?? 0) -
      (counts[BroadcastRecipientState.sending] ?? 0);
}

/// All state transitions are synchronous SQLite transactions, including the
/// durable submission intent written before crossing the TDLib boundary.
class BroadcastStore {
  BroadcastStore(this.db, this.attachments) {
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA synchronous=FULL');
    db.execute('PRAGMA foreign_keys=ON');
    db.execute(
      'CREATE TABLE IF NOT EXISTS broadcast_records (id TEXT PRIMARY KEY, slot INTEGER NOT NULL, owner INTEGER NOT NULL, kind TEXT NOT NULL, data TEXT NOT NULL)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS broadcast_removed_slots (slot INTEGER PRIMARY KEY)',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS broadcast_owner ON broadcast_records(slot, owner, kind)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS broadcast_recipients (task_id TEXT NOT NULL REFERENCES broadcast_records(id) ON DELETE CASCADE, ordinal INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY(task_id, ordinal))',
    );
    // Upgrade early local snapshots without losing submission identities.
    for (final row in db.select(
      "SELECT data FROM broadcast_records WHERE kind='task'",
    )) {
      final data = jsonDecode(row['data'] as String) as Map<String, dynamic>;
      if (data.containsKey('recipients')) save(BroadcastTask.fromJson(data));
    }
    db.execute('PRAGMA user_version=1');
  }
  final Database db;
  final Directory attachments;
  bool _closed = false;
  void transaction(void Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      action();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void saveRecord(
    String id,
    int slot,
    int owner,
    String kind,
    Map<String, dynamic> data,
  ) {
    if (db.select('SELECT slot FROM broadcast_removed_slots WHERE slot=?', [
      slot,
    ]).isNotEmpty) {
      throw StateError('Broadcast account removed');
    }
    db.execute(
      'INSERT INTO broadcast_records(id,slot,owner,kind,data) VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET slot=excluded.slot, owner=excluded.owner, kind=excluded.kind, data=excluded.data',
      [id, slot, owner, kind, jsonEncode(data)],
    );
  }

  List<Map<String, dynamic>> records(int slot, int owner, String kind) => db
      .select(
        'SELECT data FROM broadcast_records WHERE slot=? AND owner=? AND kind=? ORDER BY rowid DESC',
        [slot, owner, kind],
      )
      .map((r) {
        final data = jsonDecode(r['data'] as String) as Map<String, dynamic>;
        return kind == 'task' ? _hydrate(data) : data;
      })
      .toList();
  List<BroadcastTask> allTasks() => db
      .select("SELECT data FROM broadcast_records WHERE kind='task'")
      .map(
        (r) => BroadcastTask.fromJson(
          _hydrate(jsonDecode(r['data'] as String) as Map<String, dynamic>),
        ),
      )
      .toList();
  List<BroadcastTaskSummary> summaries(int slot, int owner) {
    return db
        .select(
          "SELECT id,data FROM broadcast_records WHERE slot=? AND owner=? AND kind='task' ORDER BY rowid DESC",
          [slot, owner],
        )
        .map((row) {
          final header =
              jsonDecode(row['data'] as String) as Map<String, dynamic>;
          final task = BroadcastTask.fromJson({
            ...header,
            'recipients': <dynamic>[],
          });
          final counts = <BroadcastRecipientState, int>{};
          for (final r in db.select(
            r"SELECT json_extract(data,'$.state') AS state,COUNT(*) AS count FROM broadcast_recipients WHERE task_id=? GROUP BY state",
            [row['id']],
          )) {
            counts[BroadcastRecipientState.values.byName(
                  r['state'] as String,
                )] =
                r['count'] as int;
          }
          return BroadcastTaskSummary(task, counts);
        })
        .toList();
  }

  Set<int> recentChatIds(int slot, int owner, DateTime now) {
    final cutoff = now
        .subtract(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    return db
        .select(
          r"SELECT DISTINCT json_extract(r.data,'$.target.chatId') AS chat FROM broadcast_recipients r JOIN broadcast_records t ON t.id=r.task_id WHERE t.slot=? AND t.owner=? AND json_extract(r.data,'$.state')='sent' AND json_extract(r.data,'$.sentAt')>=?",
          [slot, owner, cutoff],
        )
        .map((r) => r['chat'] as int)
        .toSet();
  }

  List<BroadcastTask> tasks(int slot, int owner) =>
      records(slot, owner, 'task').map(BroadcastTask.fromJson).toList();
  BroadcastTask? task(String id) {
    final rows = db.select(
      "SELECT data FROM broadcast_records WHERE id=? AND kind='task'",
      [id],
    );
    return rows.isEmpty
        ? null
        : BroadcastTask.fromJson(
            _hydrate(
              jsonDecode(rows.first['data'] as String) as Map<String, dynamic>,
            ),
          );
  }

  Map<String, dynamic> _hydrate(Map<String, dynamic> header) => {
    ...header,
    'recipients': db
        .select(
          'SELECT data FROM broadcast_recipients WHERE task_id=? ORDER BY ordinal',
          [header['id']],
        )
        .map((r) => jsonDecode(r['data'] as String))
        .toList(),
  };

  void save(BroadcastTask task) => transaction(() {
    final header = task.toJson()..remove('recipients');
    saveRecord(task.id, task.slot, task.userId, 'task', header);
    final previous = {
      for (final row in db.select(
        'SELECT ordinal,data FROM broadcast_recipients WHERE task_id=?',
        [task.id],
      ))
        row['ordinal'] as int: row['data'] as String,
    };
    for (var i = 0; i < task.recipients.length; i++) {
      final data = jsonEncode(task.recipients[i].toJson());
      if (previous[i] != data) {
        db.execute(
          'INSERT INTO broadcast_recipients(task_id,ordinal,data) VALUES(?,?,?) ON CONFLICT(task_id,ordinal) DO UPDATE SET data=excluded.data',
          [task.id, i, data],
        );
      }
    }
    db.execute(
      'DELETE FROM broadcast_recipients WHERE task_id=? AND ordinal>=?',
      [task.id, task.recipients.length],
    );
  });
  void delete(String id) {
    db.execute('DELETE FROM broadcast_records WHERE id=?', [id]);
    collectAttachments();
  }

  void clearSlot(int slot) {
    transaction(() {
      db.execute(
        'INSERT OR IGNORE INTO broadcast_removed_slots(slot) VALUES(?)',
        [slot],
      );
      db.execute('DELETE FROM broadcast_records WHERE slot=?', [slot]);
    });
    collectAttachments();
  }

  String importPhoto(String path) {
    attachments.createSync(recursive: true);
    final output = '${attachments.path}/${broadcastId()}.image';
    File(path).copySync(output);
    return output;
  }

  void collectAttachments() {
    if (!attachments.existsSync()) return;
    final referenced = <String>{};
    for (final row in db.select('SELECT data FROM broadcast_records')) {
      final j = jsonDecode(row['data'] as String) as Map;
      if (j['photo'] is String) referenced.add(j['photo'] as String);
    }
    for (final f in attachments.listSync()) {
      if (f is File && !referenced.contains(f.path)) f.deleteSync();
    }
  }

  void recover() {
    for (final task in allTasks()) {
      if (task.state == BroadcastTaskState.running) {
        task.state = BroadcastTaskState.paused;
        task.reason = 'restart';
      }
      for (final r in task.recipients) {
        if (r.state == BroadcastRecipientState.sending) {
          r.state = BroadcastRecipientState.uncertain;
          r.reason = 'uncertain';
        }
      }
      save(task);
    }
    collectAttachments();
  }

  bool contactedRecently(int slot, int owner, int chatId, DateTime now) =>
      recentChatIds(slot, owner, now).contains(chatId);
  void close() {
    if (!_closed) {
      _closed = true;
      db.close();
    }
  }
}
