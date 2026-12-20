import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/app_icons.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';

/// The recognizer only owns touch drags. A mouse can still select text, and
/// trackpad scroll events remain available to the transcript.
class SwipeReply extends StatefulWidget {
  const SwipeReply({
    super.key,
    required this.child,
    required this.onReply,
    this.color,
    this.preferChildDrag = false,
  });

  final Widget child;
  final VoidCallback? onReply;
  final Color? color;

  /// Waveforms and other sliders must get first refusal on a drag.
  final bool preferChildDrag;

  @override
  State<SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<SwipeReply>
    with SingleTickerProviderStateMixin {
  static const _threshold = 48.0;
  late final _offset = AnimationController.unbounded(vsync: this);
  bool _dragging = false;
  bool _signalled = false;

  @override
  void didUpdateWidget(SwipeReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onReply != null && widget.onReply == null) {
      _dragging = false;
      _offset.value = 0;
    }
  }

  void _update(DragUpdateDetails d) {
    final x = _offset.value + d.delta.dx;
    _offset.value = x < -72
        ? (-72 + (x + 72) * .34).clamp(-104.0, 0.0)
        : x.clamp(-72.0, 0.0);
    if (!_signalled && _offset.value < -_threshold) {
      _signalled = true;
      HapticFeedback.selectionClick();
    }
  }

  void _finish([DragEndDetails? d]) {
    if (!_dragging) return;
    _dragging = false;
    final reply =
        d != null &&
        (_offset.value < -_threshold || (d.primaryVelocity ?? 0) < -650);
    _offset.animateTo(
      0,
      duration: MotionLevel.of(context).time(95, 155, 210),
      curve: MotionLevel.of(context) == MotionLevel.rich
          ? Curves.easeOutBack
          : Curves.easeOutCubic,
    );
    if (reply) widget.onReply?.call();
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  Widget _recognizer([Widget? child]) => GestureDetector(
    supportedDevices: const {PointerDeviceKind.touch},
    onHorizontalDragStart: (_) {
      _offset.stop();
      _dragging = true;
      _signalled = false;
    },
    onHorizontalDragUpdate: _update,
    onHorizontalDragEnd: _finish,
    onHorizontalDragCancel: _finish,
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onReply != null;
    final content = Listener(
      onPointerCancel: (event) {
        if (event.kind == PointerDeviceKind.touch) _finish();
      },
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) {
          final progress = (-_offset.value / _threshold).clamp(0.0, 1.0);
          final color = widget.color ?? context.colors.action;
          return Stack(
            alignment: Alignment.centerRight,
            children: [
              Transform.translate(
                offset: Offset(enabled ? _offset.value : 0, 0),
                child: child,
              ),
              // Register before SelectableText's horizontal touch recognizer.
              // A translucent, childless target keeps taps and mouse text
              // selection in the hit path. Vertical scroll still competes.
              if (enabled && !widget.preferChildDrag)
                Positioned.fill(child: _recognizer()),
              if (progress > 0 && enabled)
                Positioned(
                  right: 6,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: Opacity(
                        opacity: progress,
                        child: Transform.scale(
                          scale: AppMotion.reduced(context)
                              ? 1
                              : .6 + .4 * progress,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: progress == 1
                                  ? color
                                  : context.colors.background,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: AppIcon(
                                HeroAppIcons.reply,
                                size: 18,
                                color: progress == 1
                                    ? readableForeground(color)
                                    : color,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
    return widget.preferChildDrag && enabled ? _recognizer(content) : content;
  }
}
