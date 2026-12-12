import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_presentation_work.dart';

void main() {
  test('coalesces edits while the initial presentation is in flight', () async {
    final work = NotificationPresentationWork<int>();
    final first = Object();
    final latestEdit = Object();
    var current = first;
    final shown = <Object>[];
    final started = Completer<void>();
    final release = Completer<void>();

    final initial = work.run(
      1,
      latest: () => current,
      present: (value) async {
        shown.add(value);
        if (identical(value, first)) {
          started.complete();
          await release.future;
        }
      },
    );
    await started.future;
    current = Object();
    final edit = work.run(
      1,
      latest: () => current,
      present: (_) async => fail('same notification started concurrently'),
    );
    current = latestEdit;
    expect(identical(initial, edit), isTrue);
    expect(work.isPending(1), isTrue);

    release.complete();
    await initial;
    expect(shown, [first, latestEdit]);
    expect(work.isPending(1), isFalse);
  });

  test(
    'removal stops queued edits without blocking unrelated alerts',
    () async {
      final work = NotificationPresentationWork<int>();
      final first = Object();
      Object? current = first;
      final shown = <Object>[];
      final started = Completer<void>();
      final release = Completer<void>();
      final pending = work.run(
        1,
        latest: () => current,
        present: (value) async {
          shown.add(value);
          started.complete();
          await release.future;
        },
      );
      await started.future;
      current = Object();
      final unrelated = Object();
      await work.run(
        2,
        latest: () => unrelated,
        present: (value) async => shown.add(value),
      );
      current = null;
      release.complete();
      await pending;
      expect(shown, [first, unrelated]);
      expect(work.isPending(1), isFalse);
    },
  );

  test('releases the key after presentation fails', () async {
    final work = NotificationPresentationWork<int>();
    final notification = Object();
    await expectLater(
      work.run(
        1,
        latest: () => notification,
        present: (_) async => throw StateError('native failure'),
      ),
      throwsStateError,
    );
    expect(work.isPending(1), isFalse);
    await work.run(1, latest: () => notification, present: (_) async {});
    expect(work.isPending(1), isFalse);
  });
}
