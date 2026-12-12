import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DownloadForegroundService {
  DownloadForegroundService._();

  static const _channel = MethodChannel('navo/download_service');
  static const _desktopActivityChannel = MethodChannel(
    'navo/download_activity',
  );
  static final _bridge = DownloadProgressBridge(
    transitionsOnly: Platform.isMacOS,
    send: (method, payload) => Platform.isMacOS
        ? _desktopActivityChannel.invokeMethod<void>(method)
        : _channel.invokeMethod<void>(method, payload),
  );
  static final Map<String, DownloadProgressSnapshot> _sources = {};
  static final Map<String, Future<void> Function()> _pauseHandlers = {};
  static final Map<String, Future<void> Function()> _cancelHandlers = {};

  static void initialize({
    required Future<void> Function() pauseAll,
    required Future<void> Function() cancelAll,
  }) {
    if (kIsWeb || !Platform.isAndroid) return;
    _pauseHandlers['manager'] = pauseAll;
    _cancelHandlers['manager'] = cancelAll;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'pauseAll':
          await Future.wait(_pauseHandlers.values.map((handler) => handler()));
        case 'cancelAll':
          await Future.wait(_cancelHandlers.values.map((handler) => handler()));
      }
    });
  }

  static void registerActions(
    String owner, {
    required Future<void> Function() pauseAll,
    required Future<void> Function() cancelAll,
  }) {
    _pauseHandlers[owner] = pauseAll;
    _cancelHandlers[owner] = cancelAll;
  }

  static Future<void> sync({
    required int activeCount,
    required int pausedCount,
    required int downloaded,
    required int total,
  }) async {
    return syncSource(
      'manager',
      activeCount: activeCount,
      pausedCount: pausedCount,
      downloaded: downloaded,
      total: total,
    );
  }

  static Future<void> syncSource(
    String owner, {
    required int activeCount,
    required int pausedCount,
    required int downloaded,
    required int total,
  }) async {
    if (kIsWeb) return;
    _sources[owner] = DownloadProgressSnapshot(
      activeCount,
      pausedCount,
      downloaded,
      total,
    );
    final aggregate = _sources.values.fold(
      const DownloadProgressSnapshot(0, 0, 0, 0),
      (sum, value) => DownloadProgressSnapshot(
        sum.active + value.active,
        sum.paused + value.paused,
        sum.downloaded + value.downloaded,
        sum.total + value.total,
      ),
    );
    if (!Platform.isAndroid && !Platform.isMacOS) return;
    await _bridge.sync(aggregate);
  }
}

class DownloadProgressSnapshot {
  const DownloadProgressSnapshot(
    this.active,
    this.paused,
    this.downloaded,
    this.total,
  );

  final int active;
  final int paused;
  final int downloaded;
  final int total;

  bool sameAs(DownloadProgressSnapshot other) =>
      active == other.active &&
      paused == other.paused &&
      downloaded == other.downloaded &&
      total == other.total;

  Map<String, int> toMap() => {
    'activeCount': active,
    'pausedCount': paused,
    'downloaded': downloaded,
    'total': total,
  };
}

/// Serializes native transitions and coalesces changing byte progress. Android
/// receives the latest progress at most once a second; macOS needs only the
/// active/idle transition for its activity assertion. State changes are prompt.
class DownloadProgressBridge {
  DownloadProgressBridge({
    required this.send,
    this.transitionsOnly = false,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<void> Function(String, Map<String, int>?) send;
  final bool transitionsOnly;
  final DateTime Function() _now;
  DownloadProgressSnapshot? _pending;
  DownloadProgressSnapshot? _sent;
  Future<void>? _inFlight;
  Timer? _trailing;
  DateTime? _lastSentAt;
  bool _running = false;

  Future<void> sync(DownloadProgressSnapshot snapshot) {
    _pending = snapshot;
    return _inFlight ??= _drain().whenComplete(() => _inFlight = null);
  }

  Future<void> _drain() async {
    while (_pending != null) {
      final next = _pending!;
      final shouldRun = next.active > 0;
      final previous = _sent;
      if ((!shouldRun && !_running) ||
          (transitionsOnly && shouldRun == _running) ||
          (previous != null && next.sameAs(previous))) {
        _pending = null;
        _trailing?.cancel();
        _trailing = null;
        continue;
      }
      final transition =
          shouldRun != _running ||
          previous?.active != next.active ||
          previous?.paused != next.paused;
      final elapsed = _lastSentAt == null
          ? const Duration(seconds: 1)
          : _now().difference(_lastSentAt!);
      if (!transition && elapsed < const Duration(seconds: 1)) {
        _trailing ??= Timer(const Duration(seconds: 1) - elapsed, () {
          _trailing = null;
          final latest = _pending;
          if (latest != null) unawaited(sync(latest));
        });
        return;
      }
      _trailing?.cancel();
      _trailing = null;
      _pending = null;
      try {
        await send(
          shouldRun
              ? (_running && !transitionsOnly ? 'update' : 'start')
              : 'stop',
          shouldRun && !transitionsOnly ? next.toMap() : null,
        );
        _running = shouldRun;
        _sent = next;
        _lastSentAt = _now();
      } on PlatformException {
        // A later sync retries a rejected foreground-service transition.
      } on MissingPluginException {
        // Native integration is absent in older builds and widget tests.
      }
    }
  }
}
