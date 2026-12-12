import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:fvp/mdk.dart' as mdk;
import 'package:package_info_plus/package_info_plus.dart';

import '../call/group/group_call_manager.dart';
import '../channels/forum_topic_controller.dart';
import '../chat/chat_target_history_window.dart';
import '../chat/custom_emoji.dart';
import '../chat/custom_emoji_frame_cache.dart';
import '../chat/inline_emoji_playback_coordinator.dart';
import '../chat/inline_emoji_thumbnail_cache.dart';
import '../chat/link_handler.dart';
import '../chat/sender_profile_cache.dart';
import '../chat/tgs_composition_repository.dart';
import '../chat/tgs_decode_pool.dart';
import '../components/presentation_change_set.dart';
import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_video_animation_repository.dart';
import '../settings/proxy_ownership_store.dart';
import '../settings/proxy_ping_coordinator.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/wallpaper_render_runtime.dart';
import 'frame_timing_metrics.dart';
import 'independent_window_coordinator.dart';
import 'memory_budget_controller.dart';
import 'process_memory_usage.dart';
import 'refresh_rate_scope.dart';
import 'resource_runtime.dart';
import 'bounded_branch_navigator.dart';
import '../chat/chat_state_store.dart';
import '../settings/download_coordinator.dart';
import '../plus/plus_runtime.dart';
import 'thermal_snapshot.dart';
import 'thermal_work_metrics.dart';
import 'transition_coordinator.dart';
import 'transition_frame_windows.dart';

enum ComposerInteraction { keyboard, galleryExport, pickerReturn, mediaPreview }

/// Low-frequency, content-free process health sampler.
///
/// It deliberately records counts and durations only. Chat/user identifiers,
/// URLs, paths, file names and media contents must never be added here.
class PerformanceWatchdog {
  PerformanceWatchdog._();

  static final PerformanceWatchdog shared = PerformanceWatchdog._();

  static const sampleInterval = Duration(seconds: 10);
  static const _hangBreadcrumbThreshold = Duration(seconds: 2);
  static const _hangEventThreshold = Duration(seconds: 5);
  static const _eventCooldown = Duration(minutes: 10);
  static const _memoryWindow = Duration(minutes: 5);
  static const _threadSampleInterval = Duration(minutes: 1);
  static const bool _resourceTrace = bool.fromEnvironment(
    'NAVO_RESOURCE_TRACE',
  );
  static const _callMedia = MethodChannel('navo/call_media');

  final _frames = FrameTimingMetrics();
  final _navigationFrames = FrameTimingMetrics();
  final _chatScrollFrames = FrameTimingMetrics();
  final Set<Object> _chatScrollOwners = <Object>{};
  int _chatTranscriptBuilds = 0;
  int _chatScrollMaxGif = 0;
  int _chatScrollMaxWebm = 0;
  int _chatScrollMaxTgs = 0;
  int _chatScrollMaxPendingDecodes = 0;

  final _composerWindows = {
    for (final kind in ComposerInteraction.values)
      kind: TransitionFrameWindows(),
  };
  final _composerFrames = {
    for (final kind in ComposerInteraction.values) kind: FrameTimingMetrics(),
  };
  final _composerTimers = <ComposerInteraction, Timer>{};

  /// Profile-only attribution; no filenames, accounts or message content.
  void markComposerInteraction(ComposerInteraction kind) {
    if (!kProfileMode) return;
    final previous = _composerTimers.remove(kind);
    if (previous == null) {
      _composerWindows[kind]!.begin(kind, developer.Timeline.now);
    }
    previous?.cancel();
    _composerTimers[kind] = Timer(const Duration(seconds: 1), () {
      _composerWindows[kind]!.end(kind, developer.Timeline.now);
      _composerTimers.remove(kind);
    });
  }

  void _clearComposerFrames() {
    for (final timer in _composerTimers.values) {
      timer.cancel();
    }
    _composerTimers.clear();
    for (final window in _composerWindows.values) {
      window.clear();
    }
    for (final frames in _composerFrames.values) {
      frames.clear();
    }
  }

