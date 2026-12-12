import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../channels/forum_topic_controller.dart';
import '../chat/animated_sticker_view.dart';
import '../chat/custom_emoji.dart';
import '../chat/custom_emoji_frame_cache.dart';
import '../chat/inline_animation_view.dart';
import '../chat/inline_emoji_paragraph.dart';
import '../chat/inline_emoji_playback_coordinator.dart';
import '../chat/inline_emoji_thumbnail_cache.dart';
import '../chat/inline_emoji_warmup_queue.dart';
import '../chat/media_send_prepare.dart';
import '../chat/sender_profile_cache.dart';
import '../chat/shared_tgs_repository.dart';
import '../chat/tgs_composition_repository.dart';
import '../chat/tgs_decode_pool.dart';
import '../chat/video_sticker_view.dart';
import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_animation.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/snapshot_retention.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/wallpaper_gradient_codec.dart';
import 'independent_window_coordinator.dart';
import 'resource_runtime.dart';

@immutable
class MemoryPlatformBudget {
  const MemoryPlatformBudget({
    required this.foregroundImageBytes,
    required this.compactImageBytes,
    required this.foregroundImageEntries,
    required this.compactImageEntries,
  });

  final int foregroundImageBytes;
  final int compactImageBytes;
  final int foregroundImageEntries;
  final int compactImageEntries;
}

/// Owns the process-wide UI memory budget.
///
/// The app deliberately does not attempt to query physical RAM: desktop
/// sandboxing makes that unreliable. Instead it uses a generous foreground
/// budget and switches to a compact budget after the platform-appropriate
/// background grace period, or immediately when the engine reports pressure.
class MemoryBudgetController extends ChangeNotifier {
  MemoryBudgetController._();

  static final MemoryBudgetController shared = MemoryBudgetController._();

  static const int maxRetainedTabs = 3;
  static const int maxBufferedMessages = 400;
  static const Duration foregroundRestoreDelay = Duration(seconds: 60);
  static const int foregroundRestoreSamples = 3;

  bool _compact = false;
  bool _backgroundImageCompact = false;
  bool _severePressure = false;
  DateTime? _restoreEligibleAt;
  int _stableForegroundSamples = 0;
  String _lastPressureReason = 'none';
  bool get compact => _compact;
  bool get severePressure => _severePressure;
  String get lastPressureReason => _lastPressureReason;

  static MemoryPlatformBudget budgetFor(TargetPlatform platform) =>
      switch (platform) {
        TargetPlatform.windows => const MemoryPlatformBudget(
          foregroundImageBytes: 96 << 20,
          compactImageBytes: 40 << 20,
          foregroundImageEntries: 640,
          compactImageEntries: 240,
        ),
        TargetPlatform.macOS => const MemoryPlatformBudget(
          foregroundImageBytes: 64 << 20,
          compactImageBytes: 24 << 20,
          foregroundImageEntries: 420,
          compactImageEntries: 160,
        ),
        TargetPlatform.iOS => const MemoryPlatformBudget(
          foregroundImageBytes: 48 << 20,
          compactImageBytes: 20 << 20,
          foregroundImageEntries: 320,
          compactImageEntries: 128,
        ),
        TargetPlatform.android => const MemoryPlatformBudget(
          foregroundImageBytes: 48 << 20,
          compactImageBytes: 24 << 20,
          foregroundImageEntries: 320,
          compactImageEntries: 160,
        ),
        TargetPlatform.linux ||
        TargetPlatform.fuchsia => const MemoryPlatformBudget(
          foregroundImageBytes: 64 << 20,
          compactImageBytes: 32 << 20,
          foregroundImageEntries: 420,
          compactImageEntries: 240,
        ),
      };

  MemoryPlatformBudget get _platformBudget => budgetFor(defaultTargetPlatform);

  int get imageCacheBytes => (_compact || _backgroundImageCompact)
      ? _platformBudget.compactImageBytes
      : _platformBudget.foregroundImageBytes;

