import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../components/viewport_visibility.dart';

/// Stable per-chat registration for native GIF/MPEG4 players.
///
/// Every genuinely visible GIF is marked active.  Resource pressure is owned
/// by the process-wide animation scheduler; this coordinator must not make a
/// visible message static merely because another row happened to be closer to
/// the viewport centre.
class ChatGifPlaybackCoordinator extends ChangeNotifier {
  final Map<Object, _ChatGifCandidate> _candidates =
      <Object, _ChatGifCandidate>{};
  Set<Object> _active = const <Object>{};
  bool _scheduled = false;
  bool _disposed = false;
  bool _suspended = false;

  bool isActive(Object id) => _active.contains(id);
  bool get suspended => _suspended;
  int get registeredCount => _candidates.length;
  int get activeCount => _active.length;

  /// Keeps viewport registrations while preventing decoder/frame activity.
  void setSuspended(bool value) {
    if (_disposed || _suspended == value) return;
    _suspended = value;
    if (value) {
      if (_active.isNotEmpty) {
        _active = const <Object>{};
        notifyListeners();
      } else {
        notifyListeners();
      }
      return;
    }
    _scheduleRecompute();
  }

  void update(
    Object id, {
    required int fileId,
    required bool visible,
    required double distanceToCenter,
  }) {
    if (!visible) {
      remove(id);
      return;
    }
    _candidates[id] = _ChatGifCandidate(
      fileId: fileId,
      distanceToCenter: distanceToCenter,
    );
    _scheduleRecompute();
  }

  void remove(Object id) {
    final changed = _candidates.remove(id) != null || _active.contains(id);
    if (changed) _scheduleRecompute();
  }

  void clear() {
    _candidates.clear();
    if (_active.isEmpty) return;
    _active = const <Object>{};
    notifyListeners();
  }

  void _scheduleRecompute() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) _recompute();
    });
  }

  void _recompute() {
    if (_suspended) {
      if (_active.isEmpty) return;
      _active = const <Object>{};
      notifyListeners();
      return;
    }
    final next = <Object>{
      for (final id in _active)
        if (_candidates.containsKey(id)) id,
    };
    next.addAll(_candidates.keys);
    if (setEquals(next, _active)) return;
    _active = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _candidates.clear();
    _active = const <Object>{};
    super.dispose();
  }
}

/// Uses GIF arbitration only for GIF messages while preserving the ordinary
/// visibility gate for every other animated message type.
class ChatMessagePlaybackRegion extends StatelessWidget {
  const ChatMessagePlaybackRegion({
    super.key,
    required this.coordinator,
    required this.candidateId,
    required this.fileId,
    required this.isGif,
    required this.builder,
  });

  final ChatGifPlaybackCoordinator coordinator;
  final Object candidateId;
  final int fileId;
  final bool isGif;
  final Widget Function(
    BuildContext context,
    bool animationsActive,
    bool gifAnimationsActive,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    if (!isGif) {
      return ViewportVisibility(
        builder: (context, visible) => ListenableBuilder(
          listenable: coordinator,
          builder: (context, _) {
            final active = visible && !coordinator.suspended;
            return builder(context, active, active);
          },
        ),
      );
    }
    return ChatGifPlaybackRegion(
      coordinator: coordinator,
      candidateId: candidateId,
      fileId: fileId,
      builder: (context, visible, active) =>
          builder(context, visible, visible && active),
    );
  }
}

class _ChatGifCandidate {
  const _ChatGifCandidate({
    required this.fileId,
    required this.distanceToCenter,
  });

  final int fileId;
  final double distanceToCenter;
}

/// Reports real viewport visibility and lets a per-chat coordinator choose a
/// stable subset of GIF rows. Non-selected rows remain thumbnail-only.
class ChatGifPlaybackRegion extends StatefulWidget {
  const ChatGifPlaybackRegion({
    super.key,
    required this.coordinator,
    required this.candidateId,
    required this.fileId,
    required this.builder,
  });

  final ChatGifPlaybackCoordinator coordinator;
  final Object candidateId;
  final int fileId;
  final Widget Function(BuildContext context, bool visible, bool active)
  builder;

  @override
  State<ChatGifPlaybackRegion> createState() => _ChatGifPlaybackRegionState();
}

class _ChatGifPlaybackRegionState extends State<ChatGifPlaybackRegion> {
  ScrollPosition? _position;
  bool _visible = false;
  bool _measureScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(ChatGifPlaybackRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator ||
        oldWidget.candidateId != widget.candidateId ||
        oldWidget.fileId != widget.fileId) {
      oldWidget.coordinator.remove(oldWidget.candidateId);
      _scheduleMeasure();
    }
  }

  void _attach() {
    final next = Scrollable.maybeOf(context)?.position;
    if (identical(next, _position)) return;
    _position?.removeListener(_scheduleMeasure);
    _position = next;
    _position?.addListener(_scheduleMeasure);
  }

  void _onVisibilityChanged(bool value) {
    _visible = value;
    if (!value) {
      widget.coordinator.remove(widget.candidateId);
    } else {
      // ViewportVisibility is authoritative. Geometry refines priority only;
      // nested/overlay scrollables must not turn a visible GIF back off when
      // their Scrollable context has no directly measurable RenderBox.
      widget.coordinator.update(
        widget.candidateId,
        fileId: widget.fileId,
        visible: true,
        distanceToCenter: double.infinity,
      );
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    if (!_visible || _measureScheduled || !mounted) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measure();
    });
  }

  void _measure() {
    if (!mounted || !_visible || !TickerMode.valuesOf(context).enabled) {
      widget.coordinator.remove(widget.candidateId);
      return;
    }
    final box = context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        viewport is! RenderBox ||
        !viewport.attached ||
        !viewport.hasSize) {
      // Keep the visible registration installed. Distance is optional and is
      // only a pressure-priority hint.
      return;
    }
    final itemCenter = box.localToGlobal(box.size.center(Offset.zero)).dy;
    final viewportCenter = viewport
        .localToGlobal(viewport.size.center(Offset.zero))
        .dy;
    widget.coordinator.update(
      widget.candidateId,
      fileId: widget.fileId,
      visible: true,
      distanceToCenter: (itemCenter - viewportCenter).abs(),
    );
  }

  @override
  void dispose() {
    _position?.removeListener(_scheduleMeasure);
    widget.coordinator.remove(widget.candidateId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ViewportVisibility(
      onVisibilityChanged: _onVisibilityChanged,
      builder: (context, visible) => ListenableBuilder(
        listenable: widget.coordinator,
        builder: (context, _) => widget.builder(
          context,
          visible,
          visible && widget.coordinator.isActive(widget.candidateId),
        ),
      ),
    );
  }
}