  void setChatScrolling(Object owner, {required bool active}) {
    if (!kProfileMode) return;
    if (active) {
      _chatScrollOwners.add(owner);
    } else {
      _chatScrollOwners.remove(owner);
    }
  }

  void recordChatTranscriptBuild() {
    if (kProfileMode && _chatScrollOwners.isNotEmpty) {
      _chatTranscriptBuilds++;
    }
  }

  void _recordFrames(List<ui.FrameTiming> frames) {
    for (final frame in frames) {
      TransitionCoordinator.shared.navigationTraces.record(
        vsync: frame.timestampInMicroseconds(ui.FramePhase.vsyncStart),
        finish: frame.timestampInMicroseconds(ui.FramePhase.rasterFinish),
        buildMicros: frame.buildDuration.inMicroseconds,
        rasterMicros: frame.rasterDuration.inMicroseconds,
      );
      for (final kind in ComposerInteraction.values) {
        if (_composerWindows[kind]!.overlaps(
          frame.timestampInMicroseconds(ui.FramePhase.vsyncStart),
          frame.timestampInMicroseconds(ui.FramePhase.rasterFinish),
        )) {
          _composerFrames[kind]!.record(
            buildMicros: frame.buildDuration.inMicroseconds,
            rasterMicros: frame.rasterDuration.inMicroseconds,
          );
        }
      }
      _frames.record(
        buildMicros: frame.buildDuration.inMicroseconds,
        rasterMicros: frame.rasterDuration.inMicroseconds,
      );
      if (TransitionCoordinator.shared.frameWindows.overlaps(
        frame.timestampInMicroseconds(ui.FramePhase.vsyncStart),
        frame.timestampInMicroseconds(ui.FramePhase.rasterFinish),
      )) {
        _navigationFrames.record(
          buildMicros: frame.buildDuration.inMicroseconds,
          rasterMicros: frame.rasterDuration.inMicroseconds,
        );
      }
      if (_chatScrollOwners.isNotEmpty) {
        _chatScrollFrames.record(
          buildMicros: frame.buildDuration.inMicroseconds,
          rasterMicros: frame.rasterDuration.inMicroseconds,
        );
        final playback = AnimationPlaybackScheduler.shared.debugSnapshot;
        _chatScrollMaxGif = math.max(
          _chatScrollMaxGif,
          playback['gifActive'] ?? 0,
        );
        _chatScrollMaxWebm = math.max(
          _chatScrollMaxWebm,
          playback['videoStickerActive'] ?? 0,
        );
        _chatScrollMaxTgs = math.max(
          _chatScrollMaxTgs,
          (playback['tgsActive'] ?? 0) +
              (playback['customEmojiTgsActive'] ?? 0),
        );
        _chatScrollMaxPendingDecodes = math.max(
          _chatScrollMaxPendingDecodes,
          TgsDecodePool.shared.debugSnapshot['pending'] ?? 0,
        );
      }
    }
  }

  Timer? _timer;
  DateTime? _expectedTick;
  DateTime? _lastHangEvent;
  DateTime? _lastHighMemoryEvent;
  DateTime? _lastMemoryGrowthEvent;
  Future<void>? _sampleInFlight;
  final List<_ProcessMemorySample> _processMemoryWindow =
      <_ProcessMemorySample>[];
  Map<String, Object> _lastCallCounters = const <String, Object>{};
  Map<String, Object> _latestSnapshot = const <String, Object>{};
  Future<PackageInfo?>? _thermalPackageInfo;
  DateTime? _lastThermalSample;
  Map<String, int>? _lastNativeFrameCopyCounts;
  DateTime? _lastThreadSampleAt;
  int? _lastThreadCount;

  bool get isRunning => _timer != null;

  @visibleForTesting
  Map<String, Object> get latestSnapshot =>
      Map<String, Object>.unmodifiable(_latestSnapshot);

