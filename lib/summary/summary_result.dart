import 'dart:convert';

//
//  summary_result.dart
//
//  Structured chat summary: title + bullets + todo, with raw fallback.
//

class SummaryResult {
  const SummaryResult({
    required this.title,
    required this.bullets,
    required this.todo,
    required this.raw,
  });

  final String title;
  final List<String> bullets;
  final String todo;
  final String raw;

  bool get hasTodo {
    final t = todo.trim().toLowerCase();
    return t.isNotEmpty &&
        !const {
          'none',
          '无',
          '無',
          '暂无',
          '暂无待办',
          '无需行动',
          'n/a',
          '-',
          'なし',
          '없음',
          'aucune',
          'aucun',
          'ninguna',
          'ninguno',
          'keine',
          'kein',
        }.contains(t.replaceAll(RegExp(r'[.。()（）]'), '').trim());
  }

  bool get hasStructured =>
      title.trim().isNotEmpty || bullets.isNotEmpty || hasTodo;

  /// Plain text for copy / forward, with optional branded footer.
  String formatShareText({
    required String chatTitle,
    required String rangeLabel,
    required String footer,
  }) {
    final buf = StringBuffer();
    final heading = title.trim().isNotEmpty
        ? title.trim()
        : (chatTitle.trim().isNotEmpty ? chatTitle.trim() : 'Summary');
    buf.writeln(heading);
    if (chatTitle.trim().isNotEmpty || rangeLabel.trim().isNotEmpty) {
      final meta = [
        if (chatTitle.trim().isNotEmpty) chatTitle.trim(),
        if (rangeLabel.trim().isNotEmpty) rangeLabel.trim(),
      ].join(' · ');
      buf.writeln(meta);
    }
    buf.writeln();
    if (bullets.isNotEmpty) {
      for (var i = 0; i < bullets.length; i++) {
        buf.writeln('${i + 1}. ${bullets[i]}');
      }
    } else if (raw.trim().isNotEmpty) {
      buf.writeln(raw.trim());
    }
    if (hasTodo) {
      buf.writeln();
      buf.writeln('→ $todo');
    }
    if (footer.trim().isNotEmpty) {
      buf.writeln();
      buf.writeln(footer.trim());
    }
    return buf.toString().trimRight();
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'bullets': bullets,
    'todo': todo,
    'raw': raw,
  };

  static SummaryResult fromJson(Map<String, dynamic> json) {
    final bulletsRaw = json['bullets'];
    final bullets = <String>[];
    if (bulletsRaw is List) {
      for (final b in bulletsRaw) {
        final s = '$b'.trim();
        if (s.isNotEmpty) bullets.add(s);
      }
    }
    return SummaryResult(
      title: json['title'] is String ? (json['title'] as String).trim() : '',
      bullets: bullets,
      todo: json['todo'] is String ? (json['todo'] as String).trim() : '',
      raw: json['raw'] is String ? (json['raw'] as String).trim() : '',
    );
  }

  /// Parse model output; fall back to raw-only when structure is missing.
  static SummaryResult parse(String text) {
    final raw = text.trim();
    if (raw.isEmpty)
      return const SummaryResult(title: '', bullets: [], todo: '', raw: '');
    final cleaned = raw
        .replaceFirst(
          RegExp(r'^```(?:json|text|markdown)?\s*', caseSensitive: false),
          '',
        )
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    if (cleaned.startsWith('{')) {
      try {
        final value = jsonDecode(cleaned);
        if (value is Map<String, dynamic> && value['bullets'] is List) {
          final result = fromJson({...value, 'raw': raw});
          if (result.hasStructured) return result;
        }
      } catch (_) {}
    }
    var title = '';
    var todo = '';
    final bullets = <String>[];
    final paragraphs = <String>[];
    var lastWasBullet = false;
    for (final line in cleaned.split(RegExp(r'\r?\n'))) {
      final t = line.trim().replaceAll(RegExp(r'\*\*|__'), '');
      if (t.isEmpty) {
        lastWasBullet = false;
        continue;
      }
      final heading = RegExp(
        r'^(?:title|标题|標題|titre|título|titel|タイトル|제목)\s*[:：]\s*(.*)$',
        caseSensitive: false,
      ).firstMatch(t);
      if (heading != null) {
        title = heading[1]!.trim();
        lastWasBullet = false;
        continue;
      }
      final action = RegExp(
        r'^(?:todo|待办|待辦|action|actions|tâches|tareas|aufgaben|할 일)\s*[:：]\s*(.*)$',
        caseSensitive: false,
      ).firstMatch(t);
      if (action != null) {
        todo = action[1]!.trim();
        lastWasBullet = false;
        continue;
      }
      if (t.startsWith('#') && title.isEmpty) {
        title = t.replaceFirst(RegExp(r'^#+\s*'), '');
        continue;
      }
      final point = RegExp(r'^(?:[-*•]|\d+[.)、])\s*(.+)$').firstMatch(t);
      if (point != null) {
        bullets.add(point[1]!.trim());
        lastWasBullet = true;
      } else if (lastWasBullet && bullets.isNotEmpty) {
        bullets[bullets.length - 1] += ' $t';
      } else {
        paragraphs.add(t);
      }
    }
    if (title.isEmpty && bullets.isEmpty && todo.isEmpty) {
      return SummaryResult(title: '', bullets: const [], todo: '', raw: raw);
    }
    // Never silently discard later decisions or continuation lines.
    bullets.addAll(paragraphs);
    final unique = bullets
        .where((b) => b.isNotEmpty)
        .toSet()
        .toList(growable: false);
    return SummaryResult(title: title, bullets: unique, todo: todo, raw: raw);
  }

  /// Accept JSON map or legacy plain-text cache payloads.
  static SummaryResult? fromCachePayload(dynamic payload) {
    if (payload is Map) {
      return fromJson(Map<String, dynamic>.from(payload));
    }
    if (payload is String) {
      final s = payload.trim();
      if (s.isEmpty) return null;
      // Prefer structured parse; always keep raw.
      final parsed = parse(s);
      if (parsed.hasStructured) return parsed;
      return SummaryResult(title: '', bullets: const [], todo: '', raw: s);
    }
    return null;
  }
}

enum SummaryTimeRange {
  hours24,
  days7,
  recent80;

  String get cacheKey => name;
}
