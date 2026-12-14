import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/visual_resource_admission.dart';
import '../media/animation_playback_scheduler.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import 'animated_emoji_interaction_controller.dart';
import 'animated_sticker_view.dart';
import 'video_sticker_view.dart';

/// A message-local click target and a pointer-transparent, transient effect.
/// It never opens a sticker pack or creates a media route.
class AnimatedEmojiInteraction extends StatefulWidget {
  const AnimatedEmojiInteraction({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.emoji,
    required this.active,
    required this.onReplay,
    required this.child,
    this.runtime,
  });

  final int chatId, messageId;
  final String emoji;
  final bool active;
  final ValueChanged<int> onReplay;
  final Widget child;
  final AnimatedEmojiInteractionRuntime? runtime;

  @override
  State<AnimatedEmojiInteraction> createState() =>
      _AnimatedEmojiInteractionState();
}

class _AnimatedEmojiInteractionState extends State<AnimatedEmojiInteraction> {
  final _link = LayerLink();
  final _anchor = GlobalKey();
  late final AnimatedEmojiInteractionController _controller;
  OverlayEntry? _overlay;
  int _lastReplay = 0, _shownEffect = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimatedEmojiInteractionController(
      runtime: widget.runtime ?? TdAnimatedEmojiInteractionRuntime(),
      chatId: widget.chatId,
      messageId: widget.messageId,
      emoji: widget.emoji,
    )..addListener(_changed);
    VisualResourceAdmission.shared.addListener(_updateActive);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateActive();
  }

  @override
  void didUpdateWidget(AnimatedEmojiInteraction oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateActive();
  }

  void _updateActive() {
    if (!mounted) return;
    _controller.setActive(
      widget.active &&
          TickerMode.valuesOf(context).enabled &&
          VisualResourceAdmission.shared.isOpen,
    );
  }

  void _changed() {
    if (!mounted) return;
    if (_controller.replayCycle != _lastReplay) {
      _lastReplay = _controller.replayCycle;
      widget.onReplay(_lastReplay);
    }
    if (_controller.effect == null) {
      _removeOverlay();
    } else if (_shownEffect != _controller.effectCycle) {
      _removeOverlay();
      _shownEffect = _controller.effectCycle;
      final overlay = Overlay.maybeOf(context);
      if (overlay == null) {
        _controller.finishEffect();
        return;
      }
      _overlay = OverlayEntry(builder: _buildEffect);
      overlay.insert(_overlay!);
    }
  }

  Widget _buildEffect(BuildContext overlayContext) {
    final sticker = _controller.effect;
    if (sticker == null || !_controller.canPlay) return const SizedBox.shrink();
    final file = TDParse.fileRef(sticker.obj('sticker'));
    if (file == null) return const SizedBox.shrink();
    final target = _anchor.currentContext?.findRenderObject();
    final overlayBox = Overlay.of(context).context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    final overlaySize = overlayBox is RenderBox
        ? overlayBox.size
        : MediaQuery.sizeOf(context);
    var clip = Offset.zero & overlaySize;
    if (viewport is RenderBox && overlayBox is RenderBox && viewport.attached) {
      clip =
          (viewport.localToGlobal(Offset.zero, ancestor: overlayBox) &
                  viewport.size)
              .intersect(clip);
    }
    final base = target is RenderBox ? target.size.longestSide : 120.0;
    final edge = math.min(math.min(480.0, base * 3), clip.size.shortestSide);
    if (edge <= 0) return const SizedBox.shrink();
    final effect = sticker.obj('format')?.type == 'stickerFormatTgs'
        ? AnimatedStickerView(
            file: file,
            loop: false,
            playbackCycle: _controller.effectCycle,
            releaseImmediately: true,
            physicalSize: 512,
            onReady: _controller.effectReady,
            onCompleted: _controller.finishEffect,
          )
        : VideoStickerView(
            key: ValueKey(_controller.effectCycle),
            file: file,
            playbackMode: AnimationPlaybackMode.oncePerVisibility,
            onReady: _controller.effectReady,
            onCompleted: _controller.finishEffect,
          );
    return Positioned.fromRect(
      rect: clip,
      child: IgnorePointer(
        child: ClipRect(
          child: Stack(
            children: [
              CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.center,
                followerAnchor: Alignment.center,
                child: SizedBox.square(dimension: edge, child: effect),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _removeOverlay() {
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    _shownEffect = 0;
  }

  @override
  void dispose() {
    VisualResourceAdmission.shared.removeListener(_updateActive);
    _controller.removeListener(_changed);
    _controller.dispose();
    _removeOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    key: _anchor,
    link: _link,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_controller.click()),
        child: widget.child,
      ),
    ),
  );
}
