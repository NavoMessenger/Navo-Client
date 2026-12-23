//
//  td_image_loader.dart
//
//  Resolves TDLib file ids to on-disk paths by driving downloadFile and
//  listening for updateFile. Used by PhotoAvatar / TDImage to show real profile
//  photos and thumbnails. The Flutter port of the Swift `TDFileCenter`.
//

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app/transition_coordinator.dart';
import '../app/transition_idle_work.dart';
import 'json_helpers.dart';
import 'td_client.dart';
import 'td_models.dart';

/// Purpose of an image-file request.  Keeping thumbnail work distinct from
/// preview/full-size work lets TDLib service what the user can see first.
enum MediaImageLoadIntent {
  thumbnail,
  visiblePreview,
  prefetchPreview,
  fullResolution,
}

extension MediaImageLoadIntentPolicy on MediaImageLoadIntent {
  int get priority => switch (this) {
    MediaImageLoadIntent.thumbnail => 32,
    MediaImageLoadIntent.visiblePreview => 20,
    MediaImageLoadIntent.prefetchPreview => 8,
    MediaImageLoadIntent.fullResolution => 24,
  };

  Duration get timeout => switch (this) {
    MediaImageLoadIntent.thumbnail => const Duration(seconds: 18),
    MediaImageLoadIntent.visiblePreview => const Duration(seconds: 45),
    MediaImageLoadIntent.prefetchPreview => const Duration(seconds: 30),
    MediaImageLoadIntent.fullResolution => const Duration(seconds: 180),
  };

  int get retries => switch (this) {
    MediaImageLoadIntent.thumbnail => 2,
    MediaImageLoadIntent.visiblePreview => 1,
    MediaImageLoadIntent.prefetchPreview => 0,
    MediaImageLoadIntent.fullResolution => 1,
  };
}

class _ScheduledImageRequest {
  _ScheduledImageRequest(this.intent, this.operation, this.completer);

  final MediaImageLoadIntent intent;
  final Future<void> Function() operation;
  final Completer<void> completer;
}

/// Bounds preview downloads while allowing tiny thumbnails to bypass the
/// queue. Visible work is selected before speculative prefetch work.
@visibleForTesting
class MediaImageDownloadScheduler {
  MediaImageDownloadScheduler({
    this.maxConcurrent = 4,
    bool Function()? isTransitioning,
    void Function(VoidCallback)? scheduleAfterMotion,
  }) : _isTransitioning = isTransitioning ?? _mobileTransitioning,
       _scheduleAfterMotion = scheduleAfterMotion ?? _afterMotion;

  final bool Function() _isTransitioning;
  final void Function(VoidCallback) _scheduleAfterMotion;
  bool _prefetchScheduled = false;
  static bool _mobileTransitioning() =>
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android) &&
      TransitionCoordinator.shared.profile.isAnimating;
  static void _afterMotion(VoidCallback work) =>
      TransitionIdleWork.shared.enqueue(work, isCurrent: () => true);

  final int maxConcurrent;
  final List<_ScheduledImageRequest> _pending = [];
  int _active = 0;

  int get activeCount => _active;
  int get pendingCount => _pending.length;

  Future<void> schedule(
    MediaImageLoadIntent intent,
    Future<void> Function() operation,
  ) {
    if (intent == MediaImageLoadIntent.thumbnail ||
        intent == MediaImageLoadIntent.fullResolution) {
      return operation();
    }
    final completer = Completer<void>();
    _pending.add(_ScheduledImageRequest(intent, operation, completer));
    _drain();
    return completer.future;
  }

  void _drain() {
    while (_active < maxConcurrent && _pending.isNotEmpty) {
      var selected = -1;
      final transitioning = _isTransitioning();
      for (var i = 0; i < _pending.length; i++) {
        if (transitioning &&
            _pending[i].intent == MediaImageLoadIntent.prefetchPreview) {
          continue;
        }
        if (selected < 0 ||
            _pending[i].intent.priority > _pending[selected].intent.priority) {
          selected = i;
        }
      }
      if (selected < 0) {
        if (!_prefetchScheduled) {
          _prefetchScheduled = true;
          _scheduleAfterMotion(() {
            _prefetchScheduled = false;
            _drain();
          });
        }
        return;
      }
      final request = _pending.removeAt(selected);
      _active++;
      Future<void>.sync(request.operation)
          .then<void>(
            (_) => request.completer.complete(),
            onError: request.completer.completeError,
          )
          .whenComplete(() {
            _active--;
            _drain();
          });
    }
  }
}

class TdFileProgress {
  const TdFileProgress({
    required this.fileId,
    required this.downloaded,
    required this.prefixDownloaded,
    required this.total,
    required this.isActive,
    required this.isCompleted,
    this.path,
    this.downloadOffset,
  });

