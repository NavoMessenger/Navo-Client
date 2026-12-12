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

class KnowledgeBaseStore extends ChangeNotifier {
  KnowledgeBaseStore(this._prefs) {
    _load();
  }

  static const _metaKey = 'ai.smartReply.kb.v1';
  static const maxFileBytes = 200 * 1024;
  static const maxTotalBytes = 1024 * 1024;
  static const maxSnippetChars = 6000;

  final SharedPreferences _prefs;
  final List<KnowledgeDoc> _docs = [];

  List<KnowledgeDoc> get docs => List.unmodifiable(_docs);

  int get totalBytes => _docs.fold(0, (sum, d) => sum + d.size);

  void _load() {
    final raw = _prefs.getString(_metaKey);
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
      _metaKey,
      jsonEncode(_docs.map((d) => d.toJson()).toList()),
    );
  }

  Future<Directory> _dir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/smart_reply_kb');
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

    final dir = await _dir();
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final safeName = displayName.replaceAll(RegExp(r'[^\w.\-]+'), '_');
    final destPath = '${dir.path}/${id}_$safeName';
    await File(destPath).writeAsString(text);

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
  Future<String> buildContextSnippet(String query) async {
    if (_docs.isEmpty) return '';
    final qTokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();

    final scored = <({String name, String text, int score})>[];
    for (final doc in _docs) {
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
