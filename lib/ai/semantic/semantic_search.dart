//
//  semantic_search.dart
//
//  Work-memory search: auto corpus from summaries, briefings, memory notes,
//  and later-read. Local keyword first; optional LLM rerank when configured.
//

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../read_later/read_later_store.dart';
import '../../auth/local_account_scope.dart';
import '../../summary/summary_controller.dart';

import '../briefing/briefing_controller.dart';

import '../memory/memory_store.dart';

enum WorkMemorySource { summary, briefing, memory, readLater }

class SemanticHit {
  const SemanticHit({
    required this.chatId,
    required this.messageId,
    required this.title,
    required this.preview,
    required this.scoreHint,
    this.source = WorkMemorySource.memory,
  });

  final int chatId;
  final int messageId;
  final String title;
  final String preview;
  final String scoreHint;
  final WorkMemorySource source;
}

class SemanticSearchController extends ChangeNotifier
    with AccountScopedLocalData {
  SemanticSearchController(this._prefs, {LocalAccountScope? scope}) {
    bindAccountScope(_prefs, () {
      _revision++;
      _lastHits = const [];
      _lastQuery = '';
      _corpusSize = 0;
      _running = false;
    }, scope: scope);
  }
  int _revision = 0;
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    _revision++;
    super.dispose();
  }

  static const _indexedChatsKey = 'ai.semantic.indexedChats.v1';
  static const minCorpusForLlm = 3;

  final SharedPreferences _prefs;
  bool _running = false;
  List<SemanticHit> _lastHits = const [];
  String _lastQuery = '';
  int _corpusSize = 0;

  bool get isRunning => _running;
  List<SemanticHit> get lastHits => _lastHits;
  void forget(int chat, int message) {
    _lastHits = _lastHits
        .where((h) => h.chatId != chat || h.messageId != message)
        .toList();
    notifyListeners();
  }

  String get lastQuery => _lastQuery;
  int get corpusSize => _corpusSize;

  Set<int> get indexedChatIds {
    final raw =
        _prefs.getStringList(accountScope.key(_indexedChatsKey)) ?? const [];
    return {
      for (final s in raw)
        if (int.tryParse(s) != null) int.parse(s),
    };
  }

  Future<void> setIndexed(int chatId, bool indexed) async {
    final ids = indexedChatIds;
    if (indexed) {
      ids.add(chatId);
    } else {
      ids.remove(chatId);
    }
    await _prefs.setStringList(
      accountScope.key(_indexedChatsKey),
      ids.map((e) => '$e').toList(),
    );
    notifyListeners();
  }

  bool isIndexed(int chatId) => indexedChatIds.contains(chatId);

  void refreshCorpusSize({
    required SummaryController summary,
    required BriefingController briefing,
    required ChatMemoryStore memory,
  }) {
    final next = _buildCorpus(
      summary: summary,
      briefing: briefing,
      memory: memory,
    ).length;
    if (next == _corpusSize) return;
    _corpusSize = next;
    notifyListeners();
  }

  List<_CorpusItem> _buildCorpus({
    required SummaryController summary,
    required BriefingController briefing,
    required ChatMemoryStore memory,
  }) {
    final corpus = <_CorpusItem>[];

    for (final item in ReadLaterStore.shared.items) {
      corpus.add(
        _CorpusItem(
          chatId: item.chatId,
          messageId: item.messageId,
          title: item.chatTitle.isNotEmpty ? item.chatTitle : 'Read later',
          preview: item.preview,
          source: WorkMemorySource.readLater,
        ),
      );
    }

    final archived = <(int, int, WorkMemorySource)>{};
    if (summary.integrated)
      for (final r in summary.telegram.records) {
        final kind = r['task'] == 'summary'
            ? WorkMemorySource.summary
            : WorkMemorySource.briefing;
        archived.add((r['chat'], r['id'], kind));
        corpus.add(
          _CorpusItem(
            chatId: r['chat'],
            messageId: r['id'],
            title: r['title'],
            preview: r['text'],
            source: kind,
          ),
        );
      }
    for (final e in summary.workMemoryEntries) {
      if (archived.contains((
        e.chatId,
        e.lastMessageId,
        WorkMemorySource.summary,
      )))
        continue;
      final bits = <String>[
        if (e.result.title.trim().isNotEmpty) e.result.title.trim(),
        ...e.result.bullets,
        if (e.result.hasTodo) e.result.todo,
      ];
      final preview = bits.join(' · ');
      if (preview.isEmpty) continue;
      corpus.add(
        _CorpusItem(
          chatId: e.chatId,
          messageId: e.lastMessageId,
          title: e.result.title.trim().isNotEmpty
              ? e.result.title.trim()
              : 'Summary',
          preview: preview,
          source: WorkMemorySource.summary,
        ),
      );
    }

    for (final e in briefing.workMemoryEntries) {
      if (archived.contains((
        e.chatId,
        e.lastUnreadId,
        WorkMemorySource.briefing,
      )))
        continue;
      final bits = <String>[
        if (e.result.headline.trim().isNotEmpty) e.result.headline.trim(),
        ...e.result.forYou.where((x) => x.toLowerCase() != 'none'),
        ...e.result.fyi.where((x) => x.toLowerCase() != 'none'),
      ];
      final preview = bits.join(' · ');
      if (preview.isEmpty) continue;
      corpus.add(
        _CorpusItem(
          chatId: e.chatId,
          messageId: e.lastUnreadId,
          title: e.result.headline.trim().isNotEmpty
              ? e.result.headline.trim()
              : 'Briefing',
          preview: preview,
          source: WorkMemorySource.briefing,
        ),
      );
    }

    for (final note in memory.allNotes) {
      corpus.add(
        _CorpusItem(
          chatId: note.chatId,
          messageId: 0,
          title: 'Memory',
          preview: note.text,
          source: WorkMemorySource.memory,
        ),
      );
    }

    _corpusSize = corpus.length;
    return corpus;
  }

  Future<List<SemanticHit>> search({
    required SummaryController summary,
    required ChatMemoryStore memory,
    required BriefingController briefing,
    required String query,
  }) async {
    final revision = ++_revision;
    bool current() => !_disposed && revision == _revision;
    if (!current()) return const [];
    final q = query.trim();
    _lastQuery = q;
    if (q.isEmpty) {
      _lastHits = const [];
      notifyListeners();
      return _lastHits;
    }

    final corpus = _buildCorpus(
      summary: summary,
      briefing: briefing,
      memory: memory,
    );

    final tokens = q
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    final local = <SemanticHit>[];
    for (final c in corpus) {
      final hay = '${c.title} ${c.preview}'.toLowerCase();
      var hits = 0;
      for (final t in tokens) {
        if (hay.contains(t)) hits++;
      }
      if (hits == 0 && !hay.contains(q.toLowerCase())) continue;
      local.add(
        SemanticHit(
          chatId: c.chatId,
          messageId: c.messageId,
          title: c.title,
          preview: c.preview,
          scoreHint: hits > 0 ? 'local:$hits' : 'local',
          source: c.source,
        ),
      );
    }
    local.sort((a, b) {
      final ah = int.tryParse(a.scoreHint.split(':').last) ?? 0;
      final bh = int.tryParse(b.scoreHint.split(':').last) ?? 0;
      return bh.compareTo(ah);
    });
    final localTop = local.take(20).toList();

    _lastHits = localTop;
    notifyListeners();
    return _lastHits;
  }
}

class _CorpusItem {
  const _CorpusItem({
    required this.chatId,
    required this.messageId,
    required this.title,
    required this.preview,
    required this.source,
  });

  final int chatId;
  final int messageId;
  final String title;
  final String preview;
  final WorkMemorySource source;
}
