//
//  sticker_store.dart
//
//  Loads the user's Telegram stickers grouped by pack for the composer's
//  sticker tab. "最近" (recent) comes first; each installed set is its own
//  tab — covers load up front, a pack's full list lazily when its tab opens.
//  Port of the Swift `StickerStore`.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_id_projection.dart';
import 'custom_emoji.dart';
import 'sticker_item.dart';

enum StickerPackLoadState { unloaded, loading, loaded, failed }

class StickerPack {
  StickerPack({
    required this.id,
    required this.title,
    this.cover,
    this.stickers = const [],
    bool loaded = false,
    StickerPackLoadState? loadState,
  }) : loadState =
           loadState ??
           (loaded
               ? StickerPackLoadState.loaded
               : StickerPackLoadState.unloaded);
  final int id;
  String title;
  StickerItem? cover; // format-aware so tgs/webm set icons render
  List<StickerItem> stickers;
  StickerPackLoadState loadState;
  int automaticAttempts = 0;

  bool get loaded => loadState == StickerPackLoadState.loaded;
  bool get loading => loadState == StickerPackLoadState.loading;
  bool get failed => loadState == StickerPackLoadState.failed;
}

class StickerStore extends ChangeNotifier {
  StickerStore._() : _td = TdClient.shared {
    _listen();
  }
  @visibleForTesting
  StickerStore.forTesting(this._td) {
    _listen();
  }
  final TdClient _td;
  StreamSubscription<Map<String, dynamic>>? _updates;
  void _listen() {
    _updates = _td
        .subscribe(
          types: const {
            'updateFavoriteStickers',
            'updateRecentStickers',
            'updateInstalledStickerSets',
            'updateStickerSet',
          },
        )
        .listen(_onUpdate);
    for (final type in const [
      'updateFavoriteStickers',
      'updateRecentStickers',
      'updateInstalledStickerSets',
    ]) {
      final update = _td.latestUpdate(type);
      if (update != null) _onUpdate(update);
    }
  }

  @override
  void dispose() {
    _generation++;
    _searchSeq++;
    _updates?.cancel();
    super.dispose();
  }

  static final StickerStore shared = StickerStore._();

  static const int recentPackId = -1;
  static const int favoritePackId = -2;
  static const int searchPackId = -3;

  List<StickerPack> packs = [];
  List<StickerItem> favorites = [];
  List<StickerItem> searchResults = [];
  bool loading = false;
  bool installedSetsFailed = false;
  bool searching = false;
  bool _loaded = false;
  final _favoriteProjection = TdIdProjection<StickerItem>();
  final _recentProjection = TdIdProjection<StickerItem>();
  final _collectionAttempts = <String>{};
  final _collectionReads = <bool, Future<void>>{};
  List<int>? _installedIds;
  int _installedRevision = 0;
  bool _ensuringCovers = false;
  int _searchSeq = 0;
  int _generation = 0;
  final Map<int, Future<void>> _packLoads = <int, Future<void>>{};

  Map<String, int> get debugLoadStateCounts => <String, int>{
    'total': packs.length,
    for (final state in StickerPackLoadState.values)
      state.name: packs.where((pack) => pack.loadState == state).length,
    'inFlight': _packLoads.length,
  };

  /// Drop cached packs so the next [loadIfNeeded] reloads for the active account.
  void reset() {
    _generation++;
    _favoriteProjection.clear();
    _recentProjection.clear();
    _collectionAttempts.clear();
    _collectionReads.clear();
    _installedIds = null;
    _installedRevision++;
    _packLoads.clear();
    packs = [];
    favorites = [];
    searchResults = [];
    loading = false;
    installedSetsFailed = false;
    searching = false;
    _loaded = false;
    _ensuringCovers = false;
    notifyListeners();
  }

  void loadIfNeeded() {
    if (!_loaded) {
      _loaded = true;
      _load();
      return;
    }
    // Hot reload / partial loads can leave installed packs without covers.
    unawaited(_ensureMissingCovers());
  }

