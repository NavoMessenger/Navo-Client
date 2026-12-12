import 'dart:async';
import 'package:flutter/foundation.dart';
import 'broadcast_gateway.dart';
import 'broadcast_models.dart';
import 'broadcast_store.dart';

class BroadcastController extends ChangeNotifier {
  BroadcastController({
    required this.store,
    required this.gateway,
    required this.canExecute,
    this.canEdit,
    this.interval = const Duration(seconds: 3),
    this.resultTimeout = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;
  final BroadcastStore store;
  final BroadcastGateway gateway;
  final bool Function(int slot) canExecute;
  final bool Function(int slot)? canEdit;
  final Duration interval;
  final Duration resultTimeout;
  final DateTime Function() now;
  final _workers = <int>{};
  final _workerTasks = <int, String>{};
  final _lastSubmit = <int, DateTime>{};
  final _earlyEvents = <(int, Map<String, dynamic>)>[];
  bool _disposed = false;
  Timer? _notificationTimer;
  final _taskSignals = <String, ValueNotifier<int>>{};
  ValueListenable<int> taskChanges(String id) =>
      _taskSignals.putIfAbsent(id, () => ValueNotifier(0));
  final _accountSignals = <int, ValueNotifier<int>>{};
  ValueListenable<int> accountChanges(int slot) =>
      _accountSignals.putIfAbsent(slot, () => ValueNotifier(0));
  void _workerChanged(int slot) {
    final signal = _accountSignals[slot];
    if (signal != null) signal.value++;
    changed();
  }

  int _sendingId = DateTime.now().millisecondsSinceEpoch % 2000000000;

  void changed() {
    if (_disposed || _notificationTimer != null) return;
    _notificationTimer = Timer(const Duration(milliseconds: 16), () {
      _notificationTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  void _save(BroadcastTask t) {
    store.save(t);
    final signal = _taskSignals[t.id];
    if (signal != null) signal.value++;
    changed();
  }

  void _require(int slot) {
    if (!canExecute(slot)) throw BroadcastError('accountUnavailable');
  }

  void _requireEdit(int slot) {
    if (!(canEdit ?? canExecute)(slot)) {
      throw BroadcastError('accountUnavailable');
    }
  }

  Future<void> _verify(BroadcastTask t) async {
    _require(t.slot);
    final me = await gateway.query(t.slot, {'@type': 'getMe'});
    _require(t.slot);
    if (TdBroadcastGateway.number(me['id']) != t.userId) {
      throw BroadcastError('accountMismatch');
    }
  }

  BroadcastTask create({
    required int slot,
    required int userId,
    required String accountName,
    required BroadcastKind kind,
  }) {
    _requireEdit(slot);
    final task = BroadcastTask(
      id: broadcastId(),
      slot: slot,
      userId: userId,
      accountName: accountName,
      kind: kind,
    );
    _save(task);
    return task;
  }

  void saveDraft(BroadcastTask task) {
    final stored = store.task(task.id);
    if (stored?.state != BroadcastTaskState.draft) {
      throw BroadcastError('immutable');
    }
    if (stored!.slot != task.slot || stored.userId != task.userId) {
      throw BroadcastError('accountMismatch');
    }
    // A pending local write must still flush when account navigation closes
    // the editor. Submission separately requires the foreground account.
    _save(task);
  }

  Future<BroadcastTask> prepare(BroadcastTask draft) async {
    draft = draft.clone();
    await _verify(draft);
    if (draft.recipients.isEmpty) throw BroadcastError('noTargets');
    if (draft.source.trim().isEmpty && draft.photo == null) {
      throw BroadcastError('emptyContent');
    }
    if (draft.kind != BroadcastKind.private &&
        draft.source.contains('{{name}}')) {
      throw BroadcastError('privateVariable');
    }
    final parsed = draft.markdown
        ? await gateway.parse(draft.source)
        : <String, dynamic>{
            '@type': 'formattedText',
            'text': draft.source,
            'entities':
                (await gateway.query(draft.slot, {
                  '@type': 'getTextEntities',
                  'text': draft.source,
                }))['entities'] ??
                <dynamic>[],
          };
    final option = await gateway.query(draft.slot, {
      '@type': 'getOption',
      'name': draft.photo == null
          ? 'message_text_length_max'
          : 'message_caption_length_max',
    });
    final maxLength = TdBroadcastGateway.number(option['value']);
    final result = draft.clone();
    result.recipients = [];
    final seen = <int>{}; // v1 permits exactly one destination per chat.
    for (final r in draft.recipients) {
      if (!seen.add(r.target.chatId)) continue;
      final check = await gateway.check(
        draft.slot,
        draft.kind,
        r.target,
        draft.photo != null,
      );
      _require(draft.slot);
      final text = draft.kind == BroadcastKind.private
          ? personalizeBroadcast(parsed, check.target.name, draft.fallback)
          : parsed;
      final length = (text['text'] as String).length;
      var reason = check.reason;
      if (length >
          (maxLength > 0 ? maxLength : (draft.photo == null ? 4096 : 1024))) {
        reason = 'tooLong';
      }
      result.recipients.add(
        BroadcastRecipient(
          check.target,
          text: text,
          state: reason.isEmpty
              ? BroadcastRecipientState.pending
              : BroadcastRecipientState.skipped,
          reason: reason,
        ),
      );
    }
    return result;
  }

  Future<void> checkSubmission(BroadcastTask task, {bool retry = false}) async {
    await _verify(task);
    _checkWorker(task.slot);
    final stored = store.task(task.id);
    if (stored == null || stored.state == BroadcastTaskState.cancelled) {
      throw BroadcastError('immutable');
    }
    if (stored.retryAt > now().millisecondsSinceEpoch) {
      throw BroadcastError('wait');
    }
    if (retry &&
        stored.recipients.any(
          (r) =>
              r.state == BroadcastRecipientState.sending ||
              (r.state == BroadcastRecipientState.uncertain && !r.handled),
        )) {
      throw BroadcastError('resolveUncertain');
    }
    if (!retry &&
        (stored.state != BroadcastTaskState.draft ||
            !task.recipients.any(
              (r) => r.state == BroadcastRecipientState.pending,
            ))) {
      throw BroadcastError(
        stored.state == BroadcastTaskState.draft ? 'noTargets' : 'immutable',
      );
    }
    if (retry &&
        !stored.recipients.any(
          (r) =>
              r.state == BroadcastRecipientState.failed &&
              r.retryAllowed &&
              r.retryAt <= now().millisecondsSinceEpoch,
        )) {
      throw BroadcastError('noTargets');
    }
  }

  Future<void> start(BroadcastTask prepared) async {
    prepared = prepared.clone();
    await _verify(prepared);
    if (store.task(prepared.id)?.state != BroadcastTaskState.draft) {
      throw BroadcastError('immutable');
    }
    if (!prepared.recipients.any(
      (r) => r.state == BroadcastRecipientState.pending,
    )) {
      throw BroadcastError('noTargets');
    }
    _checkWorker(prepared.slot);
    prepared.state = BroadcastTaskState.running;
    _save(prepared);
    _launch(prepared);
  }

  void _checkWorker(int slot) {
    if (_workers.contains(slot) ||
        store.allTasks().any(
          (t) => t.slot == slot && t.state == BroadcastTaskState.running,
        )) {
      throw BroadcastError('taskBusy');
    }
  }

  void _finishCompleted(BroadcastTask t) {
    if (t.state == BroadcastTaskState.paused &&
        t.recipients.isNotEmpty &&
        t.recipients.every(
          (r) =>
              r.state == BroadcastRecipientState.sent ||
              r.state == BroadcastRecipientState.skipped ||
              (r.state == BroadcastRecipientState.uncertain && r.handled),
        )) {
      t.state = BroadcastTaskState.finished;
      t.reason = '';
    }
  }

  void _launch(BroadcastTask t) {
    _workers.add(t.slot);
    _workerTasks[t.slot] = t.id;
    _workerChanged(t.slot);
    unawaited(
      _run(t.id, t.slot)
          .catchError((Object error, StackTrace stack) {
            final current = store.task(t.id);
            if (current != null) {
              if (current.state == BroadcastTaskState.running) {
                current.state = BroadcastTaskState.paused;
                current.reason = 'uncertain';
              }
              for (final r in current.recipients) {
                if (r.state == BroadcastRecipientState.sending) {
                  r.state = BroadcastRecipientState.uncertain;
                  r.reason = 'uncertain';
                }
              }
              _save(current);
            }
          })
          .whenComplete(() {
            _workers.remove(t.slot);
            _workerTasks.remove(t.slot);
            final latest = store.task(t.id);
            if (latest != null) {
              _finishCompleted(latest);
              _save(latest);
            }
            _workerChanged(t.slot);
          }),
    );
  }

  void pause(String id, [String reason = 'manualPause']) {
    final t = store.task(id);
    if (t == null || t.state != BroadcastTaskState.running) return;
    t.state = BroadcastTaskState.paused;
    t.reason = reason;
    _save(t);
  }

  void pauseSlot(int slot, String reason) {
    for (final t in store.allTasks().where((t) => t.slot == slot)) {
      pause(t.id, reason);
    }
  }

  void pauseAll(String reason) {
    for (final t in store.allTasks()) {
      pause(t.id, reason);
    }
  }

  void cancel(String id) {
    final t = store.task(id);
    if (t == null ||
        t.state == BroadcastTaskState.finished ||
        t.state == BroadcastTaskState.cancelled) {
      return;
    }
    t.state = BroadcastTaskState.cancelled;
    for (final r in t.recipients) {
      if (r.state == BroadcastRecipientState.pending) {
        r.state = BroadcastRecipientState.cancelled;
      }
    }
    _save(t);
  }

  Future<void> resume(String id, {bool retryFailed = false}) async {
    var t = store.task(id);
    if (t == null ||
        t.state == BroadcastTaskState.draft ||
        t.state == BroadcastTaskState.cancelled) {
      throw BroadcastError('immutable');
    }
    await _verify(t);
    await reconcile(t.id);
    t = store.task(id)!;
    _checkWorker(t.slot);
    if (t.retryAt > now().millisecondsSinceEpoch) throw BroadcastError('wait');
    if (t.recipients.any(
      (r) =>
          r.state == BroadcastRecipientState.sending ||
          (r.state == BroadcastRecipientState.uncertain && !r.handled),
    )) {
      throw BroadcastError('resolveUncertain');
    }
    if (retryFailed) {
      for (final r in t.recipients) {
        if (r.state == BroadcastRecipientState.failed &&
            r.retryAllowed &&
            r.retryAt <= now().millisecondsSinceEpoch) {
          r.state = BroadcastRecipientState.pending;
          r.reason = '';
          r.messageId = null;
          r.sendingId = null;
        }
      }
    }
    if (!t.recipients.any((r) => r.state == BroadcastRecipientState.pending)) {
      throw BroadcastError('noTargets');
    }
    t.state = BroadcastTaskState.running;
    t.reason = '';
    _save(t);
    _launch(t);
  }

  void markHandled(String id, String key) {
    final t = store.task(id)!;
    final r = t.recipients.firstWhere((r) => r.target.key == key);
    if (r.state == BroadcastRecipientState.uncertain) {
      r.handled = true;
      _finishCompleted(t);
      _save(t);
    }
  }

  void delete(String id) {
    final t = store.task(id);
    if (t == null) return;
    if (taskBusy(id) ||
        t.recipients.any((r) => r.state == BroadcastRecipientState.sending)) {
      throw BroadcastError('taskBusy');
    }
    store.delete(id);
    final signal = _taskSignals[id];
    if (signal != null) signal.value++;
    changed();
  }

  BroadcastTask copy(String id) {
    final old = store.task(id)!;
    final t = create(
      slot: old.slot,
      userId: old.userId,
      accountName: old.accountName,
      kind: old.kind,
    );
    t.title = old.title;
    t.source = old.source;
    t.markdown = old.markdown;
    t.fallback = old.fallback;
    t.photo = old.photo;
    t.recipients = old.recipients
        .map((r) => BroadcastRecipient(r.target))
        .toList();
    _save(t);
    return t;
  }

  Future<void> _run(String id, int slot) async {
    var failures = 0;
    while (!_disposed) {
      var t = store.task(id);
      if (t == null || t.state != BroadcastTaskState.running) return;
      if (!canExecute(slot)) {
        pause(id, 'accountUnavailable');
        return;
      }
      if (!t.recipients.any(
        (r) => r.state == BroadcastRecipientState.pending,
      )) {
        t.state = BroadcastTaskState.finished;
        _save(t);
        return;
      }
      final index = t.recipients.indexWhere(
        (r) => r.state == BroadcastRecipientState.pending,
      );
      final target = t.recipients[index];
      Map<String, dynamic> content;
      try {
        final check = await gateway.check(
          slot,
          t.kind,
          target.target,
          t.photo != null,
        );
        t = store.task(id);
        if (t == null || t.state != BroadcastTaskState.running) return;
        if (!check.valid) {
          t.recipients[index].state = BroadcastRecipientState.skipped;
          t.recipients[index].reason = check.reason;
          _save(t);
          continue;
        }
        content = await gateway.content(t, t.recipients[index]);
      } catch (e) {
        if (e is BroadcastError && _accountLimit(e.reason, code: e.code)) {
          final latest = store.task(id);
          if (latest != null) {
            final failed = BroadcastRecipient(target.target);
            _fail(failed, e.reason, code: e.code);
            latest.retryAt = failed.retryAt;
            _save(latest);
          }
        }
        pause(id, e is BroadcastError ? e.reason : 'accountUnavailable');
        return;
      }
      var last = _lastSubmit[slot];
      for (final previous
          in store
              .allTasks()
              .where((t) => t.slot == slot)
              .expand((t) => t.recipients)) {
        if (previous.submittedAt > (last?.millisecondsSinceEpoch ?? 0)) {
          last = DateTime.fromMillisecondsSinceEpoch(previous.submittedAt);
        }
      }
      if (last != null) {
        final delay = interval - now().difference(last);
        if (delay > Duration.zero) await Future<void>.delayed(delay);
      }
      t = store.task(id);
      if (t == null || t.state != BroadcastTaskState.running) return;
      if (!canExecute(slot)) {
        pause(id, 'accountUnavailable');
        return;
      }
      // No await between the final ownership check, durable intent and submission.
      final r = t.recipients[index];
      r.state = BroadcastRecipientState.sending;
      r.sendingId = ++_sendingId;
      r.submittedAt = now().millisecondsSinceEpoch;
      r.messageId = null;
      _save(t);
      _lastSubmit[slot] = now();
      try {
        final response = await gateway.send(t, r, content);
        final latest = store.task(id);
        if (latest == null) return;
        final current = latest.recipients[index];
        if (current.state == BroadcastRecipientState.sending ||
            current.state == BroadcastRecipientState.uncertain) {
          _applyMessage(current, response);
          _save(latest);
          final buffered = List<(int, Map<String, dynamic>)>.from(_earlyEvents);
          _earlyEvents.removeWhere((e) => e.$1 == slot);
          for (final event in buffered.where((e) => e.$1 == slot)) {
            onUpdate(slot, event.$2, buffer: false);
          }
        }
      } catch (error) {
        final latest = store.task(id);
        if (latest == null) return;
        final current = latest.recipients[index];
        if (current.state == BroadcastRecipientState.sending) {
          if (error is BroadcastError &&
              error.code != 500 &&
              error.code != 408) {
            _fail(current, error.reason, code: error.code);
            if (_accountLimit(error.reason, code: error.code)) {
              if (latest.state == BroadcastTaskState.running) {
                latest.state = BroadcastTaskState.paused;
              }
              latest.reason = error.reason;
              latest.retryAt = current.retryAt;
            }
          } else {
            current.state = BroadcastRecipientState.uncertain;
            current.reason = 'uncertain';
            if (latest.state == BroadcastTaskState.running) {
              latest.state = BroadcastTaskState.paused;
            }
            latest.reason = 'uncertain';
          }
          _save(latest);
        }
      }
      final deadline = now().add(resultTimeout);
      while (!_disposed) {
        final latest = store.task(id);
        if (latest == null) return;
        final current = latest.recipients[index];
        if (current.state != BroadcastRecipientState.sending) break;
        if (!now().isBefore(deadline)) {
          current.state = BroadcastRecipientState.uncertain;
          current.reason = 'uncertain';
          if (latest.state == BroadcastTaskState.running) {
            latest.state = BroadcastTaskState.paused;
          }
          latest.reason = 'uncertain';
          _save(latest);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final latest = store.task(id);
      if (latest == null) return;
      final current = latest.recipients[index];
      if (current.state == BroadcastRecipientState.uncertain) {
        pause(id, 'uncertain');
        return;
      }
      if (_accountLimit(current.reason, code: current.errorCode)) {
        latest.retryAt = current.retryAt;
        _save(latest);
        pause(id, current.reason);
        return;
      }
      failures = current.state == BroadcastRecipientState.failed
          ? failures + 1
          : 0;
      if (failures >= 3) {
        pause(id, 'consecutiveFailures');
        return;
      }
    }
  }

  bool _accountLimit(String reason, {int code = 0}) =>
      (code == 429 && !reason.contains('SLOWMODE_WAIT')) ||
      reason.contains('FLOOD_WAIT') ||
      reason.contains('PEER_FLOOD') ||
      reason.contains('USER_RESTRICTED') ||
      reason.contains('AUTH_KEY') ||
      reason.contains('SESSION_REVOKED');
  void _fail(
    BroadcastRecipient r,
    String reason, {
    int code = 0,
    num retryAfter = 0,
    bool retryAllowed = true,
  }) {
    r.errorCode = code;
    r.retryAllowed = retryAllowed;
    r.state =
        reason.contains('PAID_MESSAGE') || reason.contains('PAYMENT_REQUIRED')
        ? BroadcastRecipientState.skipped
        : BroadcastRecipientState.failed;
    r.reason = reason;
    final wait = RegExp(
      r'(?:(?:FLOOD_WAIT|SLOWMODE_WAIT)[_ :]*|retry after )(\d+)',
      caseSensitive: false,
    ).firstMatch(reason);
    if (retryAfter > 0) {
      r.retryAt = now()
          .add(Duration(milliseconds: (retryAfter * 1000).ceil()))
          .millisecondsSinceEpoch;
    }
    if (wait != null) {
      r.retryAt = now()
          .add(Duration(seconds: int.parse(wait.group(1)!)))
          .millisecondsSinceEpoch;
    }
  }

  void _applyMessage(BroadcastRecipient r, Map<String, dynamic> message) {
    if (message['@type'] != 'message') {
      r.state = BroadcastRecipientState.uncertain;
      r.reason = 'uncertain';
      return;
    }
    r.messageId = TdBroadcastGateway.number(message['id']);
    if (r.messageId == 0) {
      r.state = BroadcastRecipientState.uncertain;
      r.reason = 'uncertain';
      return;
    }
    final state = TdBroadcastGateway.object(message['sending_state']);
    if (state.isEmpty) {
      r.state = BroadcastRecipientState.sent;
      r.reason = '';
      r.sentAt = now().millisecondsSinceEpoch;
    } else if (state['@type'] == 'messageSendingStateFailed') {
      final error = TdBroadcastGateway.object(state['error']);
      _fail(
        r,
        '${error['message'] ?? state['error_message'] ?? 'failed'}',
        code: TdBroadcastGateway.number(error['code'] ?? state['error_code']),
        retryAfter: state['retry_after'] as num? ?? 0,
        retryAllowed:
            state['can_retry'] != false &&
            state['need_another_sender'] != true &&
            state['need_another_reply_quote'] != true,
      );
      if (TdBroadcastGateway.number(state['required_paid_message_star_count']) >
          0) {
        r.state = BroadcastRecipientState.skipped;
        r.reason = 'paid';
      }
    } else {
      r.state = BroadcastRecipientState.sending;
    }
  }

  void onUpdate(int slot, Map<String, dynamic> event, {bool buffer = true}) {
    final type = event['@type'];
    if (type != 'updateMessageSendSucceeded' &&
        type != 'updateMessageSendFailed') {
      return;
    }
    final msg = TdBroadcastGateway.object(event['message']);
    final chat = TdBroadcastGateway.number(msg['chat_id'] ?? event['chat_id']);
    final oldId = TdBroadcastGateway.number(event['old_message_id']);
    var matched = false;
    for (final t in store.allTasks().where((t) => t.slot == slot)) {
      for (final r in t.recipients) {
        if (r.target.chatId != chat ||
            r.messageId == null ||
            r.messageId != oldId ||
            (r.state != BroadcastRecipientState.sending &&
                r.state != BroadcastRecipientState.uncertain)) {
          continue;
        }
        matched = true;
        if (type == 'updateMessageSendSucceeded') {
          _applyMessage(r, {...msg, 'sending_state': null});
        } else {
          r.messageId = TdBroadcastGateway.number(msg['id']);
          final state = TdBroadcastGateway.object(msg['sending_state']);
          if (state['@type'] == 'messageSendingStateFailed') {
            _applyMessage(r, msg);
          } else {
            final error = TdBroadcastGateway.object(event['error']);
            _fail(
              r,
              '${error['message'] ?? event['error_message'] ?? 'failed'}',
              code: TdBroadcastGateway.number(
                error['code'] ?? event['error_code'],
              ),
            );
          }
          if (_accountLimit(r.reason, code: r.errorCode)) {
            if (t.state == BroadcastTaskState.running) {
              t.state = BroadcastTaskState.paused;
            }
            t.reason = r.reason;
            t.retryAt = r.retryAt;
          }
        }
        _save(t);
      }
    }
    if (!matched &&
        buffer &&
        store.allTasks().any(
          (t) =>
              t.slot == slot &&
              t.recipients.any(
                (r) =>
                    r.target.chatId == chat &&
                    r.state == BroadcastRecipientState.sending &&
                    r.messageId == null,
              ),
        )) {
      _earlyEvents.add((slot, event));
      if (_earlyEvents.length > 256) _earlyEvents.removeAt(0);
    }
  }

  Future<void> reconcile(String id) async {
    final original = store.task(id);
    if (original == null) return;
    for (var i = 0; i < original.recipients.length; i++) {
      final r = original.recipients[i];
      if (r.state != BroadcastRecipientState.uncertain || r.messageId == null) {
        continue;
      }
      try {
        final response = await gateway.query(original.slot, {
          '@type': 'getMessage',
          'chat_id': r.target.chatId,
          'message_id': r.messageId,
        });
        final t = store.task(id);
        if (t == null) return;
        if (t.recipients[i].state == BroadcastRecipientState.uncertain) {
          _applyMessage(t.recipients[i], response);
          _save(t);
        }
      } catch (_) {
        /* Unknown stays unknown; never infer failure from absence. */
      }
    }
  }

  Future<void> testSend(BroadcastTask prepared, int index) async {
    await _verify(prepared);
    _checkWorker(prepared.slot);
    _workers.add(prepared.slot);
    _workerChanged(prepared.slot);
    try {
      final me = await gateway.query(prepared.slot, {'@type': 'getMe'});
      final chat = await gateway.query(prepared.slot, {
        '@type': 'createPrivateChat',
        'user_id': me['id'],
        'force': false,
      });
      final t = prepared.clone();
      final r = BroadcastRecipient(
        BroadcastTarget(
          chatId: TdBroadcastGateway.number(chat['id']),
          title: '',
        ),
        text: prepared.recipients[index].text,
        sendingId: ++_sendingId,
      );
      final content = await gateway.content(t, r);
      final last = _lastSubmit[t.slot];
      if (last != null) {
        final delay = interval - now().difference(last);
        if (delay > Duration.zero) await Future<void>.delayed(delay);
      }
      _require(t.slot);
      _lastSubmit[t.slot] = now();
      await gateway.send(t, r, content);
    } finally {
      _workers.remove(prepared.slot);
      _workerChanged(prepared.slot);
    }
  }

  bool workerActive(int slot) => _workers.contains(slot);
  bool taskBusy(String id) => _workerTasks.containsValue(id);
  void clearSlot(int slot) {
    final ids = store
        .allTasks()
        .where((t) => t.slot == slot)
        .map((t) => t.id)
        .toList();
    store.clearSlot(slot);
    for (final id in ids) {
      final signal = _taskSignals[id];
      if (signal != null) signal.value++;
    }
    _earlyEvents.removeWhere((e) => e.$1 == slot);
    changed();
  }

  @override
  void dispose() {
    pauseAll('shutdown');
    _disposed = true;
    _notificationTimer?.cancel();
    for (final signal in _taskSignals.values) {
      signal.dispose();
    }
    for (final signal in _accountSignals.values) {
      signal.dispose();
    }
    super.dispose();
  }
}
