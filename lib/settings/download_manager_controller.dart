//
//  download_manager_controller.dart
//
//  TDLib official file-download list: enqueue via addFileToDownloads, pause /
//  resume via toggleDownloadIsPaused, driven by updateFile*Downloads.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../platform/download_file_name.dart';
import '../platform/download_foreground_service.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';

@immutable
class DownloadKey {
  const DownloadKey(this.accountSlot, this.fileId);

  final int accountSlot;
  final int fileId;

  @override
  bool operator ==(Object other) =>
      other is DownloadKey &&
      other.accountSlot == accountSlot &&
      other.fileId == fileId;

  @override
  int get hashCode => Object.hash(accountSlot, fileId);
}

enum DownloadPurpose { preview, playback, offline, export }

enum DownloadMediaKind {
  photo,
  video,
  animation,
  audio,
  voice,
  document,
  sticker,
  wallpaper,
}

enum DownloadState {
  queued,
  downloading,
  paused,
  cached,
  awaitingExport,
  exporting,
  exported,
  failed,
}

class DownloadItem {
  const DownloadItem({
    this.accountSlot = 0,
    required this.fileId,
    required this.fileName,
    required this.downloaded,
    required this.total,
    required this.isActive,
    required this.isCompleted,
    required this.isPaused,
    this.originalFileName,
    this.nameOrigin = DownloadNameOrigin.legacy,
    this.date = 0,
    this.localPath,
    this.mimeType,
    this.chatId,
    this.messageId,
  });

  static const Object _unset = Object();

  final int accountSlot;
  final int fileId;
  final String fileName;
  final String? originalFileName;
  final DownloadNameOrigin nameOrigin;
  final int downloaded;
  final int total;
  final bool isActive;
  final bool isCompleted;
  final bool isPaused;
  final int date;
  final String? localPath;
  final String? mimeType;
  final int? chatId;
  final int? messageId;

  double? get fraction {
    if (isCompleted) return 1;
    if (total <= 0 || downloaded <= 0) return null;
    return (downloaded / total).clamp(0.0, 1.0);
  }

  /// Waiting behind another download (not user-paused).
  bool get isQueued => !isCompleted && !isPaused && !isActive;

  DownloadItem copyWith({
    String? fileName,
    Object? originalFileName = _unset,
    DownloadNameOrigin? nameOrigin,
    int? downloaded,
    int? total,
    bool? isActive,
    bool? isCompleted,
    bool? isPaused,
    int? date,
    Object? localPath = _unset,
    Object? mimeType = _unset,
    Object? chatId = _unset,
    Object? messageId = _unset,
  }) {
    return DownloadItem(
      accountSlot: accountSlot,
      fileId: fileId,
      fileName: fileName ?? this.fileName,
      originalFileName: identical(originalFileName, _unset)
          ? this.originalFileName
          : originalFileName as String?,
      nameOrigin: nameOrigin ?? this.nameOrigin,
      downloaded: downloaded ?? this.downloaded,
      total: total ?? this.total,
      isActive: isActive ?? this.isActive,
      isCompleted: isCompleted ?? this.isCompleted,
      isPaused: isPaused ?? this.isPaused,
      date: date ?? this.date,
      localPath: identical(localPath, _unset)
          ? this.localPath
          : localPath as String?,
      mimeType: identical(mimeType, _unset)
          ? this.mimeType
          : mimeType as String?,
      chatId: identical(chatId, _unset) ? this.chatId : chatId as int?,
      messageId: identical(messageId, _unset)
          ? this.messageId
          : messageId as int?,
    );
  }
}

class DownloadManagerController extends ChangeNotifier {
  DownloadManagerController._();
  static final DownloadManagerController shared = DownloadManagerController._();

  static const _notifyThrottle = Duration(milliseconds: 120);

  /// Document downloads use 10–28 so thumbs/video (often 30–32) stay above.
  static const _fifoPriorityMax = 28;
  static const _fifoPriorityMin = 10;

  final TdClient _client = TdClient.shared;
  final Map<DownloadKey, DownloadItem> _active = {};
  final Map<DownloadKey, ResolvedDownloadName> _resolvedNames = {};
  final Map<DownloadKey, DownloadItem> _completed = {};
  final Map<int, int> _recentClearGeneration = {};
  bool _started = false;
  int _trackedSlot = -1;
  bool _syncInFlight = false;
  Timer? _syncRetryTimer;
  DateTime? _lastNotify;
  Timer? _trailingNotify;
  int _activeCount = 0;
  int _pausedCount = 0;
  int _completedCount = 0;
  int _totalSize = 0;
  int _downloadedSize = 0;

