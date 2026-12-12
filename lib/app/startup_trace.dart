import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'app_version.dart';

/// Privacy-safe, bounded diagnostics for the most recent cold start.
///
/// The trace deliberately excludes Telegram identifiers, names, phone numbers,
/// tokens, messages and database contents. Account slots and TDLib client IDs
/// are process-local implementation details; client IDs are not persisted.
class StartupTrace {
  StartupTrace._();

  @visibleForTesting
  StartupTrace.testing();

  static final StartupTrace shared = StartupTrace._();
  static const int maxEvents = 64;

  final Stopwatch _elapsed = Stopwatch();
  final List<Map<String, Object?>> _events = [];
  Future<void> _persistTail = Future<void>.value();
  String _startupId = '';
  String? _lastRoute;
  bool _initialRouteRecorded = false;
  String? _initialRoute;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _startupId = '${DateTime.now().microsecondsSinceEpoch}-$pid';
    _elapsed.start();
    record('startup_begin', {
      'platform': Platform.operatingSystem,
      'executable': Platform.resolvedExecutable,
      'sandbox': _sandboxStatus(),
    });
    unawaited(
      AppVersion.load()
          .then(
            (version) => record('build', {
              'version': version.version,
              'build': version.buildNumber,
              'commit': version.commit,
            }),
          )
          .catchError((Object error) {
            record('build_unavailable', {
              'error': error.runtimeType.toString(),
            });
          }),
    );
  }

  void record(String phase, [Map<String, Object?> fields = const {}]) {
    if (!_started) return;
    final event = <String, Object?>{
      'startup_id': _startupId,
      'elapsed_ms': _elapsed.elapsedMilliseconds,
      'phase': _safeString(phase),
      for (final entry in fields.entries)
        _safeString(entry.key): _safeValue(entry.value),
    };
    _events.add(event);
    if (_events.length > maxEvents) {
      _events.removeRange(0, _events.length - maxEvents);
    }
    debugPrint('[Navo][startup] ${jsonEncode(event)}');
    _queuePersist();
  }

  /// Export only a fixed allowlist, never raw event fields or filesystem paths.
  String get diagnosticSummary => _events.map((event) =>
    '${event['elapsed_ms']}ms ${event['phase']}'
    '${event['stage'] == null ? '' : ' stage=${event['stage']}'}'
    '${event['error'] == null ? '' : ' error=${event['error']}'}'
  ).join('\n');

  void recordRoute(String path, {bool error = false}) {
    final route = error ? 'error' : normalizedRoute(path);
    if (_initialRouteRecorded) return;
    if (_lastRoute == route) return;
    _lastRoute = route;
    if (route == 'splash') {
      record('route', {'route': route});
      return;
    }
    _initialRouteRecorded = true;
    _initialRoute = route;
    record('final_route', {'route': route});
  }

  @visibleForTesting
  String? get initialRoute => _initialRoute;

  @visibleForTesting
  static String normalizedRoute(String path) {
    if (path == '/onboarding') return 'onboarding';
    if (path == '/terms') return 'terms';
    if (path == '/splash' || path == '/') return 'splash';
    if (path == '/login' || path.startsWith('/login/')) return 'login';
    if (path == '/app' || path.startsWith('/app/')) {
      return 'messages';
    }
    return 'error';
  }

  void _queuePersist() {
    final snapshot = _events
        .map(Map<String, Object?>.from)
        .toList(growable: false);
    _persistTail = _persistTail
        .catchError((Object _) {})
        .then((_) => _persist(snapshot))
        .catchError((Object error) {
          debugPrint(
            '[Navo][startup] trace persistence failed: '
            '${error.runtimeType}',
          );
        });
  }

  Future<void> _persist(List<Map<String, Object?>> snapshot) async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/diagnostics');
    await directory.create(recursive: true);
    final target = File('${directory.path}/startup-trace.json');
    final temporary = File('${target.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({'startup_id': _startupId, 'events': snapshot}),
      flush: true,
    );
    try {
      await temporary.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) await target.delete();
      await temporary.rename(target.path);
    }
  }

  static Object? _safeValue(Object? value) {
    if (value == null || value is bool || value is num) return value;
    if (value is String) return _safeString(value);
    if (value is Iterable) {
      return value.take(64).map(_safeValue).toList(growable: false);
    }
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries.take(64))
          _safeString(entry.key.toString()): _safeValue(entry.value),
      };
    }
    return _safeString(value.toString());
  }

  static String _safeString(String value) =>
      value.length <= 256 ? value : value.substring(0, 256);

  static bool _sandboxStatus() {
    if (Platform.isAndroid || Platform.isIOS) return true;
    if (!Platform.isMacOS) return false;
    return Platform.environment.containsKey('APP_SANDBOX_CONTAINER_ID') ||
        Platform.environment['HOME']?.contains('/Containers/') == true;
  }
}
