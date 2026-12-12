//
//  viewport_visibility.dart
//
//  Rebuilds a subtree with `visible = true` only while the subtree intersects
//  the enclosing scrollable viewport's visible bounds. Rows that are still
//  built inside a ListView's cache extent (but not actually on screen) are
//  reported as hidden, so chat animations (Lottie stickers, GIFs, webm
//  stickers) can be paused instead of burning CPU/decoders off-screen.
//

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../app/visual_activity.dart';

class ViewportVisibility extends StatefulWidget {
  const ViewportVisibility({
    super.key,
    required this.builder,
    this.onVisibilityChanged,
    this.useGlobalBounds = false,
  });

  final Widget Function(BuildContext context, bool visible) builder;
  final ValueChanged<bool>? onVisibilityChanged;

  /// Use the window bounds and listen to every ancestor scrollable. This is
  /// intended for shrink-wrapped grids nested in a page scroll view: their
  /// nearest, non-scrolling viewport considers every child visible even when
  /// the page has scrolled it off screen.
  final bool useGlobalBounds;

  @override
  State<ViewportVisibility> createState() => _ViewportVisibilityState();
}

class _ViewportVisibilityState extends State<ViewportVisibility>
    with WidgetsBindingObserver {
  ScrollPosition? _position;
  final List<ScrollPosition> _observedPositions = <ScrollPosition>[];
  // Children in a sliver cache are built before their first layout pass. Do
  // not treat that cache build as visible: animation widgets would otherwise
  // start decoding an entire page and only be paused on the next frame.
  bool _visible = false;
  final _work = VisualWorkLease();
  bool _updateScheduled = false;
  int _layoutRetry = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
    _scheduleUpdate();
  }

  @override
  void didUpdateWidget(ViewportVisibility oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Keep the last viewport result across a normal lock. Shared animation
    // clocks and decoder governors pause in the background; changing visible
    // to false here additionally releases every mounted resource and forces a
    // fragile cold start on unlock.
    if (isVisualForegroundLifecycle(state)) {
      _scheduleUpdate();
    }
  }

  void _scheduleUpdate() {
    if (_updateScheduled || !mounted) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      _update();
    });
    // A screen-on lifecycle callback is not guaranteed to have another frame
    // behind it. Request one so retained rows recalculate visibility and
    // re-register their animation candidates immediately after wake.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _retryAfterLayout() {
    if (!mounted || _layoutRetry >= 4) {
      return;
    }
    _layoutRetry++;
    _scheduleUpdate();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _attach() {
    if (widget.useGlobalBounds) {
      final next = <ScrollPosition>[];
      context.visitAncestorElements((element) {
        if (element is StatefulElement && element.state is ScrollableState) {
          final position = (element.state as ScrollableState).position;
          if (!next.contains(position)) next.add(position);
        }
        return true;
      });
      for (final position in _observedPositions) {
        if (!next.contains(position)) position.removeListener(_scheduleUpdate);
      }
      for (final position in next) {
        if (!_observedPositions.contains(position)) {
          position.addListener(_scheduleUpdate);
        }
      }
      _observedPositions
        ..clear()
        ..addAll(next);
      _position = next.isEmpty ? null : next.first;
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _position)) return;
    _position?.removeListener(_scheduleUpdate);
    _position = position;
    _position?.addListener(_scheduleUpdate);
  }

  @override
  void dispose() {
    _work.release();
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_scheduleUpdate);
    for (final position in _observedPositions) {
      position.removeListener(_scheduleUpdate);
    }
    _observedPositions.clear();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    // Tab navigators are kept alive in an IndexedStack but wrapped in
    // TickerMode. Treat an inactive tab as offscreen so its chat media is
    // released instead of remaining active merely because its own viewport is
    // still attached.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!isVisualForegroundLifecycle(lifecycle) ||
        !TickerMode.valuesOf(context).enabled ||
        (ModalRoute.of(context)?.offstage ?? false)) {
      _setVisible(false);
      return;
    }
    final box = context.findRenderObject();
    if (box == null || !box.attached || box is! RenderBox) {
      _setVisible(_position == null);
      _retryAfterLayout();
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) {
      _setVisible(_position == null && box.hasSize && !box.size.isEmpty);
      return;
    }
    // During a sliver diff (history trimming, prepend/append or route
    // disposal) the child can remain attached for one frame while its
    // viewport has already detached/reparented it.  In that short window
    // getOffsetToReveal() can dereference a missing scroll offset internally.
    // Treat the row as visible until the next stable frame instead of letting
    // a scheduler callback crash the application.
    if (viewport is! RenderBox || !viewport.attached) {
      _setVisible(false);
      return;
    }
    final viewportBox = viewport as RenderBox;
    if (!viewportBox.hasSize) {
      _setVisible(false);
      _retryAfterLayout();
      return;
    }
    if (!box.hasSize) {
      _setVisible(false);
      _retryAfterLayout();
      return;
    }
    if (widget.useGlobalBounds) {
      try {
        final origin = box.localToGlobal(Offset.zero);
        var visibleBounds = origin & box.size;
        final window = Offset.zero & MediaQuery.sizeOf(context);
        if (!visibleBounds.overlaps(window)) {
          _setVisible(false);
          return;
        }
        // A child built in a sliver cache can still lie inside the physical
        // window while being outside the picker's clipped scroll viewport.
        // Intersect every ancestor Scrollable, not just the screen bounds.
        for (final position in _observedPositions) {
          final render = position.context.notificationContext
              ?.findRenderObject();
          if (render is! RenderBox || !render.attached || !render.hasSize) {
            continue;
          }
          final viewportBounds =
              render.localToGlobal(Offset.zero) & render.size;
          if (!visibleBounds.overlaps(viewportBounds)) {
            _setVisible(false);
            return;
          }
          visibleBounds = visibleBounds.intersect(viewportBounds);
        }
        _setVisible(!visibleBounds.isEmpty && visibleBounds.overlaps(window));
      } on Object {
        _setVisible(false);
      }
      return;
    }
    final position = _position ?? Scrollable.maybeOf(context)?.position;
    if (position == null) {
      // A non-scrollable standalone animation is visible once its render box
      // has a stable size.
      _setVisible(true);
      return;
    }
    if (!position.hasPixels ||
        !position.hasContentDimensions ||
        !position.pixels.isFinite) {
      _setVisible(false);
      _retryAfterLayout();
      return;
    }
    _layoutRetry = 0;
    // Compare the laid-out paint bounds directly. This works for normal,
    // reverse and horizontal viewports. Deriving a coordinate from
    // getOffsetToReveal() is easy to invert twice for AxisDirection.up/left,
    // which made visible rows in the reverse chat transcript look offscreen.
    try {
      final itemBounds = box.localToGlobal(Offset.zero) & box.size;
      final viewportBounds =
          viewportBox.localToGlobal(Offset.zero) & viewportBox.size;
      _setVisible(
        !itemBounds.isEmpty &&
            !viewportBounds.isEmpty &&
            itemBounds.overlaps(viewportBounds),
      );
    } on Object {
      // The render tree may change between the attachment checks above and
      // this transform. A later scroll/layout notification will retry safely.
      _setVisible(false);
    }
  }

  void _setVisible(bool value) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _work.update(
      VisualActivityState(
        foreground: isVisualForegroundLifecycle(lifecycle),
        pageActive: TickerMode.valuesOf(context).enabled,
        inViewport: value,
        mounted: mounted,
        occluded: ModalRoute.of(context)?.offstage ?? false,
      ),
    );
    if (_work.active && ModalRoute.of(context)?.isCurrent == false) {
      _work.markVisibleBehindRoute();
    }
    value = _work.active;
    if (_visible == value) return;
    _visible = value;
    widget.onVisibilityChanged?.call(value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _visible);
}