  void start() {
    if (_timer != null || kIsWeb) return;
    if (kProfileMode) {
      TransitionCoordinator.shared.onNavigationReport = (report) {
        developer.Timeline.instantSync('navo.navigation', arguments: report);
        developer.postEvent('navo.navigation', report);
        debugPrint('[navo-navigation] ${jsonEncode(report)}');
      };
      SchedulerBinding.instance.addTimingsCallback(_recordFrames);
    }
    _expectedTick = DateTime.now().add(sampleInterval);
    _timer = Timer.periodic(sampleInterval, (_) {
      _sampleInFlight ??= _sample().whenComplete(() => _sampleInFlight = null);
    });
  }

  void stop() {
    TransitionCoordinator.shared.onNavigationReport = null;
    TransitionCoordinator.shared.navigationTraces.clear();
    if (kProfileMode) {
      SchedulerBinding.instance.removeTimingsCallback(_recordFrames);
    }
    _clearComposerFrames();
    _frames.clear();
    _navigationFrames.clear();
    _chatScrollFrames.clear();
    _chatScrollOwners.clear();
    _chatTranscriptBuilds = 0;
    _clearChatScrollPeaks();
    _timer?.cancel();
    _timer = null;
    _expectedTick = null;
    _lastThreadSampleAt = null;
  }

  /// Starts a fresh RSS growth window after a system wake. The allocator may
  /// report transient reclaim/restore spikes during decoder recreation; those
  /// must not be compared with pre-sleep samples.
  void resetMemoryBaseline() {
    _clearComposerFrames();
    _frames.clear();
    _navigationFrames.clear();
    _chatScrollFrames.clear();
    _chatTranscriptBuilds = 0;
    _clearChatScrollPeaks();
    _processMemoryWindow.clear();
    _expectedTick = DateTime.now().add(sampleInterval);
  }

  @visibleForTesting
  Future<void> sampleForTesting() => _sample();

