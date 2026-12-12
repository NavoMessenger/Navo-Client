import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/independent_window_coordinator.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';

CallWindowSnapshot snapshot(int generation, {String phase = 'active'}) =>
    CallWindowSnapshot(
      generation: generation,
      revision: 1,
      callId: 5,
      peerUserId: 8,
      peerName: 'Test peer',
      phase: phase,
      isVideo: false,
      isMuted: true,
      isVideoEnabled: false,
      isScreenSharing: false,
      isIncoming: false,
    );

void main() {
  for (final result in ['failure', 'exception', 'success']) {
    test(
      'close during pending $result cancels opening without a retry',
      () async {
        final lifetime = CallWindowRequestLifetime()..update(snapshot(7));
        final native = Completer<bool>();
        var attempts = 0;
        final opening = IndependentWindowOpenRetrier(retryDelay: Duration.zero)
            .run(
              operation: () {
                attempts++;
                return native.future;
              },
              isCurrent: () => lifetime.isCurrent(7),
            );
        lifetime.close(throughGeneration: 7);
        if (result == 'exception')
          native.completeError(StateError('child closed'));
        else
          native.complete(result == 'success');
        expect(await opening, false);
        expect(attempts, 1);
        expect(lifetime.isCurrent(7), false);
      },
    );
  }
  test(
    'closing during retry delay does not attempt to recreate the window',
    () async {
      final lifetime = CallWindowRequestLifetime()..update(snapshot(7));
      final delay = Completer<void>();
      var attempts = 0;
      final opening = IndependentWindowOpenRetrier(delay: (_) => delay.future)
          .run(
            operation: () async {
              attempts++;
              return false;
            },
            isCurrent: () => lifetime.isCurrent(7),
          );
      await Future<void>.delayed(Duration.zero);
      lifetime.close();
      delay.complete();
      expect(await opening, false);
      expect(attempts, 1);
    },
  );
  test(
    'ending invalidates older snapshots without invalidating the next call',
    () {
      final lifetime = CallWindowRequestLifetime()..update(snapshot(7));
      lifetime.update(snapshot(7, phase: 'ending'));
      lifetime.update(snapshot(7));
      expect(lifetime.isCurrent(7), false);
      lifetime.update(snapshot(8));
      lifetime.close(throughGeneration: 7);
      lifetime.update(snapshot(6));
      expect(lifetime.isCurrent(8), true);
      expect(lifetime.isCurrent(7), false);
    },
  );
  test(
    'group leaving also cancels pending window opens before teardown finishes',
    () {
      final lifetime = CallWindowRequestLifetime()
        ..update(snapshot(7, phase: 'connected'));
      lifetime.update(snapshot(7, phase: 'leaving'));
      expect(lifetime.isCurrent(7), false);
      expect(lifetime.hasActiveCall, false);
    },
  );
  test('replacing a call cancels its pending window result', () {
    final lifetime = CallWindowRequestLifetime()..update(snapshot(7));
    lifetime.update(snapshot(8));
    expect(lifetime.isCurrent(7), false);
    expect(lifetime.isCurrent(8), true);
  });
  test(
    'a real failure on the current call still retries and remains reportable',
    () async {
      final lifetime = CallWindowRequestLifetime()..update(snapshot(7));
      var attempts = 0;
      final opened =
          await IndependentWindowOpenRetrier(retryDelay: Duration.zero).run(
            operation: () async {
              attempts++;
              return false;
            },
            isCurrent: () => lifetime.isCurrent(7),
          );
      expect(opened, false);
      expect(attempts, 2);
      expect(lifetime.isCurrent(7), true);
    },
  );
}
