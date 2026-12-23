//
//  gif_store.dart
//
//  Saved / trending / search GIFs for the composer media picker. Saved comes
//  from getSavedAnimations; search/trending uses the animation_search bot via
//  getInlineQueryResults (TDLib has no dedicated searchGifs).
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_id_projection.dart';

class GifItem {
  const GifItem({
    required this.id,
    this.remoteId,
    required this.width,
    required this.height,
    this.stillThumb,
    this.videoThumb,
    this.file,
    this.inlineQueryId,
    this.resultId,
    this.title = '',
  });

  final int id;
  final String? remoteId;
  final int width;
  final int height;

  /// JPEG/PNG/WebP/GIF thumbnail (or minithumbnail-only ref).
  final TdFileRef? stillThumb;

  /// MPEG4 thumbnail — show with [VideoPlayer], not [Image].
  final TdFileRef? videoThumb;

  final TdFileRef? file;
  final int? inlineQueryId;
  final String? resultId;
  final String title;

  bool get isInline => inlineQueryId != null && resultId != null;

  /// Back-compat alias used by older call sites.
  TdFileRef? get thumb => stillThumb ?? videoThumb;
}

class GifStore extends ChangeNotifier {
  GifStore._() : _td = TdClient.shared {
    _listen();
  }
  @visibleForTesting
  GifStore.forTesting(this._td) {
    _listen();
  }
  final TdClient _td;
  StreamSubscription<Map<String, dynamic>>? _updates;
  void _listen() {
    _updates = _td
        .subscribe(types: const {'updateSavedAnimations'})
        .listen(_onUpdate);
    for (final type in const ['updateSavedAnimations']) {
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

  static final GifStore shared = GifStore._();

  List<GifItem> saved = [];
  List<GifItem> searchResults = [];
  bool loadingSaved = false;
  bool searching = false;
  bool loadingMore = false;
  bool loadMoreFailed = false;
  bool _savedLoaded = false;
  int _generation = 0;
  Future<void>? _savedLoad;
  bool _savedFailed = false;
  final _savedProjection = TdIdProjection<GifItem>();
  final _attemptedSavedDetails = <String>{};
  int? _botUserId;
  int _searchSeq = 0;
  String _lastQuery = '';
  String _nextOffset = '';

  bool get canLoadMore => _nextOffset.isNotEmpty && !searching && !loadingMore;
  String get paginationKey => '$_lastQuery|$_nextOffset';

  void reset() {
    _generation++;
    _searchSeq++;
    _savedLoad = null;
    _savedProjection.clear();
    _attemptedSavedDetails.clear();
    saved = [];
    searchResults = [];
    loadingSaved = false;
    searching = false;
    loadingMore = false;
    loadMoreFailed = false;
    _savedLoaded = false;
    _botUserId = null;
    _lastQuery = '';
    _nextOffset = '';
    notifyListeners();
  }

  void loadSavedIfNeeded() {
    if (_savedLoaded) return;
    _savedLoaded = true;
    if (_savedProjection.hasOrder && _savedProjection.missingIds.isEmpty) {
      saved = _savedProjection.items;
      notifyListeners();
    } else {
      unawaited(_loadSaved());
    }
  }

  Future<void> reloadSaved() {
    _attemptedSavedDetails.clear();
    _savedFailed = false;
    return _loadSaved();
  }

  Future<void> _loadSaved() {
    final pending = _savedLoad;
    if (pending != null) return pending;
    final signature = _savedProjection.hasOrder
        ? (_savedProjection.missingIds.toList()..sort()).join(',')
        : 'initial';
    if (!_attemptedSavedDetails.add(signature)) return Future.value();
    late final Future<void> future;
    final generation = _generation;
    future = _fetchSaved().whenComplete(() {
      if (!identical(_savedLoad, future)) return;
      _savedLoad = null;
      if (generation == _generation &&
          !_savedFailed &&
          _savedProjection.missingIds.isNotEmpty)
        unawaited(_loadSaved());
    });
    _savedLoad = future;
    return future;
  }

  Future<void> _fetchSaved() async {
    final generation = _generation;
    final revision = _savedProjection.revision;
    final slot = _td.activeSlot;
    loadingSaved = true;
    _savedFailed = false;
    notifyListeners();
    try {
      final result = await _td.query({'@type': 'getSavedAnimations'});
      if (_td.activeSlot != slot || generation != _generation) return;
      final items = _parseAnimations(result.objects('animations'));
      _savedProjection.seed(items, (item) => item.id);
      if (_savedProjection.revision == revision)
        _savedProjection.setOrder(items.map((item) => item.id));
      saved = _savedProjection.items;
    } catch (_) {
      if (_td.activeSlot != slot || generation != _generation) return;
      _savedFailed = true;
      // Keep last known data; user retry is explicit.
    } finally {
      if (_td.activeSlot == slot && generation == _generation) {
        loadingSaved = false;
        notifyListeners();
      }
    }
  }

  /// Empty [query] loads trending (gif bot default). Non-empty searches.
  Future<void> search(String query, {required int chatId}) async {
    final seq = ++_searchSeq;
    final q = query.trim();
    _lastQuery = q;
    _nextOffset = '';
    searching = true;
    loadingMore = false;
    loadMoreFailed = false;
    notifyListeners();
    try {
      final page = await _fetchPage(
        query: q,
        chatId: chatId,
        offset: '',
        seq: seq,
      );
      if (page == null || seq != _searchSeq) return;
      searchResults = page.items;
      _nextOffset = page.nextOffset;
    } catch (_) {
      if (seq == _searchSeq) {
        searchResults = [];
        _nextOffset = '';
      }
    } finally {
      if (seq == _searchSeq) {
        searching = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore({required int chatId}) async {
    if (!canLoadMore) return;
    final seq = _searchSeq;
    final offset = _nextOffset;
    final q = _lastQuery;
    loadingMore = true;
    loadMoreFailed = false;
    notifyListeners();
    try {
      final page = await _fetchPage(
        query: q,
        chatId: chatId,
        offset: offset,
        seq: seq,
      );
      if (page == null || seq != _searchSeq) return;
      if (page.items.isEmpty) {
        _nextOffset = '';
      } else {
        searchResults = [...searchResults, ...page.items];
        _nextOffset = page.nextOffset;
      }
    } catch (_) {
      // Keep existing results; allow retry by leaving nextOffset intact.
      loadMoreFailed = true;
    } finally {
      if (seq == _searchSeq) {
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<({List<GifItem> items, String nextOffset})?> _fetchPage({
    required String query,
    required int chatId,
    required String offset,
    required int seq,
  }) async {
    final botId = await _resolveGifBot();
    if (botId == null || seq != _searchSeq) return null;
    final result = await _td.query({
      '@type': 'getInlineQueryResults',
      'bot_user_id': botId,
      'chat_id': chatId,
      'query': query,
      'offset': offset,
    });
    if (seq != _searchSeq) return null;
    final queryId = result.int64('inline_query_id');
    final items = <GifItem>[];
    for (final raw
        in result.objects('results') ?? const <Map<String, dynamic>>[]) {
      if (raw.type != 'inlineQueryResultAnimation') continue;
      final anim = raw.obj('animation');
      if (anim == null) continue;
      final parsed = _parseOne(anim);
      if (parsed == null) continue;
      items.add(
        GifItem(
          id: parsed.id,
          remoteId: parsed.remoteId,
          width: parsed.width,
          height: parsed.height,
          stillThumb: parsed.stillThumb,
          videoThumb: parsed.videoThumb,
          file: parsed.file,
          inlineQueryId: queryId,
          resultId: raw.str('id'),
          title: raw.str('title') ?? '',
        ),
      );
    }
    return (items: items, nextOffset: result.str('next_offset')?.trim() ?? '');
  }

  void clearSearch() {
    _searchSeq++;
    searchResults = [];
    searching = false;
    loadingMore = false;
    loadMoreFailed = false;
    _nextOffset = '';
    _lastQuery = '';
    notifyListeners();
  }

  Future<int?> _resolveGifBot() async {
    if (_botUserId != null) return _botUserId;
    try {
      final opt = await _td.query({
        '@type': 'getOption',
        'name': 'animation_search_bot_username',
      });
      final username = opt.str('value')?.trim();
      if (username == null || username.isEmpty) return null;
      final chat = await _td.query({
        '@type': 'searchPublicChat',
        'username': username.startsWith('@') ? username.substring(1) : username,
      });
      final type = chat.obj('type');
      final userId = type?.type == 'chatTypePrivate'
          ? type?.int64('user_id')
          : chat.int64('id');
      if (userId == null || userId == 0) return null;
      _botUserId = userId;
      return userId;
    } catch (_) {
      return null;
    }
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateSavedAnimations') return;
    _savedProjection.seed([...saved, ...searchResults], (item) => item.id);
    _savedProjection.setOrder(update.int64Array('animation_ids') ?? const []);
    if (!_savedLoaded) return;
    saved = _savedProjection.items;
    notifyListeners();
    // TDLib has no per-ID animation metadata getter. A single collection read
    // is necessary only when this update introduces metadata we do not have.
    if (_savedProjection.missingIds.isNotEmpty) unawaited(_loadSaved());
  }

  List<GifItem> _parseAnimations(List<Map<String, dynamic>>? array) {
    if (array == null) return [];
    final out = <GifItem>[];
    for (final anim in array) {
      final item = _parseOne(anim);
      if (item != null) out.add(item);
    }
    return out;
  }

  GifItem? _parseOne(Map<String, dynamic> anim) {
    final file = anim.obj('animation');
    final id = file?.int64('id') ?? file?.integer('id');
    if (file == null || id == null) return null;
    final mini = TDParse.decodeMiniThumb(anim.obj('minithumbnail'));
    final thumbs = _splitThumb(anim.obj('thumbnail'), mini);
    return GifItem(
      id: id,
      remoteId: file.obj('remote')?.str('id'),
      width: anim.integer('width') ?? 320,
      height: anim.integer('height') ?? 320,
      stillThumb:
          thumbs.still ??
          (mini != null ? TdFileRef(id: 0, miniThumb: mini) : null),
      videoThumb: thumbs.video,
      file: TDParse.fileRef(file, miniThumb: mini),
    );
  }

  /// Separates still-image posters from MPEG4 first-frame thumbs.
  ({TdFileRef? still, TdFileRef? video}) _splitThumb(
    Map<String, dynamic>? thumbnail,
    Uint8List? mini,
  ) {
    if (thumbnail == null) return (still: null, video: null);
    final fmt = thumbnail.obj('format')?.type ?? '';
    final ref = TDParse.fileRef(thumbnail.obj('file'), miniThumb: mini);
    if (ref == null) return (still: null, video: null);
    const still = {
      'thumbnailFormatJpeg',
      'thumbnailFormatPng',
      'thumbnailFormatWebp',
      'thumbnailFormatGif',
    };
    if (fmt == 'thumbnailFormatMpeg4') {
      return (still: null, video: ref);
    }
    if (fmt.isEmpty || still.contains(fmt)) {
      return (still: ref, video: null);
    }
    // tgs/webm thumbs are not useful as GIF posters.
    return (still: null, video: null);
  }
}
