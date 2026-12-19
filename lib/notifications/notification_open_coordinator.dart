import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../app/navo_router.dart';
import '../settings/app_lock_controller.dart';
import 'notification_open_intent.dart';
import 'notification_store.dart';

const notificationOpenIntentTtl = Duration(hours: 24);

@immutable
class NotificationOpenFeedback {
  const NotificationOpenFeedback({
    required this.revision,
    required this.stage,
    required this.result,
  });

  final int revision;
  final String stage;
  final NotificationOpenResult result;
}

/// One durable open queue for every platform. Delivery status does not imply
/// navigation success. Latest explicit intent wins; callbacks may be replayed.
class NotificationOpenCoordinator with WidgetsBindingObserver {
  NotificationOpenCoordinator._()
    : store = const NotificationStore(),
      clock = DateTime.now,
      automaticRetry = true;
  @visibleForTesting
  NotificationOpenCoordinator.forTesting({
    required this.store,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now,
       automaticRetry = false;
  final bool automaticRetry;
  final DateTime Function() clock;
  static final shared = NotificationOpenCoordinator._();
  final NotificationStore store;
  final diagnostic = ValueNotifier<String>('idle');
  final transientFeedback = ValueNotifier<NotificationOpenFeedback?>(null);
  Future<NotificationOpenResult> Function(
    NotificationOpenIntent intent,
    bool Function() current,
  )?
  handler;
  int _generation = 0;
  bool _running = false;
  bool _started = false;
  Timer? _retry;
  int _feedbackRevision = 0;
  int _feedbackGeneration = -1;
  int _retryAttempt = 0;

  void dispose() {
    _generation++;
    _retry?.cancel();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      AppLockController.shared.removeListener(retry);
    }
    _started = false;
  }

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    AppLockController.shared.addListener(retry);
    retry();
  }