  final int fileId;
  final int downloaded;
  final int prefixDownloaded;
  final int total;
  final bool isActive;
  final bool isCompleted;

  /// Local path when known (set before emitting a completed progress event).
  final String? path;

  /// TDLib 当前下载偏移：downloaded_prefix_size 从该偏移起算，非 0 时
  /// 前缀数据不能当作文件头就绪长度（视频流服务依赖此字段）。
  final int? downloadOffset;

  double? get fraction {
    if (isCompleted) return 1;
    if (total <= 0 || downloaded <= 0) return null;
    return (downloaded / total).clamp(0.0, 1.0);
  }

  double? get prefixFraction {
    if (isCompleted) return 1;
    if (total <= 0 || prefixDownloaded <= 0) return null;
    return (prefixDownloaded / total).clamp(0.0, 1.0);
  }
}

enum TdFileAvailability {
  usableLocal,
  partialLocal,
  staleCompletedLocal,
  remoteRecoverable,
  unavailable,
}

@immutable
class TdFileResolution {
  const TdFileResolution({
    required this.availability,
    required this.file,
    this.path,
    this.recovered = false,
  });

  final TdFileAvailability availability;
  final Map<String, dynamic> file;
  final String? path;
  final bool recovered;
}

@visibleForTesting
TdFileAvailability classifyTdFileAvailability(
  Map<String, dynamic> file, {
  required bool Function(String path) isUsablePath,
}) {
  final local = file.obj('local');
  if (local == null) return TdFileAvailability.unavailable;
  final path = local.str('path') ?? '';
  final usablePath = path.isNotEmpty && isUsablePath(path);
  final completed = local.boolean('is_downloading_completed') == true;
  if (completed && usablePath) return TdFileAvailability.usableLocal;
  if (completed) {
    final remote = file.obj('remote');
    final remoteId = remote?.str('id') ?? '';
    final remoteReady = remote?.boolean('is_uploading_completed') == true;
    final downloadable = local.boolean('can_be_downloaded') == true;
    final unsupportedUrl =
        remoteId.startsWith('http://') || remoteId.startsWith('https://');
    return downloadable && remoteReady && remoteId.isNotEmpty && !unsupportedUrl
        ? TdFileAvailability.remoteRecoverable
        : TdFileAvailability.staleCompletedLocal;
  }
  if (usablePath || local.boolean('can_be_downloaded') == true) {
    return TdFileAvailability.partialLocal;
  }
  return TdFileAvailability.unavailable;
}

@visibleForTesting
class TdFileRecoverySingleFlight {
  final Map<String, Future<TdFileResolution>> _flights = {};

  Future<TdFileResolution> run(
    String key,
    Future<TdFileResolution> Function() operation,
  ) {
    final existing = _flights[key];
    if (existing != null) return existing;
    late final Future<TdFileResolution> tracked;
    tracked = Future<TdFileResolution>.sync(operation).whenComplete(() {
      if (identical(_flights[key], tracked)) _flights.remove(key);
    });
    _flights[key] = tracked;
    return tracked;
  }

  void clearWhere(bool Function(String key) predicate) {
    _flights.removeWhere((key, _) => predicate(key));
  }

  int get activeCount => _flights.length;
}

class _TdFileFlight {
  final Completer<String?> completer = Completer<String?>();
  Timer? timeoutTimer;

  Future<String?> get future => completer.future;

  void complete(String? value) {
    timeoutTimer?.cancel();
    timeoutTimer = null;
    if (!completer.isCompleted) completer.complete(value);
  }
}

/// One in-flight result per account/file key.
///
/// Kept as a small separately-testable primitive because callers must share
/// not only the underlying TDLib request, but the exact same pending Future.
@visibleForTesting
class TdFileSingleFlight {
  final Map<String, _TdFileFlight> _flights = <String, _TdFileFlight>{};

  Future<String?> run(
    String key, {
    required Duration timeout,
    required Future<void> Function(TdFileSingleFlightCompletion completion)
    start,
  }) {
    final existing = _flights[key];
    if (existing != null) return existing.future;

    final flight = _TdFileFlight();
    _flights[key] = flight;
    final completion = TdFileSingleFlightCompletion._(this, key, flight);
    flight.timeoutTimer = Timer(timeout, () => completion.complete(null));
    unawaited(() async {
      try {
        await start(completion);
      } catch (_) {
        completion.complete(null);
      }
    }());
    return flight.future;
  }

  void complete(String key, String? value) {
    final flight = _flights[key];
    if (flight != null) _complete(key, flight, value);
  }

  void clearWhere(bool Function(String key) predicate) {
    final keys = _flights.keys.where(predicate).toList(growable: false);
    for (final key in keys) {
      complete(key, null);
    }
  }