  /// Decrements on each enqueue so earlier files keep higher TDLib priority.
  int _nextPriority = _fifoPriorityMax;

  List<DownloadItem> get activeDownloads {
    final slot = _client.activeSlot;
    final list =
        _active.values
            .where((item) => item.accountSlot == slot)
            .toList(growable: false)
          ..sort(
            (a, b) =>
                a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
          );
    return List<DownloadItem>.unmodifiable(list);
  }

  List<DownloadItem> get recentDownloads {
    final slot = _client.activeSlot;
    final list =
        _completed.values
            .where((item) => item.accountSlot == slot)
            .toList(growable: false)
          ..sort((a, b) => b.fileId.compareTo(a.fileId));
    return List<DownloadItem>.unmodifiable(list);
  }

  bool get isEmpty => activeDownloads.isEmpty && recentDownloads.isEmpty;

  /// Active + paused entries in the official download list.
  int get activeCount => _activeCount;

  int get pausedCount => _pausedCount;

  int get completedCount => _completedCount;

  /// True when the chat-list indicator should show (active, paused, or recent).
  bool get hasManagedWork =>
      activeDownloads.isNotEmpty ||
      recentDownloads.isNotEmpty ||
      _activeCount > 0 ||
      _pausedCount > 0 ||
      _completedCount > 0;

  int get totalSize => _totalSize;

  int get downloadedSize => _downloadedSize;

  /// Aggregate progress for the header ring; null when size is unknown.
  double? get overallFraction {
    if (_totalSize > 0) {
      return (_downloadedSize / _totalSize).clamp(0.0, 1.0);
    }
    var downloaded = 0;
    var total = 0;
    for (final item in _active.values) {
      if (item.total > 0) {
        downloaded += item.downloaded.clamp(0, item.total);
        total += item.total;
      }
    }
    if (total <= 0) return null;
    return (downloaded / total).clamp(0.0, 1.0);
  }

  void initialize() {
    if (!_started) {
      _started = true;
      // Preserve the originating account for file ids, which are per-client.
      _client
          .subscribeAll(
            types: const {
              'updateAuthorizationState',
              'updateFileDownloads',
              'updateFileAddedToDownloads',
              'updateFileDownload',
              'updateFileRemovedFromDownloads',
              'updateFile',
            },
          )
          .listen(_onScopedUpdate);
      _client.onActiveClientChanged.listen((_) {
        unawaited(_syncSlot(forceReload: true));
      });
      DownloadForegroundService.initialize(
        pauseAll: () => setAllAccountsPaused(true),
        cancelAll: cancelAllAccountsActive,
      );
    }
    unawaited(_syncSlot(forceReload: true));
  }

