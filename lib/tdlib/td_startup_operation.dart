import 'dart:async';
import 'package:flutter/foundation.dart';

enum TdStartupPhase { idle, starting, running, failed, stopping }

/// Serializes startup without treating an unfinished or failed attempt as ready.
class TdStartupOperation extends ValueNotifier<TdStartupPhase> {
  TdStartupOperation() : super(TdStartupPhase.idle);
  Future<void>? _pending;
  int generation = 0;

  Future<void> start(Future<void> Function() initialize) {
    if (value == TdStartupPhase.stopping) {
      return Future.error(StateError('startup_stopping'));
    }
    final pending = _pending;
    if (pending != null) return pending;
    if (value == TdStartupPhase.running) return Future.value();
    final attempt = ++generation;
    value = TdStartupPhase.starting;
    late final Future<void> task;
    task = Future<void>.sync(initialize)
        .then(
          (_) {
            if (generation == attempt && value != TdStartupPhase.stopping) {
              value = TdStartupPhase.running;
            }
          },
          onError: (Object error, StackTrace stack) {
            if (generation == attempt && value != TdStartupPhase.stopping) {
              value = TdStartupPhase.failed;
            }
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          if (identical(_pending, task)) _pending = null;
        });
    _pending = task;
    return task;
  }

  void receiveFailed() {
    if (value != TdStartupPhase.stopping) value = TdStartupPhase.failed;
  }

  Future<void> beginStop() async {
    value = TdStartupPhase.stopping;
    try {
      await _pending;
    } catch (_) {
      // The owner still has to drain any resources created before failure.
    }
  }

  /// Only the owner that has confirmed all native resources closed may reset.
  /// Ordinary application shutdown remains terminal.
  void resetAfterConfirmedStop() {
    if (value != TdStartupPhase.stopping || _pending != null) {
      throw StateError('startup_stop_not_complete');
    }
    generation++;
    value = TdStartupPhase.idle;
  }
}
