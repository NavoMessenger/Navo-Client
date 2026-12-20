import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_chrome_layout.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';

/// A detail belongs to the current account/chat route, not to the whole
/// application. A narrow window can keep this detail mounted without creating
/// a second page, composer, or chat session.
enum ChatPanel { info, profile, search }

typedef ChatPanelBuilder = Widget Function(void Function([int?]) close);

class ChatWorkspace extends StatefulWidget {
  const ChatWorkspace({super.key, required this.child, this.protected = false});

  final bool protected;

  static bool dismiss(BuildContext context) {
    final state = context.findAncestorStateOfType<_ChatWorkspaceState>();
    if (state == null || state._panel == null) return false;
    state._close();
    return true;
  }

  final Widget child;

  /// Return null when the normal full-page router should handle this action.
  static Future<int?>? show(
    BuildContext context,
    ChatPanel panel,
    ChatPanelBuilder builder,
  ) {
    final state = context.findAncestorStateOfType<_ChatWorkspaceState>();
    if (state == null ||
        state.widget.protected ||
        (!state._wide && state._panel == null)) {
      return null;
    }
    return state._open(panel, builder);
  }

  @override
  State<ChatWorkspace> createState() => _ChatWorkspaceState();
}

class _ChatWorkspaceState extends State<ChatWorkspace> {
  static const _widthKey = 'chatInspectorWidth';
  static const _handleWidth = AppChromeLayout.inspectorHandle;
  ChatPanel? _panel;
  Widget? _content;
  Completer<int?>? _pending;
  LocalHistoryEntry? _history;
  double? _preferred;
  double? _beforeDrag;
  bool _dragging = false;

  void _cancelResize() {
    if (!_dragging) return;
    _dragging = false;
    setState(() => _preferred = _beforeDrag);
  }

  bool _wide = false;
  bool _detailActive = true;
  bool _closing = false;

  @override
  void didUpdateWidget(ChatWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.protected && _panel != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _panel != null && widget.protected) _close();
      });
    }
  }

  Future<int?> _open(ChatPanel panel, ChatPanelBuilder builder) {
    if (_panel == panel) {
      if (!_wide && !_detailActive) {
        setState(() => _detailActive = true);
      } else {
        _close();
      }
      return Future.value();
    }
    final route = ModalRoute.of(context)!;
    if (_history == null) {
      _history = LocalHistoryEntry(
        onRemove: () {
          _history = null;
          if (!_closing && mounted) _finish(null);
        },
      );
      route.addLocalHistoryEntry(_history!);
      if (_preferred == null) unawaited(_restore());
    }
    _pending?.complete();
    final result = Completer<int?>();
    setState(() {
      _detailActive = true;
      _panel = panel;
      _pending = result;
      _content = builder(([id]) {
        if (mounted && _pending == result) _close(id);
      });
    });
    return result.future;
  }

  Future<void> _restore() async {
    final width = (await SharedPreferences.getInstance()).getDouble(_widthKey);
    if (mounted && width != null && width.isFinite && _preferred == null) {
      setState(() => _preferred = width);
    }
  }

  Future<void> _save(double width) async {
    await (await SharedPreferences.getInstance()).setDouble(_widthKey, width);
  }

  void _close([int? id]) {
    _closing = true;
    _history?.remove();
    _closing = false;
    _finish(id);
  }

  void _finish(int? result) {
    _pending?.complete(result);
    setState(() {
      if (_dragging) _preferred = _beforeDrag;
      _dragging = false;
      _pending = null;
      _panel = null;
      _content = null;
    });
  }

  @override
  void dispose() {
    _closing = true;
    _history?.remove();
    _pending?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _layout);

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final media = MediaQuery.of(context);
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : media.size.width;
    final height = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : media.size.height;
    final extra = math.max(0.0, media.textScaler.scale(16) / 16 - 1);
    final minInfo = AppChromeLayout.inspectorWidth + 64 * extra;
    final maxInfo = math.min(
      520.0,
      width - _handleWidth - AppChromeLayout.detailMinWidth - 80 * extra,
    );
    _wide = AppChromeLayoutScope.canInspect(context) && maxInfo >= minInfo;
    final both = _wide && _panel != null && !widget.protected;
    final showDetail =
        _panel != null && !widget.protected && (_wide || _detailActive);
    final infoWidth = both
        ? (_preferred ?? width * .38).clamp(minInfo, maxInfo).toDouble()
        : width;
    final chatWidth = both ? width - infoWidth - _handleWidth : width;
    final direction = Directionality.of(context) == TextDirection.rtl ? -1 : 1;

    Widget pane(Widget child, double w, bool visible, bool detail) => Offstage(
      offstage: !visible,
      child: TickerMode(
        enabled: visible,
        child: ExcludeFocus(
          excluding: !visible,
          child: Listener(
            onPointerDown: (_) => _detailActive = detail,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (focused) {
                if (focused && mounted) _detailActive = detail;
              },
              child: MediaQuery(
                data: media.copyWith(size: Size(w, height)),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        PositionedDirectional(
          start: 0,
          width: chatWidth,
          top: 0,
          bottom: 0,
          child: pane(widget.child, chatWidth, both || !showDetail, false),
        ),
        if (!widget.protected && _content != null)
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            width: infoWidth,
            child: pane(
              MotionCue(
                key: ValueKey(_panel),
                initial: true,
                kind: MotionKind.pane,
                child: _content!,
              ),
              infoWidth,
              showDetail,
              true,
            ),
          ),
        if (both)
          PositionedDirectional(
            start: chatWidth,
            width: _handleWidth,
            top: 0,
            bottom: 0,
            child: Listener(
              onPointerCancel: (_) => _cancelResize(),
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) {
                    _dragging = true;
                    _beforeDrag = _preferred;
                  },
                  onHorizontalDragCancel: _cancelResize,
                  onHorizontalDragUpdate: (d) => setState(() {
                    _preferred =
                        ((_preferred ?? infoWidth).clamp(minInfo, maxInfo) -
                                d.delta.dx * direction)
                            .clamp(minInfo, maxInfo)
                            .toDouble();
                  }),
                  onHorizontalDragEnd: (_) {
                    if (!_dragging) return;
                    _dragging = false;
                    unawaited(_save(_preferred ?? infoWidth));
                  },
                  onDoubleTap: () {
                    setState(() => _preferred = AppChromeLayout.inspectorWidth);
                    unawaited(_save(_preferred!));
                  },
                  child: ColoredBox(
                    color: context.colors.background,
                    child: Center(
                      child: Container(
                        width: 3,
                        height: 38,
                        decoration: BoxDecoration(
                          color: context.colors.textTertiary,
                          borderRadius: BorderRadius.circular(3),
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
  }
}
