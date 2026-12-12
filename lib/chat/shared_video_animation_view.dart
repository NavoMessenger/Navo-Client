import 'dart:async';

import 'package:flutter/material.dart';

import '../app/visual_activity.dart';
import '../app/visual_resource_admission.dart';
import '../components/photo_avatar.dart';
import '../media/animation_playback_scheduler.dart';
import '../media/inline_animation_file.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_animation.dart';
import '../media/shared_animation_frame_image.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';

class SharedVideoAnimationView extends StatefulWidget {
  const SharedVideoAnimationView({
    super.key,
    required this.file,
    required this.format,
    required this.owner,
    this.fallback,
    this.fallbackWidget,
    this.allowUploadingLocalPath = false,
    this.allowChannelUploadSource = false,
    this.preferCompletedPath = false,
    this.active = true,
    this.mode = AnimationPlaybackMode.loop,
    this.fit = BoxFit.contain,
    this.cornerRadius = 0,
    this.textureBudget,
    this.onReady,
    this.onCompleted,
  });

  final TdFileRef file;
  final TdFileRef? fallback;
  final Widget? fallbackWidget;
  final bool allowUploadingLocalPath;
  final bool allowChannelUploadSource;
  final bool preferCompletedPath;
  final SharedAnimationFormat format;
  final MediaSessionOwner owner;
  final bool active;
  final AnimationPlaybackMode mode;
  final BoxFit fit;
  final double cornerRadius;
  final Size? textureBudget;
  final VoidCallback? onReady;
  final VoidCallback? onCompleted;

  @override
  State<SharedVideoAnimationView> createState() =>
      _SharedVideoAnimationViewState();
}

class _SharedVideoAnimationViewState extends State<SharedVideoAnimationView> {
  static int _nextPlaybackCycle = 1;

