import '../tdlib/user_read_refresh.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// A footer that requests the next page when it approaches the visible area.
///
/// Unlike a [ScrollNotification] listener this also runs after layout, so a
/// first page that is shorter than the viewport keeps paging until the
/// viewport is filled or [hasMore] becomes false. [pageKey] must change after
/// a successful page (normally use the cursor or item count); this prevents a
/// repeated/empty server page from spinning forever.
class AutoPaginationTrigger extends StatefulWidget {
  const AutoPaginationTrigger({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.pageKey,
    required this.onLoadMore,
    this.scopeKey,
    this.failed = false,
    this.onRetry,
    this.threshold = 360,
    this.height = 52,
  });

  final bool hasMore;
  final bool loading;
  final bool failed;
  final Object? pageKey;

  /// Identifies the list/query owning [pageKey]. Change this when filters,
  /// tabs, accounts or other paging inputs reset to a new result set.
  final Object? scopeKey;
  final FutureOr<void> Function() onLoadMore;
  final VoidCallback? onRetry;
  final double threshold;
  final double height;

  @override
  State<AutoPaginationTrigger> createState() => _AutoPaginationTriggerState();
}

class _AutoPaginationTriggerState extends State<AutoPaginationTrigger>
    with WidgetsBindingObserver {
  final List<ScrollPosition> _positions = <ScrollPosition>[];
  bool _scheduled = false;
  bool _dispatching = false;
  Object? _lastDispatchedKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleCheck();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachPositions();
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant AutoPaginationTrigger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageKey != widget.pageKey ||
        oldWidget.scopeKey != widget.scopeKey) {
      _lastDispatchedKey = null;
    }
    _attachPositions();
    _scheduleCheck();
  }

  @override
  void didChangeMetrics() => _scheduleCheck();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleCheck();
  }

  void _attachPositions() {
    final next = <ScrollPosition>[];
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (!next.contains(position)) next.add(position);
      }
      return true;
    });
    for (final position in _positions) {
      if (!next.contains(position)) position.removeListener(_scheduleCheck);
    }
    for (final position in next) {
      if (!_positions.contains(position)) position.addListener(_scheduleCheck);
    }
    _positions
      ..clear()
      ..addAll(next);
  }

  void _scheduleCheck() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _check();
    });
  }

  void _check() {
    if (!mounted ||
        !widget.hasMore ||
        widget.loading ||
        widget.failed ||
        _dispatching ||
        _lastDispatchedKey == widget.pageKey ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    if (_positions.isEmpty) {
      final item = context.findRenderObject();
      if (item is! RenderBox || !item.attached || !item.hasSize) return;
      final bounds = item.localToGlobal(Offset.zero) & item.size;
      final window = Offset.zero & MediaQuery.sizeOf(context);
      if (bounds.top <= window.bottom + widget.threshold) _dispatch();
      return;
    }

    // The closest scrollable with actual overflow is the one that controls
    // whether this footer is near the end. This skips a shrink-wrapped inner
    // grid (zero extent) in favour of its scrolling parent, while a regular
    // ListView/NestedScrollView body uses its own extentAfter directly.
    for (final position in _positions) {
      if (!position.hasPixels || !position.hasContentDimensions) continue;
      if (position.maxScrollExtent <= position.minScrollExtent) continue;
      if (position.extentAfter <= widget.threshold) _dispatch();
      return;
    }
    // No ancestor can scroll: the first page underfills every viewport.
    _dispatch();
  }

  void _dispatch() {
    _dispatching = true;
    _lastDispatchedKey = widget.pageKey;
    Future<void>.sync(
      widget.onLoadMore,
    ).then<void>((_) {}, onError: (Object _, StackTrace _) {}).whenComplete(() {
      _dispatching = false;
      if (mounted) _scheduleCheck();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final position in _positions) {
      position.removeListener(_scheduleCheck);
    }
    _positions.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hasMore && !widget.loading && !widget.failed) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: widget.height,
      child: Center(
        child: widget.failed
            ? TextButton(
                onPressed: () =>
                    runUserReadRefresh(widget.onRetry ?? _dispatch),
                child: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
              )
            : widget.loading
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}