  @visibleForTesting
  int get activeCount => _flights.length;

  bool _hasFlight(String key) => _flights.containsKey(key);

  bool _isCurrent(String key, _TdFileFlight flight) =>
      identical(_flights[key], flight);

  void _complete(String key, _TdFileFlight flight, String? value) {
    if (!_isCurrent(key, flight)) return;
    _flights.remove(key);
    flight.complete(value);
  }
}

@visibleForTesting
class TdFileSingleFlightCompletion {
  TdFileSingleFlightCompletion._(this._owner, this._key, this._flight);

  final TdFileSingleFlight _owner;
  final String _key;
  final _TdFileFlight _flight;

  bool get isActive => _owner._isCurrent(_key, _flight);

  void complete(String? value) => _owner._complete(_key, _flight, value);
}

class TdFileCenter {
  TdFileCenter._() : _client = TdClient.shared;

  @visibleForTesting
  TdFileCenter.forTesting(this._client);

  static final TdFileCenter shared = TdFileCenter._();

  final TdClient _client;
  static const _maxCachedPaths = 4096;

  // Keyed by "slot:fileId" — TDLib file ids are PER-ACCOUNT, so the same id
  // means different files in different accounts.
  final Map<String, String> _cache = {};
  int _pathCacheRevision = 0;
  // A key marks an observed active attempt. Its optional path was validated
  // for a live consumer and can be reused until the attempt stops.
  final Map<String, String?> _activeDownloads = {};
  final TdFileSingleFlight _pathFlights = TdFileSingleFlight();
  final TdFileSingleFlight _playbackFlights = TdFileSingleFlight();
  final TdFileRecoverySingleFlight _recoveryFlights =
      TdFileRecoverySingleFlight();
  final Set<String> _resetStaleEpisodes = <String>{};
  final MediaImageDownloadScheduler _imageScheduler =
      MediaImageDownloadScheduler();
  final Map<String, StreamController<TdFileProgress>> _progressControllers = {};

  bool _started = false;
  int? _trackedActiveSlot;
  static const _playbackInitialPrefix = 2 * 1024 * 1024;
  static const _priorityChunkSize = 512 * 1024;
  static const _priorityParallelism = 4;

  String _key(int slot, int fileId) => '$slot:$fileId';

  int get cachedPathCount => _cache.length;
  int get pendingPathCount =>
      _pathFlights.activeCount + _playbackFlights.activeCount;
  int get progressStreamCount => _progressControllers.length;

  @visibleForTesting
  int get retainedPartialPathCount =>
      _activeDownloads.values.whereType<String>().length;

  @visibleForTesting
  int get activeDownloadCount => _activeDownloads.length;

  bool _isUsableFilePath(String path) {
    try {
      final stat = File(path).statSync();
      return stat.type == FileSystemEntityType.file && stat.size > 0;
    } catch (_) {
      return false;
    }
  }

  TdFileResolution _resolution(Map<String, dynamic> file) {
    final availability = classifyTdFileAvailability(
      file,
      isUsablePath: _isUsableFilePath,
    );
    final path = availability == TdFileAvailability.usableLocal
        ? file.obj('local')?.str('path')
        : null;
    return TdFileResolution(availability: availability, file: file, path: path);
  }

  /// Resolves TDLib's file state and repairs a stale completed local copy once
  /// per stale episode when a real cloud copy is available.
  Future<TdFileResolution> resolveUsableFile(
    int fileId, {
    int? accountSlot,
    bool recoverStale = true,
  }) async {
    _startIfNeeded();
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (fileId <= 0 || clientId == null) {
      return const TdFileResolution(
        availability: TdFileAvailability.unavailable,
        file: <String, dynamic>{},
      );
    }
    final key = '$slot:$clientId:$fileId';
    Future<TdFileResolution> query() async {
      final file = await _client.queryTo(
        {'@type': 'getFile', 'file_id': fileId},
        clientId,
        timeout: const Duration(seconds: 5),
      );
      if (_client.clientId(slot) != clientId) {
        return TdFileResolution(
          availability: TdFileAvailability.unavailable,
          file: file,
        );
      }
      return _resolution(file);
    }

    final initial = await query();
    if (!recoverStale ||
        initial.availability != TdFileAvailability.remoteRecoverable ||
        _resetStaleEpisodes.contains(key)) {
      return initial;
    }
    return _recoveryFlights.run(key, () async {
      final confirmed = await query();
      if (confirmed.availability != TdFileAvailability.remoteRecoverable ||
          _client.clientId(slot) != clientId) {
        return confirmed;
      }
      _resetStaleEpisodes.add(key);
      final cacheKey = _key(slot, fileId);
      _cache.remove(cacheKey);
      _activeDownloads.remove(cacheKey);
      try {
        await _client.queryTo(
          {'@type': 'deleteFile', 'file_id': fileId},
          clientId,
          timeout: const Duration(seconds: 5),
        );
        if (_client.clientId(slot) != clientId) {
          return TdFileResolution(
            availability: TdFileAvailability.unavailable,
            file: confirmed.file,
          );
        }
        var refreshed = await query();
        if (refreshed.path == null && _client.clientId(slot) == clientId) {
          final downloading = await _client.queryTo(
            {
              '@type': 'downloadFile',
              'file_id': fileId,
              'priority': 32,
              'offset': 0,
              'limit': _playbackInitialPrefix,
              'synchronous': false,
            },
            clientId,
            timeout: const Duration(seconds: 5),
          );
          if (_client.clientId(slot) == clientId) {
            refreshed = _resolution(downloading);
            _ingest(downloading, sourceSlot: slot);
          }
        }
        return TdFileResolution(
          availability: refreshed.availability,
          file: refreshed.file,
          path: refreshed.path,
          recovered: true,
        );
      } catch (_) {
        _resetStaleEpisodes.remove(key);
        rethrow;
      }
    });
  }