  /// Optimistically bump [sticker] to the front of recent and ask TDLib to
  /// persist it. [updateRecentStickers] will reconcile the list afterwards.
  void recordRecent(StickerItem sticker) {
    _applyRecentItems(_bumpRecent(sticker));
    unawaited(_persistRecent(sticker));
  }

  Future<void> _persistRecent(StickerItem sticker) async {
    final input = sticker.inputFile;
    try {
      final result = await _td.query({
        '@type': 'addRecentSticker',
        'is_attached': false,
        'sticker': input,
      });
      final items = parseStickers(result.objects('stickers'));
      if (items.isNotEmpty) _applyRecentItems(items);
    } catch (_) {}
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final slot = _td.activeSlot;
    loading = true;
    notifyListeners();
    final result = <StickerPack>[];

    try {
      final fav =
          _favoriteProjection.hasOrder && _favoriteProjection.missingIds.isEmpty
          ? <String, dynamic>{'stickers': <Map<String, dynamic>>[]}
          : await _td.query({'@type': 'getFavoriteStickers'});
      if (!_isCurrent(slot, generation)) return;
      final favoriteItems = parseStickers(fav.objects('stickers'));
      _favoriteProjection.seed(favoriteItems, (item) => item.id);
      if (!_favoriteProjection.hasOrder)
        _favoriteProjection.setOrder(favoriteItems.map((item) => item.id));
      favorites = _favoriteProjection.items;
      if (favorites.isNotEmpty) {
        result.add(
          StickerPack(
            id: favoritePackId,
            title: AppStrings.t(AppStringKeys.composerPickerFavorites),
            cover: favorites.first,
            stickers: favorites,
            loaded: true,
          ),
        );
      }
    } catch (_) {}

    try {
      _recentProjection.seed(favorites, (item) => item.id);
      final recent =
          _recentProjection.hasOrder && _recentProjection.missingIds.isEmpty
          ? <String, dynamic>{'stickers': <Map<String, dynamic>>[]}
          : await _td.query({
              '@type': 'getRecentStickers',
              'is_attached': false,
            });
      if (!_isCurrent(slot, generation)) return;
      _recentProjection.seed(
        parseStickers(recent.objects('stickers')),
        (item) => item.id,
      );
      if (!_recentProjection.hasOrder)
        _recentProjection.setOrder(
          parseStickers(recent.objects('stickers')).map((item) => item.id),
        );
      final items = _recentProjection.items;
      if (items.isNotEmpty) {
        result.add(
          StickerPack(
            id: recentPackId,
            title: AppStrings.t(AppStringKeys.stickerStoreRecent),
            cover: items.first,
            stickers: items,
            loaded: true,
          ),
        );
      }
    } catch (_) {}

    final installed = _installedIds == null
        ? await _fetchInstalledSets(
            slot: slot,
            generation: generation,
            attempts: 1,
          )
        : [
            for (final id in _installedIds!) {'id': id, 'title': '#$id'},
          ];
    if (!_isCurrent(slot, generation)) return;
    installedSetsFailed = installed == null;
    for (final info in installed ?? const <Map<String, dynamic>>[]) {
      final id = info.int64('id');
      final title = info.str('title');
      if (id == null || title == null) continue;
      result.add(StickerPack(id: id, title: title, cover: _coverItem(info)));
    }

    if (!_isCurrent(slot, generation)) return;
    packs = result;
    loading = false;
    notifyListeners();
    if (_installedIds != null)
      unawaited(_applyInstalledIds(_installedRevision));
    if (_favoriteProjection.missingIds.isNotEmpty)
      unawaited(_hydrateMissingCollection(true));
    if (_recentProjection.missingIds.isNotEmpty)
      unawaited(_hydrateMissingCollection(false));

    StickerPack? firstLoadable;
    for (final p in packs) {
      if (!p.loaded && p.id > 0) {
        firstLoadable = p;
        break;
      }
    }
    if (firstLoadable != null) {
      await loadPack(firstLoadable.id);
    }
    await _ensureMissingCovers();
  }

