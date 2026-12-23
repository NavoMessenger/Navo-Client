import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:fvp/mdk.dart' as mdk;

import '../app/resource_runtime.dart';
import '../app/thermal_work_metrics.dart';
import 'animation_work_policy.dart';
import 'media_session_coordinator.dart';
import 'shared_animation.dart';

@visibleForTesting
DateTime? shiftAnimationTimestampForPause(
  DateTime? timestamp,
  Duration pausedFor,
) {
  if (timestamp == null || pausedFor <= Duration.zero) return timestamp;
  return timestamp.add(pausedFor);
}

/// Source-keyed animation decoding through a fixed process-wide player pool.
/// Adding unique sources only adds scheduling state and one current frame; it
/// never creates another native player or decoder thread.
class SharedVideoAnimationRepository with WidgetsBindingObserver {
  SharedVideoAnimationRepository._()
    : _testDecode = null,
      _testCreateImage = null,
      _now = DateTime.now {
    _observe();
  }

  @visibleForTesting
  SharedVideoAnimationRepository.forTesting({
    Future<AnimationDecodedFrame?> Function(AnimationDecodeRequest)?
    decodeFrame,
    required Future<ui.Image?> Function(AnimationDecodedFrame) createImage,
    required DateTime Function() now,
  }) : _testDecode = decodeFrame,
       _testCreateImage = createImage,
       _now = now {
    _observe();
  }

  void _observe() {
    WidgetsBinding.instance.addObserver(this);
    AnimationResourceGovernor.shared.addListener(_applyQuality);
  }

  final Future<AnimationDecodedFrame?> Function(AnimationDecodeRequest)?
  _testDecode;
  final Future<ui.Image?> Function(AnimationDecodedFrame)? _testCreateImage;
  final DateTime Function() _now;

  @visibleForTesting
  Future<void> disposeForTesting() async {
    WidgetsBinding.instance.removeObserver(this);
    AnimationResourceGovernor.shared.removeListener(_applyQuality);
    clearAll();
    await _workersReleasing;
  }

  static final shared = SharedVideoAnimationRepository._();
  static const inactiveGrace = Duration(seconds: 2);
  static const _operationTimeout = Duration(seconds: 4);

  final Map<SharedAnimationSourceKey, _SharedVideoEntry> _entries = {};
  final List<_SharedDecodeWorker> _workers = [];
  final List<_SharedDecodeWorker> _retiringWorkers = [];
  Timer? _scheduler;
  Timer? _idleDecoderRelease;
  DateTime? _scheduledAt;
  Future<void>? _workersReleasing;
  int _loads = 0;
  int _failures = 0;
  int _staleCallbacks = 0;
  int _missedDeadlines = 0;
  int _inFlight = 0;
  int _reservedFrameBytes = 0;
  int _budgetWaits = 0;
  static int _nextResourceId = 0;
  int _generation = 0;
  int _schedulerTicks = 0;
  int _frameAdvances = 0;
  DateTime? _suspendedAt;

  Future<SharedVideoAnimationLease?> acquire({
    required SharedAnimationSourceKey key,
    required String path,
    required MediaSessionOwner owner,
  }) async {
    if (path.isEmpty || key.mode == SharedAnimationMode.static) return null;
    var entry = _entries[key];
    if (entry == null || entry.path != path || entry.disposed) {
      final replaced = entry;
      replaced?.dispose();
      entry = _SharedVideoEntry(
        key: key,
        path: path,
        generation: ++_generation,
      );
      _entries[key] = entry;
      _loads++;
      if (replaced != null) _releaseOrphanedDecoders();
    }
    entry.releaseTimer?.cancel();
    entry.releaseTimer = null;
    entry.references++;
    // Warm pool objects are cheap; no native player or timer is started until
    // a placement explicitly confirms visibility.
    _ensureWorkers();
    final lease = SharedVideoAnimationLease._(this, entry);
    _ensureScheduler();
    return lease;
  }

  void _ensureScheduler() {
    if (_workersReleasing != null ||
        !AnimationResourceGovernor.shared.foreground ||
        AnimationResourceGovernor.shared.severePressure) {
      return;
    }
    _idleDecoderRelease?.cancel();
    _idleDecoderRelease = null;
    if (_workers.isEmpty &&
        _entries.values.any(
          (entry) =>
              !entry.disposed &&
              entry.failures < 3 &&
              entry.nearestVisibleDistance != null,
        )) {
      _ensureWorkers();
    }
    final now = _now();
    final hasIdleWorker = _workers.any((worker) => worker.available);
    final deadlines = <DateTime>[];
    if (hasIdleWorker) {
      for (final entry in _entries.values) {
        if (entry.disposed ||
            entry.queued ||
            entry.inFlight ||
            entry.failures >= 3)
          continue;
        final distance = entry.nearestVisibleDistance;
        if (distance == null) continue;
        final fps = AnimationResourceGovernor.shared.frameRateFor(distance);
        if (fps <= 0) continue;
        final interval = Duration(microseconds: (1000000 / fps).round());
        deadlines.add(entry.lastAttemptAt?.add(interval) ?? now);
      }
    }
    final delay = nextAnimationWake(now, deadlines);
    if (delay == null) {
      _scheduler?.cancel();
      _scheduler = null;
      _scheduledAt = null;
      _stopSchedulerIfIdle();
      return;
    }
    final deadline = now.add(delay);
    if (_scheduler != null && _scheduledAt == deadline) return;
    _scheduler?.cancel();
    _scheduledAt = deadline;
    _scheduler = Timer(delay, () {
      _scheduler = null;
      _scheduledAt = null;
      _schedule();
    });
  }