  void trimForMemoryPressure() {
    _trimPathCacheTo(_maxCachedPaths ~/ 2);
  }

  void _rememberPath(String key, String path) {
    _cache.remove(key);
    _cache[key] = path;
    _trimPathCacheTo(_maxCachedPaths);
  }

  void _trimPathCacheTo(int target) {
    while (_cache.length > target && _cache.isNotEmpty) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<Map<String, dynamic>> _queryForSlot(
    int slot,
    Map<String, dynamic> request,
  ) {
    final clientId = _client.clientId(slot);
    if (clientId == null) {
      return Future<Map<String, dynamic>>.error(
        StateError('TDLib account slot $slot is no longer available'),
      );
    }
    return _client.queryTo(request, clientId);
  }

  void _startIfNeeded() {
    if (_started) return;
    _started = true;
    _trackedActiveSlot = _client.activeSlot;
    _client.subscribeAll(types: const {'updateFile'}).listen((scoped) {
      final update = scoped.update;
      if (update.type != 'updateFile') return;
      final file = update.obj('file');
      if (file != null) _ingest(file, sourceSlot: scoped.slot);
    });
    // setActive emits this synchronously. Drop waiters owned by the previous
    // account so late responses cannot retain an old route for their timeout.
    _client.onUnreadCacheChanged.listen((_) => _syncActiveSlot());
  }

  void _syncActiveSlot() {
    final next = _client.activeSlot;
    final previous = _trackedActiveSlot;
    if (previous == next) return;
    _trackedActiveSlot = next;
    if (previous != null) _clearTransientSlot(previous);
  }

  /// Records file progress/completion and wakes any waiters.
  void _ingest(Map<String, dynamic> file, {int? sourceSlot}) {
    final id = file.int64('id') ?? file.integer('id');
    final local = file.obj('local');
    if (id == null || local == null) {
      return;
    }
    final slot = sourceSlot ?? _client.activeSlot;
    final k = _key(slot, id);
    final rawPath = local.str('path');
    final completed = local.boolean('is_downloading_completed') == true;
    final active = local.boolean('is_downloading_active') == true;
    final trackAttempt = active && !completed;
    final wasActive = _activeDownloads.containsKey(k);
    final partialPath = _activeDownloads[k];
    // ignore: close_sinks
    final controller = _progressControllers[k];
    final needsPartialPath =
        (controller?.hasListener ?? false) || _playbackFlights._hasFlight(k);
    String? path;
    if ((completed || needsPartialPath) &&
        rawPath != null &&
        rawPath.isNotEmpty) {
      if (_cache[k] == rawPath || (trackAttempt && partialPath == rawPath)) {
        path = rawPath;
      } else if (_isUsableFilePath(rawPath)) {
        path = rawPath;
      }
    }
    if (trackAttempt) {
      _activeDownloads[k] =
          path ?? (rawPath == partialPath ? partialPath : null);
    } else {
      _activeDownloads.remove(k);
    }

    if (path != null) {
      _playbackFlights.complete(k, path);
    }

    final clientId = _resetStaleEpisodes.isEmpty
        ? null
        : _client.clientId(slot);
    final recoveryKey = clientId == null ? null : '$slot:$clientId:$id';
    if (!completed || path != null) {
      if (recoveryKey != null) _resetStaleEpisodes.remove(recoveryKey);
    }
    if (!completed || path == null) {
      _publishProgress(
        controller,
        id,
        file,
        local,
        completed: completed,
        active: active,
        path: path,
      );
      // Only fail waiters after a download that was actually active stops
      // (cancel / error). Idle getFile snapshots must not kill a fresh path().
      // A completed file with a missing path likewise leaves downloading state
      // unless its existing stale-file recovery owns the waiter.
      if (completed
          ? recoveryKey == null || !_resetStaleEpisodes.contains(recoveryKey)
          : !active && wasActive) {
        _failPathRequests(k);
      }
      return;
    }

    // Cache BEFORE emitting so sync listeners (e.g. DocumentFileRow) can
    // resolve cachedPath during the completed progress event.
    _rememberPath(k, path);
    _publishProgress(
      controller,
      id,
      file,
      local,
      completed: true,
      active: false,
      path: path,
    );

    // The completed event above is the stream's last; dispose the controller
    // so per-file controllers don't accumulate over a session. A re-download
    // gets a fresh controller from the next progress() call.
    final finished = _progressControllers.remove(k);
    unawaited(finished?.close());

    _pathFlights.complete(k, path);
  }

  void _publishProgress(
    StreamController<TdFileProgress>? controller,
    int fileId,
    Map<String, dynamic> file,
    Map<String, dynamic> local, {
    required bool completed,
    required bool active,
    required String? path,
  }) {
    if (controller == null || controller.isClosed || !controller.hasListener) {
      return;
    }
    final expectedSize = file.integer('expected_size') ?? 0;
    final total = expectedSize > 0 ? expectedSize : file.integer('size') ?? 0;
    final usableCompleted = completed && path != null;
    final prefix = completed
        ? (usableCompleted ? total : 0)
        : local.integer('downloaded_prefix_size') ?? 0;
    controller.add(
      TdFileProgress(
        fileId: fileId,
        downloaded: completed
            ? prefix
            : math.max(local.integer('downloaded_size') ?? 0, prefix),
        prefixDownloaded: prefix,
        total: total,
        isActive: !completed && active,
        isCompleted: usableCompleted,
        path: path,
        downloadOffset: local.integer('download_offset') ?? 0,
      ),
    );
  }

  bool _pathExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  void _failPathRequests(String k) {
    _pathFlights.complete(k, null);
    _playbackFlights.complete(k, null);
  }

  void _emitInactiveProgress(int fileId, String k) {
    // ignore: close_sinks
    final controller = _progressControllers[k];
    if (controller == null || controller.isClosed) return;
    controller.add(
      TdFileProgress(
        fileId: fileId,
        downloaded: 0,
        prefixDownloaded: 0,
        total: 0,
        isActive: false,
        isCompleted: false,
      ),
    );
  }

  Stream<TdFileProgress> progress(
    int fileId, {
    int? accountSlot,
    bool fetchInitial = true,
  }) {
    _startIfNeeded();

    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    final k = _key(slot, fileId);
    final controller = _progressControllers.putIfAbsent(k, () {
      late final StreamController<TdFileProgress> created;
      created = StreamController<TdFileProgress>.broadcast(
        // Last listener gone → drop the controller so abandoned downloads
        // (screen closed mid-transfer) don't leak an entry per file.
        onCancel: () {
          if (identical(_progressControllers[k], created)) {
            _progressControllers.remove(k);
          }
          if (!created.isClosed) unawaited(created.close());
        },
      );
      return created;
    });
    if (!fetchInitial) return controller.stream;
    scheduleMicrotask(() async {
      if (clientId == null) return;
      try {
        final file = await _client.queryTo({
          '@type': 'getFile',
          'file_id': fileId,
        }, clientId);
        if (_client.clientId(slot) != clientId) return;
        _ingest(file, sourceSlot: slot);
      } catch (_) {}
    });
    return controller.stream;
  }

  /// Returns the local path as soon as TDLib exposes one, without waiting for
  /// the file to finish downloading. Useful for video playback, where the
  /// platform player can often begin reading the growing local file while TDLib
  /// continues filling it.
  Future<String?> playbackPath(int fileId, {int? accountSlot}) {
    _startIfNeeded();

    final slot = accountSlot ?? _client.activeSlot;
    final k = _key(slot, fileId);
    final cached = cachedPath(fileId, accountSlot: slot);
    if (cached != null) return Future<String?>.value(cached);

    return _playbackFlights.run(
      k,
      timeout: const Duration(seconds: 25),
      start: (completion) => _startPlaybackPath(slot, fileId, completion),
    );
  }

  Future<void> _startPlaybackPath(
    int slot,
    int fileId,
    TdFileSingleFlightCompletion completion,
  ) async {
    try {
      final resolution = await resolveUsableFile(fileId, accountSlot: slot);
      if (!completion.isActive || _client.clientId(slot) == null) return;
      _ingest(resolution.file, sourceSlot: slot);
      final localPath = resolution.path;
      if (localPath != null) {
        completion.complete(localPath);
        return;
      }
    } catch (_) {}

    if (!completion.isActive || _client.clientId(slot) == null) return;
    try {
      unawaited(
        downloadPriorityRange(
          fileId,
          offset: 0,
          length: _playbackInitialPrefix,
          priority: 30,
          timeout: const Duration(seconds: 25),
          accountSlot: slot,
        ),
      );
    } catch (_) {}
  }

  Future<void> requestPlaybackPrefix(
    int fileId,
    int bytes, {
    int? accountSlot,
  }) async {
    _startIfNeeded();
    try {
      await downloadPriorityRange(
        fileId,
        offset: 0,
        length: bytes,
        priority: 30,
        timeout: const Duration(seconds: 25),
        accountSlot: accountSlot,
      );
    } catch (_) {}
  }

  /// Starts one asynchronous TDLib request without waiting for bytes to arrive.
  /// Media playback funnels requests through this method so its progress cache
  /// remains the single source of truth for partial local files.
  Future<Map<String, dynamic>?> startDownload(
    int fileId, {
    required int priority,
    required int offset,
    required int limit,
    int? accountSlot,
  }) async {
    _startIfNeeded();
    if (fileId == 0) return null;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return null;
    try {
      final response = await _client.queryTo({
        '@type': 'downloadFile',
        'file_id': fileId,
        'priority': priority,
        'offset': offset,
        'limit': limit,
        'synchronous': false,
      }, clientId);
      if (_client.clientId(slot) != clientId) return null;
      _ingest(response, sourceSlot: slot);
      return response;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> downloadPriorityRange(
    int fileId, {
    required int offset,
    required int length,
    int priority = 32,
    int parallelism = _priorityParallelism,
    int chunkSize = _priorityChunkSize,
    Duration timeout = const Duration(seconds: 45),
    int? accountSlot,
  }) async {
    _startIfNeeded();
    if (fileId == 0 || length <= 0) return null;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return null;
    final chunks = <MapEntry<int, int>>[];
    var cursor = offset;
    final endExclusive = offset + length;
    while (cursor < endExclusive) {
      final nextLength = math.min(chunkSize, endExclusive - cursor);
      chunks.add(MapEntry(cursor, nextLength));
      cursor += nextLength;
    }
    if (chunks.isEmpty) return null;

    var nextIndex = 0;
    var completed = 0;
    Map<String, dynamic>? latest;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= chunks.length) return;
        final chunk = chunks[index];
        try {
          final file = await _client
              .queryTo({
                '@type': 'downloadFile',
                'file_id': fileId,
                'priority': priority,
                'offset': chunk.key,
                'limit': chunk.value,
                'synchronous': true,
              }, clientId)
              .timeout(timeout);
          if (_client.clientId(slot) != clientId) return;
          _ingest(file, sourceSlot: slot);
          latest = file;
          completed++;
        } catch (_) {}
      }
    }

    final workerCount = math.min(parallelism, chunks.length);
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    return completed == chunks.length ? latest : null;
  }

