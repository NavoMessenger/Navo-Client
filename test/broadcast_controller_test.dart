import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_controller.dart';
import 'package:navo/broadcast/broadcast_gateway.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'package:navo/broadcast/broadcast_store.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeGateway implements BroadcastGateway {
  final sent = <BroadcastRecipient>[];
  Future<Map<String, dynamic>> Function(BroadcastTask, BroadcastRecipient)?
  onSend;
  Future<BroadcastCheck> Function(BroadcastTarget)? onCheck;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? onQuery;
  int owner = 42;
  @override
  Future<Map<String, dynamic>> query(int slot, Map<String, dynamic> r) async =>
      onQuery != null ? onQuery!(r) : {'id': owner};
  @override
  Future<BroadcastCheck> check(
    int slot,
    BroadcastKind kind,
    BroadcastTarget t,
    bool photo,
  ) async => onCheck != null
      ? onCheck!(t)
      : BroadcastCheck(
          BroadcastTarget(
            chatId: t.chatId,
            title: t.title,
            topicId: t.topicId,
            name: 'Alice',
          ),
        );
  @override
  Future<Map<String, dynamic>> parse(String source) async => {
    '@type': 'formattedText',
    'text': source,
    'entities': <dynamic>[],
  };
  @override
  Future<Map<String, dynamic>> content(
    BroadcastTask task,
    BroadcastRecipient r,
  ) async => {'@type': 'inputMessageText', 'text': r.text};
  @override
  Future<Map<String, dynamic>> send(
    BroadcastTask task,
    BroadcastRecipient r,
    Map<String, dynamic> content,
  ) async {
    sent.add(r);
    return onSend != null
        ? onSend!(task, r)
        : message(r.target.chatId, r.target.chatId * 100);
  }
}

Map<String, dynamic> message(int chat, int id, {bool pending = false}) => {
  '@type': 'message',
  'chat_id': chat,
  'id': id,
  if (pending) 'sending_state': {'@type': 'messageSendingStatePending'},
};
Map<String, dynamic> success(int chat, int old, int id) => {
  '@type': 'updateMessageSendSucceeded',
  'old_message_id': old,
  'message': message(chat, id),
};

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Condition did not settle');
}

