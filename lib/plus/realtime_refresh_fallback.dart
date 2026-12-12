import 'dart:async';

/// Reconcile while an expected subscription is unavailable, never while idle
/// in the background or while all subscriptions are healthy.
class RealtimeRefreshFallback {
  RealtimeRefreshFallback(
    this.refresh, {
    this.interval = const Duration(minutes: 5),
  });
  final Future<void> Function() refresh;
  final Duration interval;
  Timer? _timer;
  bool _needed = false, _disposed = false, _refreshing = false;

  void update({
    required bool foreground,
    required bool hasAccounts,
    required bool allSubscribed,
  }) {
    _needed = foreground && hasAccounts && !allSubscribed && !_disposed;
    if (!_needed) {
      _timer?.cancel();
      _timer = null;
    } else {
      _schedule();
    }
  }

  void _schedule() {
    if (!_needed || _timer != null || _refreshing) return;
    _timer = Timer(interval, () async {
      _timer = null;
      _refreshing = true;
      try {
        await refresh();
      } catch (_) {
        // Subscription recovery, resume and the next fallback can retry.
      } finally {
        _refreshing = false;
        _schedule();
      }
    });
  }

  void dispose() {
    _disposed = true;
    _needed = false;
    _timer?.cancel();
    _timer = null;
  }
}