  Future<void> _sample() async {
    final now = DateTime.now();
    final expected = _expectedTick ?? now;
    final rawLag = now.difference(expected);
    final lag = rawLag.isNegative ? Duration.zero : rawLag;
    _expectedTick = now.add(sampleInterval);
    // Native sampling latency is not a stalled Dart event loop.
    final thermal = await ThermalSnapshot.sample();
    Map<String, Object> work = const {};
    if (kProfileMode) {
      final info = await (_thermalPackageInfo ??= PackageInfo.fromPlatform()
          .then<PackageInfo?>((value) => value)
          .timeout(const Duration(seconds: 1), onTimeout: () => null)
          .catchError((Object _) => null));
      final nativeFrames = mdk.frameCopyDiagnostics();
      final previousNativeFrames = _lastNativeFrameCopyCounts;
      _lastNativeFrameCopyCounts = nativeFrames;
      final previous = _lastThermalSample;
      _lastThermalSample = now;
      const scenario = String.fromEnvironment('NAVO_THERMAL_SCENARIO');
      const run = String.fromEnvironment('NAVO_THERMAL_RUN');
      const revision = String.fromEnvironment('NAVO_SOURCE_REVISION');
      work = {
        'work_schema': 1,
        'work_interval_ms': previous == null
            ? 0
            : now.difference(previous).inMilliseconds,
        'work_build_mode': 'profile',
        'work_run': const {'baseline', 'optimized'}.contains(run)
            ? run
            : 'unspecified',
        'work_scenario':
            const {
              'listIdle',
              'settingsIdle',
              'textChatIdle',
              'animatedChatIdle',
              'mediaReturnIdle',
              'backgroundResume',
            }.contains(scenario)
            ? scenario
            : 'unspecified',
        if (RegExp(r'^[a-f0-9]{7,40}$').hasMatch(revision))
          'work_revision': revision,
        if (info != null) 'work_version': '${info.version}+${info.buildNumber}',
        if (thermal.deviceModel != null)
          'work_device_model': thermal.deviceModel!,
        if (thermal.osVersion != null) 'work_os_version': thermal.osVersion!,
        'work_lifecycle':
            WidgetsBinding.instance.lifecycleState?.name ?? 'unknown',
        ...ThermalWorkMetrics.shared.drain(
          gauges: {
            for (final entry in nativeFrames.entries)
              'work_nativeFrameCopy_${entry.key}_delta':
                  previousNativeFrames == null
                  ? 0
                  : entry.value -
                        (previousNativeFrames[entry.key] ?? entry.value),
            for (final entry
                in AnimationFrameClock.shared.debugSnapshot.entries)
              'work_clock_${entry.key}': entry.value,
            for (final entry
                in SharedVideoAnimationRepository.shared.debugSnapshot.entries)
              'work_video_${entry.key}': entry.value,
          },
        ),
      };
    }

    try {
      final result = await _callMedia
          .invokeMapMethod<String, dynamic>('getPerformanceCounters')
          .timeout(const Duration(milliseconds: 300));
      if (result != null) _lastCallCounters = _sanitizeCallCounters(result);
    } catch (_) {
      // Calls are optional on some builds and a busy native worker must never
      // make health sampling block the app.
    }

    // All four native FVP plugins expose a process-wide thread count. Sampling
    // only in Profile mode and at a much lower cadence than RSS avoids making
    // the diagnostic itself a source of platform-channel or OS enumeration
    // churn during normal app use.
    if (kProfileMode &&
        (_lastThreadSampleAt == null ||
            now.difference(_lastThreadSampleAt!) >= _threadSampleInterval)) {
      _lastThreadSampleAt = now;
      try {
        _lastThreadCount = await fvp.debugProcessThreadCount().timeout(
          const Duration(milliseconds: 500),
        );
      } catch (_) {
        _lastThreadCount = null;
      }
    }

    final rss = ProcessInfo.currentRss;
    final memoryBytes = await ProcessMemoryUsage.readBytes();
    _processMemoryWindow.add(_ProcessMemorySample(now, memoryBytes));
    final cutoff = now.subtract(_memoryWindow);
    while (_processMemoryWindow.length > 1 &&
        _processMemoryWindow.first.at.isBefore(cutoff)) {
      _processMemoryWindow.removeAt(0);
    }
    final oldest = _processMemoryWindow.first;
    final hasFullGrowthWindow =
        now.difference(oldest.at) >=
        _memoryWindow - sampleInterval - sampleInterval;
    final growth = hasFullGrowthWindow ? memoryBytes - oldest.bytes : 0;
    final memoryThreshold = thresholdsFor(defaultTargetPlatform);
    MemoryBudgetController.shared.recordStableMemorySample(
      rssBytes: memoryBytes,
      recoveryThresholdBytes: (memoryThreshold.absoluteBytes * 0.7).round(),
      now: now,
    );

    final media = MediaSessionCoordinator.shared;
    final independentWindows = IndependentWindowCoordinator.instance;
    final desktopWindowMetrics = independentWindows.desktopMetrics;
    final telegramLinks = TelegramLinkDiagnostics.debugSnapshot;
    final targetHistory = TargetHistoryWindowDiagnostics.debugSnapshot;
    final presentationChanges = PresentationChangeDiagnostics.debugSnapshot;
    final proxyPing = ProxyPingDiagnostics.debugSnapshot;
    final proxyOwnership = ProxyOwnershipDiagnostics.debugSnapshot;
    final refreshRate =
        ui.PlatformDispatcher.instance.implicitView?.display.refreshRate ?? 60;
    final chatScrollFrames = kProfileMode
        ? _chatScrollFrames.drain(refreshRate: refreshRate)
        : const <String, Object>{};
    final chatTranscriptBuilds = _chatTranscriptBuilds;
    _chatTranscriptBuilds = 0;
    final chatScrollMaxGif = _chatScrollMaxGif;
    final chatScrollMaxWebm = _chatScrollMaxWebm;
    final chatScrollMaxTgs = _chatScrollMaxTgs;
    final chatScrollMaxPendingDecodes = _chatScrollMaxPendingDecodes;
    _clearChatScrollPeaks();
    final snapshot = <String, Object>{
      'ts_ms': now.millisecondsSinceEpoch,
      if (RefreshRateDisplay.lastReport.isNotEmpty)
        'refresh_rate': RefreshRateDisplay.lastReport,
      ...work,
      if (kProfileMode) ..._frames.drain(refreshRate: refreshRate),
      if (kProfileMode)
        for (final kind in ComposerInteraction.values)
          for (final entry
              in _composerFrames[kind]!.drain(refreshRate: refreshRate).entries)
            'composer_${kind.name}_${entry.key}': entry.value,
      if (kProfileMode)
        for (final entry
            in _navigationFrames.drain(refreshRate: refreshRate).entries)
          'navigation_${entry.key}': entry.value,
      if (kProfileMode)
        for (final entry in chatScrollFrames.entries)
          'chat_scroll_${entry.key}': entry.value,
      if (kProfileMode) 'chat_scroll_transcript_builds': chatTranscriptBuilds,
      if (kProfileMode)
        'chat_scroll_active_animations':
            chatScrollMaxGif + chatScrollMaxWebm + chatScrollMaxTgs,
      if (kProfileMode) 'chat_scroll_active_gif': chatScrollMaxGif,
      if (kProfileMode) 'chat_scroll_active_webm': chatScrollMaxWebm,
      if (kProfileMode) 'chat_scroll_active_tgs': chatScrollMaxTgs,
      if (kProfileMode)
        'chat_scroll_pending_decodes': chatScrollMaxPendingDecodes,
      'rss_bytes': rss,
      if (kProfileMode && _lastThreadCount != null)
        'process_threads': _lastThreadCount!,
      'process_memory_bytes': memoryBytes,
      'process_memory_growth_5m_bytes': growth,
      'process_memory_absolute_threshold_bytes': memoryThreshold.absoluteBytes,
      'thermal_supported': thermal.supported,
      if (thermal.status != null) 'thermal_status': thermal.status!,
      ...WallpaperRenderRuntime.debugSnapshot,
      'process_memory_growth_threshold_bytes': memoryThreshold.growthBytes,
      'memory_compact': MemoryBudgetController.shared.compact,
      'memory_severe_pressure': MemoryBudgetController.shared.severePressure,
      'memory_pressure_reason':
          MemoryBudgetController.shared.lastPressureReason,
      'main_isolate_lag_ms': lag.inMilliseconds,
      for (final entry in telegramLinks.entries)
        'telegram_link_${entry.key}': entry.value,
      for (final entry in targetHistory.entries)
        'target_history_${entry.key}': entry.value,
      for (final entry in presentationChanges.entries)
        'presentation_${entry.key}': entry.value,
      for (final entry in proxyPing.entries)
        'proxy_ping_${entry.key}': entry.value,
      for (final entry in proxyOwnership.entries)
        'proxy_ownership_${entry.key}': entry.value,
      'fvp_players': fvp.activePlayerCount,
      'fvp_live_players': fvp.livePlayerCount,
      'fvp_disposing_players': fvp.disposingPlayerCount,
      'fvp_quarantined_players': fvp.quarantinedPlayerCount,
      'fvp_native_delete_workers': fvp.nativeDeleteWorkerCount,
      'fvp_pending_native_deletes': fvp.pendingNativeDeleteCount,
      'media_pending_native_releases': media.pendingNativeReleaseCount,
      'flutter_image_cache_entries':
          PaintingBinding.instance.imageCache.currentSize,
      'flutter_image_cache_bytes':
          PaintingBinding.instance.imageCache.currentSizeBytes,
      'flutter_live_image_entries':
          PaintingBinding.instance.imageCache.liveImageCount,
      'entity_snapshot_estimated_bytes':
          TelegramEntityStore.shared.estimatedRetainedBytes,
      for (final entry in TdClient.shared.readCacheSnapshot.entries)
        'td_read_cache_${entry.key}': entry.value,
      'dart_tgs_compositions':
          TgsCompositionRepository.shared.debugSnapshot['entries'] ?? 0,
      'dart_tgs_active_leases':
          TgsCompositionRepository.shared.debugSnapshot['activeLeases'] ?? 0,
      'dart_tgs_pending':
          TgsCompositionRepository.shared.debugSnapshot['pending'] ?? 0,
      'dart_tgs_loads':
          TgsCompositionRepository.shared.debugSnapshot['loads'] ?? 0,
      'dart_tgs_failures':
          TgsCompositionRepository.shared.debugSnapshot['failures'] ?? 0,
      'dart_tgs_decode_workers':
          TgsDecodePool.shared.debugSnapshot['workers'] ?? 0,
      'dart_tgs_decode_pending':
          TgsDecodePool.shared.debugSnapshot['pending'] ?? 0,
      'media_sessions': media.activeSessionCount,
      'media_preview_sessions': media.activePreviewSessionCount,
      'media_inline_sticker_sessions': media.inlineStickerSessionCount,
      'media_chat_sticker_sessions': media.chatStickerSessionCount,
      'media_decorative_sticker_sessions': media.decorativeStickerSessionCount,
      'media_background_sessions': media.backgroundSessionCount,
      'media_controllers': media.managedControllerCount,
      'group_call_textures': GroupCallManager.shared.textures.length,
      'resource_runtime_active': ResourceRuntime.shared.activeCount,
      'resource_runtime_bytes':
          ResourceRuntime.shared.debugSnapshot['estimatedBytes'] ?? 0,
      'resource_runtime_releasing':
          ResourceRuntime.shared.debugSnapshot['releasing'] ?? 0,
      'animation_reserved_frame_bytes':
          SharedVideoAnimationRepository
              .shared
              .debugSnapshot['reservedFrameBytes'] ??
          0,
      'animation_native_readback_bytes':
          SharedVideoAnimationRepository
              .shared
              .debugSnapshot['nativeReadbackBytes'] ??
          0,
      'animation_frame_budget_waits':
          SharedVideoAnimationRepository.shared.debugSnapshot['budgetWaits'] ??
          0,
      'navigation_mounted_branches': BoundedBranchNavigator.mountedBranches,
      'navigation_protected_branches':
          BoundedBranchNavigator.protectedBranchCount,
      for (final entry in ChatStateStore.shared.debugSnapshot.entries)
        'chat_state_${entry.key}': entry.value,
      ...desktopWindowMetrics,
      'td_live_clients': TdClient.shared.liveClientCount,
      for (final entry in TdClient.shared.updateDispatchSnapshot.entries)
        'td_dispatch_${entry.key}': entry.value,
      for (final entry
          in DownloadCoordinator.shared.persistenceSnapshot.entries)
        'download_persistence_${entry.key}': entry.value,
      for (final entry in PlusRuntime.shared.reconciliationSnapshot.entries)
        'plus_reconciliation_${entry.key}': entry.value,
      'td_closing_clients': TdClient.shared.closingClientCount,
      'td_pending_requests': TdClient.shared.pendingRequestCount,
      'td_oldest_request_ms':
          TdClient.shared.oldestPendingRequestAge.inMilliseconds,
      'td_last_batch_count': TdClient.shared.lastReceiveBatchSize,
      'td_last_batch_age_ms':
          TdClient.shared.lastReceiveBatchAge.inMilliseconds,
      'td_file_paths': TdFileCenter.shared.cachedPathCount,
      'td_file_requests': TdFileCenter.shared.pendingPathCount,
      'td_file_streams': TdFileCenter.shared.progressStreamCount,
      'td_entities': TelegramEntityStore.shared.entryCount,
      'td_entity_requests': TelegramEntityStore.shared.inFlightCount,
      'sender_profiles': SenderProfileCache.shared.entryCount,
      'custom_emoji_cache': CustomEmojiCenter.shared.cachedStickerCount,
      'custom_emoji_pending': CustomEmojiCenter.shared.pendingStickerCount,
      'inline_emoji_admitted': InlineEmojiPlaybackCoordinator.totalAdmitted,
      'inline_emoji_admitted_sources':
          InlineEmojiPlaybackCoordinator.totalAdmittedSources,
      'inline_emoji_admitted_placements':
          InlineEmojiPlaybackCoordinator.totalAdmittedPlacements,
      'inline_emoji_static_fallbacks':
          InlineEmojiPlaybackCoordinator.totalStaticFallbacks,
      'inline_emoji_candidates': InlineEmojiPlaybackCoordinator.totalCandidates,
      'inline_emoji_thumbnail_entries':
          InlineEmojiThumbnailCache.shared.entryCount,
      'inline_emoji_thumbnail_bytes':
          InlineEmojiThumbnailCache.shared.decodedBytes,
      'forum_topic_chats': ForumTopicController.shared.cachedChatCount,
      'forum_topics': ForumTopicController.shared.cachedTopicCount,
      'forum_topic_senders': ForumTopicController.shared.cachedSenderCount,
      'macos_videotoolbox_enabled':
          MediaSessionCoordinator.macosVideoToolboxEnabled,
      ..._lastCallCounters,
    };
    _latestSnapshot = Map<String, Object>.unmodifiable(snapshot);
    if (kProfileMode && _resourceTrace && _lastThreadSampleAt == now) {
      // One bounded, content-free line per minute for device endurance runs.
      // These counters identify which owner failed to settle after an action.
      const keys = <String>{
        'rss_bytes',
        'process_memory_bytes',
        'process_memory_growth_5m_bytes',
        'memory_pressure_reason',
        'process_threads',
        'fvp_live_players',
        'fvp_pending_native_deletes',
        'media_pending_native_releases',
        'media_sessions',
        'media_preview_sessions',
        'media_background_sessions',
        'animation_reserved_frame_bytes',
        'animation_native_readback_bytes',
        'entity_snapshot_estimated_bytes',
        'navigation_mounted_branches',
        'group_call_textures',
        'resource_runtime_active',
        'td_live_clients',
        'td_closing_clients',
        'desktop_aux_windows',
        'desktop_aux_hidden_windows',
        'dart_tgs_decode_workers',
        'flutter_image_cache_bytes',
        'flutter_live_image_entries',
        'wallpaper_cache_bytes',
        'wallpaper_pattern_bytes',
      };
      final resourceTrace = <String, Object>{
        'ts_ms': now.millisecondsSinceEpoch,
        if (RefreshRateDisplay.lastReport.isNotEmpty)
          'refresh_rate': RefreshRateDisplay.lastReport,
        for (final entry in snapshot.entries)
          if (keys.contains(entry.key)) entry.key: entry.value,
      };
      resourceTrace.addAll(await ProcessMemoryUsage.readLedger());
      debugPrint('[Navo][Resource] ${jsonEncode(resourceTrace)}');
    }
    if (kProfileMode && const bool.fromEnvironment('NAVO_THERMAL_TRACE')) {
      final trace = <String, Object>{
        'timestamp_ms': DateTime.now().millisecondsSinceEpoch,
        for (final entry in snapshot.entries)
          if (entry.key.startsWith('work_') ||
              entry.key.startsWith('thermal_') ||
              entry.key.startsWith('wallpaper_') ||
              entry.key.startsWith('frame_') ||
              entry.key.startsWith('chat_scroll_') ||
              entry.key.startsWith('composer_') ||
              entry.key == 'rss_bytes' ||
              entry.key == 'main_isolate_lag_ms' ||
              entry.key == 'fvp_players')
            entry.key: entry.value,
      };
      debugPrint('[thermal] ${jsonEncode(trace)}');
    }

    if (lag >= _hangBreadcrumbThreshold) {
      await _recordHang(lag, snapshot, now);
    }
    final memoryKind = classifyMemorySample(
      rssBytes: memoryBytes,
      growthBytes: growth,
      threshold: memoryThreshold,
    );
    if (memoryKind != MemoryWatchdogKind.none) {
      await _recordMemoryThreshold(memoryKind, snapshot, now);
    }
  }