  int get imageCacheEntries => (_compact || _backgroundImageCompact)
      ? _platformBudget.compactImageEntries
      : _platformBudget.foregroundImageEntries;

  Map<String, int> get debugSnapshot => <String, int>{
    ...OutgoingMediaDiagnostics.debugSnapshot,
    'imageCacheEntries': PaintingBinding.instance.imageCache.currentSize,
    'imageCacheBytes': PaintingBinding.instance.imageCache.currentSizeBytes,
    'memoryCompact': _compact ? 1 : 0,
    'memorySeverePressure': _severePressure ? 1 : 0,
    'tgsEntries': TgsCompositionRepository.shared.debugSnapshot['entries'] ?? 0,
    'tgsLoads': TgsCompositionRepository.shared.debugSnapshot['loads'] ?? 0,
    'tgsFailures':
        TgsCompositionRepository.shared.debugSnapshot['failures'] ?? 0,
    'tgsDecodeWorkers': TgsDecodePool.shared.debugSnapshot['workers'] ?? 0,
    'tgsDecodePending': TgsDecodePool.shared.debugSnapshot['pending'] ?? 0,
    'tgsActive': activeTgsAnimationCount,
    'tgsQueued': queuedTgsAnimationCount,
    'videoStickerActive': activeVideoStickerDecoderCount,
    'videoStickerQueued': queuedVideoStickerDecoderCount,
    'inlineAnimationActive': activeInlineAnimationDecoderCount,
    'inlineAnimationQueued': queuedInlineAnimationDecoderCount,
    'inlineAnimationFallbacks': inlineAnimationStaticFallbackCount,
    'inlineAnimationStaleCallbacks': inlineAnimationStaleCallbackCount,
    'mediaSessions': MediaSessionCoordinator.shared.activeSessionCount,
    'mediaControllers': MediaSessionCoordinator.shared.managedControllerCount,
    'mediaNativeReleases':
        MediaSessionCoordinator.shared.pendingNativeReleaseCount,
    'filePathPending': TdFileCenter.shared.pendingPathCount,
    'customEmojiCached': CustomEmojiCenter.shared.cachedStickerCount,
    'customEmojiPending': CustomEmojiCenter.shared.pendingStickerCount,
    'animationGifActive': activeGifPlaybackCount,
    'animationVideoStickerActive': activeVideoStickerPlaybackCount,
    'animationTgsActive': activeTgsPlaybackCount,
    'tgsCompositionCacheEntries': tgsCompositionCacheEntries,
    'sharedTgsSources':
        SharedTgsRepository.shared.debugSnapshot['sources'] ?? 0,
    'sharedTgsPlacements':
        SharedTgsRepository.shared.debugSnapshot['placements'] ?? 0,
    'sharedTgsPictures':
        SharedTgsRepository.shared.debugSnapshot['pictures'] ?? 0,
    'sharedVideoSources':
        SharedVideoAnimationRepository.shared.debugSnapshot['sources'] ?? 0,
    'sharedVideoPlacements':
        SharedVideoAnimationRepository.shared.debugSnapshot['placements'] ?? 0,
    'sharedVideoTextures':
        SharedVideoAnimationRepository.shared.debugSnapshot['textures'] ?? 0,
    'sharedVideoFrameBuffers':
        SharedVideoAnimationRepository.shared.debugSnapshot['frameBuffers'] ??
        0,
    'sharedVideoWorkers':
        SharedVideoAnimationRepository.shared.debugSnapshot['workers'] ?? 0,
    'sharedVideoDecoderContexts':
        SharedVideoAnimationRepository
            .shared
            .debugSnapshot['decoderContexts'] ??
        0,
    'sharedVideoCodecThreadLimit':
        SharedVideoAnimationRepository
            .shared
            .debugSnapshot['codecThreadLimit'] ??
        0,
    'sharedVideoInFlight':
        SharedVideoAnimationRepository.shared.debugSnapshot['inFlight'] ?? 0,
    'sharedVideoQueuedSources':
        SharedVideoAnimationRepository.shared.debugSnapshot['queuedSources'] ??
        0,
    'sharedVideoMissedDeadlines':
        SharedVideoAnimationRepository
            .shared
            .debugSnapshot['missedDeadlines'] ??
        0,
    'sharedVideoEstimatedBytes':
        SharedVideoAnimationRepository
            .shared
            .debugSnapshot['estimatedTextureBytes'] ??
        0,
    'animationCustomEmojiTgsActive': activeCustomEmojiTgsPlaybackCount,
    'animationGifLimit': AnimationPlaybackScheduler.shared.limitFor(
      AnimationPlaybackKind.gif,
    ),
    'animationGifSoftLimit': AnimationPlaybackScheduler.shared.softLimitFor(
      AnimationPlaybackKind.gif,
    ),
    'animationVideoStickerLimit': AnimationPlaybackScheduler.shared.limitFor(
      AnimationPlaybackKind.videoSticker,
    ),
    'animationVideoStickerSoftLimit': AnimationPlaybackScheduler.shared
        .softLimitFor(AnimationPlaybackKind.videoSticker),
    'animationTgsLimit': AnimationPlaybackScheduler.shared.limitFor(
      AnimationPlaybackKind.tgs,
    ),
    'animationTgsSoftLimit': AnimationPlaybackScheduler.shared.softLimitFor(
      AnimationPlaybackKind.tgs,
    ),
    'animationCustomEmojiTgsLimit': AnimationPlaybackScheduler.shared.limitFor(
      AnimationPlaybackKind.customEmojiTgs,
    ),
    'animationFull':
        AnimationPlaybackScheduler.shared.debugSnapshot['fullActive'] ?? 0,
    'animationThrottled':
        AnimationPlaybackScheduler.shared.debugSnapshot['throttledActive'] ?? 0,
    'animationPaused':
        AnimationPlaybackScheduler.shared.debugSnapshot['pausedActive'] ?? 0,
    'customEmojiFrameOwners':
        CustomEmojiFrameCache.shared.debugSnapshot['owners'] ?? 0,
    'customEmojiFrameDraws':
        CustomEmojiFrameCache.shared.debugSnapshot['draws'] ?? 0,
    'customEmojiSharedDrawables':
        CustomEmojiFrameCache.shared.debugSnapshot['sharedDrawables'] ?? 0,
    'customEmojiClockListeners': AnimationFrameClock.shared.listenerCount,
    'customEmojiWarmupPending': InlineEmojiWarmupQueue.shared.pendingCount,
    'inlineEmojiAdmitted': InlineEmojiPlaybackCoordinator.totalAdmitted,
    'inlineEmojiAdmittedSources':
        InlineEmojiPlaybackCoordinator.totalAdmittedSources,
    'inlineEmojiAdmittedPlacements':
        InlineEmojiPlaybackCoordinator.totalAdmittedPlacements,
    'inlineEmojiStaticFallbacks':
        InlineEmojiPlaybackCoordinator.totalStaticFallbacks,
    'inlineEmojiCandidates': InlineEmojiPlaybackCoordinator.totalCandidates,
    'inlineEmojiThumbnailEntries': InlineEmojiThumbnailCache.shared.entryCount,
    'inlineEmojiThumbnailBytes': InlineEmojiThumbnailCache.shared.decodedBytes,
    'resourceRuntimeEntries':
        ResourceRuntime.shared.debugSnapshot['entries'] ?? 0,
    'resourceRuntimeActive':
        ResourceRuntime.shared.debugSnapshot['active'] ?? 0,
    'resourceRuntimeReleasing':
        ResourceRuntime.shared.debugSnapshot['releasing'] ?? 0,
    'animationGifRejected': AnimationPlaybackScheduler.shared.rejectedFor(
      AnimationPlaybackKind.gif,
    ),
    'animationVideoStickerRejected': AnimationPlaybackScheduler.shared
        .rejectedFor(AnimationPlaybackKind.videoSticker),
    'animationTgsRejected': AnimationPlaybackScheduler.shared.rejectedFor(
      AnimationPlaybackKind.tgs,
    ),
    for (final entry in AnimationResourceGovernor.shared.debugSnapshot.entries)
      'animationResource${entry.key}': entry.value,
  };

