import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../auth/local_account_scope.dart';

enum TelegramTask { summary, briefing, draft, reply, search, tools, translate }

class TaskModel {
  const TaskModel(this.provider, this.id, this.label, this.identity);
  final String provider, id, label, identity;
  List<String> encode() => [provider, id, label, identity];
  static TaskModel? parse(Object? value) {
    if (value is! List ||
        value.length != 4 ||
        !value.every((v) => v is String && v.isNotEmpty))
      return null;
    return TaskModel(value[0], value[1], value[2], value[3]);
  }

  bool matches(TaskModel other) =>
      provider == other.provider &&
      id == other.id &&
      identity == other.identity;
}

class TelegramPreferences {
  TelegramPreferences(this._prefs, this._scope, this._changed);
  final SharedPreferences _prefs;
  final LocalAccountScope _scope;
  final void Function() _changed;
  String get _key => _scope.key('ai.telegram.settings.v1');
  Map<String, dynamic> get values {
    try {
      return jsonDecode(_prefs.getString(_key) ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  int deletion = 0;
  String get _archiveKey => _scope.key('ai.telegram.records.v1');
  List<Map<String, dynamic>> get records {
    try {
      return (jsonDecode(_prefs.getString(_archiveKey) ?? '[]') as List)
          .whereType<Map<String, dynamic>>()
          .where(
            (r) =>
                r['chat'] is int &&
                r['id'] is int &&
                r['at'] is int &&
                r['text'] is String &&
                r['title'] is String &&
                r['key'] is String &&
                ['summary', 'briefing'].contains(r['task']) &&
                r['sources'] is List &&
                (r['sources'] as List).every(
                  (v) =>
                      v is List &&
                      v.length == 2 &&
                      v.first is int &&
                      v.last is String,
                ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> archive(Map<String, dynamic> entry) async {
    final rows = records..removeWhere((r) => r['key'] == entry['key']);
    final ok = await _prefs.setString(
      _archiveKey,
      jsonEncode([entry, ...rows]),
    );
    _changed();
    if (!ok) throw StateError('archive_failed');
  }

  Future<void> mergeRecords(List<Map<String, dynamic>> incoming) async {
    final keys = records.map((e) => e['key']).toSet();
    final merged = [
      ...records,
      for (final r in incoming)
        if (keys.add(r['key'])) r,
    ];
    merged.sort((a, b) => (b['at'] as int).compareTo(a['at'] as int));
    final raw = jsonEncode(merged);
    final key = _archiveKey;
    if (!await _prefs.setString(key, raw) || _prefs.getString(key) != raw)
      throw StateError('restore_failed');
    _changed();
  }

  Future<void> removeRecord(String key) async {
    deletion++;
    final rows = records..removeWhere((r) => r['key'] == key);
    final ok = await _prefs.setString(_archiveKey, jsonEncode(rows));
    _changed();
    if (!ok) throw StateError('delete_failed');
  }

  int get revision => values['revision'] as int? ?? 0;
  Future<void> write(Map<String, Object?> changes) async {
    final data = values
      ..addAll(changes)
      ..removeWhere((_, v) => v == null);
    data['revision'] = revision + 1;
    final future = _prefs.setString(_key, jsonEncode(data));
    _changed();
    if (!await future) throw StateError('settings_save_failed');
  }

  TaskModel? get defaultModel => TaskModel.parse(values['default']);
  TaskModel? overrideFor(TelegramTask task) =>
      TaskModel.parse(values[task.name]);
  TaskModel? model(TelegramTask task) => overrideFor(task) ?? defaultModel;
  int? get deviceVersion => values['deviceVersion'] as int?;
  Future<void> setDevice(int? version) {
    // Suggestions have no sending privilege and remain local on device changes.
    final previous = values;
    final rules = previous['rules'] as Map? ?? {};
    final revisions = previous['replyRevisions'] as Map? ?? {};
    final keep = {
      for (final e in rules.entries)
        if (e.value == 'suggest' && !revisions.containsKey(e.key))
          e.key: e.value,
    };
    return write({
      'auto': version != null || keep.isNotEmpty,
      'deviceVersion': version,
      'rules': keep,
      'replyRevisions': null,
      'fixedTexts': <String, String>{},
      'knowledge': {
        for (final e in (previous['knowledge'] as Map? ?? {}).entries)
          if (keep.containsKey(e.key)) e.key: e.value,
      },
    });
  }

  bool get automation => values['auto'] == true;
  // Explicit recovery from the chat sheet. Only retain suggestions the user
  // opted to reconnect. A new session never inherits automatic sending or
  // knowledge access. Ignore inactive legacy author-scoped rules.
  Future<void> repairReplyModel(
    TaskModel choice, {
    TelegramTask? task,
    bool followDefault = false,
  }) async {
    final previous = model(TelegramTask.reply);
    if (previous?.matches(choice) == true) return;
    final sameAccount =
        previous?.provider == choice.provider &&
        previous?.identity == choice.identity;
    final data = values;
    final legacy = data['replyRevisions'] as Map? ?? {};
    final retained = {
      for (final e in (data['rules'] as Map? ?? {}).entries)
        if (!legacy.containsKey(e.key) &&
            (e.value == 'fixed' || (automation && e.value == 'suggest')))
          e.key: e.value,
    };
    final knowledge = data['knowledge'] as Map? ?? {};
    final key =
        task == TelegramTask.reply || overrideFor(TelegramTask.reply) != null
        ? 'reply'
        : 'default';
    await write({
      key: followDefault ? null : choice.encode(),
      'rules': retained,
      'auto': retained.containsValue('suggest'),
      'knowledge': {
        for (final e in knowledge.entries)
          if (sameAccount && retained[e.key] == 'suggest') e.key: e.value,
      },
      'replyRevisions': null,
    });
  }

  Future<void> select(TaskModel? choice, {TelegramTask? task}) async {
    if (task == null && choice == null) throw ArgumentError('model');
    final previous = model(TelegramTask.reply);
    final next = task == TelegramTask.reply
        ? choice ?? defaultModel
        : overrideFor(TelegramTask.reply) ?? choice;
    final pause =
        (task == null || task == TelegramTask.reply) &&
        previous != null &&
        (next == null || !next.matches(previous));
    await write({
      task?.name ?? 'default': choice?.encode(),
      if (pause) 'auto': false,
      if (pause) 'replyRevisions': <String, String>{},
      if (pause) 'knowledge': <String, dynamic>{},
      if (pause)
        'rules': {
          for (final e in (values['rules'] as Map? ?? {}).entries)
            if (e.value == 'fixed') e.key: e.value,
        },
    });
  }
}
