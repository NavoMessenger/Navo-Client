import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/td_request_builders.dart';

/// TDLib scope sound IDs: zero is silent, -1 requests the application default.
bool notificationSoundEnabled(int soundId) => soundId != 0;

int notificationSoundForToggle(int current, bool enabled) =>
    enabled ? (current > 0 ? current : -1) : 0;

/// Account-bound settings with a pending field overlay. Server updates may
/// refresh unrelated fields while an earlier write is still in flight.
class NotificationScopeSettings extends ChangeNotifier {
  NotificationScopeSettings({
    required this.query,
    required this.isCurrent,
    required this.onWriteFailure,
  });

  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) query;
  final bool Function() isCurrent;
  final VoidCallback onWriteFailure;
  final _confirmed = <String, Map<String, dynamic>>{};
  final _pending = <String, Map<String, dynamic>>{};
  final _revisions = <String, int>{};
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;
  // An accepted write batch survives page disposal, but never account changes.
  bool get _current => isCurrent();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Map<String, dynamic>? settings(String scope) {
    final value = _confirmed[scope];
    if (value == null) return null;
    return {...value, ...?_pending[scope]};
  }

  bool hasScope(String scope) => _confirmed.containsKey(scope);

  void accept(String scope, Map<String, dynamic> value) {
    if (!_current) return;
    _confirmed[scope] = Map.of(value);
    _notify();
  }

  Future<void> load(Iterable<String> scopes) async {
    for (final scope in scopes) {
      if (!_current || _disposed) return;
      try {
        accept(scope, await _read(scope));
      } catch (_) {
        // Keep the last known value. A failed read never invents a new value.
      }
    }
  }

  Future<Map<String, dynamic>> _read(String scope) => query({
    '@type': 'getScopeNotificationSettings',
    'scope': {'@type': scope},
  });

  Future<void> setOverrides(Map<String, Map<String, dynamic>> changes) {
    if (!_current || _disposed) return Future.value();
    final revisions = <String, int>{};
    for (final entry in changes.entries) {
      if (!hasScope(entry.key)) continue;
      _pending[entry.key] = {...?_pending[entry.key], ...entry.value};
      revisions[entry.key] = _revisions[entry.key] =
          (_revisions[entry.key] ?? 0) + 1;
    }
    if (revisions.isEmpty) return Future.value();
    _notify();
    final task = _tail.then((_) async {
      var failed = false;
      for (final entry in revisions.entries) {
        if (!_current) return;
        if (_revisions[entry.key] != entry.value) continue;
        final value = settings(entry.key)!;
        try {
          await query({
            '@type': 'setScopeNotificationSettings',
            'scope': {'@type': entry.key},
            'notification_settings':
                TdRequestBuilders.scopeNotificationSettingsWithOverrides(value),
          });
          if (!_current) return;
          // Keep the successful requested value if a refresh fails offline.
          _confirmed[entry.key] = value;
        } catch (_) {
          if (!_current) return;
          if (_revisions[entry.key] == entry.value) failed = true;
        }
        if (!_current) return;
        try {
          final latest = await _read(entry.key);
          if (!_current) return;
          _confirmed[entry.key] = Map.of(latest);
        } catch (_) {
          // A failed write retains its last confirmed state, not an optimistic
          // snapshot that might itself include an unacknowledged older write.
        }
        if (_revisions[entry.key] == entry.value) {
          _pending.remove(entry.key);
        }
      }
      if (!_current) return;
      _notify();
      if (failed && !_disposed) onWriteFailure();
    });
    _tail = task.catchError((Object _) {});
    return task;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
