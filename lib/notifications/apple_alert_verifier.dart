import 'dart:async';

import 'notification_open_intent.dart';
import 'telegram_push_envelope.dart';

typedef _Target = (int, int, int);

_Target? _target(String payload) {
  final envelope = TelegramPushEnvelope.parse(payload);
  final user = envelope?.userId;
  final target = envelope?.target;
  if (user == null ||
      target == null ||
      envelope?.kind != NotificationOpenKind.message) {
    return null;
  }
  return (user, target.chatId, target.messageId);
}

/// A background callback may arrive before Notification Center inserts the
/// banner. Only wait for probes concerning this recipient and this message.
/// A foreground willPresent veto is definitive and never starts a probe.
class AppleAlertVerifier {
  AppleAlertVerifier(
    this.inventory, {
    this.delays = const [
      Duration(milliseconds: 160),
      Duration(milliseconds: 480),
    ],
  });

  final Future<List<Object?>> Function() inventory;
  final List<Duration> delays;
  final _pending = <_Target, Set<Future<void>>>{};
  // Retain only identifiers for a last check if TDLib arrives much later.
  final _unconfirmed = <_Target>{};
  Future<List<Object?>>? _reading;

  Future<List<Object?>> _snapshot() => _reading ??= Future.sync(
    inventory,
  ).timeout(const Duration(seconds: 1)).whenComplete(() => _reading = null);

  Future<({String payload, String id})?> _lookup(
    String? payload,
    _Target? key,
  ) async {
    final List<Object?> rows;
    try {
      rows = await _snapshot();
    } catch (_) {
      // Missing bridge or unavailable inventory is not proof of delivery.
      return null;
    }
    for (final row in rows) {
      if (row is! Map || row['systemPresented'] != true) continue;
      final id = row['requestIdentifier'];
      final other = row['payload'];
      if (id is! String || id.isEmpty || other is! String) continue;
      // Apple may enrich aps (e.g. _ddie) after the original callback.
      if (other == payload || (key != null && _target(other) == key)) {
        return (payload: other, id: id);
      }
    }
    return null;
  }

  Future<void> record({
    required String payload,
    required bool? presented,
    required String? requestId,
    required Future<void> Function(bool? presented, String? requestId) persist,
  }) async {
    final key = _target(payload);
    final done = Completer<void>();
    if (key != null) (_pending[key] ??= {}).add(done.future);
    try {
      if (presented == null && requestId == null) {
        for (final delay in delays) {
          await Future<void>.delayed(delay);
          requestId = (await _lookup(payload, key))?.id;
          if (requestId != null) {
            presented = true;
            break;
          }
        }
        if (presented == null && key != null) {
          _unconfirmed.add(key);
          if (_unconfirmed.length > 512) {
            _unconfirmed.remove(_unconfirmed.first);
          }
        }
      }
      if (presented != null && key != null) _unconfirmed.remove(key);
      await persist(presented, requestId);
    } finally {
      if (key != null) {
        final pending = _pending[key]!..remove(done.future);
        if (pending.isEmpty) _pending.remove(key);
      }
      done.complete();
    }
  }

  bool get hasPending => _pending.isNotEmpty;

  Future<({String payload, String id})?> waitFor(
    int userId,
    int chatId,
    int messageId,
  ) async {
    final key = (userId, chatId, messageId);
    final work = _pending[key];
    if (work != null) await Future.wait(work.toList());
    if (!_unconfirmed.contains(key)) return null;
    final result = await _lookup(null, key);
    if (result != null) _unconfirmed.remove(key);
    return result;
  }
}
