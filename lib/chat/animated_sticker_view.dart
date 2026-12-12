//
//  animated_sticker_view.dart
//
//  Renders a Telegram `.tgs` sticker — gzipped Lottie JSON. We resolve the file
//  via TDFileCenter, gunzip it (the `archive` package), and play it with the
//  `lottie` package. Port of the Swift `AnimatedStickerView` + `Gzip` (which
//  used the Compression framework + lottie-ios).
//
//  Playback goes through [LottieDrawable] so incomplete-keyframe stickers can
//  fail inside paint()'s try/catch and fall back to [fallback] for that
//  instance only — without pre-probing / blacklisting playable stickers.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../app/thermal_work_metrics.dart';
import '../app/visual_activity.dart';
import '../app/visual_resource_admission.dart';
import '../components/photo_avatar.dart'; // TDImage
import '../media/animation_playback_scheduler.dart';
import '../media/shared_animation.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import 'custom_emoji_frame_cache.dart';
import 'inline_emoji_warmup_queue.dart';
import 'shared_tgs_repository.dart';
import 'tgs_composition_repository.dart';

final Set<_AnimatedStickerViewState> _mountedStickerStates =
    <_AnimatedStickerViewState>{};

/// Drops pure-Dart TGS compositions after memory pressure/backgrounding.
void clearDartTgsCachesForMemoryPressure() {
  SharedTgsRepository.shared.clearAll();
  TgsCompositionRepository.shared.clearAll();
  CustomEmojiFrameCache.shared.clearAll();
  AnimationFrameClock.shared.releaseAll();
}

void releaseMountedAnimatedStickerResources() {
  for (final state in List.of(_mountedStickerStates)) {
    state.releaseForSystemRecovery();
  }
}

void clearPendingAnimatedStickerLoads() {
  // There is intentionally no unbounded decoder wait queue. Rows that were
  // denied a lease keep their thumbnail and retry when a lease is released.
}

void restoreMountedAnimatedStickerResources() {
  for (final state in List.of(_mountedStickerStates)) {
    state.restoreAfterSystemRecovery();
  }
}

int get activeTgsAnimationCount =>
    SharedTgsRepository.shared.debugSnapshot['placements'] ?? 0;
int get queuedTgsAnimationCount =>
    TgsCompositionRepository.shared.debugSnapshot['pending'] ?? 0;
int get tgsCompositionCacheEntries =>
    TgsCompositionRepository.shared.debugSnapshot['entries'] ?? 0;

class AnimatedStickerView extends StatefulWidget {
  const AnimatedStickerView({
    super.key,
    required this.file,
    this.fallback,
    this.placeholder,
    this.onReady,
    this.onCompleted,
    this.playbackCycle,
    this.releaseImmediately = false,
    this.frameRate,
    this.active = true,
    this.loop = true,
    this.playbackMode,
    this.lazyLoad = false,
    this.playbackKind = AnimationPlaybackKind.tgs,
    this.physicalSize,
    this.gift = false,
    this.inlineEmoji = false,
  });
  final TdFileRef file;

  /// Static thumb when this instance cannot play the .tgs.
  final TdFileRef? fallback;

  /// Shown while a sticker without a downloadable thumbnail is loading.
  final Widget? placeholder;

  final VoidCallback? onReady;
  final VoidCallback? onCompleted;
  final int? playbackCycle;
  final bool releaseImmediately;

  /// Playback frame rate; null keeps the composition's own rate. Inline
  /// custom emoji pass a reduced rate — at text size the difference is
  /// invisible but the repaint cost is not.
  final FrameRate? frameRate;

  /// When false the animation is paused (controller stopped) but the loaded
  /// composition is kept, so scrolling back into view resumes instantly.
  final bool active;

  /// When false the animation plays once (from the first frame) and then
  /// stops at the final frame; rebuilds do not restart it.
  final bool loop;

  /// New unified mode. [loop] remains as a source-compatible fallback for
  /// callers that have not migrated yet.
  final AnimationPlaybackMode? playbackMode;

  /// When true and [active] is false, decoding is deferred until the widget
  /// becomes active (visibility-gated gift lists). Chat usages keep the
  /// default false so off-screen rows still preload for instant resume.
  final bool lazyLoad;

  /// TGS normally represents a regular sticker. Inline custom emoji use a
  /// separate controller budget because their compositions are shared and
  /// their glyphs are small; they must not compete with GIF/WebM slots.
  final AnimationPlaybackKind playbackKind;

  /// Desired physical edge used by custom-emoji admission/cache keys.
  final int? physicalSize;

  /// Marks collectible/star-gift TGS for diagnostics and playback policy.
  final bool gift;

  /// True for a glyph embedded in a message text run. These are small enough
  /// to use compact texture buckets and should never cold-start as a page-wide
  /// burst during transcript scrolling.
  final bool inlineEmoji;

  @override
  State<AnimatedStickerView> createState() => _AnimatedStickerViewState();
}

class _AnimatedStickerViewState extends State<AnimatedStickerView> {
  static int _nextPlaybackCycle = 0;
  static const _inactiveReleaseDelay = Duration(seconds: 2);

