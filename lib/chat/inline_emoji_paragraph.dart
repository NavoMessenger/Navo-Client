import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../app/thermal_work_metrics.dart';
import '../app/visual_activity.dart';
import '../app/visual_resource_admission.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_animation.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import 'custom_emoji_frame_cache.dart';
import 'inline_emoji_playback_coordinator.dart';
import 'inline_emoji_thumbnail_cache.dart';
import 'inline_emoji_warmup_queue.dart';
import 'message_body_layout.dart';
import 'shared_tgs_repository.dart';

final Set<_InlineEmojiParagraphState> _mountedInlineEmojiParagraphs = {};

void releaseMountedInlineEmojiAnimations() {
  for (final state in List.of(_mountedInlineEmojiParagraphs)) {
    state.releaseForSystemRecovery();
  }
}

void restoreMountedInlineEmojiAnimations() {
  for (final state in List.of(_mountedInlineEmojiParagraphs)) {
    state.restoreAfterSystemRecovery();
  }
}

@immutable
class InlineEmojiPlaceholder extends StatelessWidget {
  const InlineEmojiPlaceholder({
    super.key,
    required this.customEmojiId,
    required this.size,
    required this.thumbnail,
    this.color,
  });

  final int customEmojiId;
  final double size;
  final TdFileRef? thumbnail;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size);
}

@immutable
class InlineEmojiPaintOccurrence {
  const InlineEmojiPaintOccurrence({
    required this.customEmojiId,
    required this.size,
    required this.thumbnail,
    this.fallbackText = '',
    this.fallbackStyle,
    this.animatedFile,
    this.sourceKey,
    this.admitted = false,
    this.color,
  });

  final int customEmojiId;
  final double size;
  final TdFileRef? thumbnail;
  final String fallbackText;
  final TextStyle? fallbackStyle;
  final TdFileRef? animatedFile;
  final InlineEmojiSourceKey? sourceKey;
  final bool admitted;
  final Color? color;

  @override
  bool operator ==(Object other) =>
      other is InlineEmojiPaintOccurrence &&
      customEmojiId == other.customEmojiId &&
      size == other.size &&
      thumbnail == other.thumbnail &&
      fallbackText == other.fallbackText &&
      fallbackStyle == other.fallbackStyle &&
      animatedFile == other.animatedFile &&
      sourceKey == other.sourceKey &&
      admitted == other.admitted &&
      color == other.color;

  @override
  int get hashCode => Object.hash(
    customEmojiId,
    size,
    thumbnail,
    fallbackText,
    fallbackStyle,
    animatedFile,
    sourceKey,
    admitted,
    color,
  );
}

/// One state and one render object per rich-text region. Emoji occurrences are
/// placeholder records, never mounted widget subtrees.
class InlineEmojiParagraph extends StatefulWidget {
  const InlineEmojiParagraph({
    super.key,
    required this.text,
    required this.occurrences,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.onOccurrenceLayout,
    this.onOpenCustomEmoji,
    this.fileCenter,
  });

  final TextSpan text;
  final List<InlineEmojiPaintOccurrence> occurrences;
  final int? maxLines;
  final TextOverflow overflow;
  final ValueChanged<List<Rect>>? onOccurrenceLayout;
  final ValueChanged<int>? onOpenCustomEmoji;
  final TdFileCenter? fileCenter;

  @override
  State<InlineEmojiParagraph> createState() => _InlineEmojiParagraphState();
}