  /// Search installed / public stickers by keyword and optional emotion emoji.
  Future<void> searchStickers({
    required String query,
    String emotionEmoji = '',
    int chatId = 0,
  }) async {
    final seq = ++_searchSeq;
    final q = query.trim();
    final emotion = emotionEmoji.trim();
    if (q.isEmpty && emotion.isEmpty) {
      clearSearch();
      return;
    }
    searching = true;
    notifyListeners();
    try {
      List<StickerItem> items = const [];
      if (emotion.isNotEmpty || q.isNotEmpty) {
        // Prefer keyword/emoji search across installed sets.
        final installed = await _td.query({
          '@type': 'getStickers',
          'sticker_type': {'@type': 'stickerTypeRegular'},
          'query': emotion.isNotEmpty ? emotion : q,
          'limit': 64,
          'chat_id': chatId,
        });
        items = parseStickers(installed.objects('stickers'));
      }
      if (items.isEmpty && (emotion.isNotEmpty || q.isNotEmpty)) {
        final public = await _td.query({
          '@type': 'searchStickers',
          'sticker_type': {'@type': 'stickerTypeRegular'},
          'emojis': emotion,
          'query': q,
          'input_language_codes': const <String>[],
          'offset': 0,
          'limit': 64,
        });
        items = parseStickers(public.objects('stickers'));
      }
      if (seq != _searchSeq) return;
      searchResults = items;
    } catch (_) {
      if (seq == _searchSeq) searchResults = [];
    } finally {
      if (seq == _searchSeq) {
        searching = false;
        notifyListeners();
      }
    }
  }

  void clearSearch() {
    _searchSeq++;
    searchResults = [];
    searching = false;
    notifyListeners();
  }

  Future<void> loadPack(int id, {bool userInitiated = false}) {
    final idx = packs.indexWhere((p) => p.id == id);
    if (idx < 0 || packs[idx].loaded) return Future<void>.value();
    final existing = _packLoads[id];
    if (existing != null) return existing;
    final pack = packs[idx];
    if (!userInitiated && pack.failed) {
      return Future<void>.value();
    }
    if (userInitiated) pack.automaticAttempts = 0;
    final future = _loadPack(id, automatic: !userInitiated);
    _packLoads[id] = future;
    return future.whenComplete(() {
      if (identical(_packLoads[id], future)) _packLoads.remove(id);
    });
  }

