import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/desktop_aux/desktop_aux_peer.dart';

void main() {
  test(
    'a second open cannot suspend a generation while its first replacement runs',
    () async {
      final queue = DesktopAuxOperationQueue();
      final drain = Completer<void>();
      final events = <String>[];
      final first = queue.run(() async {
        events.add('suspend old');
        await drain.future;
        events.add('replace first');
      });
      final second = queue.run(() async => events.add('replace second'));
      await Future<void>.delayed(Duration.zero);
      expect(events, ['suspend old']);
      drain.complete();
      await Future.wait([first, second]);
      expect(events, ['suspend old', 'replace first', 'replace second']);
    },
  );
  test('a failed old engine does not poison the next open', () async {
    final queue = DesktopAuxOperationQueue();
    final failure = queue.run<bool>(() async => throw StateError('closed'));
    final next = queue.run(() async => true);
    await expectLater(failure, throwsStateError);
    expect(await next, isTrue);
  });
}
