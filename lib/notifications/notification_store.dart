import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// All notification read/modify/write operations commit in one SQLite
/// transaction. A connection is never held across an await or platform call.
/// SQLite, rather than an isolate-local mutex, arbitrates background engines.
class NotificationStore {
  const NotificationStore({this.directoryOverride});
  final Directory? directoryOverride;

  Future<T> transaction<T>(T Function(NotificationTransaction tx) body) async {
    final directory =
        directoryOverride ?? await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    var backoff = 10;
    while (true) {
      Database? db;
      var began = false;
      try {
        db = sqlite3.open('${directory.path}/notifications.sqlite');
        // sqlite3 is synchronous. Its native busy handler used to sleep for
        // up to five seconds on the UI isolate when another engine held a
        // write lock. Retry lock acquisition with Dart timers instead.
        db.execute('PRAGMA busy_timeout = 0');
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('PRAGMA synchronous = FULL');
        db.execute(
          'CREATE TABLE IF NOT EXISTS notification_records ('
          'namespace TEXT NOT NULL, id TEXT NOT NULL, body TEXT NOT NULL, '
          'PRIMARY KEY(namespace,id))',
        );
        // The Apple pre/post presentation checks and read receipts need one
        // exact target, even when years of unrelated delivery rows exist.
        db.execute(
          'CREATE INDEX IF NOT EXISTS notification_target ON notification_records ('
          r"CAST(json_extract(body,'$.chat_id') AS INTEGER),"
          r"CAST(json_extract(body,'$.message_id') AS INTEGER)) "
          "WHERE namespace='deliveries'",
        );
        db.execute('BEGIN IMMEDIATE');
        began = true;
        try {
          final result = body(NotificationTransaction(db));
          db.execute('COMMIT');
          return result;
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      } on SqliteException catch (error) {
        // Never replay a caller's transaction body after it has run. Retain
        // SQLite's original deadline/error rather than dropping notifications.
        final locked = error.resultCode == 5 || error.resultCode == 6;
        if (began || !locked || !DateTime.now().isBefore(deadline)) rethrow;
      } finally {
        db?.close();
      }
      await Future<void>.delayed(Duration(milliseconds: backoff));
      if (backoff < 80) backoff *= 2;
    }
  }

  /// Import once, without overwriting records already changed by another engine.
  /// Delete legacy files only after the transaction has committed.
  Future<void> migrate(String namespace, String legacyFolder) async {
    final root = directoryOverride ?? await getApplicationSupportDirectory();
    final directory =
        directoryOverride ?? Directory('${root.path}/$legacyFolder');
    if (!await directory.exists()) return;
    final files = <File>[];
    final records = <Map<String, dynamic>>[];
    await for (final file in directory.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      try {
        final value = jsonDecode(await file.readAsString());
        if (value is Map && value['id'] is String) {
          records.add(Map<String, dynamic>.from(value));
          files.add(file);
        }
      } on FormatException {
        // Leave unreadable legacy data untouched; never guess a target.
      } on FileSystemException {
        // Another engine may have finished migration.
      }
    }
    if (records.isEmpty) return;
    await transaction((tx) {
      for (final record in records) {
        final id = record['id'] as String;
        if (tx.read(namespace, id) == null) tx.write(namespace, id, record);
      }
    });
    for (final file in files) {
      try {
        await file.delete();
      } on FileSystemException {
        /* already imported */
      }
    }
  }
}

class NotificationTransaction {
  NotificationTransaction(this._db);
  final Database _db;

  Map<String, dynamic>? read(String namespace, String id) {
    final rows = _db.select(
      'SELECT body FROM notification_records WHERE namespace=? AND id=?',
      [namespace, id],
    );
    return rows.isEmpty
        ? null
        : Map<String, dynamic>.from(
            jsonDecode(rows.first['body'] as String) as Map,
          );
  }

  Iterable<Map<String, dynamic>> deliveriesFor(int chatId, int messageId) => _db
      .select(
        "SELECT body FROM notification_records WHERE namespace='deliveries' "
        r"AND CAST(json_extract(body,'$.chat_id') AS INTEGER)=? "
        r"AND CAST(json_extract(body,'$.message_id') AS INTEGER)=?",
        [chatId, messageId],
      )
      .map(
        (row) =>
            Map<String, dynamic>.from(jsonDecode(row['body'] as String) as Map),
      );

  List<Map<String, dynamic>> all(String namespace) => _db
      .select('SELECT body FROM notification_records WHERE namespace=?', [
        namespace,
      ])
      .map(
        (row) =>
            Map<String, dynamic>.from(jsonDecode(row['body'] as String) as Map),
      )
      .toList();

  void write(String namespace, String id, Map<String, dynamic> value) =>
      _db.execute(
        'INSERT INTO notification_records(namespace,id,body) VALUES(?,?,?) '
        'ON CONFLICT(namespace,id) DO UPDATE SET body=excluded.body',
        [namespace, id, jsonEncode(value)],
      );

  void remove(String namespace, String id) => _db.execute(
    'DELETE FROM notification_records WHERE namespace=? AND id=?',
    [namespace, id],
  );
}
