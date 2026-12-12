import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/src/operation_serial.dart';

void main() {
  test('native operations execute in FIFO order without overlap', () async {
    final serial = AsyncOperationSerial();
    final firstGate = Completer<void>();
    final log = <String>[];
    var active = 0;
    var peak = 0;

    final first = serial.run(() async {
      active += 1;
      peak = active > peak ? active : peak;
      log.add('first-start');
      await firstGate.future;
      log.add('first-end');
      active -= 1;
      return 1;
    });
    final second = serial.run(() async {
      active += 1;
      peak = active > peak ? active : peak;
      log.add('second');
      active -= 1;
      return 2;
    });

    await Future<void>.delayed(Duration.zero);
    expect(log, <String>['first-start']);
    expect(serial.pending, 2);
    firstGate.complete();

    expect(await first, 1);
    expect(await second, 2);
    await serial.drained;
    expect(log, <String>['first-start', 'first-end', 'second']);
    expect(peak, 1);
    expect(serial.pending, 0);
  });

  test('one failed operation does not poison a later release', () async {
    final serial = AsyncOperationSerial();
    final failed = serial.run<void>(() async => throw StateError('create'));
    final released = serial.run(() async => 'released');

    await expectLater(failed, throwsStateError);
    expect(await released, 'released');
    await serial.drained;
  });
}
