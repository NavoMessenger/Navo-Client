import 'package:flutter/foundation.dart';

/// Cold launches can precede unlock, the main shell, or database admission.
/// Retain only a local target, never message bodies or notification actions.
final class AiNotificationInbox extends ChangeNotifier {
  static final instance = AiNotificationInbox();
  static final _pattern = RegExp(
    r'^navo-ai-(task|chat):navo\.ai\.v1\.(\d{1,10})\.([A-Za-z0-9_.:-]{1,160})$',
  );

  ({int slot, bool task, String id})? _pending;

  bool get pending => _pending != null;

  bool handle(String payload) {
    if (!payload.startsWith('navo-ai-')) return false;
    final match = _pattern.firstMatch(payload);
    if (match != null) {
      _pending = (
        slot: int.parse(match[2]!),
        task: match[1] == 'task',
        id: match[3]!,
      );
      notifyListeners();
    }
    return true;
  }

  bool matches(int slot) {
    if (_pending?.slot == slot) return true;
    _pending = null;
    return false;
  }

  ({int slot, bool task, String id})? take(int slot) {
    if (!matches(slot)) return null;
    final target = _pending;
    _pending = null;
    return target;
  }
}
