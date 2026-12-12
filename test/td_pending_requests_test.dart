import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_pending_requests.dart';

void main() {
  testWidgets('an outstanding request wakes only at its deadline', (
    tester,
  ) async {
    final requests = TdPendingRequests(now: tester.binding.clock.now);
    var wakeups = 0;
    final request = runZoned(
      () => requests.add(
        'long',
        clientId: 1,
        operation: 'downloadFile',
        timeout: const Duration(seconds: 45),
      ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            parent.createTimer(zone, duration, () {
              wakeups++;
              callback();
            }),
      ),
    );
    final failure = expectLater(
      request.completer.future,
      throwsA(
        isA<TimeoutException>().having(
          (error) => error.duration,
          'duration',
          const Duration(seconds: 45),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 44));
    expect(wakeups, 0);
    expect(requests.oldestAge, const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await failure;
    expect(wakeups, 1);
    expect(requests.length, 0);
    expect(requests.take('long'), isNull);
  });

  testWidgets('shorter requests rearm the timer while longer replies survive', (
    tester,
  ) async {
    final requests = TdPendingRequests(now: tester.binding.clock.now);
    final long = requests.add(
      'long',
      clientId: 1,
      operation: 'getChats',
      timeout: const Duration(seconds: 45),
    );
    await tester.pump(const Duration(seconds: 2));
    final short = requests.add(
      'short',
      clientId: 2,
      operation: 'getMe',
      timeout: const Duration(milliseconds: 300),
    );
    final timedOut = expectLater(
      short.completer.future,
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(milliseconds: 299));
    expect(short.completer.isCompleted, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    await timedOut;
    expect(requests.length, 1);
    expect(requests.take('long'), same(long));
    long.completer.complete({'@type': 'ok'});
    expect(await long.completer.future, {'@type': 'ok'});
  });

  testWidgets('client and recovery cancellations preserve unrelated requests', (
    tester,
  ) async {
    final requests = TdPendingRequests(now: tester.binding.clock.now);
    TdPendingRequest add(String key, int clientId, String type) => requests.add(
      key,
      clientId: clientId,
      operation: type,
      timeout: const Duration(seconds: 45),
    );
    final closed = add('closed', 1, 'sendMessage');
    final stale = add('stale', 2, 'getChat');
    final alive = add('alive', 2, 'sendMessage');
    final closedResult = expectLater(closed.completer.future, throwsStateError);
    final staleResult = expectLater(stale.completer.future, throwsStateError);
    requests.failWhere((id, _) => id == 1, StateError('closed'));
    requests.failWhere((_, type) => type == 'getChat', StateError('wake'));
    await closedResult;
    await staleResult;
    expect(requests.length, 1);
    expect(requests.take('closed'), isNull);
    expect(requests.take('stale'), isNull);
    expect(requests.take('alive'), same(alive));
    alive.completer.complete({'@type': 'ok'});
    await tester.pump(const Duration(minutes: 1));
    expect(requests.oldestAge, Duration.zero);
  });

  testWidgets('an early reply leaves a later deadline armed', (tester) async {
    final requests = TdPendingRequests(now: tester.binding.clock.now);
    final early = requests.add(
      'early',
      clientId: 1,
      operation: 'getMe',
      timeout: const Duration(seconds: 2),
    );
    final later = requests.add(
      'later',
      clientId: 1,
      operation: 'sendMessage',
      timeout: const Duration(seconds: 8),
    );
    final failure = expectLater(
      later.completer.future,
      throwsA(isA<TimeoutException>()),
    );
    requests.take('early')!.completer.complete({'@type': 'ok'});
    expect(await early.completer.future, {'@type': 'ok'});
    await tester.pump(const Duration(seconds: 2));
    expect(requests.length, 1);
    await tester.pump(const Duration(seconds: 6));
    await failure;
    expect(requests.length, 0);
  });
}