  void _ensureWorkers() {
    final wanted = _testDecode == null
        ? AnimationResourceGovernor.shared.targetWorkerCount
        : 1;
    while (_workers.length < wanted) {
      _workers.add(_SharedDecodeWorker(_workers.length));
    }
  }

  void _schedule() {
    _schedulerTicks++;
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoScans);
    if (!AnimationResourceGovernor.shared.foreground ||
        AnimationResourceGovernor.shared.severePressure) {
      return;
    }
    final now = _now();
    final due =
        _entries.values.where((entry) {
          if (entry.disposed || entry.queued || entry.inFlight) return false;
          if (entry.failures >= 3) return false;
          final distance = entry.nearestVisibleDistance;
          if (distance == null) return false;
          final fps = AnimationResourceGovernor.shared.frameRateFor(distance);
          if (fps <= 0) return false;
          final interval = Duration(microseconds: (1000000 / fps).round());
          return entry.lastAttemptAt == null ||
              now.difference(entry.lastAttemptAt!) >= interval;
        }).toList()..sort((a, b) {
          // Never let center priority starve a visible edge source of its
          // first frame. Once all sources are warm, normalized deadline age
          // preserves the governor's 30/15/8/4 fps quality preference.
          final aReady = a.frame != null;
          final bReady = b.frame != null;
          if (aReady != bReady) return aReady ? 1 : -1;
          if (!aReady) {
            final byAttempt = (a.lastAttemptAt ?? a.epoch).compareTo(
              b.lastAttemptAt ?? b.epoch,
            );
            if (byAttempt != 0) return byAttempt;
          } else {
            final aFps = AnimationResourceGovernor.shared.frameRateFor(
              a.nearestVisibleDistance!,
            );
            final bFps = AnimationResourceGovernor.shared.frameRateFor(
              b.nearestVisibleDistance!,
            );
            final aUrgency =
                now.difference(a.lastFrameAt!).inMicroseconds * aFps;
            final bUrgency =
                now.difference(b.lastFrameAt!).inMicroseconds * bFps;
            final byUrgency = bUrgency.compareTo(aUrgency);
            if (byUrgency != 0) return byUrgency;
          }
          return a.nearestVisibleDistance!.compareTo(b.nearestVisibleDistance!);
        });

