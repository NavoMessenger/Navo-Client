/// A lease for reconstructible UI work, independent of confirmed transactions.
/// A captured revision rejects stale responses even across A -> B -> A changes.
class RouteWorkOwner {
  RouteWorkOwner({this.currentCheck, this.runCheck, this.transitionCheck});
  final bool Function()? currentCheck, runCheck, transitionCheck;
  bool _disposed = false;
  int _revision = 0;

  bool get isCurrent => !_disposed && (currentCheck?.call() ?? true);
  bool get canRun => isCurrent && (runCheck?.call() ?? true);
  bool get isTransitioning => transitionCheck?.call() ?? false;
  bool Function() capture() {
    final revision = _revision;
    return () => isCurrent && revision == _revision;
  }

  RouteWorkOwner fork() => RouteWorkOwner(
    currentCheck: capture(),
    runCheck: () => canRun,
    transitionCheck: () => isTransitioning,
  );
  void invalidate() => _revision++;
  void dispose() {
    _disposed = true;
    invalidate();
  }
}
