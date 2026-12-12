import 'dart:async';

/// An OS route, not an assertion that Telegram/the Internet is reachable.
class NetworkPath {
  const NetworkPath(this.type, this.identity);
  final String type;
  final String identity;
  bool get offline => type == 'networkTypeNone';
  bool sameRoute(NetworkPath other) =>
      type == other.type && identity == other.identity;
}

/// Thin event adapter. TDLib owns reconnects; acknowledgements never gate
/// another account or change the connection state shown by the UI.
class NetworkPathReporter {
  NetworkPathReporter({
    required this.read,
    required this.clients,
    required this.report,
    required this.changed,
    required this.onError,
  });

  final Future<NetworkPath> Function() read;
  final Iterable<int> Function() clients;
  final Future<void> Function(int, String) report;
  final void Function() changed;
  final void Function(Object) onError;
  final Map<int, ({NetworkPath path, Object token})> _submitted = {};
  NetworkPath? _path;
  int _observation = 0;
  int generation = 0;
  Timer? _offlineCheck;
  bool _disposed = false;
  Future<void>? _refresh;

  Future<void> refresh({Set<int> reassert = const {}}) =>
      _refresh ??= _read(reassert).whenComplete(() => _refresh = null);

  // System events supersede an in-flight resume snapshot, never coalesce into it.
  Future<void> readEvent() => _read(const {});

  Future<void> _read(Set<int> reassert) async {
    final version = ++_observation;
    _offlineCheck?.cancel();
    try {
      final path = await read();
      if (_disposed || version != _observation) return;
      _observe(path, version, reassert);
    } catch (error) {
      if (!_disposed && version == _observation) onError(error);
    }
  }

  void observe(NetworkPath path) {
    if (_disposed) return;
    _offlineCheck?.cancel();
    _observe(path, ++_observation, const {});
  }

  void _observe(NetworkPath path, int version, Set<int> reassert) {
    if (!path.offline) {
      _commit(path, reassert);
      return;
    }
    _offlineCheck = Timer(const Duration(milliseconds: 600), () async {
      try {
        final confirmed = await read();
        if (_disposed || version != _observation) return;
        _commit(confirmed, reassert);
      } catch (error) {
        if (!_disposed && version == _observation) onError(error);
      }
    });
  }

  void _commit(NetworkPath path, Set<int> reassert) {
    final different = _path == null || !_path!.sameRoute(path);
    _path = path;
    if (different) generation++;
    final live = clients().toSet();
    _submitted.removeWhere((id, _) => !live.contains(id));
    for (final id in live) {
      _submit(id, path, force: reassert.contains(id));
    }
    if (different) changed();
  }

  void clientCreated(int id) {
    final path = _path;
    if (!_disposed && path != null) _submit(id, path);
  }

  void _submit(int id, NetworkPath path, {bool force = false}) {
    if (!force && (_submitted[id]?.path.sameRoute(path) ?? false)) return;
    final token = Object();
    _submitted[id] = (path: path, token: token);
    unawaited(
      Future<void>.sync(() => report(id, path.type)).catchError((Object error) {
        if (_disposed) return;
        // A late failure must not invalidate a newer route's submission.
        if (identical(_submitted[id]?.token, token)) _submitted.remove(id);
        onError(error);
      }),
    );
  }

  void dispose() {
    _disposed = true;
    _observation++;
    _offlineCheck?.cancel();
    _submitted.clear();
  }
}