  void start() {
    // ResourceRecoveryCoordinator is the single lifecycle owner. Registering
    // this controller as a second observer used to clear the image cache once
    // here and then repeat the same work from the recovery coordinator.
    _applyImageCacheBudget(clear: false);
    AnimationResourceGovernor.shared.setLifecycle(
      foreground: true,
      compact: _compact,
      severePressure: _severePressure,
    );
  }

  /// Only an explicit engine memory-pressure event releases visual decoders.
  /// Backgrounding is routine and must not invalidate mounted video widgets.
  void didHaveMemoryPressure() {
    _recordPressure('system', severe: true);
    SharedVideoAnimationRepository.shared.clearAll();
    SharedTgsRepository.shared.clearAll();
    _setCompact(true, clear: true, releaseVisualMedia: true);
    unawaited(IndependentWindowCoordinator.instance.trimHiddenWindows());
  }

  /// Restore the foreground cache budget after interaction resumes. Decoded
  /// images remain bounded; this only allows the cache to warm again.
  void restoreForegroundBudget() {
    _backgroundImageCompact = false;
    _restoreEligibleAt = null;
    _stableForegroundSamples = 0;
    _severePressure = false;
    _lastPressureReason = 'none';
    TelegramEntityStore.shared.setRetentionMode(
      SnapshotRetentionMode.foreground,
    );
    _setCompact(false, clear: false);
  }