    final assignments = assignAnimationWorkers(
      workers: _workers.where((worker) => worker.available).toList(),
      dueSources: due,
      canReuse: (worker, entry) => entry.path == worker.loadedPath,
    );
    for (final assignment in assignments) {
      final (worker, entry) = assignment;
      entry.queued = true;
      entry.lastAttemptAt = now;
      unawaited(_decode(worker, entry));
    }
    final visiblePaths = _entries.values
        .where(
          (entry) => entry.failures < 3 && entry.nearestVisibleDistance != null,
        )
        .map((entry) => entry.path)
        .toSet();
    for (final worker in _workers) {
      worker.updatePlayback(
        worker.loadedPath != null && visiblePaths.contains(worker.loadedPath),
      );
    }
    _missedDeadlines += due.length - assignments.length;
    _reportLoad();
    _ensureScheduler();
  }

  Future<void> _decode(
    _SharedDecodeWorker worker,
    _SharedVideoEntry entry,
  ) async {
    entry.queued = false;
    if (entry.disposed || entry.nearestVisibleDistance == null) return;
    final governor = AnimationResourceGovernor.shared;
    final size = governor.frameSizeFor(
      entry.key.physicalSizeBucket,
      visibleSources: _entries.values
          .where((item) => item.hasVisibleTargets)
          .length,
    );
    final reservation = size * size * 4;
    // Keep recently hidden frames reusable while the existing texture budget
    // has room. Reclaim them before refusing a visible decode for lack of space.
    var requiredBytes = _frameBytes + _reservedFrameBytes + reservation;
    if (requiredBytes > governor.textureBudgetBytes) {
      _reclaimHiddenFrames();
      requiredBytes = _frameBytes + _reservedFrameBytes + reservation;
    }
    if (requiredBytes > governor.textureBudgetBytes &&
        entry.frame != null &&
        entry.frame!.width * entry.frame!.height * 4 > reservation) {
      // A compact-budget transition can leave no space for old/new overlap.
      // Retire this oversized image before rebuilding it at its new share;
      // keep its timeline so a one-shot animation does not restart.
      entry.clearFrame(preserveTimeline: true);
      entry.resourceLease?.update(estimatedBytes: 0);
      requiredBytes = _frameBytes + _reservedFrameBytes + reservation;
    }
    if (requiredBytes > governor.textureBudgetBytes) {
      _budgetWaits++;
      return;
    }
    _reservedFrameBytes += reservation;
    entry.inFlight = true;
    worker.busy = true;
    _inFlight++;
    final generation = entry.generation;
    final trace = !kReleaseMode && entry.frame == null
        ? (developer.TimelineTask()..start('Media.videoFirstFrameDecode'))
        : null;
    try {
      final request = AnimationDecodeRequest(
        workerId: worker.id,
        path: entry.path,
        width: size,
        height: size,
        positionMs: animationDecodePositionMs(
          entry.targetPositionMs(_now()),
          entry.durationMs,
        ),
      );
      final operation = _testDecode == null
          ? worker.decode(
              path: request.path,
              width: request.width,
              height: request.height,
              positionMs: request.positionMs,
              publication: entry.publication,
              isNeeded: () =>
                  !entry.disposed &&
                  generation == entry.generation &&
                  identical(_entries[entry.key], entry) &&
                  entry.nearestVisibleDistance != null &&
                  AnimationResourceGovernor.shared.foreground,
            )
          : _testDecode(request);
      AnimationDecodedFrame? result;
      try {
        result = await operation.timeout(_operationTimeout);
      } on TimeoutException {
        // Future.timeout does not cancel MDK. Keep this worker occupied until
        // the real native operation returns, otherwise the scheduler could
        // reuse or destroy a player while its snapshot callback is live.
        _recordFailure(entry, AnimationDecodeFailure.operationTimeout);
        try {
          await operation;
        } catch (_) {}
        await worker.reset();
        return;
      }
      if (entry.disposed ||
          generation != entry.generation ||
          !identical(_entries[entry.key], entry)) {
        _staleCallbacks++;
        return;
      }
      if (entry.nearestVisibleDistance == null ||
          !AnimationResourceGovernor.shared.foreground)
        return;
      if (result == null) {
        _recordFailure(entry, AnimationDecodeFailure.unavailable);
        return;
      }
      if (result.width * result.height * 4 > reservation) {
        // A backend must honor the bounds reserved before native work starts.
        _recordFailure(entry, AnimationDecodeFailure.image);
        return;
      }
      if (result.durationMs > 0) entry.durationMs = result.durationMs;
      if (result.unchanged) {
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoDuplicateFrames);
        if (entry.markCompleted(_now())) entry.notifyFrameListeners();
        return;
      }
      // Same definition in baseline and optimized traces: advancement of the
      // worker's native sequence, independently of per-placement publication.
      if (result.frameAdvanced) {
        _frameAdvances++;
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoNewFrames);
      } else {
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoDuplicateFrames);
      }
      final publish = entry.publication.shouldPublish(
        context: result.context,
        sequence: result.sequence,
        width: result.width,
        height: result.height,
      );
      if (!publish) {
        if (entry.markCompleted(_now())) entry.notifyFrameListeners();
        return;
      }
      final image = _testCreateImage == null
          ? await _decodeBgra(result.bytes, result.width, result.height)
          : await _testCreateImage(result);
      if (entry.disposed ||
          generation != entry.generation ||
          !identical(_entries[entry.key], entry) ||
          entry.nearestVisibleDistance == null ||
          !AnimationResourceGovernor.shared.foreground) {
        image?.dispose();
        _staleCallbacks++;
        return;
      }
      if (image == null) {
        _recordFailure(entry, AnimationDecodeFailure.image);
        return;
      }
      entry.publication.published(
        context: result.context,
        sequence: result.sequence,
        width: result.width,
        height: result.height,
      );
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoImages);
      entry.markCompleted(_now());
      entry.failures =
          0; // Limit consecutive failures, never successful lifetime.
      entry.replaceFrame(
        image,
        _now(),
        rotationDegrees: result.rotationDegrees,
        pixelAspectRatio: result.pixelAspectRatio,
      );
      _ensureFrameLease(
        entry,
      ).update(estimatedBytes: image.width * image.height * 4);
      _reportTextureBytes();
    } catch (error) {
      _recordFailure(
        entry,
        error is AnimationDecodeException
            ? error.reason
            : AnimationDecodeFailure.other,
        nativeCode: error is AnimationDecodeException ? error.nativeCode : null,
        nearEnd: error is AnimationDecodeException ? error.nearEnd : null,
      );
      await worker.reset();
    } finally {
      trace?.finish(arguments: {'ready': entry.frame != null});
      _reservedFrameBytes -= reservation;
      entry.inFlight = false;
      worker.busy = false;
      worker.stage = _DecodeWorkerStage.idle;
      _inFlight--;
      if (worker.retireRequested) await worker.reset();
      if (entry.disposed) _releaseOrphanedDecoders();
      // Visibility can change while prepare/readback is awaited. A busy
      // worker cannot pause safely in _suspend(); reconcile when it is idle,
      // including when the demand timer has already stopped.
      worker.updatePlayback(
        AnimationResourceGovernor.shared.foreground &&
            !AnimationResourceGovernor.shared.severePressure &&
            _entries.values.any(
              (candidate) =>
                  !candidate.disposed &&
                  candidate.failures < 3 &&
                  candidate.path == worker.loadedPath &&
                  candidate.nearestVisibleDistance != null,
            ),
      );
      _reportLoad();
      _ensureScheduler();
    }
  }

  void _recordFailure(
    _SharedVideoEntry entry,
    AnimationDecodeFailure reason, {
    int? nativeCode,
    bool? nearEnd,
  }) {
    entry.failures++;
    _failures++;
    if (reason == AnimationDecodeFailure.prepare) {
      if (nearEnd != null) {
        ThermalWorkMetrics.shared.add(
          nearEnd
              ? ThermalWorkCounter.videoPrepareTailErrors
              : ThermalWorkCounter.videoPrepareInteriorErrors,
        );
      }
      ThermalWorkMetrics.shared.add(switch (nativeCode) {
        -1 => ThermalWorkCounter.videoPrepareGenericErrors,
        -4 => ThermalWorkCounter.videoPrepareOutOfRange,
        -8 => ThermalWorkCounter.videoPrepareEndOfStream,
        null => ThermalWorkCounter.videoPrepareInvalidMetadata,
        _ => ThermalWorkCounter.videoPrepareOtherErrors,
      });
    }
    ThermalWorkMetrics.shared.add(switch (reason) {
      AnimationDecodeFailure.prepare => ThermalWorkCounter.videoPrepareFailures,
      AnimationDecodeFailure.readTimeout =>
        ThermalWorkCounter.videoReadTimeouts,
      AnimationDecodeFailure.invalidFrame =>
        ThermalWorkCounter.videoInvalidFrames,
      AnimationDecodeFailure.operationTimeout =>
        ThermalWorkCounter.videoOperationTimeouts,
      AnimationDecodeFailure.image => ThermalWorkCounter.videoImageFailures,
      AnimationDecodeFailure.unavailable =>
        ThermalWorkCounter.videoUnavailableFrames,
      AnimationDecodeFailure.other => ThermalWorkCounter.videoOtherFailures,
    });
    if (!kReleaseMode && _failures <= 8) {
      debugPrint('[shared-animation] failure=${reason.name}');
    }
  }

  static Future<ui.Image?> _decodeBgra(
    Uint8List bytes,
    int width,
    int height,
  ) async {
    if (width <= 0 || height <= 0 || bytes.length < width * height * 4) {
      return null;
    }
    final completer = Completer<ui.Image?>();
    var abandoned = false;
    ui.decodeImageFromPixels(bytes, width, height, ui.PixelFormat.bgra8888, (
      image,
    ) {
      if (abandoned) {
        image.dispose();
        completer.complete(null);
      } else {
        completer.complete(image);
      }
    }, rowBytes: width * 4);
    return completer.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        abandoned = true;
        return null;
      },
    );
  }

  void _syncEntry(_SharedVideoEntry entry) {
    entry.resourceLease?.update(
      priority: entry.hasVisibleTargets
          ? ResourcePriority.visible
          : ResourcePriority.page,
    );
    if (entry.nearestVisibleDistance == null) {
      entry.queued = false;
      _stopSchedulerIfIdle();
      return;
    }
    _ensureScheduler();
  }

  int get _frameBytes => _entries.values.fold(0, (sum, entry) {
    final frame = entry.frame;
    return sum + (frame == null ? 0 : frame.width * frame.height * 4);
  });

  ResourceLease _ensureFrameLease(_SharedVideoEntry entry) {
    final existing = entry.resourceLease;
    if (existing != null && existing.isCurrent) return existing;
    late final ResourceLease lease;
    lease = ResourceRuntime.shared.register(
      owner: ResourceOwner(
        id: 'animation-frame:${++_nextResourceId}',
        accountSlot: entry.key.accountSlot,
      ),
      key: 'published-frame',
      priority: entry.hasVisibleTargets
          ? ResourcePriority.visible
          : ResourcePriority.page,
      onRelease: () {
        if (entry.disposed || !identical(entry.resourceLease, lease)) return;
        entry.generation = ++_generation;
        entry.clearFrame();
        entry.resourceLease = null;
        _reportTextureBytes();
      },
    );
    entry.resourceLease = lease;
    lease.markActive();
    return lease;
  }

  void _reclaimHiddenFrames() {
    for (final entry in _entries.values) {
      if (entry.hasVisibleTargets || entry.frame == null) continue;
      entry.clearFrame();
      entry.resourceLease?.update(estimatedBytes: 0);
    }
  }

  void _release(SharedVideoAnimationLease lease) {
    final entry = lease._entry;
    entry.targets.remove(lease);
    if (entry.references > 0) entry.references--;
    _stopSchedulerIfIdle();
    if (entry.references != 0 || entry.disposed) return;
    entry.queued = false;
    entry.releaseTimer?.cancel();
    entry.releaseTimer = Timer(inactiveGrace, () {
      entry.releaseTimer = null;
      if (entry.references != 0 || !identical(_entries[entry.key], entry)) {
        return;
      }
      _entries.remove(entry.key);
      entry.dispose();
      _reportTextureBytes();
      _stopSchedulerIfIdle();
      _releaseOrphanedDecoders();
    });
  }

  // A single looping animation can keep the pool alive indefinitely. Once a
  // source's grace has expired, release its decoder even if other paths are
  // still playing. Another size or placement of the same file keeps it warm.
  void _releaseOrphanedDecoders() {
    for (final worker in _workers) {
      final path = worker.loadedPath;
      if (!worker.available || path == null) continue;
      if (_entries.values.any((entry) => entry.path == path)) continue;
      unawaited(_unload(worker));
    }
  }

  Future<void> _unload(_SharedDecodeWorker worker) async {
    try {
      await worker.unload();
    } finally {
      if (_workers.contains(worker)) _ensureScheduler();
    }
  }

  void _stopSchedulerIfIdle() {
    if (_entries.values.any((entry) => entry.nearestVisibleDistance != null)) {
      return;
    }
    // Keep the last displayed frame for instant return; paused decoder pools
    // have a separate finite lifetime, even when placements remain mounted.
    _suspend();
    // A paused native player still owns codec surfaces, demux buffers and CPU
    // readback data. With no sources the existing source grace has elapsed;
    // retained sources keep only a finite decoder grace.
    if (_entries.isEmpty) {
      unawaited(_releaseWorkers());
    } else if (_workers.isNotEmpty) {
      _idleDecoderRelease ??= Timer(const Duration(seconds: 45), () {
        _idleDecoderRelease = null;
        unawaited(releaseIdleDecoders());
      });
    }
  }

  /// Retire native codecs/readback buffers without touching a placement, its
  /// last published image, completion state or timeline. In-flight native work
  /// drains through the existing worker retirement barrier before reuse.
  Future<void> releaseIdleDecoders() async {
    if (AnimationResourceGovernor.shared.foreground &&
        _entries.values.any((entry) => entry.nearestVisibleDistance != null)) {
      return;
    }
    _suspend();
    await _releaseWorkers();
  }

  void _applyQuality() {
    if (AnimationResourceGovernor.shared.severePressure) {
      clearAll();
      return;
    }
    if (!AnimationResourceGovernor.shared.foreground) {
      _suspend();
      return;
    }
    if (!_entries.values.any((entry) => entry.nearestVisibleDistance != null)) {
      _suspend();
      return;
    }
    _ensureScheduler();
  }

  void _suspend() {
    _scheduler?.cancel();
    _scheduler = null;
    _scheduledAt = null;
    for (final entry in _entries.values) {
      entry.queued = false;
    }
    for (final worker in _workers) {
      worker.updatePlayback(false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` is a transient focus/input state on desktop and during mobile
    // system overlays. It is not equivalent to a hidden/background window;
    // tearing down here causes decoder churn every time focus changes.
    final foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    final now = _now();
    if (foreground) {
      final suspendedAt = _suspendedAt;
      if (suspendedAt != null) {
        final pausedFor = now.difference(suspendedAt);
        for (final entry in _entries.values) {
          entry.resumeTimelineAfter(pausedFor);
        }
        _suspendedAt = null;
      }
    } else {
      _suspendedAt ??= now;
    }
    AnimationResourceGovernor.shared.setLifecycle(
      foreground: foreground,
      compact: AnimationResourceGovernor.shared.compact,
      severePressure: AnimationResourceGovernor.shared.severePressure,
    );
    if (!foreground) _suspend();
  }

  void clearInactive() {
    _reclaimHiddenFrames();
    for (final item in _entries.entries.toList(growable: false)) {
      if (item.value.references != 0) continue;
      _entries.remove(item.key);
      item.value.dispose();
    }
    _reportTextureBytes();
    _stopSchedulerIfIdle();
    _releaseOrphanedDecoders();
  }

  void clearAll({bool releaseWorkers = true}) {
    _generation++;
    for (final item in _entries.entries.toList(growable: false)) {
      final entry = item.value;
      entry.queued = false;
      if (entry.references == 0) {
        _entries.remove(item.key);
        entry.dispose();
      } else {
        entry.generation = _generation;
        entry.clearFrame();
        entry.resourceLease?.update(estimatedBytes: 0);
      }
    }
    _scheduler?.cancel();
    _scheduler = null;
    _scheduledAt = null;
    _reportTextureBytes();
    if (releaseWorkers) unawaited(_releaseWorkers());
  }

  Future<void> _releaseWorkers() async {
    _idleDecoderRelease?.cancel();
    _idleDecoderRelease = null;
    final existing = _workersReleasing;
    if (existing != null) return existing;
    _scheduler?.cancel();
    _scheduler = null;
    _scheduledAt = null;
    final workers = _workers.toList(growable: false);
    _workers.clear();
    _retiringWorkers
      ..clear()
      ..addAll(workers);
    final Future<void> release = Future.wait([
      for (final worker in workers) worker.dispose(),
    ]).then((_) {});
    _workersReleasing = release;
    await release;
    if (identical(_workersReleasing, release)) {
      _retiringWorkers.clear();
      _workersReleasing = null;
    }
    if (AnimationResourceGovernor.shared.foreground &&
        !AnimationResourceGovernor.shared.severePressure &&
        _entries.values.any((entry) => entry.references > 0)) {
      _ensureScheduler();
    }
  }

  void _reportTextureBytes() {
    AnimationResourceGovernor.shared.reportTextureBytes(_frameBytes);
  }

  void _reportLoad() {
    final workerCount = _workers.isEmpty ? 1 : _workers.length;
    AnimationResourceGovernor.shared.reportLoad(
      workerUtilization: _inFlight / workerCount,
      missedDeadlines: _missedDeadlines,
      textureBytes: _frameBytes,
    );
  }

  Iterable<_SharedDecodeWorker> get _debugWorkers sync* {
    yield* _workers;
    yield* _retiringWorkers;
  }

  Map<String, int> get debugSnapshot => <String, int>{
    'idleDecoderReleasePending': (_idleDecoderRelease?.isActive ?? false)
        ? 1
        : 0,
    'sources': _entries.length,
    'placements': _entries.values.fold(
      0,
      (sum, entry) => sum + entry.references,
    ),
    'textures': _entries.values.where((entry) => entry.frame != null).length,
    'decoderContexts': _debugWorkers
        .where((worker) => worker.initialized)
        .length,
    'codecThreadLimit': _debugWorkers
        .where((worker) => worker.initialized)
        .length,
    'workers': _debugWorkers.length,
    'retiringWorkers': _retiringWorkers.length,
    'workersReleasing': _workersReleasing == null ? 0 : 1,
    'busyWorkers': _debugWorkers.where((worker) => worker.busy).length,
    'preparingWorkers': _debugWorkers
        .where((worker) => worker.stage == _DecodeWorkerStage.preparing)
        .length,
    'textureWorkers': _debugWorkers
        .where((worker) => worker.stage == _DecodeWorkerStage.texture)
        .length,
    'snapshotWorkers': _debugWorkers
        .where((worker) => worker.stage == _DecodeWorkerStage.snapshot)
        .length,
    'unloadingWorkers': _debugWorkers
        .where((worker) => worker.stage == _DecodeWorkerStage.unloading)
        .length,
    'schedulerThreads': _scheduler == null ? 0 : 1,
    'schedulerTicks': _schedulerTicks,
    'inFlight': _inFlight,
    'reservedFrameBytes': _reservedFrameBytes,
    'budgetWaits': _budgetWaits,
    'nativeReadbackBytes': _debugWorkers.fold(
      0,
      (sum, worker) => sum + (worker._player?.frameCopyAllocatedBytes ?? 0),
    ),
    'queuedSources': _entries.values.where((entry) => entry.queued).length,
    'frameBuffers': _entries.values
        .where((entry) => entry.frame != null)
        .length,
    'loads': _loads,
    'failures': _failures,
    'blockedSources': _entries.values
        .where((entry) => entry.failures >= 3)
        .length,
    'sourceDimensionContexts': _debugWorkers
        .where((worker) => worker.sourceWidth > 0 && worker.sourceHeight > 0)
        .length,
    'sourceMaxWidth': _debugWorkers.fold<int>(
      0,
      (max, worker) => worker.sourceWidth > max ? worker.sourceWidth : max,
    ),
    'sourceMaxHeight': _debugWorkers.fold<int>(
      0,
      (max, worker) => worker.sourceHeight > max ? worker.sourceHeight : max,
    ),
    'playingWorkers': _debugWorkers
        .where((worker) => worker._player?.state == mdk.PlaybackState.playing)
        .length,
    'missedDeadlines': _missedDeadlines,
    'staleCallbacks': _staleCallbacks,
    'frameAdvances': _frameAdvances,
    'estimatedTextureBytes': _entries.values.fold(0, (sum, entry) {
      final frame = entry.frame;
      if (frame == null) return sum;
      return sum + frame.width * frame.height * 4;
    }),
  };
}

class SharedVideoAnimationLease extends ChangeNotifier
    implements SharedAnimationLease {
  SharedVideoAnimationLease._(this._repository, this._entry)
    : key = _entry.key {
    _entry.targets.add(this);
    _entry.listeners.add(notifyListeners);
  }

  final SharedVideoAnimationRepository _repository;
  final _SharedVideoEntry _entry;
  @override
  final SharedAnimationSourceKey key;
  bool _released = false;
  bool _visible = false;
  double _distance = 0;

  ui.Image? get image => _entry.frame;
  int get rotationDegrees => _entry.rotationDegrees;
  double get pixelAspectRatio => _entry.pixelAspectRatio;

  @override
  int? get textureId => null;

  @override
  Size? get decodedSize => _entry.frame == null
      ? null
      : Size(_entry.frame!.width.toDouble(), _entry.frame!.height.toDouble());

  @override
  bool get firstFrameReady => _entry.frame != null;
  bool get completed =>
      key.mode == SharedAnimationMode.oncePerVisibility &&
      _entry.durationMs > 0 &&
      firstFrameReady &&
      _entry.playbackComplete;

  @override
  void updateVisibility({
    required bool visible,
    required double normalizedDistanceToCenter,
  }) {
    if (_released) return;
    _visible = visible;
    _distance = normalizedDistanceToCenter.clamp(0.0, 1.0);
    _repository._syncEntry(_entry);
  }

  @override
  void release() {
    if (_released) return;
    _released = true;
    _entry.listeners.remove(notifyListeners);
    _repository._release(this);
    super.dispose();
  }
}

class _SharedVideoEntry {
  _SharedVideoEntry({
    required this.key,
    required this.path,
    required this.generation,
  }) : epoch = DateTime.now();

  final SharedAnimationSourceKey key;
  final String path;
  int generation;
  final DateTime epoch;
  final Set<SharedVideoAnimationLease> targets = {};
  final Set<VoidCallback> listeners = {};
  int references = 0;
  int durationMs = 0;
  int failures = 0;
  bool disposed = false;
  bool queued = false;
  bool inFlight = false;
  Timer? releaseTimer;
  ResourceLease? resourceLease;
  DateTime? lastFrameAt;
  DateTime? lastAttemptAt;
  DateTime? playbackStartedAt;
  ui.Image? frame;
  int rotationDegrees = 0;
  double pixelAspectRatio = 1;

  final publication = FramePublicationGate();
  bool playbackComplete = false;

  bool markCompleted(DateTime now) {
    if (playbackComplete ||
        key.mode != SharedAnimationMode.oncePerVisibility ||
        frame == null ||
        durationMs <= 0 ||
        targetPositionMs(now) < durationMs)
      return false;
    playbackComplete = true;
    return true;
  }

  double? get nearestVisibleDistance {
    if (playbackComplete) return null;
    double? result;
    for (final target in targets) {
      if (!target._visible || target._released) continue;
      result = result == null
          ? target._distance
          : (target._distance < result ? target._distance : result);
    }
    return result;
  }

  bool get hasVisibleTargets =>
      targets.any((target) => target._visible && !target._released);

  int targetPositionMs(DateTime now) {
    if (durationMs <= 0) return 0;
    // Queueing/loading time is not playback time. In particular a one-shot
    // sticker must not jump directly to its terminal frame merely because it
    // waited behind other visible sources before receiving its first decode.
    final startedAt = playbackStartedAt;
    if (startedAt == null) return 0;
    final elapsed = now.difference(startedAt).inMilliseconds;
    return key.mode == SharedAnimationMode.loop
        ? elapsed % durationMs
        : elapsed.clamp(0, durationMs);
  }

  void resumeTimelineAfter(Duration pausedFor) {
    if (pausedFor <= Duration.zero) return;
    playbackStartedAt = shiftAnimationTimestampForPause(
      playbackStartedAt,
      pausedFor,
    );
    lastFrameAt = shiftAnimationTimestampForPause(lastFrameAt, pausedFor);
    lastAttemptAt = shiftAnimationTimestampForPause(lastAttemptAt, pausedFor);
  }

  void replaceFrame(
    ui.Image next,
    DateTime at, {
    required int rotationDegrees,
    required double pixelAspectRatio,
  }) {
    final previous = frame;
    frame = next;
    this.rotationDegrees = rotationDegrees;
    this.pixelAspectRatio = pixelAspectRatio;
    playbackStartedAt ??= at;
    lastFrameAt = at;
    previous?.dispose();
    notifyFrameListeners();
  }

  void notifyFrameListeners() {
    for (final listener in listeners.toList(growable: false)) {
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoNotifications);
      listener();
    }
  }

  void clearFrame({bool preserveTimeline = false}) {
    final previous = frame;
    frame = null;
    rotationDegrees = 0;
    pixelAspectRatio = 1;
    publication.clear();
    if (!preserveTimeline) {
      playbackComplete = false;
      lastFrameAt = null;
      lastAttemptAt = null;
      playbackStartedAt = null;
    }
    previous?.dispose();
    for (final listener in listeners.toList(growable: false)) {
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoNotifications);
      listener();
    }
  }

  void dispose() {
    if (disposed) return;
    disposed = true;
    resourceLease?.release();
    resourceLease = null;
    releaseTimer?.cancel();
    releaseTimer = null;
    queued = false;
    frame?.dispose();
    frame = null;
    listeners.clear();
    targets.clear();
  }
}

class _SharedDecodeWorker {
  _SharedDecodeWorker(this.id);

  final int id;
  mdk.Player? _player;
  String? _loadedPath;
  bool busy = false;
  Future<void>? _unloading;
  bool get available => !busy && _unloading == null;
  bool initialized = false;
  bool retireRequested = false;
  _DecodeWorkerStage stage = _DecodeWorkerStage.idle;
  Completer<void>? _retired;
  int _lastCopiedFrameSequence = 0;
  Object _decodeContext = Object();

  Future<mdk.Player> _ensurePlayer() async {
    retireRequested = false;
    final existing = _player;
    if (existing != null) return existing;
    final player = mdk.Player()
      ..videoDecoders = const ['FFmpeg:threads=1', 'dav1d:threads=1']
      ..activeAudioTracks = const []
      ..setProperty('avformat.strict', 'experimental')
      ..setProperty('avformat.safe', '0')
      ..setProperty('video.decoder', 'shader_resource=0')
      ..setProperty('video.decoder', 'threads=1:async=0')
      ..setFrameRate(30);
    // Enlargement adds no detail; paint the native pixels at the requested
    // logical extent on every platform, including high-DPI desktop windows.
    player.setFrameCopyUpscalingEnabled(false);
    _player = player;
    initialized = true;
    return player;
  }

  Future<AnimationDecodedFrame?> decode({
    required String path,
    required int width,
    required int height,
    required int positionMs,
    required FramePublicationGate publication,
    required bool Function() isNeeded,
  }) async {
    if (!isNeeded()) return null;
    final player = await _ensurePlayer();
    if (!isNeeded()) return null;
    player.setFrameCopyBounds(width, height);
    if (_loadedPath != path) {
      // MdkPrepare already transitions the player to Stopped and waits for
      // that transition before preparing the newly assigned media. Doing a
      // separate `media = ''` unload first races the frame callback against
      // the next prepare on macOS and leaves the worker without a readable
      // frame (`snapshot returned null`) during rapid source switching.
      //
      // Clear the copied frame before changing media so a late read can never
      // publish the previous source. `boost: true` asks MDK to decode the
      // prepared frame before the callback completes.
      player.clearCurrentFrame();
      _lastCopiedFrameSequence = 0;
      _decodeContext = Object();
      final loaded = Completer<bool>();
      final status = player.onMediaStatus.listen((event) {
        if (loaded.isCompleted) return;
        if (event.newValue.test(mdk.MediaStatus.loaded)) {
          loaded.complete(true);
        } else if (event.newValue.test(mdk.MediaStatus.invalid)) {
          loaded.complete(false);
        }
      });
      try {
        player.media = path;
        stage = _DecodeWorkerStage.preparing;
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoPrepares);
        // The generic Player default seeks forward to a keyframe. Short
        // animations often have no later keyframe, especially near loop end.
        // Decode the exact timeline position instead (MDK prepare's default).
        var prepared = await player.prepare(
          position: positionMs,
          flags: const mdk.SeekFlag(mdk.SeekFlag.fromStart),
        );
        final preparedInfo = player.loadedMediaInfo;
        final videos = preparedInfo?.video;
        final retryPosition = animationTailRetryPositionMs(
          nativeCode: prepared,
          positionMs: positionMs,
          durationMs: preparedInfo?.duration ?? 0,
          frameRate: videos == null || videos.isEmpty
              ? 0
              : videos.first.codec.frameRate,
        );
        if (retryPosition != null) {
          ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoTailRetries);
          ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoPrepares);
          // Bounded decoder recovery only; the entry epoch, playback duration
          // and completion time remain unchanged. Other failures are reported.
          prepared = await player.prepare(
            position: retryPosition,
            flags: const mdk.SeekFlag(mdk.SeekFlag.fromStart),
          );
          if (prepared >= 0) {
            ThermalWorkMetrics.shared.add(
              ThermalWorkCounter.videoTailRecoveries,
            );
          }
        }
        if (prepared < 0) {
          final info = player.loadedMediaInfo;
          final streams = info?.video;
          final fps = streams == null || streams.isEmpty
              ? 0.0
              : streams.first.codec.frameRate;
          throw AnimationDecodeException(
            AnimationDecodeFailure.prepare,
            nativeCode: prepared,
            nearEnd:
                info != null && info.duration > 0 && fps.isFinite && fps > 0
                ? positionMs > info.duration - 1000 / fps
                : null,
          );
        }
        if (!await loaded.future) {
          throw const AnimationDecodeException(AnimationDecodeFailure.prepare);
        }
        // prepare's callback can precede publication of stream metadata. Do
        // not call mediaInfo reentrantly while MDK's reader is completing it.
        _loadedPath = path;
      } finally {
        await status.cancel();
      }
    }
    // Frame readback is fed by the native onFrame callback and deliberately
    // has no renderer/texture dependency. Creating a worker texture here adds
    // a second render path and makes source switching wait on a surface that
    // no widget ever displays.
    if (!isNeeded()) {
      _setPlayback(player, mdk.PlaybackState.paused);
      return null;
    }
    _setPlayback(player, mdk.PlaybackState.playing);
    final info = player.loadedMediaInfo;
    final streams = info?.video;
    final stream = streams == null || streams.isEmpty ? null : streams.first;
    final rotationDegrees = stream?.rotation ?? 0;
    final pixelAspectRatio = stream?.codec.par ?? 1.0;
    final duration = info?.duration ?? 0;
    stage = _DecodeWorkerStage.snapshot;
    final frame = await _readFrame(
      player,
      width,
      height,
      publication.sequenceFor(_decodeContext),
      isNeeded,
    );
    if (!isNeeded()) {
      _setPlayback(player, mdk.PlaybackState.paused);
      return null;
    }
    if (frame == null) {
      throw const AnimationDecodeException(AnimationDecodeFailure.readTimeout);
    }
    if (frame.unchanged) {
      return AnimationDecodedFrame(
        context: _decodeContext,
        sequence: frame.sequence,
        bytes: frame.bytes,
        width: width,
        height: height,
        durationMs: duration,
        rotationDegrees: rotationDegrees,
        pixelAspectRatio: pixelAspectRatio,
        frameAdvanced: false,
        unchanged: true,
      );
    }
    final expectedBytes = frame.width * frame.height * 4;
    if (frame.width <= 0 ||
        frame.height <= 0 ||
        frame.bytes.length < expectedBytes) {
      throw const AnimationDecodeException(AnimationDecodeFailure.invalidFrame);
    }
    final sequence = frame.sequence;
    final frameAdvanced =
        _lastCopiedFrameSequence == 0 || sequence != _lastCopiedFrameSequence;
    _lastCopiedFrameSequence = sequence;
    return AnimationDecodedFrame(
      context: _decodeContext,
      sequence: sequence,
      bytes: frame.bytes,
      width: frame.width,
      height: frame.height,
      durationMs: duration,
      rotationDegrees: rotationDegrees,
      pixelAspectRatio: pixelAspectRatio,
      frameAdvanced: frameAdvanced,
    );
  }

  Future<mdk.CopiedVideoFrame?> _readFrame(
    mdk.Player player,
    int width,
    int height,
    int afterSequence,
    bool Function() isNeeded,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 1));
    do {
      if (!isNeeded()) return null;
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoReads);
      final frame = await player.copyCurrentFrame(
        width: width,
        height: height,
        afterSequence: afterSequence,
      );
      if (frame != null) return frame;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    } while (DateTime.now().isBefore(deadline));
    return null;
  }

  String? get loadedPath => _loadedPath;

  int get sourceWidth {
    final videos = _player?.loadedMediaInfo?.video;
    return videos == null || videos.isEmpty ? 0 : videos.first.codec.width;
  }

  int get sourceHeight {
    final videos = _player?.loadedMediaInfo?.video;
    return videos == null || videos.isEmpty ? 0 : videos.first.codec.height;
  }

  void updatePlayback(bool visible) {
    if (busy) return;
    final player = _player;
    if (player == null) return;
    _setPlayback(
      player,
      visible ? mdk.PlaybackState.playing : mdk.PlaybackState.paused,
    );
  }

  void _setPlayback(mdk.Player player, mdk.PlaybackState state) {
    // Player.state is a Dart cache updated by native state events; this also
    // permits a real end/pause transition to be restarted when appropriate.
    if (player.state == state) {
      ThermalWorkMetrics.shared.add(
        ThermalWorkCounter.videoDuplicateStateWritesAvoided,
      );
      return;
    }
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoStateWrites);
    player.state = state;
  }

  Future<void> reset() async {
    final player = _player;
    _player = null;
    _lastCopiedFrameSequence = 0;
    _decodeContext = Object();
    _loadedPath = null;
    initialized = false;
    retireRequested = false;
    stage = _DecodeWorkerStage.idle;
    if (player != null)
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.videoReleases);
    await player?.dispose();
    _retired?.complete();
    _retired = null;
  }

  Future<void> unload() {
    assert(available);
    final release = reset();
    stage = _DecodeWorkerStage.unloading;
    return _unloading = release.whenComplete(() {
      stage = _DecodeWorkerStage.idle;
      _unloading = null;
    });
  }

  Future<void> dispose() async {
    final unloading = _unloading;
    if (unloading != null) return unloading;
    if (busy) {
      retireRequested = true;
      return (_retired ??= Completer<void>()).future;
    }
    await reset();
  }
}

enum _DecodeWorkerStage { idle, preparing, texture, snapshot, unloading }
