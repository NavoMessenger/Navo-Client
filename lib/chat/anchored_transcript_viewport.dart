import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'conversation_session_controller.dart';

/// User scrolling remains fully enabled, but descendant render objects cannot
/// reposition the transcript through `showOnScreen`.
///
/// `SelectableText` calls `RenderEditable.showOnScreen` whenever its selection
/// extent changes. Letting that request reach the outer transcript makes a
/// desktop text drag scroll the whole conversation and then fight the stored
/// reading anchor. Explicit conversation jumps continue through this
/// viewport's controller/session command path.
class ChatTranscriptScrollPhysics extends ClampingScrollPhysics {
  const ChatTranscriptScrollPhysics({super.parent});

  @override
  ChatTranscriptScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return ChatTranscriptScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  bool get allowImplicitScrolling => false;
}

/// Pixel access lives only here. The two slivers grow away from a stable row
/// (or the tail sentinel); distant rows need no height estimate to be mounted.
class AnchoredTranscriptViewport extends StatefulWidget {
  const AnchoredTranscriptViewport({
    super.key,
    required this.session,
    required this.rowIds,
    required this.itemBuilder,
    required this.messageIds,
    this.padding = EdgeInsets.zero,
    this.contentInsets = EdgeInsets.zero,
    this.cacheExtent = 720,
    this.onScroll,
    this.onScrollActivityChanged,
    this.onExposure,
    this.scrollController,
  });
  final ConversationSessionController session;
  final List<Object> rowIds;
  final IndexedWidgetBuilder itemBuilder;
  final List<int> Function(int index) messageIds;
  final EdgeInsets padding;
  final EdgeInsets contentInsets;
  final double cacheExtent;
  final VoidCallback? onScroll;
  final ValueChanged<bool>? onScrollActivityChanged;
  final ValueChanged<ViewportExposure>? onExposure;
  final AnchoredTranscriptScrollController? scrollController;

  @override
  State<AnchoredTranscriptViewport> createState() =>
      AnchoredTranscriptViewportState();
}

