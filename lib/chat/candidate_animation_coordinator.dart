import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../components/viewport_visibility.dart';

enum CandidateAnimationKind { gif, videoSticker }

int activeGifCandidatePreviewCount = 0;
int activeVideoStickerCandidatePreviewCount = 0;

/// Per-composer registration for native video-backed candidate animations.
/// Every visible candidate is active; process-wide resource pressure is
/// handled by AnimationPlaybackScheduler rather than a UI-facing quota.
class CandidateAnimationCoordinator extends ChangeNotifier {
  final Map<Object, _CandidateState> _candidates = <Object, _CandidateState>{};
  Set<Object> _active = const <Object>{};
  Map<Object, CandidateAnimationKind> _activeKinds =
      const <Object, CandidateAnimationKind>{};
  bool _scheduled = false;
  bool _enabled = true;
  bool _disposed = false;

  bool isActive(Object id) => _enabled && _active.contains(id);
  bool get enabled => _enabled;

  void update(
    Object id, {
    required CandidateAnimationKind kind,
    required bool visible,
    required double distanceToCenter,
  }) {
    if (!visible) {
      remove(id);
      return;
    }
    _candidates[id] = _CandidateState(
      kind: kind,
      distanceToCenter: distanceToCenter,
    );
    _scheduleRecompute();
  }

  void remove(Object id) {
    final removed = _candidates.remove(id) != null;
    if (removed || _active.contains(id)) _scheduleRecompute();
  }

  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) {
      if (_active.isNotEmpty) {
        _replaceActive(const <Object>{});
        notifyListeners();
      }
      return;
    }
    _scheduleRecompute();
  }

  void clear() {
    _candidates.clear();
    if (_active.isEmpty) return;
    _replaceActive(const <Object>{});
    notifyListeners();
  }

  void _scheduleRecompute() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      if (_disposed) return;
      _recompute();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _candidates.clear();
    _replaceActive(const <Object>{});
    super.dispose();
  }

  void _recompute() {
    if (!_enabled) {
      if (_active.isNotEmpty) {
        _replaceActive(const <Object>{});
        notifyListeners();
      }
      return;
    }
    final next = _candidates.keys.toSet();
    if (setEquals(next, _active)) return;
    _replaceActive(next);
    notifyListeners();
  }

  void _replaceActive(Set<Object> next) {
    for (final id in _active.difference(next)) {
      final kind = _activeKinds[id];
      if (kind == CandidateAnimationKind.gif &&
          activeGifCandidatePreviewCount > 0) {
        activeGifCandidatePreviewCount--;
      } else if (kind == CandidateAnimationKind.videoSticker &&
          activeVideoStickerCandidatePreviewCount > 0) {
        activeVideoStickerCandidatePreviewCount--;
      }
    }
    for (final id in next.difference(_active)) {
      final kind = _candidates[id]?.kind;
      if (kind == CandidateAnimationKind.gif) {
        activeGifCandidatePreviewCount++;
      } else if (kind == CandidateAnimationKind.videoSticker) {
        activeVideoStickerCandidatePreviewCount++;
      }
    }
    _active = next;
    _activeKinds = <Object, CandidateAnimationKind>{
      for (final id in next)
        if (_candidates[id] case final state?) id: state.kind,
    };
  }
}

class _CandidateState {
  const _CandidateState({required this.kind, required this.distanceToCenter});

  final CandidateAnimationKind kind;
  final double distanceToCenter;
}

/// Reports viewport visibility and center distance, then rebuilds only when
/// this candidate gains or loses a native-animation slot.
class CandidatePlaybackRegion extends StatefulWidget {
  const CandidatePlaybackRegion({
    super.key,
    required this.coordinator,
    required this.candidateId,
    required this.kind,
    required this.builder,
  });

  final CandidateAnimationCoordinator coordinator;
  final Object candidateId;
  final CandidateAnimationKind kind;
  final Widget Function(BuildContext context, bool active) builder;

  @override
  State<CandidatePlaybackRegion> createState() =>
      _CandidatePlaybackRegionState();
}

class _CandidatePlaybackRegionState extends State<CandidatePlaybackRegion> {
  ScrollPosition? _position;
  bool _visible = false;
  bool _measureScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachScrollPosition();
  }

  @override
  void didUpdateWidget(CandidatePlaybackRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator ||
        oldWidget.candidateId != widget.candidateId) {
      oldWidget.coordinator.remove(oldWidget.candidateId);
      _scheduleMeasure();
    }
  }

  void _attachScrollPosition() {
    final next = Scrollable.maybeOf(context)?.position;
    if (identical(next, _position)) return;
    _position?.removeListener(_scheduleMeasure);
    _position = next;
    _position?.addListener(_scheduleMeasure);
  }

  void _onVisibilityChanged(bool visible) {
    _visible = visible;
    if (!visible) {
      widget.coordinator.remove(widget.candidateId);
      return;
    }
    // ViewportVisibility already proved that the candidate intersects the
    // visible panel. Register immediately; measurement may refine distance
    // but can never revoke visibility merely because an overlay/nested
    // Scrollable does not expose a convenient RenderBox.
    widget.coordinator.update(
      widget.candidateId,
      kind: widget.kind,
      visible: true,
      distanceToCenter: double.infinity,
    );
    _scheduleMeasure();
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
      return;
    }
    final itemCenter = box.localToGlobal(box.size.center(Offset.zero)).dy;
    final viewportCenter = viewport
        .localToGlobal(viewport.size.center(Offset.zero))
        .dy;
    widget.coordinator.update(
      widget.candidateId,
      kind: widget.kind,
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
      // Candidate grids live inside a glass panel/overlay. Global bounds avoid
      // treating sliver cache children outside the visible panel as playable.
      useGlobalBounds: true,
      onVisibilityChanged: _onVisibilityChanged,
      builder: (context, visible) {
        return ListenableBuilder(
          listenable: widget.coordinator,
          builder: (context, _) => widget.builder(
            context,
            visible && widget.coordinator.isActive(widget.candidateId),
          ),
        );
      },
    );
  }
}
