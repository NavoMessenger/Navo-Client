import 'dart:async';

class TdPendingRequest {
  TdPendingRequest({
    required this.clientId,
    required this.operation,
    required this.startedAt,
    required Duration timeout,
  }) : deadline = startedAt.add(timeout);

  final int clientId;
  final String operation;
  final DateTime startedAt;
  final DateTime deadline;
  final completer = Completer<Map<String, dynamic>>();
}

/// Tracks outstanding TDLib replies using at most one timer.
class TdPendingRequests {
  TdPendingRequests({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final _requests = <String, TdPendingRequest>{};
  Timer? _timer;
  DateTime? _timerDeadline;

  int get length => _requests.length;

  Duration get oldestAge {
    if (_requests.isEmpty) return Duration.zero;
    final oldest = _requests.values
        .map((request) => request.startedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    return _now().difference(oldest);
  }

  TdPendingRequest add(
    String extra, {
    required int clientId,
    required String operation,
    required Duration timeout,
  }) {
    final request = TdPendingRequest(
      clientId: clientId,
      operation: operation,
      startedAt: _now(),
      timeout: timeout,
    );
    _requests[extra] = request;
    _schedule(request.deadline);
    return request;
  }

  TdPendingRequest? take(String extra) {
    final request = _requests.remove(extra);
    if (_requests.isEmpty) {
      _timer?.cancel();
      _timer = null;
      _timerDeadline = null;
    }
    return request;
  }

  void failWhere(
    bool Function(int clientId, String operation) matches,
    Object error,
  ) {
    final extras = [
      for (final entry in _requests.entries)
        if (matches(entry.value.clientId, entry.value.operation)) entry.key,
    ];
    for (final extra in extras) {
      final request = take(extra);
      if (request != null && !request.completer.isCompleted) {
        request.completer.completeError(error);
      }
    }
  }

  void _schedule(DateTime deadline) {
    final current = _timerDeadline;
    if (current != null && !deadline.isBefore(current)) return;
    _timer?.cancel();
    _timerDeadline = deadline;
    _timer = Timer(deadline.difference(_now()), _expire);
  }

  void _expire() {
    _timer = null;
    _timerDeadline = null;
    final now = _now();
    final expired = <String>[];
    DateTime? next;
    for (final entry in _requests.entries) {
      final deadline = entry.value.deadline;
      if (!deadline.isAfter(now)) {
        expired.add(entry.key);
      } else if (next == null || deadline.isBefore(next)) {
        next = deadline;
      }
    }
    for (final extra in expired) {
      final request = take(extra);
      if (request == null || request.completer.isCompleted) continue;
      request.completer.completeError(
        TimeoutException(
          'TDLib ${request.operation} request timed out',
          request.deadline.difference(request.startedAt),
        ),
      );
    }
    // Completing the former earliest request does not rescan the whole map
    // on the reply path. Its already scheduled timer finds the next deadline.
    if (next != null) _schedule(next);
  }
}