  /// Requests a cautious return to the foreground budget. Recovery happens
  /// only after a stable minute and three consecutive low-memory samples.
  void scheduleForegroundBudgetRestore({DateTime? now}) {
    if (!_compact) return;
    _restoreEligibleAt = (now ?? DateTime.now()).add(foregroundRestoreDelay);
    _stableForegroundSamples = 0;
  }

  /// Ordinary background cooldown restores image capacity immediately. Only
  /// real memory pressure retains the separate delayed compact-budget policy.
  void resumeForegroundActivity() {
    _backgroundImageCompact = false;
    _applyImageCacheBudget(clear: false);
    TelegramEntityStore.shared.setRetentionMode(
      _compact
          ? SnapshotRetentionMode.pressure
          : SnapshotRetentionMode.foreground,
    );
    // Memory-pressure cleanup has already released reconstructible resources.
    // Keeping `severePressure` latched after the app is visible again pauses
    // every shared animation family (TGS, GIF, WebM stickers and gifts) until
    // the much later image-cache RSS recovery completes. Desktop normally
    // never enters that mobile lock-screen path. Resume playback immediately;
    // `_compact` still keeps the image/decoder budget conservative.
    _severePressure = false;
    InlineEmojiPlaybackBudget.shared.setCompact(_compact);
    AnimationFrameClock.shared.setFrameRateLimit(_compact ? 15 : 30);
    AnimationResourceGovernor.shared.setLifecycle(
      foreground: true,
      compact: _compact,
      severePressure: _severePressure,
    );
    if (!_compact && _lastPressureReason == 'background_grace') {
      _lastPressureReason = 'none';
    }
  }

  void recordStableMemorySample({
    required int rssBytes,
    required int recoveryThresholdBytes,
    DateTime? now,
  }) {
    final eligibleAt = _restoreEligibleAt;
    if (!_compact || eligibleAt == null) return;
    if (rssBytes <= recoveryThresholdBytes) {
      _stableForegroundSamples++;
    } else {
      _stableForegroundSamples = 0;
    }
    if ((now ?? DateTime.now()).isBefore(eligibleAt) ||
        _stableForegroundSamples < foregroundRestoreSamples) {
      return;
    }
    restoreForegroundBudget();
  }

