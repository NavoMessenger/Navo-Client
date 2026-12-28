import 'dart:convert';
import 'package:flutter/widgets.dart';
import '../../chat/emoji_text_controller.dart';

/// Only the local composer retains this object. Never serialize it into an AI
/// conversation, or store it in a global current-chat variable.
final class DraftReturn {
  DraftReturn(EmojiTextEditingController input, this.owner)
    : _prior = input.value,
      _priorSignature = _signature(input);

  final Object owner;
  final TextEditingValue _prior;
  final (int, String, String) _priorSignature;
  (int, String, String)? _written;
  bool _consumed = false;

  static (int, String, String) _signature(EmojiTextEditingController input) {
    final (text, entities) = input.toFormatted();
    return (input.editRevision, text, jsonEncode(entities));
  }

  bool append(
    EmojiTextEditingController input,
    Object? current,
    String answer,
  ) {
    if (_consumed ||
        owner != current ||
        _priorSignature != _signature(input) ||
        input.value.composing.isValid && !input.value.composing.isCollapsed) {
      return false;
    }
    final body = answer.trim();
    final original = _priorSignature.$2;
    final separator = original.isEmpty || original.endsWith('\n') ? '' : '\n';
    if (body.isEmpty ||
        original.length + separator.length + body.length > 4096) {
      return false;
    }
    if (!input.appendPlainSuffix(separator + body)) return false;
    _consumed = true;
    _written = _signature(input);
    return true;
  }

  bool undo(EmojiTextEditingController input, Object? current) {
    if (_written == null ||
        current != owner ||
        _written != _signature(input) ||
        input.value.composing.isValid && !input.value.composing.isCollapsed) {
      return false;
    }
    _written = null;
    // Deleting only the appended suffix retains mention and emoji ownership.
    input.value = _prior;
    return true;
  }
}
