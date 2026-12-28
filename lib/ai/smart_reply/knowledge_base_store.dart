import '../../auth/local_account_scope.dart';
import '../client/client_store.dart';
//
//  knowledge_base_store.dart
//
//  Global smart-reply knowledge base: local txt/md files + prefs metadata.
//

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class KnowledgeDoc {
  const KnowledgeDoc({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String path;
  final int size;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'size': size,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static KnowledgeDoc? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final name = (json['name'] as String?)?.trim() ?? '';
    final path = (json['path'] as String?)?.trim() ?? '';
    final size = (json['size'] as num?)?.toInt() ?? 0;
    final updatedAt = (json['updatedAt'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || name.isEmpty || path.isEmpty) return null;
    return KnowledgeDoc(
      id: id,
      name: name,
      path: path,
      size: size,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAt),
    );
  }
}

class KnowledgeBaseStore extends ChangeNotifier with AccountScopedLocalData {
  KnowledgeBaseStore(this._prefs) {
    bindAccountScope(_prefs, () {
      _docs.clear();
      _load();
      notifyListeners();
    });
    _load();
  }

  static const _metaKey = 'ai.smartReply.kb.v1';
  static const maxFileBytes = 200 * 1024;
  static const maxTotalBytes = 1024 * 1024;
  static const maxSnippetChars = 6000;

  final SharedPreferences _prefs;
  final List<KnowledgeDoc> _docs = [];

  List<KnowledgeDoc> get docs => List.unmodifiable(_docs);

  bool get hasLegacy =>
      _prefs.containsKey(_metaKey) || _prefs.containsKey('ai.smartReply.tone');
  bool _claiming = false;
  Future<String?> claimLegacy() async {
    if (_claiming) return null;
    _claiming = true;
    final revision = accountScope.revision;
    final key = accountScope.key(_metaKey);
    final toneKey = accountScope.key('ai.smartReply.tone');
    void check() {
      if (revision != accountScope.revision)
        throw StateError('account_changed');
    }

    try {
      final raw = _prefs.getString(_metaKey);
      final tone = _prefs.getString('ai.smartReply.tone');
      final support = await getApplicationSupportDirectory();
      final folder = await _dir();
      check();
      final added = <KnowledgeDoc>[], originals = <File>[];
      if (raw != null)
        for (final item in jsonDecode(raw) as List) {
          final doc = KnowledgeDoc.fromJson(Map<String, dynamic>.from(item));
          if (doc == null || !RegExp(r'^\d+$').hasMatch(doc.id))
            throw StateError('legacy_file');
          final name = File(doc.path).uri.pathSegments.last;
          if (!name.startsWith('${doc.id}_') ||
              name.contains('/') ||
              name.contains('\\'))
            throw StateError('legacy_file');
          final old = File('${support.path}/smart_reply_kb/$name');
          if (await FileSystemEntity.type(old.path, followLinks: false) !=
                  FileSystemEntityType.file ||
              await old.length() != doc.size ||
              doc.size > maxFileBytes)
            throw StateError('legacy_file');
          check();
          final id = 'legacy_${doc.id}';
          if (!_docs.any((d) => d.id == id)) {
            if (totalBytes +
                    added.fold<int>(0, (n, d) => n + d.size) +
                    doc.size >
                maxTotalBytes)
              throw StateError('total_limit');
            final newFile = await old.copy('${folder.path}/$id.txt');
            if (await newFile.readAsString() != await old.readAsString())
              throw StateError('legacy_copy');
            check();
            added.add(
              KnowledgeDoc(
                id: id,
                name: doc.name,
                path: newFile.path,
                size: doc.size,
                updatedAt: doc.updatedAt,
              ),
            );
          }
          originals.add(old);
        }
      check();
      final encoded = jsonEncode(
        [..._docs, ...added].map((d) => d.toJson()).toList(),
      );
      if (!await _prefs.setString(key, encoded) ||
          _prefs.getString(key) != encoded)
        throw StateError('legacy_save');
      if (tone != null &&
          !_prefs.containsKey(toneKey) &&
          !await _prefs.setString(toneKey, tone))
        throw StateError('legacy_save');
      if (raw != null) await _prefs.remove(_metaKey);
      if (tone != null) await _prefs.remove('ai.smartReply.tone');
      for (final f in originals) {
        try {
          await f.delete();
        } on FileSystemException {
          /* Already migrated. */
        }
      }
      check();
      _docs.clear();
      _load();
      notifyListeners();
      return _prefs.getString(toneKey);
    } finally {
      _claiming = false;
    }
  }

  int get totalBytes => _docs.fold(0, (sum, d) => sum + d.size);

  void _load() {
    final raw = _prefs.getString(accountScope.key(_metaKey));
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final doc = KnowledgeDoc.fromJson(Map<String, dynamic>.from(item));
        if (doc != null) _docs.add(doc);
      }
    } catch (e) {
      debugPrint('KnowledgeBaseStore load failed: $e');
    }
  }

  void _save() {
    _prefs.setString(
      accountScope.key(_metaKey),
      jsonEncode(_docs.map((d) => d.toJson()).toList()),
    );
  }

  Future<Directory> _dir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(
      '${AccountAiVault(support, accountScope.slot).directory.path}/knowledge',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Imports a local txt/md file. Throws [StateError] with a short code on
  /// validation failure (`too_large`, `total_limit`, `unsupported`, `empty`).
  Future<KnowledgeDoc> importFile({
    required String sourcePath,
    required String displayName,
  }) async {
    final rev = accountScope.revision;
    final lower = displayName.toLowerCase();
    if (!lower.endsWith('.txt') && !lower.endsWith('.md')) {
      throw StateError('unsupported');
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw StateError('empty');
    }
    final bytes = await source.length();
    if (bytes <= 0) throw StateError('empty');
    if (bytes > maxFileBytes) throw StateError('too_large');
    if (totalBytes + bytes > maxTotalBytes) throw StateError('total_limit');

    final text = await source.readAsString();
    if (text.trim().isEmpty) throw StateError('empty');

    if (rev != accountScope.revision) throw StateError('account_changed');
    final dir = await _dir();
    if (rev != accountScope.revision) throw StateError('account_changed');
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final safeName = displayName.replaceAll(RegExp(r'[^\w.\-]+'), '_');
    final destPath = '${dir.path}/${id}_$safeName';
    await File(destPath).writeAsString(text);

    if (rev != accountScope.revision) {
      await File(destPath).delete();
      throw StateError('account_changed');
    }
    final doc = KnowledgeDoc(
      id: id,
      name: displayName,
      path: destPath,
      size: bytes,
      updatedAt: DateTime.now(),
    );
    _docs.add(doc);
    _save();
    notifyListeners();
    return doc;
  }

  Future<void> remove(String id) async {
    final index = _docs.indexWhere((d) => d.id == id);
    if (index < 0) return;
    final doc = _docs.removeAt(index);
    _save();
    notifyListeners();
    try {
      final file = File(doc.path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('KnowledgeBaseStore delete file failed: $e');
    }
  }

  /// Builds a clipped knowledge snippet for LLM prompts.
  Future<String> buildContextSnippet(
    String query, {
    Set<String>? include,
  }) async {
    if (_docs.isEmpty) return '';
    final qTokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();

    final scored = <({String name, String text, int score})>[];
    final directory = await _dir();
    for (final doc in _docs.toList()) {
      if (include != null && !include.contains(doc.id)) continue;
      if (File(doc.path).parent.path != directory.path) continue;
      try {
        final file = File(doc.path);
        if (!await file.exists()) continue;
        final text = await file.readAsString();
        if (text.trim().isEmpty) continue;
        var score = 0;
        final lower = text.toLowerCase();
        for (final t in qTokens) {
          if (lower.contains(t)) score += 1;
        }
        scored.add((name: doc.name, text: text, score: score));
      } catch (e) {
        debugPrint('KnowledgeBaseStore read failed: $e');
      }
    }
    if (scored.isEmpty) return '';
    scored.sort((a, b) => b.score.compareTo(a.score));

    final buf = StringBuffer();
    var remaining = maxSnippetChars;
    for (final item in scored) {
      if (remaining <= 80) break;
      final header = '### ${item.name}\n';
      final bodyBudget = remaining - header.length;
      if (bodyBudget <= 0) break;
      final body = item.text.length <= bodyBudget
          ? item.text
          : '${item.text.substring(0, bodyBudget)}…';
      buf.write(header);
      buf.write(body);
      buf.write('\n\n');
      remaining -= header.length + body.length + 2;
    }
    return buf.toString().trim();
  }
}
