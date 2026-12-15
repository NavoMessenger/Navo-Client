import 'dart:convert';
import 'dart:math';
import 'package:sqlite3/sqlite3.dart';
import 'rule.dart';

typedef Hit = ({
  int chat,
  int id,
  int date,
  String rule,
  int? episode,
  String? origin,
});

// Continue a partially watched item first. Only advance when a later
// episode of the same collection is explicitly numbered.
List<Hit>? resumeHits(List<List<Hit>> groups, Map<String, Json> playback) {
  Hit? latest;
  List<Hit>? current;
  var updated = -1;
  for (final group in groups) {
    for (final h in group) {
      final p = playback['progress:${h.chat}:${h.id}'];
      if (p == null || (p['updated'] as int) <= updated) continue;
      updated = p['updated'] as int;
      latest = h;
      current = [h, ...group.where((item) => item != h)];
    }
  }
  if (latest == null ||
      latest.episode == null ||
      playback['progress:${latest.chat}:${latest.id}']?['watched'] != true) {
    return current;
  }
  var nearest = 1 << 31;
  for (final group in groups) {
    if (group.any(
      (h) => playback['progress:${h.chat}:${h.id}']?['watched'] == true,
    )) {
      continue;
    }
    for (final h in group) {
      final episode = h.episode;
      if (h.rule == latest.rule &&
          episode != null &&
          episode > latest.episode! &&
          episode < nearest) {
        nearest = episode;
        current = [h, ...group.where((item) => item != h)];
      }
    }
  }
  return current;
}