  Future<void> _loadPack(int id, {required bool automatic}) async {
    final slot = _td.activeSlot;
    final generation = _generation;
    const maxAttempts = 1;
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final idx = packs.indexWhere((p) => p.id == id);
      if (idx < 0 || packs[idx].loaded || !_isCurrent(slot, generation)) return;
      final pack = packs[idx];
      pack.loadState = StickerPackLoadState.loading;
      if (automatic) pack.automaticAttempts++;
      notifyListeners();
      try {
        final set = await _td
            .query({
              '@type': 'getStickerSet',
              'set_id': id,
            }, refresh: !automatic)
            .timeout(const Duration(seconds: 15));
        if (!_isCurrent(slot, generation)) return;
        final packIdx = packs.indexWhere((p) => p.id == id);
        if (packIdx < 0) return;
        final stickers = parseStickers(set.objects('stickers'));
        if (stickers.isEmpty) {
          throw StateError('Sticker set $id returned no stickers');
        }
        final current = packs[packIdx];
        current.title = set.str('title') ?? current.title;
        current.stickers = stickers;
        current.cover ??= stickers.first;
        current.loadState = StickerPackLoadState.loaded;
        current.automaticAttempts = 0;
        notifyListeners();
        return;
      } catch (error) {
        lastError = error;
        if (!_isCurrent(slot, generation)) return;
        if (attempt + 1 < maxAttempts) {
          await Future<void>.delayed(
            attempt == 0
                ? const Duration(milliseconds: 400)
                : const Duration(milliseconds: 1200),
          );
        }
      }
    }
    if (!_isCurrent(slot, generation)) return;
    final idx = packs.indexWhere((p) => p.id == id);
    if (idx >= 0 && !packs[idx].loaded) {
      packs[idx].loadState = StickerPackLoadState.failed;
      if (kDebugMode) {
        debugPrint('[stickers] set=$id failed: $lastError');
      }
      notifyListeners();
    }
  }

  /// `getInstalledStickerSets` often omits usable thumbnails/covers; fetch each
  /// missing pack's set and use the first sticker as the tab icon.
  Future<void> _ensureMissingCovers() async {
    if (_ensuringCovers) return;
    final missing = packs
        .where((p) => p.id > 0 && p.cover == null)
        .map((p) => p.id)
        .toList();
    if (missing.isEmpty) return;
    _ensuringCovers = true;
    final slot = _td.activeSlot;
    try {
      const batchSize = 4;
      for (var i = 0; i < missing.length; i += batchSize) {
        if (_td.activeSlot != slot) return;
        final batch = missing.skip(i).take(batchSize);
        await Future.wait(batch.map(loadPack));
      }
    } finally {
      _ensuringCovers = false;
    }
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type == 'updateInstalledStickerSets') {
      if (update.obj('sticker_type')?.type != 'stickerTypeRegular') return;
      _installedIds = update.int64Array('sticker_set_ids') ?? const [];
      final revision = ++_installedRevision;
      if (_loaded && !loading) unawaited(_applyInstalledIds(revision));
      return;
    }
    if (update.type == 'updateStickerSet') {
      final set = update.obj('sticker_set');
      if (set == null) return;
      final id = set.int64('id');
      final items = parseStickers(set.objects('stickers'));
      _favoriteProjection.seed(items, (item) => item.id, replace: true);
      _recentProjection.seed(items, (item) => item.id, replace: true);
      if (_loaded && _favoriteProjection.hasOrder) _publishProjection(true);
      if (_loaded && _recentProjection.hasOrder) _publishProjection(false);
      final idx = packs.indexWhere((pack) => pack.id == id);
      if (idx >= 0) {
        packs[idx].title = set.str('title') ?? packs[idx].title;
        packs[idx].stickers = items;
        packs[idx].loadState = StickerPackLoadState.loaded;
        packs[idx].cover = items.isEmpty ? null : items.first;
        notifyListeners();
      }
      return;
    }
    final favorite = update.type == 'updateFavoriteStickers';
    if (!favorite && update.type != 'updateRecentStickers') return;
    if (!favorite && update.boolean('is_attached') == true) return;
    final projection = favorite ? _favoriteProjection : _recentProjection;
    projection.seed([
      ...favorites,
      ...searchResults,
      for (final pack in packs) ...pack.stickers,
    ], (item) => item.id);
    projection.setOrder(update.int64Array('sticker_ids') ?? const []);
    if (!_loaded || loading) return;
    _publishProjection(favorite);
    if (projection.missingIds.isEmpty) return;
    unawaited(_hydrateMissingCollection(favorite));
  }

  Future<void> _hydrateMissingCollection(bool favorite) {
    final running = _collectionReads[favorite];
    if (running != null) return running;
    final projection = favorite ? _favoriteProjection : _recentProjection;
    if (projection.missingIds.isEmpty) return Future.value();
    final signature =
        '$favorite:${(projection.missingIds.toList()..sort()).join(',')}';
    if (!_collectionAttempts.add(signature)) return Future.value();
    final generation = _generation, revision = projection.revision;
    var succeeded = false;
    late final Future<void> future;
    future = (favorite ? _reloadFavorites() : _reloadRecent())
        .then<void>((value) {
          succeeded = value;
        })
        .whenComplete(() {
          if (!identical(_collectionReads[favorite], future)) return;
          _collectionReads.remove(favorite);
          if (generation == _generation &&
              succeeded &&
              projection.revision != revision &&
              projection.missingIds.isNotEmpty) {
            unawaited(_hydrateMissingCollection(favorite));
          }
        });
    _collectionReads[favorite] = future;
    return future;
  }

  void _publishProjection(bool favorite) {
    if (favorite) {
      favorites = _favoriteProjection.items;
      _applyNamedPack(
        favoritePackId,
        AppStrings.t(AppStringKeys.composerPickerFavorites),
        favorites,
        insertAt: 0,
      );
    } else {
      _applyRecentItems(_recentProjection.items);
    }
  }

  Future<void> _applyInstalledIds(int revision) async {
    final slot = _td.activeSlot, generation = _generation;
    final ids = _installedIds ?? const <int>[];
    final byId = {for (final pack in packs) pack.id: pack};
    packs = [
      for (final pack in packs)
        if (pack.id < 0) pack,
      for (final id in ids) byId[id] ?? StickerPack(id: id, title: '#$id'),
    ];
    notifyListeners();
    for (final id in ids) {
      if ((byId[id] != null &&
              (byId[id]!.loaded || byId[id]!.title != '#$id')) ||
          !_isCurrent(slot, generation) ||
          revision != _installedRevision)
        continue;
      await loadPack(id);
    }
  }

  Future<void> reloadInstalled() => _reloadInstalled();

  Future<void> _reloadInstalled() async {
    final slot = _td.activeSlot;
    final generation = _generation;
    final revision = _installedRevision;
    loading = true;
    notifyListeners();
    try {
      final sets = await _fetchInstalledSets(
        slot: slot,
        generation: generation,
        attempts: 1,
      );
      if (!_isCurrent(slot, generation)) return;
      if (sets == null) {
        installedSetsFailed = true;
        return;
      }
      final previous = {for (final pack in packs) pack.id: pack};
      final special = packs.where((pack) => pack.id < 0).toList();
      final installed = <StickerPack>[];
      for (final info in sets) {
        final id = info.int64('id');
        final title = info.str('title');
        if (id == null || title == null) continue;
        final old = previous[id];
        if (old != null) old.title = title;
        installed.add(
          old ?? StickerPack(id: id, title: title, cover: _coverItem(info)),
        );
        installed.last.cover ??= _coverItem(info);
      }
      packs = [...special, ...installed];
      if (_installedRevision == revision) {
        _installedIds = installed.map((pack) => pack.id).toList();
      }
      if (_installedIds != null) await _applyInstalledIds(_installedRevision);
      installedSetsFailed = false;
      notifyListeners();
      unawaited(_ensureMissingCovers());
    } finally {
      if (_isCurrent(slot, generation)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<List<Map<String, dynamic>>?> _fetchInstalledSets({
    required int slot,
    required int generation,
    required int attempts,
  }) async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      try {
        final sets = await _td
            .query({
              '@type': 'getInstalledStickerSets',
              'sticker_type': {'@type': 'stickerTypeRegular'},
            })
            .timeout(const Duration(seconds: 15));
        if (!_isCurrent(slot, generation)) return null;
        return sets.objects('sets') ?? const <Map<String, dynamic>>[];
      } catch (_) {
        if (!_isCurrent(slot, generation)) return null;
        if (attempt + 1 < attempts) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }
    return null;
  }

  bool _isCurrent(int slot, int generation) =>
      _td.activeSlot == slot && _generation == generation;

  Future<bool> _reloadFavorites() async {
    final slot = _td.activeSlot, generation = _generation;
    try {
      final fav = await _td.query({'@type': 'getFavoriteStickers'});
      if (!_isCurrent(slot, generation)) return false;
      _favoriteProjection.seed(
        parseStickers(fav.objects('stickers')),
        (item) => item.id,
      );
      if (!_favoriteProjection.hasOrder)
        _favoriteProjection.setOrder(
          parseStickers(fav.objects('stickers')).map((item) => item.id),
        );
      favorites = _favoriteProjection.items;
      _applyNamedPack(
        favoritePackId,
        AppStrings.t(AppStringKeys.composerPickerFavorites),
        favorites,
        insertAt: 0,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _reloadRecent() async {
    final slot = _td.activeSlot, generation = _generation;
    try {
      final recent = await _td.query({
        '@type': 'getRecentStickers',
        'is_attached': false,
      });
      if (!_isCurrent(slot, generation)) return false;
      final items = parseStickers(recent.objects('stickers'));
      _recentProjection.seed(items, (item) => item.id);
      if (!_recentProjection.hasOrder)
        _recentProjection.setOrder(items.map((item) => item.id));
      _applyRecentItems(_recentProjection.items);
      return true;
    } catch (_) {
      return false;
    }
  }

  List<StickerItem> _bumpRecent(StickerItem sticker) {
    final existing = packs
        .where((p) => p.id == recentPackId)
        .expand((p) => p.stickers)
        .where((s) => s.id != sticker.id)
        .toList();
    return [sticker, ...existing];
  }

  void _applyRecentItems(List<StickerItem> items) {
    final favIdx = packs.indexWhere((p) => p.id == favoritePackId);
    _applyNamedPack(
      recentPackId,
      AppStrings.t(AppStringKeys.stickerStoreRecent),
      items,
      insertAt: favIdx >= 0 ? 1 : 0,
    );
  }

  void _applyNamedPack(
    int id,
    String title,
    List<StickerItem> items, {
    required int insertAt,
  }) {
    final idx = packs.indexWhere((p) => p.id == id);
    if (items.isEmpty) {
      if (idx < 0) return;
      packs = List<StickerPack>.from(packs)..removeAt(idx);
      notifyListeners();
      return;
    }
    final pack = StickerPack(
      id: id,
      title: title,
      cover: items.first,
      stickers: items,
      loaded: true,
    );
    if (idx < 0) {
      final next = List<StickerPack>.from(packs);
      final at = insertAt.clamp(0, next.length);
      next.insert(at, pack);
      packs = next;
    } else {
      packs = List<StickerPack>.from(packs)..[idx] = pack;
    }
    notifyListeners();
  }

  /// Cover for the set-icon tab. Prefer a static set thumbnail when available,
  /// then the first cover sticker (may be animated), then a tgs/webm set thumb.
  StickerItem? _coverItem(Map<String, dynamic> info) {
    final staticThumb = _staticSetThumbnail(info);
    if (staticThumb != null) return staticThumb;

    final covers = info.objects('covers');
    if (covers != null && covers.isNotEmpty) {
      final parsed = parseStickers([covers.first]);
      if (parsed.isNotEmpty) return parsed.first;
    }

    return _animatedSetThumbnail(info);
  }

  StickerItem? _staticSetThumbnail(Map<String, dynamic> info) {
    final thumb = info.obj('thumbnail');
    final file = TDParse.fileRef(thumb?.obj('file'));
    if (file == null) return null;
    final fmt = thumb?.obj('format')?.type;
    if (fmt == 'thumbnailFormatTgs' || fmt == 'thumbnailFormatWebm') {
      return null;
    }
    // webp / jpeg / png / gif — paint with TDImage in the tab strip.
    return StickerItem(
      id: file.id,
      width: 100,
      height: 100,
      emoji: '',
      thumb: file,
    );
  }

  StickerItem? _animatedSetThumbnail(Map<String, dynamic> info) {
    final thumb = info.obj('thumbnail');
    final file = TDParse.fileRef(thumb?.obj('file'));
    if (file == null) return null;
    final fmt = thumb?.obj('format')?.type;
    return StickerItem(
      id: file.id,
      width: 100,
      height: 100,
      emoji: '',
      isAnimated: fmt == 'thumbnailFormatTgs',
      isVideo: fmt == 'thumbnailFormatWebm',
      thumb: file,
    );
  }
}
