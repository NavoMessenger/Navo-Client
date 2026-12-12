import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/desktop_aux/desktop_aux_peer.dart';

void main() {
  test('startup tolerates a child starting before host registration', () async {
    var calls = 0;
    final result = await invokeDesktopAuxStartup<bool>(
      () async {
        calls++;
        if (calls == 1) {
          throw WindowChannelException('CHANNEL_UNREGISTERED', 'no peer');
        }
        if (calls == 2) return null; // Host has not recorded ownership yet.
        return false; // A valid response: call audio is unoccupied.
      },
      accepted: (value) => value != null,
      delay: (_) async {},
    );
    expect(result, isFalse);
    expect(calls, 3);
  });

  test(
    'ready notification waits for an explicit host acknowledgement',
    () async {
      var calls = 0;
      expect(
        await invokeDesktopAuxStartup<bool>(
          () async => ++calls == 3 ? true : null,
          accepted: (value) => value == true,
          delay: (_) async {},
        ),
        isTrue,
      );
      expect(calls, 3);
    },
  );

  test('startup does not retry a closed engine', () async {
    var calls = 0;
    await expectLater(
      invokeDesktopAuxStartup<bool>(() async {
        calls++;
        throw WindowChannelException('WINDOW_CLOSED', 'closed');
      }, delay: (_) async {}),
      throwsA(isA<WindowChannelException>()),
    );
    expect(calls, 1);
  });

  test('unacknowledged startup is bounded', () async {
    var calls = 0;
    await expectLater(
      invokeDesktopAuxStartup<bool>(
        () async {
          calls++;
          return null;
        },
        accepted: (value) => value == true,
        attempts: 3,
        delay: (_) async {},
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(calls, 3);
  });

  test(
    'hidden children are shown after content delivery and before frame wait',
    () {
      final source = File(
        'lib/desktop_aux/desktop_aux_window_host.dart',
      ).readAsStringSync();
      for (final kind in ['media', 'call']) {
        final send = source.indexOf("stage = '$kind.sendSnapshot'");
        final show = source.indexOf("stage = '$kind.show'", send);
        final frame = source.indexOf("stage = '$kind.waitContentReady'", send);
        expect(send, greaterThanOrEqualTo(0));
        expect(show, greaterThan(send));
        expect(frame, greaterThan(show));
      }
    },
  );
}