class _InlineEmojiParagraphState extends State<InlineEmojiParagraph>
    with WidgetsBindingObserver {
  static int _nextVisibilityCycle = 1;

  final Map<int, ui.Image> _images = <int, ui.Image>{};
  final Map<int, InlineEmojiThumbnailLease> _thumbnailLeases = {};
  final Map<InlineEmojiSourceKey, _DartInlineEmojiAnimation> _animations = {};
  final ValueNotifier<int> _animationClockMs = ValueNotifier<int>(0);
  List<TextBox> _placeholderBoxes = const [];
  int _generation = 0;
  bool _animationSyncScheduled = false;
  final _pendingAnimations =
      <InlineEmojiSourceKey, _PendingInlineEmojiAnimation>{};
  VoidCallback? _unsubscribeClock;
  late final SharedAnimationViewportTracker _viewportTracker =
      SharedAnimationViewportTracker(_updateAnimationDistance);
  double _animationDistance = 0;
  int _visibilityCycle = _nextVisibilityCycle++;
  bool _hadAnimationDemand = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _mountedInlineEmojiParagraphs.add(this);
    WidgetsBinding.instance.addObserver(this);
    VisualResourceAdmission.shared.addListener(_onVisualAdmissionChanged);
    InlineEmojiThumbnailCache.shared.addListener(_onThumbnailBudgetChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncImages();
      }
    });
  }

  void _onVisualAdmissionChanged() {
    if (VisualResourceAdmission.shared.isOpen) {
      _retryMissingAnimations();
    } else {
      releaseForSystemRecovery();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isVisualForegroundLifecycle(state)) {
      _retryMissingAnimations();
    } else {
      _cancelPendingAnimations();
    }
  }

  void _retryMissingAnimations() {
    if (!mounted || !VisualResourceAdmission.shared.isOpen) return;
    if (widget.occurrences.any(
      (occurrence) =>
          occurrence.admitted &&
          occurrence.sourceKey != null &&
          occurrence.animatedFile != null &&
          !_animations.containsKey(occurrence.sourceKey),
    )) {
      _scheduleAnimationSync();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewportTracker.attach(context);
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_tickerEnabled != enabled) {
      _tickerEnabled = enabled;
      if (!enabled) _cancelPendingAnimations();
      for (final animation in _animations.values) {
        animation.updateVisibility(_animationDistance, visible: enabled);
      }
      _syncAnimationClock();
      if (enabled) _scheduleAnimationSync();
    }
  }

  void _onThumbnailBudgetChanged() {
    for (final lease in _thumbnailLeases.values) {
      lease.release();
    }
    _thumbnailLeases.clear();
    _images.clear();
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncImages();
      }
    });
  }

  @override
  void didUpdateWidget(covariant InlineEmojiParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.occurrences, widget.occurrences)) {
      _syncImages();
      _scheduleAnimationSync();
    }
  }

  void _syncImages() {
    final wanted = <int, _ThumbnailRequest>{};
    final dpr = MediaQuery.devicePixelRatioOf(context);
    for (final occurrence in widget.occurrences) {
      final thumbnail = occurrence.thumbnail;
      if (thumbnail != null) {
        final physicalSize = (occurrence.size * dpr)
            .ceil()
            .clamp(8, 128)
            .toInt();
        final candidate = _ThumbnailRequest(
          thumbnail,
          InlineEmojiThumbnailKey(
            accountSlot:
                occurrence.sourceKey?.accountSlot ?? TdClient.shared.activeSlot,
            fileId: thumbnail.id,
            physicalSizeBucket: physicalSize,
          ),
        );
        final previous = wanted[thumbnail.id];
        if (previous == null ||
            previous.key.physicalSizeBucket < physicalSize) {
          wanted[thumbnail.id] = candidate;
        }
      }
    }
    for (final id in _thumbnailLeases.keys.toList()) {
      final request = wanted[id];
      final lease = _thumbnailLeases[id];
      if (request == null || lease?.key != request.key) {
        _thumbnailLeases.remove(id)?.release();
        _images.remove(id);
      }
    }
    final generation = ++_generation;
    for (final entry in wanted.entries) {
      if (_thumbnailLeases.containsKey(entry.key)) continue;
      unawaited(_resolve(entry.value, generation));
    }
  }

  Future<void> _resolve(_ThumbnailRequest request, int generation) async {
    final lease = await InlineEmojiThumbnailCache.shared.acquire(
      key: request.key,
      file: request.file,
      configuration: createLocalImageConfiguration(context),
    );
    if (!mounted || generation != _generation) {
      lease?.release();
      return;
    }
    if (lease == null) return;
    _thumbnailLeases[request.file.id]?.release();
    _thumbnailLeases[request.file.id] = lease;
    _images[request.file.id] = lease.image;
    setState(() {});
  }

  void _onPlaceholderLayout(List<TextBox> boxes) {
    if (listEquals(_placeholderBoxes, boxes)) return;
    _placeholderBoxes = List.unmodifiable(boxes);
    widget.onOccurrenceLayout?.call(
      List<Rect>.unmodifiable(
        boxes.map(
          (box) => Rect.fromLTRB(box.left, box.top, box.right, box.bottom),
        ),
      ),
    );
    _scheduleAnimationSync();
  }

  void _scheduleAnimationSync() {
    if (_animationSyncScheduled) return;
    _animationSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animationSyncScheduled = false;
      if (mounted) _syncAnimations();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _canLoadAnimations =>
      mounted &&
      _tickerEnabled &&
      VisualResourceAdmission.shared.isOpen &&
      isVisualForegroundLifecycle(WidgetsBinding.instance.lifecycleState);

  void _syncAnimations() {
    if (!_canLoadAnimations) return;
    final wanted = <InlineEmojiSourceKey, TdFileRef>{};
    for (final occurrence in widget.occurrences) {
      final key = occurrence.sourceKey;
      final file = occurrence.animatedFile;
      if (occurrence.admitted && key != null && file != null) {
        wanted[key] = file;
      }
    }
    if (wanted.isNotEmpty && !_hadAnimationDemand) {
      _visibilityCycle = _nextVisibilityCycle++;
    }
    _hadAnimationDemand = wanted.isNotEmpty;
    for (final key in _pendingAnimations.keys.toList()) {
      if (!wanted.containsKey(key))
        _pendingAnimations.remove(key)?.ticket?.cancel();
    }
    var changed = false;
    for (final key in _animations.keys.toList()) {
      if (!wanted.containsKey(key)) {
        _animations.remove(key)?.release();
        changed = true;
      }
    }
    if (changed) {
      _syncAnimationClock();
      setState(() {});
    }
    for (final entry in wanted.entries) {
      final key = entry.key;
      if (_animations.containsKey(key) || _pendingAnimations.containsKey(key))
        continue;
      final pending = _PendingInlineEmojiAnimation();
      _pendingAnimations[key] = pending;
      unawaited(_loadAnimation(key, entry.value, pending));
    }
  }

  bool _isCurrent(
    InlineEmojiSourceKey key,
    _PendingInlineEmojiAnimation pending,
  ) =>
      _canLoadAnimations &&
      identical(_pendingAnimations[key], pending) &&
      widget.occurrences.any((item) => item.admitted && item.sourceKey == key);

  void _finishLoad(
    InlineEmojiSourceKey key,
    _PendingInlineEmojiAnimation pending,
  ) {
    if (identical(_pendingAnimations[key], pending))
      _pendingAnimations.remove(key);
  }

  void _cancelPendingAnimations() {
    for (final pending in _pendingAnimations.values) {
      pending.ticket?.cancel();
    }
    _pendingAnimations.clear();
  }

  Future<void> _loadAnimation(
    InlineEmojiSourceKey key,
    TdFileRef file,
    _PendingInlineEmojiAnimation pending,
  ) async {
    final path = await (widget.fileCenter ?? TdFileCenter.shared).visualPath(
      file,
      accountSlot: key.accountSlot,
    );
    if (path == null || !_isCurrent(key, pending)) {
      _finishLoad(key, pending);
      return;
    }
    if (key.format == InlineEmojiSourceFormat.tgs) {
      pending.ticket = InlineEmojiWarmupQueue.shared.enqueue(
        () => _acquireAnimation(key, path, pending),
      );
    } else {
      await _acquireAnimation(key, path, pending);
    }
  }

  Future<void> _acquireAnimation(
    InlineEmojiSourceKey key,
    String path,
    _PendingInlineEmojiAnimation pending,
  ) async {
    try {
      if (!_isCurrent(key, pending)) return;
      final sharedKey = SharedAnimationSourceKey(
        accountSlot: key.accountSlot,
        fileId: key.fileId,
        format: key.format == InlineEmojiSourceFormat.tgs
            ? SharedAnimationFormat.tgs
            : SharedAnimationFormat.webm,
        physicalSizeBucket: sharedAnimationSizeBucket(key.physicalSizeBucket),
        mode: key.loop
            ? SharedAnimationMode.loop
            : SharedAnimationMode.oncePerVisibility,
        playbackCycle: key.loop ? 0 : _visibilityCycle,
      );
      final _DartInlineEmojiAnimation? animation;
      if (key.format == InlineEmojiSourceFormat.tgs) {
        final lease = await SharedTgsRepository.shared.acquire(
          key: sharedKey,
          path: path,
          loadPriority: () =>
              _isCurrent(key, pending) ? _animationDistance : null,
        );
        animation = lease == null ? null : _DartInlineEmojiAnimation.tgs(lease);
      } else {
        final lease = await SharedVideoAnimationRepository.shared.acquire(
          key: sharedKey,
          path: path,
          owner: MediaSessionOwner.decorative,
        );
        animation = lease == null
            ? null
            : _DartInlineEmojiAnimation.video(lease);
      }
      if (animation == null) return;
      if (!_isCurrent(key, pending)) {
        animation.release();
        return;
      }
      animation.updateVisibility(_animationDistance);
      animation.videoLease?.addListener(_onVideoFrame);
      _animations[key] = animation;
      _syncAnimationClock();
      setState(() {});
    } finally {
      _finishLoad(key, pending);
    }
  }

  void _onVideoFrame() {
    if (mounted && _tickerEnabled) _animationClockMs.value++;
  }

  void _syncAnimationClock() {
    final tgs = _animations.values.where((value) => value.tgsLease != null);
    if (!_tickerEnabled || tgs.every((value) => value.completed)) {
      _unsubscribeClock?.call();
      _unsubscribeClock = null;
    } else {
      _unsubscribeClock ??= AnimationFrameClock.shared.subscribe((_) {
        if (_animations.values.any(
          (value) => value.tgsLease?.needsRepaint ?? false,
        )) {
          ThermalWorkMetrics.shared.add(
            ThermalWorkCounter.tgsPaintNotifications,
          );
          _animationClockMs.value++;
        }
        _syncAnimationClock();
      });
    }
  }

  void _releaseAnimations() {
    _unsubscribeClock?.call();
    _unsubscribeClock = null;
    for (final animation in _animations.values) {
      animation.release();
    }
    _animations.clear();
  }

  void _updateAnimationDistance(double value) {
    _animationDistance = value;
    for (final animation in _animations.values) {
      animation.updateVisibility(value, visible: _tickerEnabled);
    }
  }

  void releaseForSystemRecovery() {
    _cancelPendingAnimations();
    _releaseAnimations();
    if (mounted) setState(() {});
  }

  void restoreAfterSystemRecovery() {
    if (mounted) _scheduleAnimationSync();
  }

  @override
  void dispose() {
    _mountedInlineEmojiParagraphs.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    VisualResourceAdmission.shared.removeListener(_onVisualAdmissionChanged);
    _generation++;
    _cancelPendingAnimations();
    for (final lease in _thumbnailLeases.values) {
      lease.release();
    }
    _thumbnailLeases.clear();
    InlineEmojiThumbnailCache.shared.removeListener(_onThumbnailBudgetChanged);
    _viewportTracker.dispose();
    _releaseAnimations();
    _animationClockMs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paragraph = _InlineEmojiParagraphRenderWidget(
      text: widget.text,
      occurrences: widget.occurrences,
      images: Map.unmodifiable(_images),
      animations: Map.unmodifiable(_animations),
      animationClockMs: _animationClockMs,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      onPlaceholderLayout: _onPlaceholderLayout,
      onOpenCustomEmoji: widget.onOpenCustomEmoji,
    );
    return paragraph;
  }
}

