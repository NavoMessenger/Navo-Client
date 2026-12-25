import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desktop.dart';
import 'chat_search_view.dart';

/// One composer per conversation, independent of global media-viewer routing.
class DesktopChatPasteController {
  Future<void> Function(bool Function() isCurrent)? handler;
}

/// Dispatches desktop paste and find to the foreground conversation.
class DesktopChatPasteShortcuts extends StatefulWidget {
  const DesktopChatPasteShortcuts({
    super.key,
    required this.controller,
    required this.canPaste,
    required this.onFind,
    required this.child,
  });

  final DesktopChatPasteController controller;
  final bool Function() canPaste;
  final bool Function() onFind;
  final Widget child;

  @override
  State<DesktopChatPasteShortcuts> createState() =>
      _DesktopChatPasteShortcutsState();
}

class _DesktopChatPasteShortcutsState extends State<DesktopChatPasteShortcuts> {
  static const _findChannel = OptionalMethodChannel('navo/chat_find');
  static final _hosts = <_DesktopChatPasteShortcutsState>{};

  static Future<bool> _find(MethodCall call) async {
    if (call.method != 'find') return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && ModalRoute.of(focus) is PopupRoute) return false;
    final search = focus?.findAncestorStateOfType<ChatSearchViewState>();
    if (search != null) {
      search.focusQuery();
      return true;
    }
    for (final host in _hosts.toList().reversed) {
      if (host.mounted && host._tryFind(focus)) return true;
    }
    if (focus != null && !isEditableTextFocused) {
      Actions.maybeInvoke(focus, const OpenSearchIntent());
    }
    return false;
  }

  bool _tryFind(BuildContext? focus) {
    if (isEditableTextFocused &&
        focus?.findAncestorStateOfType<_DesktopChatPasteShortcutsState>() !=
            this) {
      return false;
    }
    return widget.onFind();
  }

  @override
  void initState() {
    super.initState();
    if (isMacDesktop) {
      if (_hosts.isEmpty) {
        _findChannel.setMethodCallHandler(_find);
        unawaited(_findChannel.invokeMethod<void>('enable', true));
      }
      _hosts.add(this);
    }
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    if (_hosts.remove(this) && _hosts.isEmpty) {
      unawaited(_findChannel.invokeMethod<void>('enable', false));
      _findChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  KeyEventResult _handleKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final find = event.logicalKey == LogicalKeyboardKey.keyF;
    if (!find && event.logicalKey != LogicalKeyboardKey.keyV)
      return KeyEventResult.ignored;
    if (keyboard.isMetaPressed == keyboard.isControlPressed)
      return KeyEventResult.ignored;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && ModalRoute.of(focus) is PopupRoute)
      return KeyEventResult.ignored;
    if (find)
      return _tryFind(focus) ? KeyEventResult.handled : KeyEventResult.ignored;
    if (isMacDesktop != keyboard.isMetaPressed ||
        isEditableTextFocused ||
        !widget.canPaste()) {
      return KeyEventResult.ignored;
    }
    final handler = widget.controller.handler;
    if (handler == null) return KeyEventResult.ignored;
    unawaited(
      handler(
        () =>
            mounted &&
            widget.controller.handler == handler &&
            widget.canPaste(),
      ),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