  SharedTgsLease? _lease;
  VoidCallback? _unsubscribeClock;
  InlineEmojiWarmupTicket? _warmupTicket;
  Timer? _inactiveReleaseTimer;
  final ValueNotifier<int> _paintRevision = ValueNotifier<int>(0);
  int _loadGeneration = 0;
  int? _loadingGeneration;
  int _playbackCycle = ++_nextPlaybackCycle;
  bool _failed = false;
  bool _readyNotified = false;
  bool _completedNotified = false;
  bool _postFrameLoadScheduled = false;
  late final SharedAnimationViewportTracker _viewportTracker =
      SharedAnimationViewportTracker(_updateDistance);
  double _distance = 0;
  bool _tickerEnabled = true;

  AnimationPlaybackMode get _mode =>
      widget.playbackMode ??
      (widget.loop
          ? AnimationPlaybackMode.loop
          : AnimationPlaybackMode.oncePerVisibility);

  SharedAnimationMode get _sharedMode => _mode.isStatic
      ? SharedAnimationMode.static
      : _mode.isLoop
      ? SharedAnimationMode.loop
      : SharedAnimationMode.oncePerVisibility;

  @override
  void initState() {
    super.initState();
    _mountedStickerStates.add(this);
    VisualResourceAdmission.shared.addListener(_onAdmissionChanged);
  }