class DiscoveryStore {
  final Database db;
  final String owner;
  DiscoveryStore(this.db, this.owner) {
    db.execute('PRAGMA journal_mode=WAL');
    db.execute(
      '''CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, data TEXT, version INTEGER DEFAULT 0, op TEXT, draft INTEGER DEFAULT 0);
 CREATE TABLE IF NOT EXISTS local(k TEXT PRIMARY KEY,v INTEGER NOT NULL);
 CREATE TABLE IF NOT EXISTS hits(chat INTEGER,msg INTEGER,rule TEXT,date INTEGER,episode INTEGER,origin TEXT,hidden INTEGER DEFAULT 0,PRIMARY KEY(chat,msg,rule));
 CREATE INDEX IF NOT EXISTS hits_date ON hits(date DESC);
 CREATE INDEX IF NOT EXISTS hits_rule ON hits(rule,date DESC);
 CREATE TABLE IF NOT EXISTS checks(chat INTEGER PRIMARY KEY,checked INTEGER DEFAULT 0,latest INTEGER DEFAULT 0);
 CREATE TABLE IF NOT EXISTS alerts(chat INTEGER,msg INTEGER,due INTEGER,PRIMARY KEY(chat,msg));''',
    );
    if (!db
        .select('PRAGMA table_info(hits)')
        .any((r) => r['name'] == 'origin')) {
      db.execute('ALTER TABLE hits ADD COLUMN origin TEXT');
    }
  }
  void transaction(void Function() work) {
    db.execute('BEGIN IMMEDIATE');
    try {
      work();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  int get(String key) =>
      db.select('SELECT v FROM local WHERE k=?', [key]).firstOrNull?['v']
          as int? ??
      0;
  void set(String key, int value) =>
      db.execute('INSERT OR REPLACE INTO local VALUES(?,?)', [key, value]);
  Map<String, Json> playbackSnapshot() => {
    for (final row in db.select(
      "SELECT id,data FROM items WHERE id LIKE 'progress:%' AND data IS NOT NULL ORDER BY rowid DESC LIMIT 1000",
    ))
      row['id'] as String: jsonDecode(row['data']) as Json,
  };
  Json? item(String id) {
    final raw = db.select('SELECT data FROM items WHERE id=?', [
      id,
    ]).firstOrNull?['data'];
    return raw == null ? null : jsonDecode(raw as String) as Json;
  }

  List<DiscoveryRule> get rules => [
    for (final row in db.select(
      "SELECT id,data FROM items WHERE data IS NOT NULL AND (id LIKE 'rule:%' OR id LIKE 'series:%')",
    ))
      DiscoveryRule.read(row['id'], jsonDecode(row['data'])),
  ];
  Map<String, int> get usage => {
    for (final row in db.select("SELECT * FROM local WHERE k LIKE 'used:%'"))
      (row['k'] as String).substring(5): row['v'] as int,
  };
  List<DiscoveryRule> active(bool plus) => entitled(rules, plus, usage);
  bool draft(String id) =>
      db.select('SELECT draft FROM items WHERE id=?', [
        id,
      ]).firstOrNull?['draft'] ==
      1;
  void put(String id, Json? data, {bool draft = false}) {
    db.execute(
      '''INSERT INTO items(id,data,op,draft) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data,op=excluded.op,draft=excluded.draft''',
      [
        id,
        data == null ? null : jsonEncode(validate(id, data)),
        draft ? null : discoveryId(),
        draft ? 1 : 0,
      ],
    );
    if (data == null) db.execute('DELETE FROM hits WHERE rule=?', [id]);
  }

  static Json validate(String id, Json data) {
    if (utf8.encode(jsonEncode(data)).length > 16384) {
      throw const FormatException('discovery_item_size');
    }
    if (id.startsWith('progress:')) {
      if (!RegExp(r'^progress:-?\d+:\d+$').hasMatch(id)) {
        throw const FormatException();
      }
      return {
        for (final k in ['position', 'duration', 'updated', 'rewind'])
          k: max(0, data[k] as int),
        'watched': data['watched'] as bool,
      };
    }
    if (id == 'prefs:feed') {
      return {
        'hideMuted': data['hideMuted'] as bool,
        'muteSources': DiscoveryRule.ids(
          data['muteSources'],
        ).map((n) => '$n').toList(),
      };
    }
    return DiscoveryRule.read(id, data).data;
  }

  void noteLatest(int chat, int msg) => db.execute(
    'INSERT INTO checks(chat,latest) VALUES(?,?) ON CONFLICT(chat) DO UPDATE SET latest=max(latest,excluded.latest)',
    [chat, msg],
  );
  int latest(int chat) =>
      db.select('SELECT latest FROM checks WHERE chat=?', [
            chat,
          ]).firstOrNull?['latest']
          as int? ??
      0;
  int checked(int chat) =>
      db.select('SELECT checked FROM checks WHERE chat=?', [
            chat,
          ]).firstOrNull?['checked']
          as int? ??
      0;
  void remove(int chat, [int? msg]) {
    if (msg != null) {
      db.execute('UPDATE checks SET latest=checked WHERE chat=? AND latest=?', [
        chat,
        msg,
      ]);
    }
    for (final table in ['hits', 'alerts']) {
      db.execute(
        'DELETE FROM $table WHERE chat=? AND msg IS NOT NULL ${msg == null ? '' : 'AND msg=?'}',
        [chat, ?msg],
      );
    }
    if (msg == null) {
      db.execute('DELETE FROM checks WHERE chat=?', [chat]);
      db.execute(
        "DELETE FROM local WHERE k=? OR k LIKE ? OR k LIKE ? OR k LIKE ?",
        [
          'affinity:$chat',
          'seen:$chat:%',
          'chatview:$chat:%',
          'opened:$chat:%',
        ],
      );
    }
  }

  void saveBatch(
    int chat,
    List<Sample> messages,
    Matches matches, {
    int? through,
    Set<String>? only,
    Map<int, int> notifyAt = const {},
  }) {
    transaction(() {
      for (final m in messages) {
        if (only == null) {
          db.execute('DELETE FROM hits WHERE chat=? AND msg=? AND hidden=0', [
            chat,
            m.id,
          ]);
        } else if (only.isNotEmpty) {
          // Never multiply every scanned message by the number of enabled rules.
          for (final row in db.select(
            'SELECT rule FROM hits WHERE chat=? AND msg=? AND hidden=0',
            [chat, m.id],
          )) {
            if (only.contains(row['rule'])) {
              db.execute('DELETE FROM hits WHERE chat=? AND msg=? AND rule=?', [
                chat,
                m.id,
                row['rule'],
              ]);
            }
          }
        }
        for (final id in matches[m.id] ?? const <String>[]) {
          db.execute(
            'INSERT OR IGNORE INTO hits(chat,msg,rule,date,episode,origin) VALUES(?,?,?,?,?,?)',
            [chat, m.id, id, m.date, episodeNumber(m.text), m.origin],
          );
        }
        if (notifyAt.containsKey(m.id)) {
          db.execute('INSERT OR IGNORE INTO alerts VALUES(?,?,?)', [
            chat,
            m.id,
            notifyAt[m.id],
          ]);
        }
      }
      if (through != null) {
        noteLatest(chat, through);
        db.execute('UPDATE checks SET checked=max(checked,?) WHERE chat=?', [
          through,
          chat,
        ]);
      }
    });
  }

  // Filter before limiting, so a busy channel or a paused rule cannot
  // push all group results off the first page. Only integer IDs are inlined
  // to avoid exceeding SQLite's bound parameter limit for large accounts.
  List<(int, int)> groupPage(Set<int> chats, Set<String> rules, int limit) {
    if (chats.isEmpty || rules.isEmpty) return [];
    final slots = List.filled(rules.length, '?').join(',');
    return [
      for (final row in db.select(
        'SELECT DISTINCT date,chat,msg FROM hits WHERE hidden=0 '
        'AND rule IN ($slots) AND chat IN (${chats.join(',')}) '
        'ORDER BY date DESC,msg DESC,chat LIMIT ?',
        [...rules, limit],
      ))
        (row['chat'] as int, row['msg'] as int),
    ];
  }

  Map<(int, int), List<String>> feedRules(Set<(int, int)> messages) {
    final result = <(int, int), List<String>>{};
    if (messages.isEmpty) return result;
    final keys = messages.map((key) => '(${key.$1},${key.$2})').join(',');
    for (final row in db.select(
      'SELECT chat,msg,rule FROM hits WHERE hidden=0 AND (chat,msg) IN (VALUES $keys)',
    )) {
      final key = (row['chat'] as int, row['msg'] as int);
      (result[key] ??= []).add(row['rule'] as String);
    }
    return result;
  }

  List<Hit> hits({
    String? rule,
    Set<String>? rules,
    int limit = 300,
    int offset = 0,
  }) => [
    for (final r in db.select(
      "SELECT * FROM hits WHERE hidden=0 ${rule == null ? '' : 'AND rule=?'} ${rules == null ? '' : 'AND rule IN (${List.filled(rules.length, '?').join(',')})'} ORDER BY date DESC,msg DESC,chat,rule LIMIT ? OFFSET ?",
      [?rule, ...?rules, limit, offset],
    ))
      (
        chat: r['chat'] as int,
        id: r['msg'] as int,
        date: r['date'] as int,
        rule: r['rule'] as String,
        episode: r['episode'] as int?,
        origin: r['origin'] as String?,
      ),
  ];
  void hide(Hit h) => db.execute(
    'UPDATE hits SET hidden=1 WHERE chat=? AND msg=? AND rule=?',
    [h.chat, h.id, h.rule],
  );
  String exportFile() => jsonEncode({
    'schema': 1,
    'owner': owner,
    'items': {
      for (final r in db.select(
        'SELECT id,data FROM items WHERE data IS NOT NULL AND draft=0',
      ))
        r['id']: jsonDecode(r['data']),
    },
  });
  Map<String, Json> preview(String source) {
    if (utf8.encode(source).length > 4194304) throw const FormatException();
    final file = jsonDecode(source) as Json;
    if (file['owner'] != owner ||
        file['schema'] != 1 ||
        (file['items'] as Json).length > 10000) {
      throw const FormatException();
    }
    return (file['items'] as Json).map(
      (k, v) => MapEntry(k, validate(k, v as Json)),
    );
  }

  void _draft(String id, Json data) {
    if (id.startsWith('progress:') || id.startsWith('prefs:')) return;
    final config = {...data, 'paused': true};
    if (db.select('SELECT id FROM items WHERE draft=1 AND data=?', [
      jsonEncode(config),
    ]).isNotEmpty) {
      return;
    }
    put('${id.split(':').first}:${discoveryId()}', config, draft: true);
  }

  // Import may pause a rule to respect quota or unavailable sources. A second
  // import of that backup should neither unpause it nor create a conflict.
  bool sameBackupItem(String id, Json old, Json data) {
    if ((id.startsWith('rule:') || id.startsWith('series:')) &&
        old['paused'] == true &&
        data['paused'] == false) {
      data = {...data, 'paused': true};
    }
    return jsonEncode(old) == jsonEncode(data);
  }

  void restore(Map<String, Json> entries) {
    transaction(() {
      entries.forEach((id, data) {
        final old = item(id);
        if (old != null && sameBackupItem(id, old, data)) return;
        if (old == null) {
          if (db.select('SELECT id FROM items WHERE id=?', [id]).isNotEmpty) {
            _draft(id, data);
            return;
          }
          put(id, data);
          set('since:$id', discoveryNow());
        } else if (id.startsWith('progress:')) {
          final merged = mergePlayback(old, data);
          if (!identical(old, merged) &&
              jsonEncode(old) != jsonEncode(merged)) {
            put(id, merged);
          }
        } else if (jsonEncode(old) != jsonEncode(data)) {
          _draft(id, data);
        }
      });
    });
  }

  Json request({bool clear = false}) {
    final epoch = get('epoch');
    return {
      'epoch': epoch,
      'after': get('cursor'),
      'clear': clear,
      'changes': [
        if (!clear && epoch != 0)
          for (final r in db.select(
            'SELECT * FROM items WHERE op IS NOT NULL LIMIT 50',
          ))
            {
              'id': r['id'],
              'op': r['op'],
              'base': r['version'],
              'deleted': r['data'] == null,
              'data': r['data'] == null
                  ? <String, dynamic>{}
                  : jsonDecode(r['data']),
            },
      ],
    };
  }

  void resetCloud() {
    db.execute('UPDATE items SET op=NULL,version=0');
    set('sync', 0);
    set('cursor', 0);
  }

  void enableCloud() {
    for (final row in db.select(
      'SELECT id FROM items WHERE version=0 AND draft=0 AND op IS NULL AND data IS NOT NULL',
    )) {
      db.execute('UPDATE items SET op=? WHERE id=?', [
        discoveryId(),
        row['id'],
      ]);
    }
    set('sync', 1);
  }

  // A newer edit can be queued while an earlier operation is being acknowledged.
  void apply(Json sent, Json response) {
    transaction(() {
      final previous = get('epoch');
      final epoch = response['epoch'] as int;
      set('epoch', epoch);
      if (previous != 0 && previous != epoch) {
        resetCloud();
        return;
      }
      for (final result in response['results'] as List) {
        if (result['conflict'] == true) {
          if (result['deleted'] != null) _merge(result);
          continue;
        }
        db.execute(
          'UPDATE items SET version=max(version,?),op=CASE WHEN op=? THEN NULL ELSE op END WHERE id=?',
          [result['version'], result['op'], result['id']],
        );
      }
      for (final record in response['records'] as List) {
        _merge(record as Json);
      }
      set('cursor', response['cursor'] as int);
    });
  }

  void _merge(Json remote) {
    final id = remote['id'] as String, version = remote['version'] as int;
    final row = db.select('SELECT * FROM items WHERE id=?', [id]).firstOrNull;
    if (row != null && row['version'] >= version) return;
    final other = remote['deleted'] == true
        ? null
        : validate(id, remote['data'] as Json);
    final local = item(id);
    if (row?['op'] != null && jsonEncode(other) != jsonEncode(local)) {
      if (local == null ||
          other != null &&
              id.startsWith('progress:') &&
              identical(mergePlayback(local, other), local)) {
        db.execute('UPDATE items SET version=?,op=? WHERE id=?', [
          version,
          discoveryId(),
          id,
        ]);
        return;
      }
      if (other == null || !id.startsWith('progress:')) _draft(id, local);
    }
    if (id.startsWith('rule:') || id.startsWith('series:')) {
      if (row == null) {
        set('alert:$id', 0);
        set('since:$id', discoveryNow());
      }
      if (other == null ||
          local == null ||
          jsonEncode(other) !=
              jsonEncode({
                ...local,
                'paused': other['paused'],
                'archived': other['archived'],
              })) {
        db.execute('DELETE FROM hits WHERE rule=?', [id]);
        db.execute("DELETE FROM local WHERE k LIKE ?", ['indexed:$id:%']);
        set('since:$id', discoveryNow());
      }
    }
    db.execute('INSERT OR REPLACE INTO items(id,data,version) VALUES(?,?,?)', [
      id,
      other == null ? null : jsonEncode(other),
      version,
    ]);
  }
}
