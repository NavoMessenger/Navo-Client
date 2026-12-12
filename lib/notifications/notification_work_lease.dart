import 'dart:async';

import 'package:flutter/foundation.dart';

/// Tracks TDLib's explicit notification-drain contract independently from UI
/// presentation. A pending notification is work that must be allowed to drain
/// before an orderly desktop shutdown tears down tdjson.
class NotificationWorkLease extends ChangeNotifier {
  NotificationWorkLease._();

  static final shared = NotificationWorkLease._();

  final Map<int, bool> _pendingByClient = <int, bool>{};
  final Set<int> _presentingClients = {};

  bool get hasPendingNotifications =>
      _pendingByClient.values.any((value) => value) ||
      _presentingClients.isNotEmpty;

  bool hasPendingForClient(int clientId) =>
      _pendingByClient[clientId] == true ||
      _presentingClients.contains(clientId);

  void setPresentationPending(int clientId, bool pending) {
    final changed = pending
        ? _presentingClients.add(clientId)
        : _presentingClients.remove(clientId);
    if (changed) notifyListeners();
  }

  void update(int clientId, bool pending) {
    if ((_pendingByClient[clientId] ?? false) == pending) return;
    if (pending) {
      _pendingByClient[clientId] = true;
    } else {
      _pendingByClient.remove(clientId);
    }
    notifyListeners();
  }

  void removeClient(int clientId) {
    setPresentationPending(clientId, false);
    update(clientId, false);
  }

  void clear() {
    if (_pendingByClient.isEmpty && _presentingClients.isEmpty) return;
    _pendingByClient.clear();
    _presentingClients.clear();
    notifyListeners();
  }

  /// Waits for TDLib to report that delayed/unreceived notification work has
  /// drained. A timeout is a shutdown boundary, not a success signal.
  Future<bool> waitForIdle(Duration timeout) async {
    if (!hasPendingNotifications) return true;
    final completer = Completer<bool>();
    void listener() {
      if (!hasPendingNotifications && !completer.isCompleted) {
        completer.complete(true);
      }
    }

    addListener(listener);
    try {
      return await completer.future.timeout(timeout, onTimeout: () => false);
    } finally {
      removeListener(listener);
    }
  }
}
