import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'tgs_decode_bytes.dart';

/// A small, engine-scoped pool for the Dart compatibility renderer.
///
/// `compute()` creates a fresh isolate for every TGS. A busy transcript can
/// therefore create hundreds of short-lived native threads even though only
/// a handful of animations are visible. These workers are reused within one
/// engine and execute requests serially. An idle pool releases its isolates,
/// and engine shutdown waits for any remaining requests.
class TgsDecodePool {
  TgsDecodePool._(this._idleGrace);

  static final shared = TgsDecodePool._(const Duration(seconds: 30));

  @visibleForTesting
  TgsDecodePool.forTesting({required Duration idleGrace}) : this._(idleGrace);

  final Duration _idleGrace;
  Timer? _idleTimer;

  Future<List<_TgsDecodeWorker>>? _workersFuture;
  Future<void>? _shutdownFuture;
  int _nextWorker = 0;
  int _pending = 0;
  int _completed = 0;
  int _failed = 0;

  static const int maxCompressedBytes = 4 << 20;
  static const int maxInflatedBytes = 16 << 20;

  int get capacity =>
      defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS
      ? 1
      : 2;

  Future<Uint8List?> decodePath(String path) async {
    _idleTimer?.cancel();
    _idleTimer = null;
    final closing = _shutdownFuture;
    if (closing != null) await closing;
    _pending++;
    try {
      final workers = await (_workersFuture ??= _startWorkers());
      if (workers.isEmpty) return null;
      final reply = ReceivePort();
      try {
        workers[_nextWorker++ % workers.length].port.send((
          'decode',
          path,
          reply.sendPort,
        ));
        final value = await reply.first;
        if (value is TransferableTypedData) {
          _completed++;
          return value.materialize().asUint8List();
        }
        if (value is Uint8List) {
          _completed++;
          return value;
        }
        _failed++;
        return null;
      } finally {
        reply.close();
      }
    } finally {
      _pending--;
      if (_pending == 0 && _workersFuture != null && _shutdownFuture == null) {
        _idleTimer = Timer(_idleGrace, () {
          _idleTimer = null;
          unawaited(shutdown());
        });
      }
    }
  }

  Future<void> trimIdleWorkers() async {
    if (_pending == 0 && _workersFuture != null) await shutdown();
  }

  /// Terminates engine-scoped decode isolates after all requests complete.
  /// A later decode lazily recreates the bounded worker pool.
  Future<void> shutdown() {
    _idleTimer?.cancel();
    _idleTimer = null;
    return _shutdownFuture ??= _shutdown().whenComplete(() {
      _shutdownFuture = null;
    });
  }

  Future<void> _shutdown() async {
    var terminated = false;
    try {
      while (_pending != 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final workersFuture = _workersFuture;
      if (workersFuture == null) {
        terminated = true;
        return;
      }
      final workers = await workersFuture;
      await Future.wait([for (final worker in workers) _stopWorker(worker)]);
      terminated = true;
    } finally {
      if (terminated) {
        _workersFuture = null;
        _nextWorker = 0;
      }
    }
  }

  Future<void> _stopWorker(_TgsDecodeWorker worker) async {
    final reply = ReceivePort();
    try {
      worker.port.send(('stop', '', reply.sendPort));
      await reply.first;
      await worker.exited;
    } finally {
      reply.close();
    }
  }

  Map<String, int> get debugSnapshot => {
    'workers': _workersFuture == null ? 0 : capacity,
    'pending': _pending,
    'completed': _completed,
    'failed': _failed,
  };

  Future<List<_TgsDecodeWorker>> _startWorkers() async {
    final workers = <_TgsDecodeWorker>[];
    try {
      for (var i = 0; i < capacity; i++) {
        final ready = ReceivePort();
        final exited = ReceivePort();
        Isolate? isolate;
        try {
          isolate = await Isolate.spawn(
            _workerMain,
            ready.sendPort,
            debugName: 'navo-tgs-decode-$i',
            onExit: exited.sendPort,
          );
          final port = await ready.first;
          if (port is! SendPort) {
            throw StateError('TGS decode worker failed to start');
          }
          workers.add(
            _TgsDecodeWorker(
              port: port,
              exited: exited.first.whenComplete(exited.close),
            ),
          );
        } catch (_) {
          isolate?.kill(priority: Isolate.immediate);
          exited.close();
          rethrow;
        } finally {
          ready.close();
        }
      }
      return workers;
    } catch (_) {
      try {
        await Future.wait([for (final worker in workers) _stopWorker(worker)]);
      } finally {
        _workersFuture = null;
      }
      rethrow;
    }
  }

  @pragma('vm:entry-point')
  static void _workerMain(SendPort ready) {
    final requests = ReceivePort();
    ready.send(requests.sendPort);
    requests.listen((message) {
      if (message is! (String, String, SendPort)) return;
      final (command, path, reply) = message;
      if (command == 'stop') {
        reply.send(true);
        requests.close();
        return;
      }
      if (command != 'decode') return;
      try {
        final file = File(path);
        final compressedLength = file.lengthSync();
        if (compressedLength <= 0 || compressedLength > maxCompressedBytes) {
          reply.send(null);
          return;
        }
        final compressed = file.readAsBytesSync();
        reply.send(
          inflateTgsForTransfer(compressed, maximumBytes: maxInflatedBytes),
        );
      } catch (_) {
        reply.send(null);
      }
    });
  }
}

class _TgsDecodeWorker {
  const _TgsDecodeWorker({required this.port, required this.exited});

  final SendPort port;
  final Future<dynamic> exited;
}