  void _clearChatScrollPeaks() {
    _chatScrollMaxGif = 0;
    _chatScrollMaxWebm = 0;
    _chatScrollMaxTgs = 0;
    _chatScrollMaxPendingDecodes = 0;
  }

  Future<void> _recordHang(
    Duration lag,
    Map<String, Object> snapshot,
    DateTime now,
  ) async {
    if (lag < _hangEventThreshold || !_canEmit(_lastHangEvent, now)) return;
    _lastHangEvent = now;
    await _captureThresholdEvent('main_isolate_hang', snapshot);
  }

  Future<void> _recordMemoryThreshold(
    MemoryWatchdogKind kind,
    Map<String, Object> snapshot,
    DateTime now,
  ) async {
    if (kind == MemoryWatchdogKind.growing) {
      if (!_canEmit(_lastMemoryGrowthEvent, now)) return;
      _lastMemoryGrowthEvent = now;
      MemoryBudgetController.shared.handleWatchdogPressure();
      await _captureThresholdEvent('memory_growth', snapshot);
    } else if (kind == MemoryWatchdogKind.high) {
      if (!_canEmit(_lastHighMemoryEvent, now)) return;
      _lastHighMemoryEvent = now;
      // Stable high footprint also needs relief; it may never cross a growth
      // threshold again. Only cold/reconstructible caches are trimmed.
      MemoryBudgetController.shared.handleWatchdogPressure(
        reason: 'process_memory_high',
      );
      await _captureThresholdEvent('memory_high', snapshot);
    }
  }