  Future<Map<String, dynamic>?> downloadPriorityFile(
    int fileId, {
    required int total,
    int priority = 32,
    int parallelism = _priorityParallelism,
    int chunkSize = 2 * 1024 * 1024,
    int? accountSlot,
  }) async {
    _startIfNeeded();
    if (fileId == 0) return null;
    if (total <= 0) {
      final slot = accountSlot ?? _client.activeSlot;
      final clientId = _client.clientId(slot);
      if (clientId == null) return null;
      try {
        final response = await _client.queryTo({
          '@type': 'downloadFile',
          'file_id': fileId,
          'priority': priority,
          'offset': 0,
          'limit': 0,
          'synchronous': false,
        }, clientId);
        if (_client.clientId(slot) != clientId) return null;
        _ingest(response, sourceSlot: slot);
        return response;
      } catch (_) {}
      return null;
    }
    return downloadPriorityRange(
      fileId,
      offset: 0,
      length: total,
      priority: priority,
      parallelism: parallelism,
      chunkSize: chunkSize,
      timeout: const Duration(seconds: 90),
      accountSlot: accountSlot,
    );
  }

  void cancelDownload(int fileId, {int? accountSlot}) {
    _startIfNeeded();
    if (fileId == 0) return;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    final k = _key(slot, fileId);
    if (clientId != null) {
      _client.sendTo({
        '@type': 'cancelDownloadFile',
        'file_id': fileId,
        'only_if_pending': false,
      }, clientId);
    }
    // Don't leave path() waiters hanging until timeout — cancel is definitive
    // for the current attempt; the next path() call will re-kick downloadFile.
    _activeDownloads.remove(k);
    _failPathRequests(k);
    _emitInactiveProgress(fileId, k);
  }