class _PendingInlineEmojiAnimation {
  InlineEmojiWarmupTicket? ticket;
}

class _DartInlineEmojiAnimation {
  _DartInlineEmojiAnimation.tgs(this.tgsLease) : videoLease = null;
  _DartInlineEmojiAnimation.video(this.videoLease) : tgsLease = null;

  final SharedTgsLease? tgsLease;
  final SharedVideoAnimationLease? videoLease;
  bool failed = false;
  bool get completed => tgsLease?.completed ?? videoLease?.completed ?? true;

  void updateVisibility(double distance, {bool visible = true}) {
    tgsLease?.updateVisibility(
      visible: visible,
      normalizedDistanceToCenter: distance,
    );
    videoLease?.updateVisibility(
      visible: visible,
      normalizedDistanceToCenter: distance,
    );
  }

  void release() {
    tgsLease?.release();
    videoLease?.release();
  }
}

class _ThumbnailRequest {
  const _ThumbnailRequest(this.file, this.key);

  final TdFileRef file;
  final InlineEmojiThumbnailKey key;
}

class _InlineEmojiParagraphRenderWidget extends LeafRenderObjectWidget {
  const _InlineEmojiParagraphRenderWidget({
    required this.text,
    required this.occurrences,
    required this.images,
    required this.animations,
    required this.animationClockMs,
    required this.textDirection,
    required this.textScaler,
    required this.maxLines,
    required this.overflow,
    required this.onPlaceholderLayout,
    required this.onOpenCustomEmoji,
  });