  Future<void> submit(String id, NotificationOpenIntent intent) async {
    final added = await store.transaction((tx) {
      if (tx.read('open_results', id) != null || tx.read('opens', id) != null) {
        return false;
      }
      // Superseded intents cannot be resurrected by duplicated native callbacks.
      for (final old in tx.all('opens')) {
        tx.write('open_results', old['id'] as String, {
          'id': old['id'],
          'received_at': clock().toUtc().toIso8601String(),
          'state': 'superseded',
        });
        tx.remove('opens', old['id'] as String);
      }
      tx.write('opens', id, {
        ...intent.toJson(),
        'id': id,
        'received_at': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    });
    if (added) {
      _generation++;
      _retryAttempt = 0;
      _feedbackGeneration = -1;
      NavoRouter.cancelNotificationTarget();
    }
    retry();
  }

  Future<void> dismiss() async {
    _generation++;
    NavoRouter.cancelNotificationTarget();
    await store.transaction((tx) {
      for (final event in tx.all('opens')) {
        tx.write('open_results', event['id'] as String, {
          'id': event['id'],
          'received_at': clock().toUtc().toIso8601String(),
          'state': 'dismissed',
        });
        tx.remove('opens', event['id'] as String);
      }
    });
    transientFeedback.value = null;
    diagnostic.value = 'idle';
  }

  void retry({bool userInitiated = false}) {
    if (userInitiated) _feedbackGeneration = -1;
    unawaited(_drain());
  }

  // A headless action may outlive its UI. Persist only a timestamp, never
  // the user's reply, peer or payload. This is feedback, not a send queue.
  Future<void> noteUnconfirmedAction() async {
    await store.transaction(
      (tx) => tx.write('action_feedback', 'pending', {
        'received_at': clock().toUtc().toIso8601String(),
      }),
    );
    if (_started &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      await consumeActionFeedback();
    }
  }

  Future<void> consumeActionFeedback() async {
    if (AppLockController.shared.locked ||
        AppLockController.shared.decoyMode ||
        transientFeedback.value != null) {
      return;
    }
    final pending = await store.transaction((tx) {
      final row = tx.read('action_feedback', 'pending');
      if (row == null) return false;
      tx.remove('action_feedback', 'pending');
      final at = DateTime.tryParse(row['received_at']?.toString() ?? '');
      return at != null &&
          clock().toUtc().difference(at) < const Duration(minutes: 15);
    });
    if (pending && transientFeedback.value == null) {
      transientFeedback.value = NotificationOpenFeedback(
        revision: ++_feedbackRevision,
        stage: 'action_unconfirmed',
        result: NotificationOpenResult.transientFailure,
      );
    }
  }

  void _reportFailure(
    String stage,
    int generation,
    NotificationOpenResult result,
  ) {
    diagnostic.value = stage;
    // Automatic recovery may run every few seconds. Surface a given open
    // intent only once so background retries never become a permanent banner.
    if (_feedbackGeneration == generation) return;
    _feedbackGeneration = generation;
    transientFeedback.value = NotificationOpenFeedback(
      revision: ++_feedbackRevision,
      stage: stage,
      result: result,
    );
  }

  void consumeTransientFeedback(int revision) {
    if (transientFeedback.value?.revision == revision) {
      transientFeedback.value = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) retry();
  }

  Future<void> _drain() async {
    if (_running || handler == null) return;
    _running = true;
    _retry?.cancel();
    final drainingGeneration = _generation;
    try {
      final cutoff = clock().toUtc().subtract(notificationOpenIntentTtl);
      final events = await store.transaction((tx) {
        final retained = <Map<String, dynamic>>[];
        for (final event in tx.all('opens')) {
          final receivedAt = DateTime.tryParse(
            event['received_at']?.toString() ?? '',
          )?.toUtc();
          if (receivedAt != null && receivedAt.isBefore(cutoff)) {
            tx.write('open_results', event['id'] as String, {
              'id': event['id'],
              'received_at': clock().toUtc().toIso8601String(),
              'state': 'expired',
            });
            tx.remove('opens', event['id'] as String);
          } else {
            retained.add(event);
          }
        }
        return retained;
      });
      if (events.isEmpty) return;
      if (AppLockController.shared.locked ||
          AppLockController.shared.decoyMode) {
        diagnostic.value = 'waiting_for_unlock';
        return;
      }
      final event = events.last;
      final intent = NotificationOpenIntent.fromJson(event);
      final generation = _generation;
      bool current() =>
          generation == _generation &&
          !AppLockController.shared.locked &&
          !AppLockController.shared.decoyMode;
      diagnostic.value = 'resolving';
      final result = await handler!(intent, current);
      if (!current()) return;
      if (kDebugMode || kProfileMode) {
        debugPrint('[push] stage=open_result result=${result.name}');
      }
      if (result == NotificationOpenResult.landedExactly) {
        await store.transaction((tx) {
          tx.remove('opens', event['id'] as String);
          tx.write('open_results', event['id'] as String, {
            'id': event['id'],
            'received_at': clock().toUtc().toIso8601String(),
            'state': 'opened',
          });
        });
        _retryAttempt = 0;
        transientFeedback.value = null;
        diagnostic.value = 'opened';
      } else if (result.isTerminal) {
        await store.transaction((tx) {
          tx.remove('opens', event['id'] as String);
          tx.write('open_results', event['id'] as String, {
            'id': event['id'],
            'received_at': clock().toUtc().toIso8601String(),
            'state': result.name,
          });
        });
        _retryAttempt = 0;
        _reportFailure(result.name, generation, result);
      } else if (result == NotificationOpenResult.transientFailure) {
        _reportFailure('waiting_for_account_or_target', generation, result);
      }
    } catch (_) {
      if (drainingGeneration == _generation) {
        _reportFailure(
          'retryable_failure',
          drainingGeneration,
          NotificationOpenResult.transientFailure,
        );
      }
    } finally {
      _running = false;
      final pending = await store.transaction(
        (tx) => tx.all('opens').isNotEmpty,
      );
      if (automaticRetry &&
          pending &&
          !AppLockController.shared.locked &&
          !AppLockController.shared.decoyMode) {
        _retry = Timer(
          drainingGeneration == _generation ? _nextRetryDelay() : Duration.zero,
          retry,
        );
      }
    }
  }

  Duration _nextRetryDelay() {
    const delays = <Duration>[
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 30),
    ];
    final index = _retryAttempt.clamp(0, delays.length - 1);
    _retryAttempt++;
    return delays[index];
  }
}