  /// Synchronous lookup of a completed local path already known to this session.
  /// Verifies the file still exists on disk; stale entries are dropped.
  String? cachedPath(int fileId, {int? accountSlot}) {
    if (fileId == 0) return null;
    final k = _key(accountSlot ?? _client.activeSlot, fileId);
    final cached = _cache[k];
    if (cached == null) return null;
    if (!_isUsableFilePath(cached)) {
      _cache.remove(k);
      return null;
    }
    _cache.remove(k);
    _cache[k] = cached;
    return cached;
  }

  /// Returns a completed path already validated by this session without doing
  /// filesystem I/O. This is for image widgets that can recover through their
  /// `errorBuilder`; file-open and share actions must keep using [cachedPath]
  /// (or [resolveUsableFile]) so they retain an immediate existence check.
  String? peekCompletedPath(int fileId, {int? accountSlot}) {
    if (fileId == 0) return null;
    final k = _key(accountSlot ?? _client.activeSlot, fileId);
    final cached = _cache.remove(k);
    if (cached == null) return null;
    // Preserve the existing insertion-ordered LRU behavior without statting
    // the same image during every parent/list rebuild.
    _cache[k] = cached;
    return cached;
  }

  /// Drops a stale local-path cache entry (e.g. file deleted from disk).
  void clearCachedPath(int fileId, {int? accountSlot}) {
    if (fileId == 0) return;
    _pathCacheRevision++;
    _cache.remove(_key(accountSlot ?? _client.activeSlot, fileId));
  }