  /// Adds a message file to TDLib's download list (persistent + pausable).
  ///
  /// Uses FIFO priorities: equal TDLib priority prefers the *last* enqueue, so
  /// we assign decreasing values (28→10) so earlier taps keep downloading.
  Future<void> enqueue({
    required int fileId,
    required int chatId,
    required int messageId,
    int? accountSlot,
    int? priority,
    String? fileName,
    String? originalFileName,
    DownloadNameOrigin? nameOrigin,
  }) async {
    if (fileId == 0 || chatId == 0 || messageId == 0) return;
    final assigned = (priority ?? _allocateFifoPriority()).clamp(1, 32);
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) {
      throw StateError('TDLib account slot $slot is unavailable');
    }
    final previous = itemFor(fileId, accountSlot: slot);
    final resolved = resolveDownloadName(originalFileName: fileName);
    final displayName = previous?.fileName ?? resolved.fileName;
    try {
      final file = await _client.queryTo({
        '@type': 'addFileToDownloads',
        'file_id': fileId,
        'chat_id': chatId,
        'message_id': messageId,
        'priority': assigned,
      }, clientId);
      _mergeFileProgress(file, accountSlot: slot, preferredName: displayName);
      final key = DownloadKey(slot, fileId);
      final current = _active[key] ?? _completed[key];
      if (current != null && previous == null) {
        final named = current.copyWith(
          originalFileName: originalFileName ?? resolved.originalFileName,
          nameOrigin: nameOrigin ?? resolved.origin,
          chatId: chatId,
          messageId: messageId,
        );
        if (named.isCompleted) {
          _completed[key] = named;
        } else {
          _active[key] = named;
        }
      }
      _notify(force: true);
    } catch (error) {
      debugPrint('download enqueue failed: $error');
      rethrow;
    }
  }

  int _allocateFifoPriority() {
    final value = _nextPriority;
    if (_nextPriority > _fifoPriorityMin) {
      _nextPriority -= 1;
    }
    return value;
  }

  void _resetFifoPriorityIfIdle() {
    if (_active.isEmpty) {
      _nextPriority = _fifoPriorityMax;
    }
  }

  Future<void> setPaused(int fileId, bool paused, {int? accountSlot}) async {
    if (fileId == 0) return;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    final key = DownloadKey(slot, fileId);
    try {
      await _client.queryTo({
        '@type': 'toggleDownloadIsPaused',
        'file_id': fileId,
        'is_paused': paused,
      }, clientId);
      final existing = _active[key];
      if (existing != null) {
        _active[key] = existing.copyWith(isPaused: paused, isActive: !paused);
        if (slot == _client.activeSlot && existing.isPaused != paused) {
          if (paused) {
            _activeCount = math.max(0, _activeCount - 1);
            _pausedCount += 1;
          } else {
            _pausedCount = math.max(0, _pausedCount - 1);
            _activeCount += 1;
          }
        }
        _notify(force: true);
      }
    } catch (error) {
      debugPrint('download pause failed: $error');
    }
  }

  Future<void> setAllPaused(bool paused, {int? accountSlot}) async {
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    try {
      await _client.queryTo({
        '@type': 'toggleAllDownloadsArePaused',
        'are_paused': paused,
      }, clientId);
      for (final key in _active.keys.toList()) {
        final item = _active[key]!;
        if (item.accountSlot != slot) continue;
        _active[key] = item.copyWith(isPaused: paused, isActive: !paused);
      }
      final visibleCount = _active.values
          .where((item) => item.accountSlot == slot)
          .length;
      if (slot == _client.activeSlot) {
        _activeCount = paused ? 0 : visibleCount;
        _pausedCount = paused ? visibleCount : 0;
      }
      _notify(force: true);
    } catch (error) {
      debugPrint('download pause-all failed: $error');
    }
  }

  Future<void> setAllAccountsPaused(bool paused) async {
    final slots = _active.keys.map((key) => key.accountSlot).toSet();
    for (final slot in slots) {
      final clientId = _client.clientId(slot);
      if (clientId == null) continue;
      try {
        await _client.queryTo({
          '@type': 'toggleAllDownloadsArePaused',
          'are_paused': paused,
        }, clientId);
      } catch (_) {}
    }
    for (final key in _active.keys.toList()) {
      final item = _active[key]!;
      _active[key] = item.copyWith(isPaused: paused, isActive: !paused);
    }
    _notify(force: true);
  }

  Future<bool> remove(
    int fileId, {
    int? accountSlot,
    bool deleteFromCache = false,
  }) async {
    if (fileId == 0) return false;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    final key = DownloadKey(slot, fileId);
    if (clientId == null) return false;
    try {
      await _client.queryTo({
        '@type': 'removeFileFromDownloads',
        'file_id': fileId,
        'delete_from_cache': deleteFromCache,
      }, clientId);
    } catch (error) {
      debugPrint('download remove failed: $error');
      return false;
    }
    if (deleteFromCache) {
      TdFileCenter.shared.clearCachedPath(fileId, accountSlot: slot);
    }
    _active.remove(key);
    _completed.remove(key);
    _resetFifoPriorityIfIdle();
    _notify(force: true);
    return true;
  }

  /// Clears local-path state after the file was deleted outside this controller
  /// (e.g. SharedMedia `deleteFile`). Removes the entry from active/recent.
  void invalidateLocal(int fileId, {int? accountSlot}) {
    if (fileId == 0) return;
    final slot = accountSlot ?? _client.activeSlot;
    final key = DownloadKey(slot, fileId);
    TdFileCenter.shared.clearCachedPath(fileId, accountSlot: slot);
    final existing = itemFor(fileId, accountSlot: slot);
    if (existing == null) return;
    _active.remove(key);
    _completed.remove(key);
    _resetFifoPriorityIfIdle();
    _notify(force: true);
  }

  /// Clears completed entries from the download list (keeps local files).
  Future<bool> clearRecent({int? accountSlot}) async {
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return false;
    try {
      await _client.queryTo({
        '@type': 'removeAllFilesFromDownloads',
        'only_active': false,
        'only_completed': true,
        'delete_from_cache': false,
      }, clientId);
    } catch (error) {
      debugPrint('download clear-recent failed: $error');
      return false;
    }
    _completed.removeWhere((key, _) => key.accountSlot == slot);
    _recentClearGeneration[slot] = (_recentClearGeneration[slot] ?? 0) + 1;
    if (slot == _client.activeSlot) _completedCount = 0;
    _notify(force: true);
    return true;
  }

  /// Keeps the UI consistent when TDLib no longer recognizes a stale recent
  /// entry. The coordinator persists a tombstone so reloads stay hidden.
  void forgetCompletedLocally(int accountSlot, {int? fileId}) {
    _completed.removeWhere(
      (key, _) =>
          key.accountSlot == accountSlot &&
          (fileId == null || key.fileId == fileId),
    );
    _recentClearGeneration[accountSlot] =
        (_recentClearGeneration[accountSlot] ?? 0) + 1;
    _notify(force: true);
  }

  Future<void> cancelAllActive() async {
    final slot = _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    try {
      await _client.queryTo({
        '@type': 'removeAllFilesFromDownloads',
        'only_active': true,
        'only_completed': false,
        'delete_from_cache': false,
      }, clientId);
    } catch (error) {
      debugPrint('download cancel-all failed: $error');
    }
    _active.removeWhere((key, _) => key.accountSlot == slot);
    _activeCount = 0;
    _pausedCount = 0;
    _resetFifoPriorityIfIdle();
    _notify(force: true);
  }

  Future<void> cancelAllAccountsActive() async {
    final slots = _active.keys.map((key) => key.accountSlot).toSet();
    for (final slot in slots) {
      final clientId = _client.clientId(slot);
      if (clientId == null) continue;
      try {
        await _client.queryTo({
          '@type': 'removeAllFilesFromDownloads',
          'only_active': true,
          'only_completed': false,
          'delete_from_cache': false,
        }, clientId);
      } catch (_) {}
    }
    _active.clear();
    _activeCount = 0;
    _pausedCount = 0;
    _resetFifoPriorityIfIdle();
    _notify(force: true);
  }

  /// Legacy alias used by older call sites — removes from the download list.
  void cancel(int fileId) {
    unawaited(remove(fileId));
  }

  DownloadItem? itemFor(int fileId, {int? accountSlot}) {
    final key = DownloadKey(accountSlot ?? _client.activeSlot, fileId);
    return _active[key] ?? _completed[key];
  }

  /// Waits for the official TDLib download-list entry, without issuing a
  /// competing downloadFile request for the same file.
  Future<bool> waitUntilCompleted(DownloadKey key) async {
    final first = itemFor(key.fileId, accountSlot: key.accountSlot);
    if (first == null) return false;
    if (first.isCompleted) return true;
    final completion = Completer<bool>();
    late VoidCallback listener;
    listener = () {
      final item = itemFor(key.fileId, accountSlot: key.accountSlot);
      if (item == null || item.isCompleted) {
        removeListener(listener);
        if (!completion.isCompleted) {
          completion.complete(item?.isCompleted ?? false);
        }
      }
    };
    addListener(listener);
    listener();
    try {
      return await completion.future.timeout(const Duration(minutes: 30));
    } on TimeoutException {
      removeListener(listener);
      return false;
    }
  }

  List<DownloadItem> filtered({String query = ''}) {
    final q = query.trim().toLowerCase();
    final all = [...activeDownloads, ...recentDownloads];
    if (q.isEmpty) return all;
    return [
      for (final item in all)
        if (item.fileName.toLowerCase().contains(q)) item,
    ];
  }

  void _onScopedUpdate(TdScopedUpdate scoped) {
    final slot = scoped.slot;
    final update = scoped.update;
    final isVisibleSlot = slot == _client.activeSlot;
    if (isVisibleSlot) unawaited(_syncSlot(forceReload: false));
    if (update.type == 'updateAuthorizationState' &&
        update.obj('authorization_state')?.type == 'authorizationStateReady') {
      // Startup and wake events can arrive before the active TDLib client is
      // ready. Retry the initial snapshot only after the client is valid.
      if (isVisibleSlot) unawaited(_syncSlot(forceReload: true));
    }
    switch (update.type) {
      case 'updateFileDownloads':
        if (isVisibleSlot) {
          _totalSize = update.int64('total_size') ?? _totalSize;
          _downloadedSize = update.int64('downloaded_size') ?? _downloadedSize;
          _notify();
        }
      case 'updateFileAddedToDownloads':
        final raw = update.obj('file_download');
        if (raw != null) _ingestFileDownload(raw, accountSlot: slot);
        if (isVisibleSlot) {
          _applyCounts(update.obj('counts'));
        }
        _notify(force: true);
      case 'updateFileDownload':
        final fileId = update.integer('file_id');
        if (fileId == null || fileId == 0) return;
        final completeDate = update.integer('complete_date') ?? 0;
        final paused = update.boolean('is_paused') ?? false;
        if (isVisibleSlot) _applyCounts(update.obj('counts'));
        final key = DownloadKey(slot, fileId);
        final existing = _active[key] ?? _completed[key];
        if (completeDate > 0 && existing != null) {
          final item = existing.copyWith(
            isCompleted: true,
            isActive: false,
            isPaused: false,
            date: existing.date == 0 ? completeDate : existing.date,
          );
          _active.remove(key);
          _completed[key] = item;
          _resetFifoPriorityIfIdle();
          final path = TdFileCenter.shared.peekCompletedPath(
            fileId,
            accountSlot: slot,
          );
          if (path != null) {
            _completed[key] = item.copyWith(localPath: path);
          } else if (!existing.isCompleted || existing.localPath == null) {
            // The completion event already updated the index. Only recover
            // the file state when updateFile hasn't supplied its path yet.
            unawaited(_refreshFileProgress(fileId, accountSlot: slot));
          }
        } else if (existing != null) {
          _completed.remove(key);
          _active[key] = existing.copyWith(
            isPaused: paused,
            // Waiting (queued) downloads are not paused and not active; keep
            // prior isActive until getFile refreshes downloading state.
            isActive: paused ? false : existing.isActive,
            isCompleted: false,
          );
        }
        _notify(force: true);
      case 'updateFileRemovedFromDownloads':
        final fileId = update.integer('file_id');
        if (fileId != null) {
          final key = DownloadKey(slot, fileId);
          _active.remove(key);
          _completed.remove(key);
        }
        if (isVisibleSlot) _applyCounts(update.obj('counts'));
        _resetFifoPriorityIfIdle();
        _notify(force: true);
      case 'updateFile':
        final file = update.obj('file');
        if (file != null) {
          final id = file.integer('id');
          final before = id == null ? null : itemFor(id, accountSlot: slot);
          _mergeFileProgress(file, accountSlot: slot);
          final after = id == null ? null : itemFor(id, accountSlot: slot);
          if (after != null &&
              (before == null ||
                  before.isCompleted != after.isCompleted ||
                  before.isActive != after.isActive ||
                  before.isPaused != after.isPaused ||
                  before.downloaded != after.downloaded ||
                  before.localPath != after.localPath)) {
            _notify(force: after.isCompleted);
          }
        }
    }
  }

  Future<void> _syncSlot({required bool forceReload}) async {
    if (_syncInFlight) return;
    if (!_client.hasActiveClient || !_client.isActiveAccountReady) {
      if (forceReload) _scheduleSyncRetry();
      return;
    }
    _syncInFlight = true;
    try {
      final slot = _client.activeSlot;
      if (slot == _trackedSlot && !forceReload) return;
      final slotChanged = slot != _trackedSlot;
      _trackedSlot = slot;
      if (slotChanged) {
        _activeCount = 0;
        _pausedCount = 0;
        _completedCount = 0;
        _resetFifoPriorityIfIdle();
        _notify(force: true);
      }
      final clientId = _client.clientId(slot);
      if (clientId == null || !_client.isClientActiveForSlot(slot, clientId)) {
        _scheduleSyncRetry();
        return;
      }
      await _reloadLists(clientId, slot);
    } finally {
      _syncInFlight = false;
    }
  }

  void _scheduleSyncRetry() {
    if (_syncRetryTimer != null) return;
    _syncRetryTimer = Timer(const Duration(seconds: 2), () {
      _syncRetryTimer = null;
      unawaited(_syncSlot(forceReload: true));
    });
  }

  Future<void> _reloadLists(int clientId, int accountSlot) async {
    try {
      // Rebuild from TDLib so completed items leave the active section.
      final keepProgress = <DownloadKey, DownloadItem>{
        for (final entry in _active.entries)
          if (entry.key.accountSlot == accountSlot) entry.key: entry.value,
        for (final entry in _completed.entries)
          if (entry.key.accountSlot == accountSlot) entry.key: entry.value,
      };
      _active.removeWhere((key, _) => key.accountSlot == accountSlot);
      _completed.removeWhere((key, _) => key.accountSlot == accountSlot);
      await Future.wait([
        _searchInto(
          active: true,
          completed: false,
          clientId: clientId,
          accountSlot: accountSlot,
        ),
        _searchInto(
          active: false,
          completed: true,
          clientId: clientId,
          accountSlot: accountSlot,
        ),
      ]);
      for (final entry in keepProgress.entries) {
        final current = _active[entry.key] ?? _completed[entry.key];
        if (current == null) continue;
        final prev = entry.value;
        final merged = current.copyWith(
          downloaded: current.downloaded > 0
              ? current.downloaded
              : prev.downloaded,
          total: current.total > 0 ? current.total : prev.total,
          localPath: current.localPath ?? prev.localPath,
          mimeType: current.mimeType ?? prev.mimeType,
          fileName: current.fileName.startsWith('File ')
              ? prev.fileName
              : current.fileName,
        );
        if (merged.isCompleted) {
          _completed[entry.key] = merged;
        } else {
          _active[entry.key] = merged;
        }
      }
      _notify(force: true);
    } catch (error) {
      debugPrint('download list reload failed: $error');
      if (error is StateError ||
          error.toString().contains('Invalid TDLib instance')) {
        _scheduleSyncRetry();
      }
    }
  }

  Future<void> _searchInto({
    required bool active,
    required bool completed,
    required int accountSlot,
    required int clientId,
  }) async {
    final clearGeneration = _recentClearGeneration[accountSlot] ?? 0;
    var offset = '';
    final visited = <String>{};
    while (visited.add(offset)) {
      final request = {
        '@type': 'searchFileDownloads',
        'query': '',
        'only_active': active,
        'only_completed': completed,
        'offset': offset,
        'limit': 50,
      };
      final res = await _client.queryTo(request, clientId);
      if (_client.clientId(accountSlot) != clientId) return;
      if (accountSlot == _client.activeSlot) {
        _applyCounts(res.obj('total_counts'));
      }
      final files = res.objects('files') ?? const <Map<String, dynamic>>[];
      if (completed &&
          (_recentClearGeneration[accountSlot] ?? 0) != clearGeneration) {
        return;
      }
      for (final raw in files) {
        _ingestFileDownload(raw, accountSlot: accountSlot);
      }
      offset = res.str('next_offset') ?? '';
      if (offset.isEmpty) break;
    }
  }

  void _ingestFileDownload(
    Map<String, dynamic> raw, {
    required int accountSlot,
  }) {
    final fileId = raw.integer('file_id');
    if (fileId == null || fileId == 0) return;
    final key = DownloadKey(accountSlot, fileId);
    final message = raw.obj('message');
    final completeDate = raw.integer('complete_date') ?? 0;
    final paused = raw.boolean('is_paused') ?? false;
    final completed = completeDate > 0;
    final chatId = message?.int64('chat_id');
    final messageId = message?.int64('id');
    final addDate = raw.integer('add_date') ?? 0;
    final mime = _mimeTypeFromMessage(message);
    final existing = _active[key] ?? _completed[key];
    final original = _fileNameFromMessage(message);
    final kind = _kindFromMessage(message);
    final resolved = resolveDownloadName(
      originalFileName: original,
      mimeType: mime,
      kind: kind,
      date: addDate > 0
          ? DateTime.fromMillisecondsSinceEpoch(addDate * 1000)
          : null,
    );
    final known =
        _resolvedNames[key] ??
        (existing != null && existing.nameOrigin != DownloadNameOrigin.legacy
            ? ResolvedDownloadName(
                existing.fileName,
                existing.nameOrigin,
                existing.originalFileName,
              )
            : null);
    final selected =
        known != null &&
            (original == null || known.origin == DownloadNameOrigin.original)
        ? known
        : resolved;
    final retainLegacy =
        message == null && existing?.nameOrigin == DownloadNameOrigin.legacy;
    final name = retainLegacy ? existing!.fileName : selected.fileName;
    final item = DownloadItem(
      accountSlot: accountSlot,
      fileId: fileId,
      fileName: name,
      originalFileName: retainLegacy
          ? existing!.originalFileName
          : selected.originalFileName,
      nameOrigin: retainLegacy ? DownloadNameOrigin.legacy : selected.origin,
      downloaded: existing?.downloaded ?? 0,
      total: existing?.total ?? 0,
      isActive: !completed && !paused,
      isCompleted: completed,
      isPaused: !completed && paused,
      date: addDate > 0 ? addDate : (existing?.date ?? 0),
      localPath: existing?.localPath,
      mimeType: mime ?? existing?.mimeType,
      chatId: chatId ?? existing?.chatId,
      messageId: messageId ?? existing?.messageId,
    );
    if (item.nameOrigin != DownloadNameOrigin.legacy) {
      _resolvedNames[key] = ResolvedDownloadName(
        item.fileName,
        item.nameOrigin,
        item.originalFileName,
      );
    }
    if (completed) {
      _active.remove(key);
      _completed[key] = item;
      _resetFifoPriorityIfIdle();
    } else {
      _completed.remove(key);
      _active[key] = item;
    }
    final file = message == null ? null : _fileFromMessage(message, fileId);
    if (file?.obj('local') != null) {
      _mergeFileProgress(file!, accountSlot: accountSlot);
    } else if (item.localPath == null || item.total <= 0) {
      unawaited(_refreshFileProgress(fileId, accountSlot: accountSlot));
    }
  }

  Future<void> _refreshFileProgress(
    int fileId, {
    required int accountSlot,
  }) async {
    try {
      final key = DownloadKey(accountSlot, fileId);
      final before = _active[key] ?? _completed[key];
      final clientId = _client.clientId(accountSlot);
      if (clientId == null) return;
      final file = await _client.queryTo({
        '@type': 'getFile',
        'file_id': fileId,
      }, clientId);
      if (_client.clientId(accountSlot) != clientId ||
          !identical(before, _active[key] ?? _completed[key]))
        return;
      _mergeFileProgress(file, accountSlot: accountSlot);
      if (accountSlot == _client.activeSlot) _notify();
    } catch (_) {}
  }

  void _mergeFileProgress(
    Map<String, dynamic> file, {
    required int accountSlot,
    String? preferredName,
  }) {
    final id = file.integer('id');
    final local = file.obj('local');
    if (id == null || id == 0 || local == null) return;
    final key = DownloadKey(accountSlot, id);
    final existing = _active[key] ?? _completed[key];
    if (existing == null && preferredName == null) return;

    final completed = local.boolean('is_downloading_completed') == true;
    final active = local.boolean('is_downloading_active') == true;
    final expectedSize = file.integer('expected_size') ?? 0;
    final fileSize = file.integer('size') ?? 0;
    final total = expectedSize > 0 ? expectedSize : fileSize;
    final downloadedSize = local.integer('downloaded_size') ?? 0;
    final downloadedPrefix = local.integer('downloaded_prefix_size') ?? 0;
    final downloaded = completed
        ? (total > 0 ? total : downloadedSize)
        : math.max(downloadedSize, downloadedPrefix);
    final path = local.str('path');
    final base =
        existing ??
        DownloadItem(
          accountSlot: accountSlot,
          fileId: id,
          fileName: preferredName ?? resolveDownloadName().fileName,
          downloaded: 0,
          total: 0,
          isActive: active,
          isCompleted: completed,
          isPaused: false,
        );

    final String? nextPath;
    if (path != null && path.isNotEmpty) {
      nextPath = path;
    } else if (!completed) {
      // TDLib cleared the local path (cache deleted / incomplete) — drop stale.
      nextPath = null;
    } else {
      nextPath = base.localPath;
    }

    final next = base.copyWith(
      fileName: base.fileName,
      downloaded: downloaded,
      total: total > 0 ? total : base.total,
      isActive: existing?.isPaused == true ? false : active,
      isCompleted: completed,
      localPath: nextPath,
    );

    if (next.isCompleted || completed) {
      _active.remove(key);
      _completed[key] = next.copyWith(
        isActive: false,
        isPaused: false,
        isCompleted: true,
      );
      _resetFifoPriorityIfIdle();
    } else if (_active.containsKey(key) ||
        _completed.containsKey(key) ||
        preferredName != null) {
      _completed.remove(key);
      _active[key] = next;
    }
  }

  void _applyCounts(Map<String, dynamic>? counts) {
    if (counts == null) return;
    _activeCount = counts.integer('active_count') ?? _activeCount;
    _pausedCount = counts.integer('paused_count') ?? _pausedCount;
    _completedCount = counts.integer('completed_count') ?? _completedCount;
  }

  /// The ledger owns the stable name across process restarts and locale changes.
  void seedResolvedName(DownloadKey key, ResolvedDownloadName name) {
    if (name.origin == DownloadNameOrigin.legacy) return;
    _resolvedNames[key] = name;
    final item = _active[key] ?? _completed[key];
    if (item == null || item.nameOrigin == DownloadNameOrigin.original) return;
    final updated = item.copyWith(
      fileName: name.fileName,
      originalFileName: name.originalFileName,
      nameOrigin: name.origin,
    );
    if (_active.containsKey(key)) {
      _active[key] = updated;
    } else {
      _completed[key] = updated;
    }
    _notify();
  }

  void forgetResolvedNamesForAccount(int slot) =>
      _resolvedNames.removeWhere((key, _) => key.accountSlot == slot);

  static bool messageContainsFile(Map<String, dynamic> message, int fileId) =>
      _fileFromMessage(message, fileId) != null;

  static Map<String, dynamic>? _fileFromMessage(
    Map<String, dynamic> message,
    int fileId,
  ) {
    final content = message.obj('content');
    for (final kind in [
      'document',
      'audio',
      'video',
      'animation',
      'voice_note',
      'video_note',
    ]) {
      final candidate = content?.obj(kind)?.obj(kind);
      if (candidate?.int64('id') == fileId) return candidate;
    }
    for (final size
        in content?.obj('photo')?.objects('sizes') ??
            const <Map<String, dynamic>>[]) {
      final candidate = size.obj('photo');
      if (candidate?.int64('id') == fileId) return candidate;
    }
    return null;
  }

  static ResolvedDownloadName nameFromMessage(
    Map<String, dynamic> message, {
    DateTime? date,
  }) => resolveDownloadName(
    originalFileName: _fileNameFromMessage(message),
    mimeType: _mimeTypeFromMessage(message),
    kind: _kindFromMessage(message),
    date: date,
  );

  void applyRecoveredName(
    DownloadKey key,
    ResolvedDownloadName name, {
    required int? chatId,
    required int? messageId,
  }) {
    final item = _active[key] ?? _completed[key];
    if (item == null ||
        item.chatId != chatId ||
        item.messageId != messageId ||
        item.nameOrigin != DownloadNameOrigin.legacy) {
      return;
    }
    _resolvedNames[key] = name;
    final updated = item.copyWith(
      fileName: name.fileName,
      originalFileName: name.originalFileName,
      nameOrigin: name.origin,
    );
    if (_active.containsKey(key)) {
      _active[key] = updated;
    } else {
      _completed[key] = updated;
    }
    _notify();
  }

  static String? _fileNameFromMessage(Map<String, dynamic>? message) {
    if (message == null) return null;
    final content = message.obj('content');
    for (final kind in ['document', 'audio', 'video', 'animation']) {
      final actual = content?.obj(kind)?.str('file_name')?.trim();
      if (actual != null && actual.isNotEmpty) return actual;
    }
    return null;
  }

  static String _kindFromMessage(Map<String, dynamic>? message) {
    final type = message?.obj('content')?.str('@type');
    return switch (type) {
      'messagePhoto' => 'photo',
      'messageVideo' || 'messageVideoNote' => 'video',
      'messageAnimation' => 'animation',
      'messageAudio' => 'audio',
      'messageVoiceNote' => 'voice',
      _ => 'document',
    };
  }

  static String? _mimeTypeFromMessage(Map<String, dynamic>? message) {
    if (message == null) return null;
    final content = message.obj('content');
    for (final kind in ['document', 'audio', 'video', 'animation']) {
      final mime = content?.obj(kind)?.str('mime_type')?.trim();
      if (mime != null && mime.isNotEmpty) return mime;
    }
    final parsed = TDParse.message(message);
    final mime = parsed?.document?.mimeType?.trim();
    if (mime != null && mime.isNotEmpty) return mime;
    return null;
  }

  void _notify({bool force = false}) {
    final now = DateTime.now();
    if (!force &&
        _lastNotify != null &&
        now.difference(_lastNotify!) < _notifyThrottle) {
      _trailingNotify ??= Timer(
        _notifyThrottle - now.difference(_lastNotify!),
        () {
          _trailingNotify = null;
          _notify(force: true);
        },
      );
      return;
    }
    _trailingNotify?.cancel();
    _trailingNotify = null;
    _lastNotify = now;
    final allActive = _active.values.toList(growable: false);
    final aggregateDownloaded = allActive.fold<int>(
      0,
      (sum, item) => sum + item.downloaded,
    );
    final aggregateTotal = allActive.fold<int>(
      0,
      (sum, item) => sum + item.total,
    );
    unawaited(
      DownloadForegroundService.sync(
        activeCount: allActive.where((item) => item.isActive).length,
        pausedCount: allActive.where((item) => item.isPaused).length,
        downloaded: aggregateDownloaded,
        total: aggregateTotal,
      ),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _trailingNotify?.cancel();
    super.dispose();
  }
}