  /// The short warm phase retains mounted visual state on every platform.
  void enterBackground({bool preserveWarmVisuals = true}) {
    AnimationResourceGovernor.shared.setLifecycle(
      foreground: false,
      compact: true,
      severePressure: _severePressure,
    );
    if (preserveWarmVisuals) {
      // Ordinary lock/minimize transitions preserve mounted visual resources.
      // Foreground=false pauses their clocks and native playback without
      // forcing every visible GIF, sticker, emoji and gift to cold-start.
      _lastPressureReason = 'background_grace';
      _restoreEligibleAt = null;
      _stableForegroundSamples = 0;
      InlineEmojiPlaybackBudget.shared.setCompact(true);
      AnimationFrameClock.shared.setFrameRateLimit(15);
      unawaited(IndependentWindowCoordinator.instance.trimHiddenWindows());
      return;
    }
    // A routine mobile background transition is not a system memory-pressure
    // signal. Foreground=false already pauses every shared animation and the
    // cleanup below releases its reconstructible resources. Marking this as
    // severe kept the governor paused after iOS/Android resumed until the
    // minute-long RSS recovery window elapsed, so visible GIFs and stickers
    // stayed on their posters even though visual admission had reopened.
    _recordPressure('background', severe: false);
    _setCompact(true, clear: true);
    unawaited(ResourceRuntime.shared.releaseBelow(ResourcePriority.visible));
    PaintingBinding.instance.imageCache.clearLiveImages();
    releaseMountedAnimatedStickerResources();
    releaseMountedInlineEmojiAnimations();
    clearPendingAnimatedStickerLoads();
    InlineEmojiWarmupQueue.shared.clear();
    clearDartTgsCachesForMemoryPressure();
    SharedVideoAnimationRepository.shared.clearAll();
    unawaited(MediaSessionCoordinator.shared.releaseBackgroundChatSessions());
    unawaited(IndependentWindowCoordinator.instance.trimHiddenWindows());
  }

  /// A long hidden interval trims only reconstructible caches. Keep live image
  /// streams/current frames and active compositions so returning has a poster
  /// immediately; never close user video/audio, routes, drafts or transfers.
  void trimBackgroundCaches() {
    if (AnimationResourceGovernor.shared.foreground) return;
    _backgroundImageCompact = true;
    _applyImageCacheBudget(clear: false);
    InlineEmojiThumbnailCache.shared.clearInactive();
    SharedTgsRepository.shared.clearInactive();
    SharedTgsRepository.shared.clearPictureHistory();
    TgsCompositionRepository.shared.clearInactive();
    unawaited(TgsDecodePool.shared.trimIdleWorkers().catchError((Object _) {}));
    TelegramEntityStore.shared.trimForMemoryPressure(background: true);
    TdFileCenter.shared.trimForMemoryPressure();
    SenderProfileCache.shared.trimForMemoryPressure();
    CustomEmojiCenter.shared.trimForMemoryPressure();
    ForumTopicController.shared.trimForMemoryPressure();
    FreeformGradientCodec.clearForMemoryPressure();
  }

  /// Reclaims reconstructible visual state after a long background/sleep
  /// transition, while preserving audio and user-owned transfer operations.
  Future<void> recoverVisualResources({
    bool preserveWarmStaticImages = false,
  }) async {
    _recordPressure('background_reclaim', severe: !preserveWarmStaticImages);
    // On a normally minimized macOS window, retain the current decoded image
    // streams and let the smaller LRU budget evict only cold entries. System
    // sleep and real memory pressure continue through the aggressive path.
    _setCompact(true, clear: !preserveWarmStaticImages);
    await ResourceRuntime.shared.releaseBelow(ResourcePriority.visible);
    if (!preserveWarmStaticImages) {
      PaintingBinding.instance.imageCache.clearLiveImages();
    }
    releaseMountedAnimatedStickerResources();
    releaseMountedInlineEmojiAnimations();
    if (!preserveWarmStaticImages) {
      TdFileCenter.shared.trimForMemoryPressure();
      TelegramEntityStore.shared.trimForMemoryPressure(
        background: _backgroundImageCompact,
      );
      SenderProfileCache.shared.trimForMemoryPressure();
      CustomEmojiCenter.shared.trimForMemoryPressure();
      CustomEmojiCenter.shared.resetPendingForRecovery();
      ForumTopicController.shared.trimForMemoryPressure();
      FreeformGradientCodec.clearForMemoryPressure();
    }
    clearPendingAnimatedStickerLoads();
    InlineEmojiWarmupQueue.shared.clear();
    clearDartTgsCachesForMemoryPressure();
    SharedVideoAnimationRepository.shared.clearAll();
    await MediaSessionCoordinator.shared.releaseAllVisualSessions();
  }