  Future<void> _captureThresholdEvent(
    String kind,
    Map<String, Object> snapshot,
  ) async {
    if (kDebugMode) {
      debugPrint('[Navo][Performance] $kind: ${jsonEncode(snapshot)}');
    }
  }

  bool _canEmit(DateTime? last, DateTime now) =>
      last == null || now.difference(last) >= _eventCooldown;

  static Map<String, Object> _sanitizeCallCounters(Map<String, dynamic> raw) {
    const allowed = <String>{
      'call_generation',
      'call_video_in_flight',
      'call_video_pending',
      'call_pending_bytes',
      'call_dropped_frames',
    };
    return <String, Object>{
      for (final entry in raw.entries)
        if (allowed.contains(entry.key) &&
            (entry.value is num || entry.value is bool))
          entry.key: entry.value as Object,
    };
  }

  @visibleForTesting
  static Map<String, Object> sanitizeCallCountersForTesting(
    Map<String, dynamic> raw,
  ) => _sanitizeCallCounters(raw);

  @visibleForTesting
  static MemoryWatchdogKind classifyMemorySample({
    required int rssBytes,
    required int growthBytes,
    required MemoryWatchdogThreshold threshold,
  }) {
    if (growthBytes >= threshold.growthBytes) {
      return MemoryWatchdogKind.growing;
    }
    if (rssBytes >= threshold.absoluteBytes) {
      return MemoryWatchdogKind.high;
    }
    return MemoryWatchdogKind.none;
  }