  final TextSpan text;
  final List<InlineEmojiPaintOccurrence> occurrences;
  final Map<int, ui.Image> images;
  final Map<InlineEmojiSourceKey, _DartInlineEmojiAnimation> animations;
  final ValueListenable<int> animationClockMs;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int? maxLines;
  final TextOverflow overflow;
  final ValueChanged<List<TextBox>> onPlaceholderLayout;
  final ValueChanged<int>? onOpenCustomEmoji;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderInlineEmojiParagraph(
        text,
        occurrences,
        images,
        animations,
        animationClockMs,
        textDirection,
        textScaler,
        maxLines,
        overflow,
        onPlaceholderLayout,
        onOpenCustomEmoji,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderInlineEmojiParagraph renderObject,
  ) {
    renderObject
      ..text = text
      ..occurrences = occurrences
      ..images = images
      ..animations = animations
      ..animationClockMs = animationClockMs
      ..textDirection = textDirection
      ..textScaler = textScaler
      ..maxLines = maxLines
      ..overflow = overflow
      ..onPlaceholderLayout = onPlaceholderLayout
      ..onOpenCustomEmoji = onOpenCustomEmoji;
  }
}

class _RenderInlineEmojiParagraph extends RenderBox
    implements MessageLineGeometry {
  @override
  List<Rect> get messageLineRects =>
      _painter
          ?.computeLineMetrics()
          .map(
            (line) => Rect.fromLTWH(
              line.left,
              line.baseline - line.ascent,
              line.width,
              line.height,
            ),
          )
          .toList() ??
      const [];
  _RenderInlineEmojiParagraph(
    this._text,
    this._occurrences,
    this._images,
    this._animations,
    this._animationClockMs,
    this._textDirection,
    this._textScaler,
    this._maxLines,
    this._overflow,
    this._onPlaceholderLayout,
    this._onOpenCustomEmoji,
  );

  TextSpan _text;
  List<InlineEmojiPaintOccurrence> _occurrences;
  Map<int, ui.Image> _images;
  Map<InlineEmojiSourceKey, _DartInlineEmojiAnimation> _animations;
  ValueListenable<int> _animationClockMs;
  TextDirection _textDirection;
  TextScaler _textScaler;
  int? _maxLines;
  TextOverflow _overflow;
  ValueChanged<List<TextBox>> _onPlaceholderLayout;
  ValueChanged<int>? _onOpenCustomEmoji;
  late final TapGestureRecognizer _emojiTapRecognizer = TapGestureRecognizer()
    ..onTap = _handleEmojiTap;
  int? _pendingEmojiIndex;
  TextPainter? _painter;
  List<TextBox> _boxes = const [];

  set text(TextSpan value) {
    final change = _text.compareTo(value);
    _text = value;
    // TextPainter can reuse its line metrics for color and recognizer changes.
    if (change == RenderComparison.layout) {
      _invalidateLayout();
      return;
    }
    if (_painter != null) _painter!.text = value;
    if (change == RenderComparison.paint) markNeedsPaint();
    if (change != RenderComparison.identical) markNeedsSemanticsUpdate();
  }

  set occurrences(List<InlineEmojiPaintOccurrence> value) {
    if (listEquals(value, _occurrences)) return;
    final sameDimensions =
        value.length == _occurrences.length &&
        value.indexed.every(
          (entry) => entry.$2.size == _occurrences[entry.$1].size,
        );
    _occurrences = value;
    if (sameDimensions) {
      markNeedsPaint();
    } else {
      _invalidateLayout();
    }
  }

  set images(Map<int, ui.Image> value) {
    if (mapEquals(value, _images)) return;
    _images = value;
    markNeedsPaint();
  }

  set animations(Map<InlineEmojiSourceKey, _DartInlineEmojiAnimation> value) {
    if (mapEquals(value, _animations)) return;
    _animations = value;
    markNeedsPaint();
  }

  // Playback admission may change during scrolling. Keep the same layer
  // and repaint its contents when a frame or thumbnail changes.
  @override
  bool get isRepaintBoundary => true;

  set animationClockMs(ValueListenable<int> value) {
    if (identical(value, _animationClockMs)) return;
    if (attached) _animationClockMs.removeListener(_onAnimationTick);
    _animationClockMs = value;
    if (attached) _animationClockMs.addListener(_onAnimationTick);
    markNeedsPaint();
  }

  void _onAnimationTick() {
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animationClockMs.addListener(_onAnimationTick);
  }

  @override
  void detach() {
    _animationClockMs.removeListener(_onAnimationTick);
    super.detach();
  }

  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    _invalidateLayout();
  }

  set textScaler(TextScaler value) {
    if (value == _textScaler) return;
    _textScaler = value;
    _invalidateLayout();
  }

  set maxLines(int? value) {
    if (value == _maxLines) return;
    _maxLines = value;
    _invalidateLayout();
  }

  set overflow(TextOverflow value) {
    if (value == _overflow) return;
    _overflow = value;
    _invalidateLayout();
  }

  set onPlaceholderLayout(ValueChanged<List<TextBox>> value) {
    _onPlaceholderLayout = value;
  }

  set onOpenCustomEmoji(ValueChanged<int>? value) {
    _onOpenCustomEmoji = value;
  }

  void _invalidateLayout() {
    _painter?.dispose();
    _painter = null;
    markNeedsLayout();
  }

  TextPainter _createPainter() {
    final painter = TextPainter(
      text: _text,
      textDirection: _textDirection,
      textScaler: _textScaler,
      maxLines: _maxLines,
      ellipsis: _overflow == TextOverflow.ellipsis ? '\u2026' : null,
    );
    painter.setPlaceholderDimensions([
      for (final occurrence in _occurrences)
        PlaceholderDimensions(
          size: Size.square(occurrence.size),
          alignment: ui.PlaceholderAlignment.middle,
        ),
    ]);
    return painter;
  }

  @override
  void performLayout() {
    _painter ??= _createPainter();
    final maxWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : double.infinity;
    _painter!.layout(minWidth: constraints.minWidth, maxWidth: maxWidth);
    size = constraints.constrain(_painter!.size);
    _boxes = _painter!.inlinePlaceholderBoxes ?? const <TextBox>[];
    final snapshot = List<TextBox>.unmodifiable(_boxes);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) _onPlaceholderLayout(snapshot);
    });
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is! PointerDownEvent || _painter == null) return;
    for (var index = 0; index < _boxes.length; index++) {
      final box = _boxes[index];
      if (Rect.fromLTRB(
        box.left,
        box.top,
        box.right,
        box.bottom,
      ).contains(entry.localPosition)) {
        _pendingEmojiIndex = index;
        _emojiTapRecognizer.addPointer(event);
        return;
      }
    }
    final position = _painter!.getPositionForOffset(entry.localPosition);
    final span = _text.getSpanForPosition(position);
    if (span is TextSpan) span.recognizer?.addPointer(event);
  }

  void _handleEmojiTap() {
    final index = _pendingEmojiIndex;
    _pendingEmojiIndex = null;
    if (index == null || index >= _occurrences.length) return;
    _onOpenCustomEmoji?.call(_occurrences[index].customEmojiId);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final painter = _painter;
    if (painter == null) return;
    painter.paint(context.canvas, offset);
    if (_animations.values.any(
      (animation) =>
          animation.videoLease != null &&
          !animation.failed &&
          !animation.completed,
    )) {
      context.setWillChangeHint();
    }
    final count = _boxes.length < _occurrences.length
        ? _boxes.length
        : _occurrences.length;
    for (var index = 0; index < count; index++) {
      final occurrence = _occurrences[index];
      final thumbnail = occurrence.thumbnail;
      final image = thumbnail == null ? null : _images[thumbnail.id];
      final sourceKey = occurrence.sourceKey;
      final animation = occurrence.admitted && sourceKey != null
          ? _animations[sourceKey]
          : null;
      final box = _boxes[index];
      final destination = Rect.fromLTRB(
        box.left,
        box.top,
        box.right,
        box.bottom,
      ).shift(offset);
      if (animation != null &&
          !animation.failed &&
          _paintAnimation(context, destination, animation, occurrence.color)) {
        continue;
      }
      if (image == null) {
        final fallback = occurrence.fallbackText;
        if (fallback.isNotEmpty) {
          final fallbackPainter = TextPainter(
            text: TextSpan(
              text: fallback,
              style:
                  occurrence.fallbackStyle ??
                  TextStyle(fontSize: occurrence.size / 1.25),
            ),
            textDirection: _textDirection,
            textScaler: TextScaler.noScaling,
            maxLines: 1,
          )..layout(maxWidth: destination.width);
          fallbackPainter.paint(
            context.canvas,
            Offset(
              destination.left +
                  (destination.width - fallbackPainter.width) / 2,
              destination.top +
                  (destination.height - fallbackPainter.height) / 2,
            ),
          );
          fallbackPainter.dispose();
        }
      }
      if (image != null) {
        final source = Rect.fromLTWH(
          0,
          0,
          image.width.toDouble(),
          image.height.toDouble(),
        );
        final paint = Paint()..filterQuality = FilterQuality.low;
        if (occurrence.color != null) {
          paint.colorFilter = ColorFilter.mode(
            occurrence.color!,
            BlendMode.srcATop,
          );
        }
        context.canvas.drawImageRect(image, source, destination, paint);
      }
    }
  }

  bool _paintAnimation(
    PaintingContext context,
    Rect destination,
    _DartInlineEmojiAnimation animation,
    Color? tint,
  ) {
    final videoLease = animation.videoLease;
    if (videoLease != null) {
      final image = videoLease.image;
      if (image != null) {
        context.canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          destination,
          Paint()..filterQuality = FilterQuality.low,
        );
      }
      return image != null;
    }
    final lease = animation.tgsLease;
    if (lease == null) return false;
    final canvas = context.canvas;
    final saveCount = canvas.getSaveCount();
    try {
      if (!lease.paint(canvas, destination, tint: tint)) return false;
      CustomEmojiFrameCache.shared.recordDraw();
      return true;
    } catch (_) {
      animation.failed = true;
      while (canvas.getSaveCount() > saveCount) {
        canvas.restore();
      }
      return false;
    }
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..textDirection = _textDirection
      ..label = _text.toPlainText();
  }

  @override
  void dispose() {
    _emojiTapRecognizer.dispose();
    _painter?.dispose();
    super.dispose();
  }
}