  /// Privacy-safe watchdog response for excessive process memory. This only
  /// trims evictable Flutter image-cache entries; it never disposes a mounted
  /// route, active player or user-visible resource.
  void handleWatchdogPressure({String reason = 'process_memory_growth'}) {
    _recordPressure(reason, severe: false);
    _setCompact(true, clear: true);
    InlineEmojiThumbnailCache.shared.clearInactive();
    TdFileCenter.shared.trimForMemoryPressure();
    TelegramEntityStore.shared.trimForMemoryPressure(
      background: _backgroundImageCompact,
    );
    SenderProfileCache.shared.trimForMemoryPressure();
    CustomEmojiCenter.shared.trimForMemoryPressure();
    ForumTopicController.shared.trimForMemoryPressure();
    clearPendingAnimatedStickerLoads();
    InlineEmojiWarmupQueue.shared.clear();
    SharedTgsRepository.shared.clearInactive();
    SharedTgsRepository.shared.clearPictureHistory();
    TgsCompositionRepository.shared.clearInactive();
    unawaited(TgsDecodePool.shared.trimIdleWorkers().catchError((Object _) {}));
    scheduleForegroundBudgetRestore();
  }

  void _setCompact(
    bool value, {
    required bool clear,
    bool releaseVisualMedia = false,
  }) {
    InlineEmojiPlaybackBudget.shared.setCompact(value);
    AnimationFrameClock.shared.setFrameRateLimit(value ? 15 : 30);
    if (_compact == value && !clear) return;
    _compact = value;
    final governor = AnimationResourceGovernor.shared;
    AnimationResourceGovernor.shared.setLifecycle(
      // Cache compaction is orthogonal to lifecycle. In particular, mobile
      // background cleanup must not reopen the animation scheduler after
      // enterBackground() has just closed it. Foreground recovery is owned by
      // resumeForegroundActivity().
      foreground: governor.foreground,
      compact: value,
      severePressure: _severePressure,
    );
    _applyImageCacheBudget(clear: clear);
    if (clear) FreeformGradientCodec.clearForMemoryPressure();
    if (clear && releaseVisualMedia) {
      InlineEmojiThumbnailCache.shared.clearInactive();
      TdFileCenter.shared.trimForMemoryPressure();
      TelegramEntityStore.shared.trimForMemoryPressure(
        background: _backgroundImageCompact,
      );
      SenderProfileCache.shared.trimForMemoryPressure();
      CustomEmojiCenter.shared.trimForMemoryPressure();
      ForumTopicController.shared.trimForMemoryPressure();
      // Decoded video textures are substantially larger than image-cache
      // entries; release sessions only for an explicit pressure event.
      unawaited(MediaSessionCoordinator.shared.releaseInactiveVisualSessions());
    }
    notifyListeners();
  }

  void _recordPressure(String reason, {required bool severe}) {
    _lastPressureReason = reason;
    _severePressure = _severePressure || severe;
    _restoreEligibleAt = null;
    _stableForegroundSamples = 0;
  }

  void _applyImageCacheBudget({required bool clear}) {
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSize = imageCacheEntries;
    cache.maximumSizeBytes = imageCacheBytes;
    if (clear) cache.clear();
  }
}