  @visibleForTesting
  static MemoryWatchdogThreshold thresholdsFor(TargetPlatform platform) =>
      switch (platform) {
        TargetPlatform.windows => const MemoryWatchdogThreshold(
          absoluteBytes: 1536 << 20,
          growthBytes: 512 << 20,
        ),
        TargetPlatform.macOS => const MemoryWatchdogThreshold(
          absoluteBytes: 768 << 20,
          growthBytes: 256 << 20,
        ),
        TargetPlatform.iOS => const MemoryWatchdogThreshold(
          absoluteBytes: 450 << 20,
          growthBytes: 128 << 20,
        ),
        TargetPlatform.android => const MemoryWatchdogThreshold(
          absoluteBytes: 512 << 20,
          growthBytes: 160 << 20,
        ),
        TargetPlatform.linux ||
        TargetPlatform.fuchsia => const MemoryWatchdogThreshold(
          absoluteBytes: 1024 << 20,
          growthBytes: 256 << 20,
        ),
      };
}

enum MemoryWatchdogKind { none, high, growing }

@immutable
class MemoryWatchdogThreshold {
  const MemoryWatchdogThreshold({
    required this.absoluteBytes,
    required this.growthBytes,
  });

  final int absoluteBytes;
  final int growthBytes;
}

class _ProcessMemorySample {
  const _ProcessMemorySample(this.at, this.bytes);

  final DateTime at;
  final int bytes;
}