  void _onAdmissionChanged() {
    if (!mounted) return;
    if (!VisualResourceAdmission.shared.isOpen) {
      releaseForSystemRecovery();
      return;
    }
    restoreAfterSystemRecovery();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewportTracker.attach(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _lease?.updateVisibility(
      visible: widget.active && _tickerEnabled,
      normalizedDistanceToCenter: _distance,
    );
    if (!_tickerEnabled) {
      _loadGeneration++;
      _stopClock();
      _inactiveReleaseTimer ??= Timer(_inactiveReleaseDelay, _releaseIfHidden);
      return;
    }
    _inactiveReleaseTimer?.cancel();
    _inactiveReleaseTimer = null;
    if (widget.active) _startClock();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant AnimatedStickerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.playbackCycle != widget.playbackCycle ||
        oldWidget.frameRate != widget.frameRate ||
        oldWidget.playbackMode != widget.playbackMode ||
        oldWidget.loop != widget.loop ||
        oldWidget.physicalSize != widget.physicalSize) {
      _reset();
      unawaited(_load());
      return;
    }
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      _inactiveReleaseTimer?.cancel();
      _inactiveReleaseTimer = null;
      if (_mode.isOneShot) {
        // A completed/warm timeline must not be reused on a new visibility
        // cycle, including after the user has explicitly replayed an emoji.
        _reset();
        unawaited(_load());
      } else if (_lease != null) {
        _lease!.updateVisibility(
          visible: _tickerEnabled,
          normalizedDistanceToCenter: _distance,
        );
        _startClock();
      } else {
        unawaited(_load());
      }
    } else {
      _stopClock();
      _lease?.updateVisibility(visible: false, normalizedDistanceToCenter: 1);
      _inactiveReleaseTimer ??= Timer(_inactiveReleaseDelay, _releaseIfHidden);
    }
  }

  bool _canAcquireVisualResource() {
    if (!widget.active || !VisualResourceAdmission.shared.isOpen) return false;
    if (!isVisualForegroundLifecycle(WidgetsBinding.instance.lifecycleState)) {
      return false;
    }
    if (!TickerMode.valuesOf(context).enabled) return false;
    final renderObject = context.findRenderObject();
    if (renderObject != null && renderObject.attached) return true;
    _schedulePostFrameLoad();
    return false;
  }

  void _schedulePostFrameLoad() {
    if (_postFrameLoadScheduled || !mounted) return;
    _postFrameLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameLoadScheduled = false;
      if (mounted && widget.active && _lease == null) unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (!_canAcquireVisualResource() ||
        _mode.isStatic ||
        _lease != null ||
        _loadingGeneration == _loadGeneration ||
        _warmupTicket != null) {
      return;
    }
    final generation = ++_loadGeneration;
    _loadingGeneration = generation;
    final slot = TdClient.shared.activeSlot;
    try {
      final path = await TdFileCenter.shared.visualPath(
        widget.file,
        accountSlot: slot,
      );
      if (!mounted ||
          generation != _loadGeneration ||
          slot != TdClient.shared.activeSlot ||
          !_canAcquireVisualResource())
        return;
      if (path == null) {
        setState(() => _failed = true);
        return;
      }
      if (widget.inlineEmoji && widget.lazyLoad) {
        _warmupTicket = InlineEmojiWarmupQueue.shared.enqueue(() async {
          _warmupTicket = null;
          if (!mounted ||
              generation != _loadGeneration ||
              slot != TdClient.shared.activeSlot ||
              !_canAcquireVisualResource())
            return;
          _loadingGeneration = generation;
          try {
            await _acquire(path, slot, generation);
          } finally {
            if (_loadingGeneration == generation) _loadingGeneration = null;
          }
        });
      } else {
        await _acquire(path, slot, generation);
      }
    } finally {
      if (_loadingGeneration == generation) _loadingGeneration = null;
    }
  }

  Future<void> _acquire(String path, int slot, int generation) async {
    bool stillNeeded() =>
        mounted &&
        generation == _loadGeneration &&
        slot == TdClient.shared.activeSlot &&
        widget.active &&
        _tickerEnabled &&
        VisualResourceAdmission.shared.isOpen &&
        isVisualForegroundLifecycle(WidgetsBinding.instance.lifecycleState);
    final requestedSize = widget.physicalSize ?? 512;
    final lease = await SharedTgsRepository.shared.acquire(
      key: SharedAnimationSourceKey(
        accountSlot: slot,
        fileId: widget.file.id,
        format: SharedAnimationFormat.tgs,
        physicalSizeBucket: sharedAnimationSizeBucket(requestedSize),
        mode: _sharedMode,
        playbackCycle: _mode.isOneShot ? _playbackCycle : 0,
      ),
      path: path,
      frameRate: widget.frameRate,
      loadPriority: () => stillNeeded() ? _distance : null,
    );
    if (!stillNeeded()) {
      lease?.release();
      return;
    }
    if (lease == null) {
      setState(() => _failed = true);
      return;
    }
    _lease = lease;
    lease.updateVisibility(
      visible: true,
      normalizedDistanceToCenter: _distance,
    );
    _startClock();
    setState(() => _failed = false);
    if (!_readyNotified) {
      _readyNotified = true;
      widget.onReady?.call();
    }
  }

  void _startClock() {
    if (_unsubscribeClock != null ||
        _lease == null ||
        !widget.active ||
        !_tickerEnabled ||
        (_mode.isOneShot && _completedNotified)) {
      return;
    }
    _unsubscribeClock = AnimationFrameClock.shared.subscribe((_) {
      if (!mounted || !widget.active) return;
      if (_lease?.needsRepaint ?? false) {
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsPaintNotifications);
        _paintRevision.value++;
      }
      if (_mode.isOneShot && (_lease?.completed ?? false)) {
        _stopClock();
        _completedNotified = true;
        widget.onCompleted?.call();
      }
    });
  }

  void _stopClock() {
    _unsubscribeClock?.call();
    _unsubscribeClock = null;
  }

  void _updateDistance(double value) {
    _distance = value;
    _lease?.updateVisibility(
      visible: widget.active && _tickerEnabled,
      normalizedDistanceToCenter: value,
    );
  }

  void _releaseIfHidden() {
    _inactiveReleaseTimer = null;
    if (!mounted || (widget.active && _tickerEnabled)) return;
    _releaseLease();
    if (mounted) setState(() {});
  }

  void _releaseLease() {
    _stopClock();
    if (widget.releaseImmediately) {
      _lease?.releaseImmediately();
    } else {
      _lease?.release();
    }
    _lease = null;
  }

  void _reset() {
    _loadGeneration++;
    _inactiveReleaseTimer?.cancel();
    _inactiveReleaseTimer = null;
    _warmupTicket?.cancel();
    _warmupTicket = null;
    _releaseLease();
    _failed = false;
    _readyNotified = false;
    _completedNotified = false;
    _playbackCycle = ++_nextPlaybackCycle;
  }

  void releaseForSystemRecovery() {
    _reset();
    if (mounted) setState(() {});
  }

  void restoreAfterSystemRecovery() {
    if (mounted && widget.active && _lease == null) _schedulePostFrameLoad();
  }

  @override
  void dispose() {
    _mountedStickerStates.remove(this);
    VisualResourceAdmission.shared.removeListener(_onAdmissionChanged);
    _loadGeneration++;
    _inactiveReleaseTimer?.cancel();
    _warmupTicket?.cancel();
    _viewportTracker.dispose();
    _releaseLease();
    _paintRevision.dispose();
    super.dispose();
  }

  Widget _fallback() {
    final thumb = widget.fallback;
    return thumb == null
        ? (widget.placeholder ?? const SizedBox.expand())
        : TDImage(
            photo: thumb,
            cornerRadius: 0,
            fit: BoxFit.contain,
            cacheWidth: widget.physicalSize,
            cacheHeight: widget.physicalSize,
            loadIntent: MediaImageLoadIntent.thumbnail,
          );
  }

  @override
  Widget build(BuildContext context) {
    final lease = _lease;
    if (_failed || lease == null) return _fallback();
    return RepaintBoundary(
      child: CustomPaint(
        painter: _SharedTgsPainter(lease: lease, repaint: _paintRevision),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _SharedTgsPainter extends CustomPainter {
  _SharedTgsPainter({required this.lease, required super.repaint});

  final SharedTgsLease lease;

  @override
  void paint(Canvas canvas, Size size) {
    lease.paint(canvas, Offset.zero & size);
  }

  @override
  bool shouldRepaint(covariant _SharedTgsPainter oldDelegate) =>
      !identical(oldDelegate.lease, lease);
}