class AnchoredTranscriptViewportState
    extends State<AnchoredTranscriptViewport> {
  final _center = GlobalKey();
  final _viewport = GlobalKey();
  final Map<Object, GlobalKey> _keys = {};
  Map<Object, int> _indices = {};
  late final AnchoredTranscriptScrollController controller;
  double get _bottomPadding =>
      widget.padding.bottom > widget.contentInsets.bottom
      ? widget.padding.bottom
      : widget.contentInsets.bottom;
  double _desiredTop(
    ConversationCommand command,
    double viewport,
    double rowHeight,
  ) {
    final top = widget.contentInsets.top;
    final available = (viewport - top - widget.contentInsets.bottom).clamp(
      0.0,
      viewport,
    );
    if (command.intent == ConversationIntent.message)
      return top + ((available - rowHeight) / 2).clamp(0.0, available);
    if (command.intent == ConversationIntent.restore) {
      // The saved offset belongs to the previous row height and chrome.
      // Keep it only while the row still intersects the reading area.
      if (command.offset + rowHeight <= top ||
          command.offset >= top + available) {
        return top;
      }
      return command.offset;
    }
    return widget.padding.top > top ? widget.padding.top : top;
  }

  double _landingPixels(
    ConversationCommand command,
    double viewport,
    double offset,
    double rowHeight,
  ) {
    final centered = offset - _desiredTop(command, viewport, rowHeight);
    if (command.intent != ConversationIntent.message || widget.rowIds.isEmpty) {
      return centered;
    }
    final last = widget.rowIds.last;
    final lastOffset = _rowOffset(last);
    if (lastOffset == null) return centered;
    final tail = lastOffset + _rowHeight(last) + _bottomPadding - viewport;
    // Fill the space below a near-tail target, as long as the target is still
    // readable above the composer. Earlier targets keep their centering.
    return tail < centered &&
            offset - tail + rowHeight <= viewport - _bottomPadding
        ? tail
        : centered;
  }

  Object? _pivot;
  ConversationScope? _scope;
  int _commandVersion = -1;
  ConversationAnchor? _readingAnchor;
  bool _publishing = false;
  bool _disposed = false;
  bool _originReset = false;
  bool _userScrolling = false;
  bool _sessionUserScrollActive = false;
  bool _pendingScrollAnchor = false;
  bool _manualScrolling = false;
  int _layoutCorrections = 0;
  int _landingAttempts = 0;
  int? _animationToken;
  int? _rebaseAnimationToken;
  double _rebaseAnimationOffset = 0;
  int _motionVersion = -1;
  bool _scrollActivityPublished = false;

  bool get _scrollActivity =>
      _userScrolling ||
      _manualScrolling ||
      _animationToken != null ||
      _rebaseAnimationToken != null;

  void _notifyScrollActivity() {
    final next = _scrollActivity;
    if (_scrollActivityPublished == next) return;
    _scrollActivityPublished = next;
    widget.onScrollActivityChanged?.call(next);
  }

  @override
  void initState() {
    super.initState();
    _indices = {
      for (var i = 0; i < widget.rowIds.length; i++) widget.rowIds[i]: i,
    };
    controller =
        widget.scrollController ?? AnchoredTranscriptScrollController();
    controller._target = _layoutTarget;
    controller.addListener(_scrolled);
    widget.session.addListener(_commandChanged);
    _selectCommand();
  }

  @override
  void didUpdateWidget(covariant AnchoredTranscriptViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    _indices = {
      for (var i = 0; i < widget.rowIds.length; i++) widget.rowIds[i]: i,
    };
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_commandChanged);
      widget.session.addListener(_commandChanged);
      _commandVersion = -1;
    }
    if (_pivot != null && !widget.rowIds.contains(_pivot)) {
      final oldIndex = oldWidget.rowIds.indexOf(_pivot!);
      final next = oldWidget.rowIds
          .skip(oldIndex < 0 ? 0 : oldIndex + 1)
          .where(widget.rowIds.contains);
      final previous = oldWidget.rowIds
          .take(oldIndex < 0 ? 0 : oldIndex)
          .toList()
          .reversed
          .where(widget.rowIds.contains);
      _pivot = next.isNotEmpty
          ? next.first
          : previous.isNotEmpty
          ? previous.first
          : null;
      _originReset = true;
    }
    if (_readingAnchor != null &&
        !widget.rowIds.contains(_readingAnchor!.rowId)) {
      final oldIndex = oldWidget.rowIds.indexOf(_readingAnchor!.rowId);
      final next = oldWidget.rowIds
          .skip(oldIndex < 0 ? 0 : oldIndex + 1)
          .where(widget.rowIds.contains);
      final previous = oldWidget.rowIds
          .take(oldIndex < 0 ? 0 : oldIndex)
          .toList()
          .reversed
          .where(widget.rowIds.contains);
      final id = next.isNotEmpty
          ? next.first
          : previous.isNotEmpty
          ? previous.first
          : null;
      _readingAnchor = id == null
          ? null
          : ConversationAnchor(id, _readingAnchor!.offset);
    }
    _keys.removeWhere((key, _) => !widget.rowIds.contains(key));
    _selectCommand();
    _publishAfterLayout();
  }

  void _commandChanged() {
    if (_disposed) return;
    setState(_selectCommand);
  }

  void _selectCommand() {
    if (_motionVersion != widget.session.version) {
      _motionVersion = widget.session.version;
      _landingAttempts = 0;
      _originReset = false;
      _manualScrolling = false;
      _rebaseAnimationToken = null;
      _rebaseAnimationOffset = 0;
      if (_animationToken != null && controller.hasClients)
        (controller.position as _AnchoredScrollPosition).goIdle();
      _animationToken = null;
      _notifyScrollActivity();
    }
    if (_scope != widget.session.scope) {
      _scope = widget.session.scope;
      _keys.clear();
      _readingAnchor = null;
      _pivot = null;
      _originReset = true;
      _commandVersion = -1;
    }
    final command = widget.session.command;
    if (command == null || !command.dataReady) return;
    if (!command.followsLatest && !widget.rowIds.contains(command.rowId))
      return;
    if (_commandVersion == command.version) return;
    _commandVersion = command.version;
    _pendingScrollAnchor = false;
    _animationToken = null;
    if (command.animate &&
        command.rowId != null &&
        !MediaQuery.disableAnimationsOf(context) &&
        controller.hasClients &&
        _rowOffset(command.rowId!) != null) {
      _animationToken = command.version;
      _notifyScrollActivity();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !widget.session.owns(command.version)) return;
        final position = controller.position;
        final offset = _rowOffset(command.rowId!);
        if (offset == null) {
          _animationToken = null;
          _notifyScrollActivity();
          _commandVersion = -1;
          setState(_selectCommand);
          return;
        }
        final target = _landingPixels(
          command,
          position.viewportDimension,
          offset,
          _rowHeight(command.rowId!),
        ).clamp(position.minScrollExtent, position.maxScrollExtent);
        unawaited(
          controller
              .animateTo(
                target,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
              )
              .then((_) {
                if (_disposed || _animationToken != command.version) return;
                _animationToken = null;
                _notifyScrollActivity();
                _publishAfterLayout();
              }),
        );
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    if (command.animate &&
        !command.followsLatest &&
        !MediaQuery.disableAnimationsOf(context)) {
      final previous = widget.session.exposure?.rows.firstOrNull?.rowId;
      final from = previous == null ? 0 : (_indices[previous] ?? 0);
      final to = _indices[command.rowId] ?? 0;
      _rebaseAnimationToken = command.version;
      _rebaseAnimationOffset = to >= from ? -48 : 48;
      _notifyScrollActivity();
    }
    _pivot = command.followsLatest ? null : command.rowId;
    _readingAnchor = command.followsLatest
        ? null
        : ConversationAnchor(command.rowId!, command.offset);
    _originReset = true;
    _layoutCorrections = 0;
    _publishAfterLayout();
  }

  RenderBox? _box(Object id) {
    final element = _keys[id]?.currentContext;
    if (element is! RenderObjectElement || !element.mounted) return null;
    // A sliver can deactivate a cached row during the current layout.
    final render = element.renderObject;
    return render is RenderBox && render.attached && render.hasSize
        ? render
        : null;
  }

  double? _rowOffset(Object id) {
    final box = _box(id);
    if (box is! _MeasuredTranscriptRow || !controller.hasClients) return null;
    RenderObject child = box;
    while (child.parent is RenderBox) {
      child = child.parent!;
    }
    final data = child.parentData;
    if (data is! SliverMultiBoxAdaptorParentData || data.layoutOffset == null)
      return null;
    final index = _indices[id] ?? -1;
    final split = _pivot == null
        ? widget.rowIds.length
        : widget.rowIds.indexOf(_pivot!);
    final origin = _pivot == null ? controller.position.viewportDimension : 0.0;
    return index < split
        ? origin -
              data.layoutOffset! -
              box.measuredHeight -
              (_pivot == null ? _bottomPadding : 0)
        : origin + data.layoutOffset!;
  }

  double _rowHeight(Object id) {
    final box = _box(id);
    return box is _MeasuredTranscriptRow ? box.measuredHeight : 0;
  }

  double? _layoutTarget(double min, double max, double pixels, double height) {
    // A collapsed desktop pane may regain width without a widget rebuild or
    // any change to vertical scroll metrics. Observe the actual layout pass.
    if (!_disposed && widget.session.phase == ConversationPhase.positioning) {
      _publishAfterLayout();
    }
    if (_disposed ||
        _userScrolling ||
        _pendingScrollAnchor ||
        _manualScrolling ||
        _animationToken != null ||
        _layoutCorrections >= 3)
      return null;
    if (_originReset) {
      _originReset = false;
      _layoutCorrections++;
      final origin = 0.0.clamp(min, max);
      if ((origin - pixels).abs() >= 0.5) return origin;
    }
    double? target;
    final session = widget.session;
    final command = session.command;
    if (command?.dataReady == false) return null;
    if (session.followingLatest) {
      target = max;
    } else if (session.phase == ConversationPhase.positioning &&
        command?.version == _commandVersion &&
        command?.rowId != null) {
      final id = command!.rowId!;
      final offset = _rowOffset(id);
      final box = _box(id);
      if (offset != null && box != null) {
        target =
            _landingPixels(command, height, offset, _rowHeight(id)) +
            _rebaseAnimationOffset;
      }
    } else if (_readingAnchor != null) {
      final offset = _rowOffset(_readingAnchor!.rowId);
      if (offset != null) target = offset - _readingAnchor!.offset;
    }
    if (target == null) return null;
    target = target.clamp(min, max);
    if ((target - pixels).abs() < 0.5) return null;
    _layoutCorrections++;
    return target;
  }

  void _scrolled() {
    if (_disposed) return;
    _publishAfterLayout();
    widget.onScroll?.call();
  }

  void _publishAfterLayout() {
    if (_publishing || _disposed) return;
    _publishing = true;
    final scope = widget.session.scope;
    final version = widget.session.version;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishing = false;
      _layoutCorrections = 0;
      if (_disposed || !mounted || !controller.hasClients) return;
      if (scope != widget.session.scope || !widget.session.owns(version)) {
        _publishAfterLayout();
        return;
      }
      final position = controller.position;
      if (!position.hasContentDimensions) return;
      final viewportBox = _viewport.currentContext?.findRenderObject();
      // Vertical scroll metrics alone cannot prove a drawable viewport: a
      // zero-width transcript still lays out rows and reports valid extents.
      if (viewportBox is! RenderBox ||
          !viewportBox.hasSize ||
          viewportBox.size.isEmpty) {
        return;
      }
      // Background tabs, suspended frames and collapsed split panes have no
      // layout budget. Only count attempts with a drawable reading area.
      if (position.viewportDimension <= widget.contentInsets.vertical) {
        return;
      }
      final command = widget.session.command;
      final targetId = command?.rowId;
      if (_pivot != null &&
          _animationToken == null &&
          widget.session.phase == ConversationPhase.positioning &&
          command?.intent == ConversationIntent.message &&
          targetId != null &&
          widget.rowIds.isNotEmpty) {
        final first = _rowOffset(widget.rowIds.first);
        final last = widget.rowIds.last;
        final lastOffset = _rowOffset(last);
        if (first != null &&
            lastOffset != null &&
            lastOffset + _rowHeight(last) + _bottomPadding - first <=
                position.viewportDimension - widget.contentInsets.top) {
          // A transcript shorter than the viewport cannot be bottom-aligned
          // by scrolling around a top-origin pivot. Use the existing tail
          // origin and still settle the command against its exact target row.
          setState(() {
            _pivot = null;
            _originReset = true;
            _rebaseAnimationOffset = 0;
          });
          _publishAfterLayout();
          return;
        }
      }
      final rows = <ConversationAnchor>[];
      final messages = <int>[];
      final visibleTop = widget.contentInsets.top;
      final visibleBottom =
          position.viewportDimension - widget.contentInsets.bottom;
      for (
        var i = 0;
        visibleTop < visibleBottom && i < widget.rowIds.length;
        i++
      ) {
        final id = widget.rowIds[i];
        final box = _box(id);
        final top = _rowOffset(id);
        if (box == null || box.size.isEmpty || top == null) continue;
        final y = top - position.pixels;
        if (y < visibleBottom && y + box.size.height > visibleTop) {
          rows.add(ConversationAnchor(id, y));
          messages.addAll(widget.messageIds(i));
        }
      }
      rows.sort((a, b) => a.offset.compareTo(b.offset));
      if (rows.isNotEmpty) {
        _readingAnchor = rows.first;
      }
      _pendingScrollAnchor = false;
      final exposure = ViewportExposure(
        version: version,
        rows: List.unmodifiable(rows),
        messageIds: List.unmodifiable(messages),
        atLatest: position.extentAfter <= 1,
        atOldest: position.extentBefore <= 1,
      );
      if (_rebaseAnimationToken != null &&
          (targetId == null || _rowOffset(targetId) == null)) {
        _rebaseAnimationToken = null;
        _rebaseAnimationOffset = 0;
        _notifyScrollActivity();
      }
      if (_rebaseAnimationToken != null &&
          command?.version == _rebaseAnimationToken &&
          command?.rowId != null &&
          _rowOffset(command!.rowId!) != null) {
        _rebaseAnimationToken = null;
        _rebaseAnimationOffset = 0;
        final target = _landingPixels(
          command,
          position.viewportDimension,
          _rowOffset(command.rowId!)!,
          _rowHeight(command.rowId!),
        ).clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((target - position.pixels).abs() > 0.5) {
          _animationToken = command.version;
          _notifyScrollActivity();
          unawaited(
            controller
                .animateTo(
                  target,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                )
                .then((_) {
                  if (_disposed || _animationToken != command.version) return;
                  _animationToken = null;
                  _notifyScrollActivity();
                  _publishAfterLayout();
                }),
          );
        } else {
          _notifyScrollActivity();
        }
      }
      final landed = command?.followsLatest == true
          ? exposure.atLatest
          : command != null &&
                rows.any((row) {
                  if (row.rowId != command.rowId || _animationToken != null) {
                    return false;
                  }
                  final target = _landingPixels(
                    command,
                    position.viewportDimension,
                    _rowOffset(row.rowId)!,
                    _rowHeight(row.rowId),
                  ).clamp(position.minScrollExtent, position.maxScrollExtent);
                  return (target - position.pixels).abs() <= 1;
                });
      if (!landed &&
          command != null &&
          command.dataReady &&
          widget.session.phase == ConversationPhase.positioning &&
          _animationToken == null &&
          _rebaseAnimationToken == null) {
        _recoverLanding(command, exposure);
        return;
      }
      widget.session.commitLayout(exposure, landed: landed);
      widget.onExposure?.call(exposure);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // Sliver dimensions can settle after applyContentDimensions, and a row
  // can be regrouped into an album between the request and the first frame.
  // Retry from measured geometry, never from a wall-clock timeout.
  void _recoverLanding(ConversationCommand command, ViewportExposure exposure) {
    final session = widget.session;
    final id = command.rowId;
    final messageId = command.messageId;
    if (_landingAttempts++ < 3) {
      if (messageId != null && !_indices.containsKey(id)) {
        final replacement = session.dataSource?.rowForMessage(messageId);
        if (replacement != null && replacement != id) {
          _commandVersion = -1;
          session.resolveTarget(command.version, replacement);
          return;
        }
      }
      final position = controller.position;
      final offset = id == null ? null : _rowOffset(id);
      if (command.followsLatest || offset != null) {
        final target = command.followsLatest
            ? position.maxScrollExtent
            : _landingPixels(
                command,
                position.viewportDimension,
                offset!,
                _rowHeight(id!),
              ).clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((target - position.pixels).abs() > 1) {
          controller.jumpTo(target);
        }
      } else if (id != null && _indices.containsKey(id)) {
        setState(() {
          _pivot = id;
          _commandVersion = command.version;
          _originReset = true;
        });
      }
      _publishAfterLayout();
      return;
    }
    // Restoring a topic or placing an unread marker is optional. Keep the
    // current readable rows if that marker disappeared. Exact jumps must
    // never be acknowledged for a different message.
    if (command.intent == ConversationIntent.restore ||
        command.intent == ConversationIntent.unread) {
      if (exposure.rows.isNotEmpty) {
        session.commitLayout(exposure, landed: true);
        widget.onExposure?.call(exposure);
      } else {
        unawaited(session.dispatch(ConversationIntent.latest));
      }
      return;
    }
    session.fail(command.version, ConversationFailure.layout);
  }

  /// Keyboard and drag-selection scrolling share this viewport executor.
  void scrollBy(double delta, {bool animated = false}) {
    if (!controller.hasClients || !widget.session.hasReadableContent) return;
    if (widget.session.command != null || widget.session.followingLatest)
      widget.session.userScrollStarted();
    _manualScrolling = true;
    _notifyScrollActivity();
    final token = widget.session.version;
    void finished() {
      _publishAfterLayout();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !widget.session.owns(token)) return;
        _manualScrolling = false;
        _notifyScrollActivity();
        widget.session.userScrollEnded(
          atLatest: controller.position.extentAfter <= 1,
        );
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    final position = controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (animated && !MediaQuery.disableAnimationsOf(context)) {
      controller
          .animateTo(
            target,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          )
          .then((_) {
            if (!_disposed && controller.hasClients) finished();
          });
    } else {
      controller.jumpTo(target);
      finished();
    }
  }

  Widget _row(int index) {
    final id = widget.rowIds[index];
    return _TranscriptRow(
      key: _keys.putIfAbsent(id, GlobalKey.new),
      child: widget.itemBuilder(context, index),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pivotIndex = _pivot == null
        ? widget.rowIds.length
        : widget.rowIds.indexOf(_pivot!);
    final split = pivotIndex < 0 ? widget.rowIds.length : pivotIndex;
    _publishAfterLayout();
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _publishAfterLayout();
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0) return false;
          if (notification is ScrollStartNotification) {
            _userScrolling = true;
            _notifyScrollActivity();
            if (notification.dragDetails != null) {
              _sessionUserScrollActive = true;
              widget.session.userScrollStarted();
            }
          } else if (notification is UserScrollNotification &&
              notification.direction != ScrollDirection.idle) {
            // Pointer wheel scrolling may have no dragDetails.
            if (!_userScrolling) {
              _userScrolling = true;
              _notifyScrollActivity();
            }
            if (!_sessionUserScrollActive) {
              _sessionUserScrollActive = true;
              // Wheel notifications can start and end before the next frame.
              // Keep the old reading anchor from correcting away that delta
              // until exposure measures the new position.
              _pendingScrollAnchor = true;
              widget.session.userScrollStarted();
            }
          } else if (notification is ScrollEndNotification) {
            if (_sessionUserScrollActive) {
              // The last scroll delta may land before exposure is published.
              // Do not restore an older anchor during that layout.
              _pendingScrollAnchor = true;
              _publishAfterLayout();
              widget.session.userScrollEnded(
                atLatest: notification.metrics.extentAfter <= 1,
              );
            }
            _sessionUserScrollActive = false;
            _userScrolling = false;
            _notifyScrollActivity();
          }
          return false;
        },
        child: CustomScrollView(
          key: _viewport,
          controller: controller,
          center: _center,
          semanticChildCount: widget.rowIds.length,
          anchor: _pivot == null ? 1 : 0,
          physics: const ChatTranscriptScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          scrollCacheExtent: ScrollCacheExtent.pixels(widget.cacheExtent),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.only(
                left: widget.padding.left,
                top: widget.contentInsets.top,
                right: widget.padding.right,
                bottom: _pivot == null ? _bottomPadding : 0,
              ),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => _row(split - i - 1),
                  childCount: split,
                  semanticIndexCallback: (_, i) => split - i - 1,
                  findChildIndexCallback: (key) {
                    final id = _keys.entries
                        .where((entry) => entry.value == key)
                        .firstOrNull
                        ?.key;
                    final index = id == null ? -1 : widget.rowIds.indexOf(id);
                    return index >= 0 && index < split
                        ? split - index - 1
                        : null;
                  },
                ),
              ),
            ),
            SliverPadding(
              key: _center,
              padding: EdgeInsets.only(
                left: widget.padding.left,
                right: widget.padding.right,
                bottom: _pivot == null ? 0 : _bottomPadding,
              ),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => _row(split + i),
                  childCount: widget.rowIds.length - split,
                  semanticIndexCallback: (_, i) => split + i,
                  findChildIndexCallback: (key) {
                    final id = _keys.entries
                        .where((entry) => entry.value == key)
                        .firstOrNull
                        ?.key;
                    final index = id == null ? -1 : widget.rowIds.indexOf(id);
                    return index >= split ? index - split : null;
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (_scrollActivityPublished) {
      _scrollActivityPublished = false;
      widget.onScrollActivityChanged?.call(false);
    }
    _disposed = true;
    widget.session.removeListener(_commandChanged);
    controller.removeListener(_scrolled);
    controller._target = null;
    if (widget.scrollController == null) controller.dispose();
    super.dispose();
  }
}

typedef _LayoutTarget =
    double? Function(double min, double max, double pixels, double height);

class AnchoredTranscriptScrollController extends ScrollController {
  AnchoredTranscriptScrollController() : super(keepScrollOffset: false);
  _LayoutTarget? _target;
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _AnchoredScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    target: (min, max, pixels, height) =>
        _target?.call(min, max, pixels, height),
  );
}

class _AnchoredScrollPosition extends ScrollPositionWithSingleContext {
  _AnchoredScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.target,
  });
  final _LayoutTarget target;
  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final next = target(
      minScrollExtent,
      maxScrollExtent,
      pixels,
      viewportDimension,
    );
    if (next != null && (next - pixels).abs() >= 0.5) {
      correctPixels(next);
      return false;
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class _TranscriptRow extends SingleChildRenderObjectWidget {
  const _TranscriptRow({super.key, required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasuredTranscriptRow();
}

class _MeasuredTranscriptRow extends RenderProxyBox {
  double measuredHeight = 0;
  @override
  void performLayout() {
    super.performLayout();
    measuredHeight = size.height;
  }
}