void main() {
  late Directory dir;
  late BroadcastStore store;
  late BroadcastController controller;
  late FakeGateway gateway;
  var foreground = true;
  BroadcastTask draft({
    int slot = 1,
    BroadcastKind kind = BroadcastKind.private,
    int count = 2,
  }) {
    final t = controller.create(
      slot: slot,
      userId: 42,
      accountName: 'Account A',
      kind: kind,
    );
    t.source = 'Hello {{name}}';
    t.fallback = 'friend';
    t.recipients = List.generate(
      count,
      (i) =>
          BroadcastRecipient(BroadcastTarget(chatId: i + 10, title: 'Peer $i')),
    );
    controller.saveDraft(t);
    return t;
  }

  setUp(() {
    foreground = true;
    dir = Directory.systemTemp.createTempSync('navo-broadcast-test-');
    store = BroadcastStore(
      sqlite3.openInMemory(),
      Directory('${dir.path}/attachments'),
    );
    gateway = FakeGateway();
    controller = BroadcastController(
      store: store,
      gateway: gateway,
      canExecute: (_) => foreground,

      interval: Duration.zero,
      resultTimeout: const Duration(milliseconds: 120),
    );
  });
  tearDown(() async {
    controller.pauseAll('test');
    await until(
      () => !controller.workerActive(1) && !controller.workerActive(2),
    );
    controller.dispose();
    store.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'freezes and personalizes each recipient, deduplicates one chat',
    () async {
      final t = draft();
      t.recipients.add(BroadcastRecipient(t.recipients.first.target));
      final prepared = await controller.prepare(t);
      t.source = 'edited later';
      t.recipients.clear();
      expect(prepared.recipients.length, 2);
      expect(prepared.recipients.first.text!['text'], 'Hello Alice');
      await controller.start(prepared);
      await until(() => !controller.workerActive(1));
      expect(store.task(prepared.id)!.state, BroadcastTaskState.finished);
      expect(gateway.sent.length, 2);
      expect(
        store
            .task(prepared.id)!
            .recipients
            .every((r) => r.state == BroadcastRecipientState.sent),
        true,
      );
    },
  );
  test('submission is not final success and next recipient waits', () async {
    gateway.onSend = (_, r) async =>
        message(r.target.chatId, -1, pending: true);
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => store.task(t.id)!.recipients.first.messageId == -1);
    expect(
      store.task(t.id)!.recipients.first.state,
      BroadcastRecipientState.sending,
    );
    expect(gateway.sent.length, 1);
    controller.onUpdate(1, success(10, -1, 123));
    await until(() => gateway.sent.length == 2);
    controller.onUpdate(1, success(11, -1, 124));
    await until(() => !controller.workerActive(1));
    expect(store.task(t.id)!.recipients.map((r) => r.messageId), [123, 124]);
  });
  test(
    'final event arriving before response is replayed exactly once',
    () async {
      gateway.onSend = (_, r) async {
        controller.onUpdate(1, success(r.target.chatId, -3, 777));
        return message(r.target.chatId, -3, pending: true);
      };
      final t = await controller.prepare(draft(count: 1));
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      expect(
        store.task(t.id)!.recipients.single.state,
        BroadcastRecipientState.sent,
      );
      controller.onUpdate(1, success(10, -3, 777));
      expect(gateway.sent.length, 1);
    },
  );
  test(
    'wrong account and unrelated messages cannot settle a submission',
    () async {
      gateway.onSend = (_, r) async =>
          message(r.target.chatId, -5, pending: true);
      final t = await controller.prepare(draft(count: 1));
      await controller.start(t);
      await until(() => store.task(t.id)!.recipients.single.messageId == -5);
      controller.onUpdate(2, success(10, -5, 77));
      controller.onUpdate(1, success(99, -5, 77));
      expect(
        store.task(t.id)!.recipients.single.state,
        BroadcastRecipientState.sending,
      );
      controller.onUpdate(1, success(10, -5, 77));
      await until(() => !controller.workerActive(1));
    },
  );
  test(
    'pause stops subsequent recipients but records current success',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      gateway.onSend = (_, r) => gate.future;
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => gateway.sent.isNotEmpty);
      controller.pause(t.id);
      gate.complete(message(10, 100));
      await until(() => !controller.workerActive(1));
      expect(gateway.sent.length, 1);
      expect(store.task(t.id)!.state, BroadcastTaskState.paused);
      expect(
        store.task(t.id)!.recipients.first.state,
        BroadcastRecipientState.sent,
      );
      expect(
        store.task(t.id)!.recipients.last.state,
        BroadcastRecipientState.pending,
      );
    },
  );
  test(
    'cancel keeps final current result and cancels remaining work',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      gateway.onSend = (_, _) => gate.future;
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => gateway.sent.isNotEmpty);
      controller.cancel(t.id);
      gate.complete(message(10, 100));
      await until(() => !controller.workerActive(1));
      final saved = store.task(t.id)!;
      expect(saved.state, BroadcastTaskState.cancelled);
      expect(saved.recipients.first.state, BroadcastRecipientState.sent);
      expect(saved.recipients.last.state, BroadcastRecipientState.cancelled);
    },
  );
  test(
    'timeout pauses and never automatically resends an uncertain recipient',
    () async {
      gateway.onSend = (_, r) async =>
          message(r.target.chatId, -7, pending: true);
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      expect(store.task(t.id)!.state, BroadcastTaskState.paused);
      expect(
        store.task(t.id)!.recipients.first.state,
        BroadcastRecipientState.uncertain,
      );
      await expectLater(
        controller.resume(t.id, retryFailed: true),
        throwsA(isA<BroadcastError>()),
      );
      expect(gateway.sent.length, 1);
      controller.onUpdate(1, success(10, -7, 700));
      expect(
        store.task(t.id)!.recipients.first.state,
        BroadcastRecipientState.sent,
      );
    },
  );
  test('request exception leaves a durable uncertain intent', () async {
    gateway.onSend = (_, _) async => throw TimeoutException('response lost');
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    final saved = store.task(t.id)!;
    expect(saved.recipients.first.sendingId, isNotNull);
    expect(saved.recipients.first.state, BroadcastRecipientState.uncertain);
    expect(saved.state, BroadcastTaskState.paused);
    expect(gateway.sent.length, 1);
  });
  test('ambiguous server timeout is not a retryable final failure', () async {
    gateway.onSend = (_, _) async =>
        throw BroadcastError('Timeout expired', code: 500);
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(
      store.task(t.id)!.recipients.first.state,
      BroadcastRecipientState.uncertain,
    );
    expect(gateway.sent.length, 1);
  });
  test(
    'manual handling permits other recipients, not resend of uncertain item',
    () async {
      gateway.onSend = (_, _) async => throw TimeoutException('lost');
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      controller.markHandled(t.id, t.recipients.first.target.key);
      gateway.onSend = null;
      await controller.resume(t.id);
      await until(() => !controller.workerActive(1));
      expect(gateway.sent.map((r) => r.target.chatId), [10, 11]);
      expect(
        store.task(t.id)!.recipients.first.state,
        BroadcastRecipientState.uncertain,
      );
    },
  );
  test('account background during preflight prevents submission', () async {
    final t = await controller.prepare(draft());
    final checked = Completer<BroadcastCheck>();
    gateway.onCheck = (_) => checked.future;
    await controller.start(t);
    foreground = false;
    checked.complete(BroadcastCheck(t.recipients.first.target));
    await until(() => !controller.workerActive(1));
    expect(gateway.sent, isEmpty);
    expect(store.task(t.id)!.state, BroadcastTaskState.paused);
  });
  test('account mismatch refuses start without submitting', () async {
    final t = await controller.prepare(draft());
    gateway.owner = 999;
    await expectLater(controller.start(t), throwsA(isA<BroadcastError>()));
    expect(gateway.sent, isEmpty);
  });
  test('duplicate concurrent starts cannot create a second worker', () async {
    gateway.onSend = (_, r) async =>
        message(r.target.chatId, -1, pending: true);
    final t = await controller.prepare(draft(count: 1));
    final results = await Future.wait([
      controller.start(t.clone()).then((_) => true).catchError((_) => false),
      controller.start(t.clone()).then((_) => true).catchError((_) => false),
    ]);
    expect(results.where((r) => r).length, 1);
    await until(() => !controller.workerActive(1));
    expect(gateway.sent.length, 1);
  });
  test('paid recipients skip with zero send requests', () async {
    gateway.onCheck = (t) async => BroadcastCheck(t, reason: 'paid');
    final t = await controller.prepare(draft());
    expect(
      t.recipients.every((r) => r.state == BroadcastRecipientState.skipped),
      true,
    );
    await expectLater(controller.start(t), throwsA(isA<BroadcastError>()));
    expect(gateway.sent, isEmpty);
  });
  test('permissions are rechecked before each submission', () async {
    final t = await controller.prepare(draft());
    gateway.onCheck = (t) async => BroadcastCheck(t, reason: 'cannotSend');
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(gateway.sent, isEmpty);
    expect(
      store
          .task(t.id)!
          .recipients
          .every((r) => r.state == BroadcastRecipientState.skipped),
      true,
    );
  });
  test('account flood wait pauses task and records deadline', () async {
    gateway.onSend = (_, _) async =>
        throw BroadcastError('FLOOD_WAIT_30', code: 429);
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(store.task(t.id)!.state, BroadcastTaskState.paused);
    expect(
      store.task(t.id)!.retryAt,
      greaterThan(DateTime.now().millisecondsSinceEpoch),
    );
    await expectLater(
      controller.resume(t.id, retryFailed: true),
      throwsA(isA<BroadcastError>()),
    );
    expect(gateway.sent.length, 1);
  });
  test('slow mode only delays the affected recipient', () async {
    gateway.onSend = (_, r) async {
      if (r.target.chatId == 10) {
        throw BroadcastError('SLOWMODE_WAIT_30', code: 429);
      }
      return message(11, 1);
    };
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(gateway.sent.length, 2);
    expect(store.task(t.id)!.recipients.first.retryAt, greaterThan(0));
    expect(
      store.task(t.id)!.recipients.last.state,
      BroadcastRecipientState.sent,
    );
  });
  test('three consecutive final failures stop remaining recipients', () async {
    gateway.onSend = (_, _) async =>
        throw BroadcastError('CHAT_WRITE_FORBIDDEN', code: 403);
    final t = await controller.prepare(draft(count: 5));
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(gateway.sent.length, 3);
    expect(store.task(t.id)!.state, BroadcastTaskState.paused);
  });
  test('failed-only retry never repeats successful recipients', () async {
    gateway.onSend = (_, r) async {
      if (r.target.chatId == 10) {
        throw BroadcastError('CHAT_WRITE_FORBIDDEN', code: 403);
      }
      return message(11, 1);
    };
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    gateway.onSend = null;
    await controller.resume(t.id, retryFailed: true);
    await until(() => !controller.workerActive(1));
    expect(gateway.sent.map((r) => r.target.chatId), [10, 11, 10]);
  });
  test(
    'deleting account while a response is in flight cannot recreate records',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      gateway.onSend = (_, _) => gate.future;
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => gateway.sent.isNotEmpty);
      controller.clearSlot(1);
      gate.complete(message(10, 1));
      await until(() => !controller.workerActive(1));
      expect(store.allTasks(), isEmpty);
    },
  );
  test(
    'editing after start is rejected and new drafts remain available',
    () async {
      final t = await controller.prepare(draft(count: 1));
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      expect(() => controller.saveDraft(t), throwsA(isA<BroadcastError>()));
      expect(draft().state, BroadcastTaskState.draft);
    },
  );
  test(
    'name variables are private-only and length checked after substitution',
    () async {
      await expectLater(
        controller.prepare(draft(kind: BroadcastKind.group)),
        throwsA(isA<BroadcastError>()),
      );
      final t = draft();
      t.source = List.filled(1000, '{{name}}').join();
      final p = await controller.prepare(t);
      expect(p.recipients.first.reason, 'tooLong');
    },
  );
  test(
    'a second task on the same account waits for the first worker',
    () async {
      final first = await controller.prepare(draft(count: 1));
      final second = await controller.prepare(draft(count: 1));
      gateway.onSend = (_, r) async =>
          message(r.target.chatId, -1, pending: true);
      await controller.start(first);
      await expectLater(
        controller.start(second),
        throwsA(isA<BroadcastError>()),
      );
      await until(() => !controller.workerActive(1));
    },
  );
  test(
    'copy produces a new editable draft with fresh recipient state',
    () async {
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      final copy = controller.copy(t.id);
      expect(copy.id, isNot(t.id));
      expect(copy.state, BroadcastTaskState.draft);
      expect(
        copy.recipients.every(
          (r) =>
              r.state == BroadcastRecipientState.pending && r.messageId == null,
        ),
        true,
      );
    },
  );
  test('submission interval applies to sequential recipients', () async {
    controller.dispose();
    controller = BroadcastController(
      store: store,
      gateway: gateway,
      canExecute: (_) => true,

      interval: const Duration(milliseconds: 40),
    );
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    final recipients = store.task(t.id)!.recipients;
    expect(
      recipients.last.submittedAt - recipients.first.submittedAt,
      greaterThanOrEqualTo(40),
    );
  });
  test('preparation freezes mutable drafts before its first await', () async {
    final t = draft();
    final future = controller.prepare(t);
    t.source = 'Edited after confirmation';
    t.recipients.clear();
    final prepared = await future;
    expect(prepared.source, 'Hello {{name}}');
    expect(prepared.recipients.length, 2);
  });
  test(
    'plain text preserves punctuation and automatically discovered links',
    () async {
      final t = draft(count: 1)..source = 'Hello! https://example.com.';
      final prepared = await controller.prepare(t);
      expect(prepared.recipients.single.text!['text'], t.source);
    },
  );
  test(
    'numeric rate limit and retry_after metadata pause the entire task',
    () async {
      gateway.onSend = (_, r) async => {
        ...message(r.target.chatId, 77),
        'sending_state': {
          '@type': 'messageSendingStateFailed',
          'error': {'code': 429, 'message': 'Rate limited'},
          'can_retry': true,
          'retry_after': 30.5,
        },
      };
      final t = await controller.prepare(draft());
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      final saved = store.task(t.id)!;
      expect(saved.state, BroadcastTaskState.paused);
      expect(
        saved.retryAt,
        greaterThan(DateTime.now().millisecondsSinceEpoch + 29000),
      );
      expect(gateway.sent.length, 1);
    },
  );
  test(
    'final sending failure forbidding current sender is never retried',
    () async {
      gateway.onSend = (_, r) async => {
        ...message(r.target.chatId, 77),
        'sending_state': {
          '@type': 'messageSendingStateFailed',
          'error': {'code': 400, 'message': 'SENDER_INVALID'},
          'can_retry': false,
          'need_another_sender': true,
        },
      };
      final t = await controller.prepare(draft(count: 1));
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      expect(store.task(t.id)!.recipients.single.retryAllowed, false);
      await expectLater(
        controller.resume(t.id, retryFailed: true),
        throwsA(isA<BroadcastError>()),
      );
      expect(gateway.sent.length, 1);
    },
  );
  test(
    'late required Stars metadata skips without authorizing payment',
    () async {
      gateway.onSend = (_, r) async => {
        ...message(r.target.chatId, 77),
        'sending_state': {
          '@type': 'messageSendingStateFailed',
          'error': {'code': 400, 'message': 'ALLOW_PAYMENT_REQUIRED'},
          'required_paid_message_star_count': 5,
          'can_retry': true,
        },
      };
      final t = await controller.prepare(draft(count: 1));
      await controller.start(t);
      await until(() => !controller.workerActive(1));
      expect(
        store.task(t.id)!.recipients.single.state,
        BroadcastRecipientState.skipped,
      );
      expect(store.task(t.id)!.recipients.single.reason, 'paid');
    },
  );
  test('human-readable account rate limit honors its retry deadline', () async {
    gateway.onSend = (_, _) async =>
        throw BroadcastError('Too Many Requests: retry after 30', code: 429);
    final t = await controller.prepare(draft());
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(store.task(t.id)!.state, BroadcastTaskState.paused);
    expect(
      store.task(t.id)!.retryAt,
      greaterThan(DateTime.now().millisecondsSinceEpoch),
    );
    expect(gateway.sent.length, 1);
  });
  test('historical Plus pause resumes without an entitlement gate', () async {
    final t = await controller.prepare(draft(count: 1));
    t.state = BroadcastTaskState.paused;
    t.reason = 'plusRequired';
    store.save(t);
    await controller.resume(t.id);
    await until(() => !controller.workerActive(1));
    expect(store.task(t.id)!.state, BroadcastTaskState.finished);
    expect(gateway.sent.length, 1);
  });
  test(
    'submission readiness rejects unresolved results before prompting',
    () async {
      final t = await controller.prepare(draft());
      t.state = BroadcastTaskState.paused;
      t.recipients.first.state = BroadcastRecipientState.uncertain;
      t.recipients.last.state = BroadcastRecipientState.failed;
      t.recipients.last.retryAllowed = true;
      store.save(t);
      await expectLater(
        controller.checkSubmission(t, retry: true),
        throwsA(
          isA<BroadcastError>().having(
            (e) => e.reason,
            'reason',
            'resolveUncertain',
          ),
        ),
      );
      expect(gateway.sent, isEmpty);
    },
  );
  test('task observers see worker completion and account removal', () async {
    final t = await controller.prepare(draft(count: 1));
    final busyStates = <bool>[];
    controller
        .taskChanges(t.id)
        .addListener(() => busyStates.add(controller.workerActive(1)));
    await controller.start(t);
    await until(() => !controller.workerActive(1));
    expect(busyStates.last, false);
    var removed = false;
    controller
        .taskChanges(t.id)
        .addListener(() => removed = store.task(t.id) == null);
    controller.clearSlot(1);
    expect(removed, true);
  });
  test(
    'pending local draft can flush after account switch without sending',
    () async {
      final t = draft(count: 1);
      foreground = false;
      t.source = 'Latest edit';
      controller.saveDraft(t);
      expect(store.task(t.id)!.source, 'Latest edit');
      expect(gateway.sent, isEmpty);
      await expectLater(controller.start(t), throwsA(isA<BroadcastError>()));
      final wrongOwner = BroadcastTask.fromJson({...t.toJson(), 'userId': 99});
      expect(
        () => controller.saveDraft(wrongOwner),
        throwsA(isA<BroadcastError>()),
      );
    },
  );
}