  /// Seeds the in-memory path cache from a TDLib file object that already
  /// declared its local download complete.
  bool rememberCompletedPath(int fileId, String path, {int? accountSlot}) {
    if (fileId <= 0 || path.isEmpty || !_isUsableFilePath(path)) return false;
    _rememberPath(_key(accountSlot ?? _client.activeSlot, fileId), path);
    return true;
  }

  /// UI seeding uses asynchronous stat; strict open/share lookups retain their
  /// existing validation. An eviction/account replacement wins over this probe.
  Future<bool> rememberCompletedPathAsync(
    int fileId,
    String path, {
    int? accountSlot,
    bool Function()? canCommit,
  }) async {
    if (fileId <= 0 || path.isEmpty) return false;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    final revision = _pathCacheRevision;
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          revision != _pathCacheRevision ||
          _client.clientId(slot) != clientId ||
          (canCommit != null && !canCommit()))
        return false;
      final key = _key(slot, fileId);
      final existing = _cache[key];
      if (existing != null && existing != path) return false;
      _rememberPath(key, path);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Clears path cache and pending path lookups for [slot], or all accounts
  /// when [slot] is null.
  void clearAllCachedPaths({int? slot}) {
    _pathCacheRevision++;
    if (slot == null) {
      _cache.clear();
      _activeDownloads.clear();
      _pathFlights.clearWhere((_) => true);
      _playbackFlights.clearWhere((_) => true);
      _recoveryFlights.clearWhere((_) => true);
      _resetStaleEpisodes.clear();
      final controllers = _progressControllers.values.toList(growable: false);
      _progressControllers.clear();
      for (final controller in controllers) {
        if (!controller.isClosed) unawaited(controller.close());
      }
      return;
    }
    final prefix = '$slot:';
    _cache.removeWhere((k, _) => k.startsWith(prefix));
    _clearTransientSlot(slot);
  }

  void _clearTransientSlot(int slot) {
    final prefix = '$slot:';
    _activeDownloads.removeWhere((key, _) => key.startsWith(prefix));
    _pathFlights.clearWhere((key) => key.startsWith(prefix));
    _playbackFlights.clearWhere((key) => key.startsWith(prefix));
    _recoveryFlights.clearWhere((key) => key.startsWith(prefix));
    _resetStaleEpisodes.removeWhere((key) => key.startsWith(prefix));
    final progressKeys = _progressControllers.keys
        .where((key) => key.startsWith(prefix))
        .toList(growable: false);
    for (final key in progressKeys) {
      final controller = _progressControllers.remove(key);
      if (controller != null && !controller.isClosed) {
        unawaited(controller.close());
      }
    }
  }

  bool hasLocal(int fileId, {int? accountSlot}) =>
      cachedPath(fileId, accountSlot: accountSlot) != null;

