//
//  composer_enter_handling.dart
//
//  Shared Enter / Shift+Enter / Cmd·Ctrl+Enter behavior for multiline message
//  composers, driven by ThemeController.enterToSend.
//

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'emoji_text_controller.dart';

class InsertComposerNewlineIntent extends Intent {
  const InsertComposerNewlineIntent();
}

class SendComposerIntent extends Intent {
  const SendComposerIntent();
}

TextInputAction composerTextInputAction(bool enterToSend) =>
    enterToSend ? TextInputAction.send : TextInputAction.newline;

/// Prefer this over [composerOnSubmitted] when Enter sends: providing
/// [TextField.onEditingComplete] skips EditableText's default `unfocus` on
/// [TextInputAction.send] (needed so macOS/Windows keep the caret after send).
VoidCallback? composerOnEditingComplete(
  bool enterToSend,
  VoidCallback onSend,
) => enterToSend ? onSend : null;

/// Inserts a newline at the current selection (or at the end if invalid).
void insertNewlineAtSelection(TextEditingController controller) {
  if (hasActiveComposition(controller)) return;
  final value = controller.value;
  final selection = value.selection;
  final start = selection.isValid ? selection.start : value.text.length;
  final end = selection.isValid ? selection.end : value.text.length;
  final newText = value.text.replaceRange(start, end, '\n');
  controller.value = TextEditingValue(
    text: newText,
    selection: TextSelection.collapsed(offset: start + 1),
  );
}

Map<ShortcutActivator, Intent> composerEnterShortcuts(bool enterToSend) {
  return {
    if (enterToSend) ...{
      const SingleActivator(LogicalKeyboardKey.enter, shift: true):
          const InsertComposerNewlineIntent(),
      const SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
          const InsertComposerNewlineIntent(),
    },
    if (!enterToSend) ...{
      if (Platform.isMacOS || Platform.isIOS) ...{
        const SingleActivator(
          LogicalKeyboardKey.enter,
          meta: true,
          includeRepeats: false,
        ): const SendComposerIntent(),
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          meta: true,
          includeRepeats: false,
        ): const SendComposerIntent(),
      },
      if (Platform.isWindows || Platform.isLinux || Platform.isAndroid) ...{
        const SingleActivator(
          LogicalKeyboardKey.enter,
          control: true,
          includeRepeats: false,
        ): const SendComposerIntent(),
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          control: true,
          includeRepeats: false,
        ): const SendComposerIntent(),
      },
    },
  };
}

Map<Type, Action<Intent>> composerEnterActions({
  required TextEditingController controller,
  required VoidCallback onSend,
}) {
  return {
    InsertComposerNewlineIntent: CallbackAction<InsertComposerNewlineIntent>(
      onInvoke: (_) {
        insertNewlineAtSelection(controller);
        return null;
      },
    ),
    SendComposerIntent: CallbackAction<SendComposerIntent>(
      onInvoke: (_) {
        if (hasActiveComposition(controller)) return null;
        onSend();
        return null;
      },
    ),
  };
}