  SharedVideoAnimationLease? _lease;
  int _generation = 0;
  int? _loadingGeneration;
  int _playbackCycle = _nextPlaybackCycle++;
  bool _failed = false;
  bool _readyNotified = false;
  bool _completedNotified = false;
  bool _postFrameLoadScheduled = false;
  late final SharedAnimationViewportTracker _viewportTracker =
      SharedAnimationViewportTracker(_updateDistance);
  double _distance = 0;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    VisualResourceAdmission.shared.addListener(_onAdmissionChanged);
  }

  void _onAdmissionChanged() {
    if (!mounted) return;
    if (!VisualResourceAdmission.shared.isOpen) {
      _release();
      setState(() {});
      return;
    }
    if (widget.active && _lease == null) unawaited(_load());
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
      // Invalidate path/decoder acquisitions already awaiting completion.
      _release();
      return;
    }
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant SharedVideoAnimationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.file.localPath != widget.file.localPath ||
        oldWidget.file.localIsCompleted != widget.file.localIsCompleted ||
        oldWidget.file.localIsUploadSource != widget.file.localIsUploadSource ||
        oldWidget.file.localIsDownloadingActive !=
            widget.file.localIsDownloadingActive ||
        oldWidget.file.localDownloadedSize != widget.file.localDownloadedSize ||
        oldWidget.file.localDownloadedPrefixSize !=
            widget.file.localDownloadedPrefixSize ||
        oldWidget.file.remoteIsUploadCompleted !=
            widget.file.remoteIsUploadCompleted ||
        oldWidget.file.size != widget.file.size ||
        oldWidget.allowUploadingLocalPath != widget.allowUploadingLocalPath ||
        oldWidget.allowChannelUploadSource != widget.allowChannelUploadSource ||
        oldWidget.preferCompletedPath != widget.preferCompletedPath ||
        oldWidget.format != widget.format ||
        oldWidget.mode != widget.mode ||
        oldWidget.textureBudget != widget.textureBudget) {
      _playbackCycle = _nextPlaybackCycle++;
      _release();
      unawaited(_load());
      return;
    }
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      if (widget.mode.isOneShot) _playbackCycle = _nextPlaybackCycle++;
      unawaited(_load());
    } else {
      _lease?.updateVisibility(visible: false, normalizedDistanceToCenter: 1);
      _release();
    }
  }

  bool _canLoad() {
    if (!mounted ||
        !widget.active ||
        widget.mode.isStatic ||
        !VisualResourceAdmission.shared.isOpen ||
        !isVisualForegroundLifecycle(WidgetsBinding.instance.lifecycleState) ||
        !TickerMode.valuesOf(context).enabled) {
      return false;
    }
    final render = context.findRenderObject();
    final ready = render != null && render.attached;
    if (!ready) _schedulePostFrameLoad();
    return ready;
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
    if (!_canLoad() || _lease != null || _loadingGeneration == _generation)
      return;
    final generation = ++_generation;
    _loadingGeneration = generation;
    try {
      await _resolveAndAcquire(generation, TdClient.shared.activeSlot);
    } finally {
      if (_loadingGeneration == generation) _loadingGeneration = null;
    }
  }

  Future<void> _resolveAndAcquire(int generation, int accountSlot) async {
    final path = await resolveInlineAnimationFile(
      widget.file,
      allowUploadingLocalPath: widget.allowUploadingLocalPath,
      allowChannelUploadSource: widget.allowChannelUploadSource,
      preferCompletedPath: widget.preferCompletedPath,
      completedPath: (id) async =>
          TdFileCenter.shared.peekCompletedPath(id, accountSlot: accountSlot) ??
          await TdFileCenter.shared.existingLocalPath(
            id,
            accountSlot: accountSlot,
          ),
      downloadPath: (id) => TdFileCenter.shared.path(
        id,
        accountSlot: accountSlot,
        intent: MediaImageLoadIntent.visiblePreview,
      ),
    );
    if (!mounted ||
        generation != _generation ||
        accountSlot != TdClient.shared.activeSlot ||
        path == null) {
      if (mounted && generation == _generation && path == null) {
        setState(() => _failed = true);
      }
      return;
    }
    final requestedEdge = widget.textureBudget == null
        ? 512
        : widget.textureBudget!.longestSide.ceil();
    final lease = await SharedVideoAnimationRepository.shared.acquire(
      key: SharedAnimationSourceKey(
        accountSlot: accountSlot,
        fileId: widget.file.id,
        format: widget.format,
        physicalSizeBucket: sharedAnimationSizeBucket(requestedEdge),
        mode: widget.mode.isLoop
            ? SharedAnimationMode.loop
            : SharedAnimationMode.oncePerVisibility,
        playbackCycle: widget.mode.isOneShot ? _playbackCycle : 0,
      ),
      path: path,
      owner: widget.owner,
    );
    if (!mounted ||
        generation != _generation ||
        accountSlot != TdClient.shared.activeSlot ||
        !widget.active ||
        !_tickerEnabled) {
      lease?.release();
      return;
    }
    if (lease == null) {
      setState(() => _failed = true);
      return;
    }
    _lease = lease;
    lease
      ..addListener(_onFrame)
      ..updateVisibility(visible: true, normalizedDistanceToCenter: _distance);
    setState(() => _failed = false);
    if (lease.firstFrameReady && !_readyNotified) {
      _readyNotified = true;
      widget.onReady?.call();
    }
  }

  void _onFrame() {
    if (!mounted) return;
    final lease = _lease;
    if (lease?.firstFrameReady == true && !_readyNotified) {
      _readyNotified = true;
      widget.onReady?.call();
    }
    setState(() {});
    if (lease?.completed == true && !_completedNotified) {
      _completedNotified = true;
      widget.onCompleted?.call();
    }
  }

  void _updateDistance(double value) {
    _distance = value;
    _lease?.updateVisibility(
      visible: widget.active && _tickerEnabled,
      normalizedDistanceToCenter: value,
    );
  }

  void _release() {
    _completedNotified = false;
    _generation++;
    _readyNotified = false;
    final lease = _lease;
    _lease = null;
    lease?.removeListener(_onFrame);
    lease?.release();
  }

  @override
  void dispose() {
    VisualResourceAdmission.shared.removeListener(_onAdmissionChanged);
    _viewportTracker.dispose();
    _release();
    super.dispose();
  }

  Widget _fallback() {
    final fallback = widget.fallback;
    return fallback == null
        ? (widget.fallbackWidget ?? const SizedBox.expand())
        : TDImage(
            photo: fallback,
            loadIntent: MediaImageLoadIntent.thumbnail,
            cornerRadius: widget.cornerRadius,
            fit: widget.fit,
            cacheWidth: widget.textureBudget?.width.round(),
            cacheHeight: widget.textureBudget?.height.round(),
          );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.active && _tickerEnabled && _lease == null && !_failed) {
      _schedulePostFrameLoad();
    }
    final lease = _lease;
    final image = lease?.image;
    if (_failed || lease == null || image == null) {
      return _fallback();
    }
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.cornerRadius),
        child: SharedAnimationFrameImage(
          image: image,
          physicalSizeBucket: lease.key.physicalSizeBucket,
          rotationDegrees: lease.rotationDegrees,
          pixelAspectRatio: lease.pixelAspectRatio,
          fit: widget.fit,
        ),
      ),
    );
  }
}