  /// Looks up an already-downloaded local path via `getFile` only.
  ///
  /// Never starts `downloadFile`. Use this for open/reveal so the UI cannot
  /// hang waiting on a 180s download.
  Future<String?> existingLocalPath(int fileId, {int? accountSlot}) async {
    if (fileId == 0) return null;
    final slot = accountSlot ?? _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return null;
    final cached = cachedPath(fileId, accountSlot: slot);
    if (cached != null) return cached;
    try {
      final response = await _queryForSlot(slot, {
        '@type': 'getFile',
        'file_id': fileId,
      });
      if (_client.clientId(slot) != clientId) return null;
      _ingest(response, sourceSlot: slot);
      final local = response.obj('local');
      if (local?.boolean('is_downloading_completed') != true) return null;
      final path = local?.str('path');
      if (path == null || path.isEmpty || !_pathExists(path)) return null;
      final k = _key(slot, fileId);
      _rememberPath(k, path);
      return path;
    } catch (_) {
      return null;
    }
  }

  /// Reuses the local copy carried in a visual attachment before enqueuing a
  /// download. Animated media and thumbnail decoders require an intact file.
  Future<String?> visualPath(
    TdFileRef file, {
    required int accountSlot,
    MediaImageLoadIntent intent = MediaImageLoadIntent.visiblePreview,
  }) async {
    final seed = file.localIsCompleted ? file.localPath : null;
    if (seed != null && seed.isNotEmpty) {
      final cached = cachedPath(file.id, accountSlot: accountSlot);
      if (cached != null) return cached;
      if (await rememberCompletedPathAsync(
        file.id,
        seed,
        accountSlot: accountSlot,
      )) {
        return seed;
      }
    }
    return path(file.id, accountSlot: accountSlot, intent: intent);
  }

  /// Returns a local path for the file id, downloading if needed.
  Future<String?> path(
    int fileId, {
    int? accountSlot,
    int priority = 16,
    Duration? timeout,
    MediaImageLoadIntent? intent,
  }) {
    if (fileId <= 0) return Future<String?>.value();
    _startIfNeeded();

    final slot = accountSlot ?? _client.activeSlot;
    final k = _key(slot, fileId);
    final cached = cachedPath(fileId, accountSlot: slot);
    if (cached != null) return Future<String?>.value(cached);

    final trace = !kReleaseMode && !_pathFlights._hasFlight(k)
        ? (developer.TimelineTask()..start('Media.filePath'))
        : null;
    final result = _pathFlights.run(
      k,
      timeout: timeout ?? intent?.timeout ?? const Duration(seconds: 180),
      start: (completion) {
        Future<void> operation() => _startPathDownload(
          slot,
          fileId,
          completion,
          priority: math
              .max(intent?.priority ?? priority, priority)
              .clamp(1, 32),
        );
        return intent == null
            ? operation()
            : _imageScheduler.schedule(intent, operation);
      },
    );
    if (trace != null) {
      unawaited(
        result.then<void>((path) {
          trace.finish(arguments: {'ready': path != null});
        }),
      );
    }
    return result;
  }

  Future<void> _startPathDownload(
    int slot,
    int fileId,
    TdFileSingleFlightCompletion completion, {
    required int priority,
  }) async {
    if (!completion.isActive) return;
    final clientId = _client.clientId(slot);
    if (clientId == null) {
      completion.complete(null);
      return;
    }
    bool isCurrent() =>
        completion.isActive && _client.clientId(slot) == clientId;
    Future<Map<String, dynamic>> download() => _client.queryTo({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': priority,
      'offset': 0,
      'limit': 0,
      'synchronous': false,
    }, clientId);

    try {
      // downloadFile returns TDLib's current file state as well as starting
      // remote work. The usual completed and cold cases need only one query.
      Map<String, dynamic>? response;
      try {
        response = await download();
      } on TdError {
        // Some local-only files cannot be downloaded but are still readable.
      }
      if (!isCurrent()) return;
      final local = response?.obj('local');
      if (local?.boolean('is_downloading_completed') == true) {
        final rawPath = local?.str('path');
        if (rawPath != null && _isUsableFilePath(rawPath)) {
          _rememberPath(_key(slot, fileId), rawPath);
        } else {
          response = null;
        }
      }
      if (response == null) {
        final recovered = await resolveUsableFile(fileId, accountSlot: slot);
        if (!isCurrent()) return;
        if (recovered.path != null) {
          response = recovered.file;
        } else if (recovered.recovered) {
          // The recovery helper starts a prefix request for player callers.
          // Image and animation decoders need an unrestricted transfer.
          response = await download();
          if (!isCurrent()) return;
        } else {
          completion.complete(null);
          return;
        }
      }
      // The immediate response reflects current state. _ingest completes the
      // flight if the file is already available; otherwise updateFile will.
      _ingest(response, sourceSlot: slot);
    } catch (_) {
      // A failed request did not establish a reliable download attempt. Remove
      // the flight immediately so callers can retry instead of waiting 180s.
      completion.complete(null);
    }
  }
}
