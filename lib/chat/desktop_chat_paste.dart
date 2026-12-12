import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desktop.dart';

/// One composer per conversation, independent of global media-viewer routing.
class DesktopChatPasteController {
  Future<void> Function(bool Function() isCurrent)? handler;
}

/// Receives paste even when focus is outside the conversation subtree.
class DesktopChatPasteShortcuts extends StatefulWidget {
  const DesktopChatPasteShortcuts({
    super.key,
    required this.controller,
    required this.canPaste,
    required this.child,
  });

  final DesktopChatPasteController controller;
  final bool Function() canPaste;
  final Widget child;

  @override
  State<DesktopChatPasteShortcuts> createState() =>
      _DesktopChatPasteShortcutsState();
}

class _DesktopChatPasteShortcutsState extends State<DesktopChatPasteShortcuts> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    super.dispose();
  }

  KeyEventResult _handleKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        (isMacDesktop
            ? !keyboard.isMetaPressed || keyboard.isControlPressed
            : !keyboard.isControlPressed || keyboard.isMetaPressed) ||
        isEditableTextFocused ||
        !widget.canPaste()) {
      return KeyEventResult.ignored;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null && ModalRoute.of(focusContext) is PopupRoute) {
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
