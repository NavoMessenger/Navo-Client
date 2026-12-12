import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/firebase_push_background.dart';

void main() {
  test(
    'a concurrent background callback does not reuse another temporary TDLib runtime',
    () async {
      final gate = AndroidTemporaryPushRuntimeGate();
      final closing = Completer<bool>();
      final first = gate.run(() => closing.future);
      var entered = false;
      expect(
        await gate.run(() async {
          entered = true;
          return true;
        }),
        isNull,
      );
      expect(entered, false);
      closing.complete(true);
      expect(await first, true);
      expect(await gate.run(() async => true), true);
      await expectLater(
        gate.run<void>(() async => throw StateError('failed')),
        throwsStateError,
      );
      expect(await gate.run(() async => true), true);
    },
  );
  test(
    'presentation completes before a temporary runtime releases ownership',
    () async {
      final gate = AndroidTemporaryPushRuntimeGate();
      final cleanupStarted = Completer<void>();
      final release = Completer<void>();
      final events = <String>[];
      final processing = gate.run(
        () async {
          events.add('fallback submitted');
          return true;
        },
        cleanup: () async {
          events.add('cleanup started');
          cleanupStarted.complete();
          await release.future;
        },
      );

      await cleanupStarted.future;
      expect(events, ['fallback submitted', 'cleanup started']);
      expect(await gate.run(() async => true), isNull);
      release.complete();
      expect(await processing, true);
      expect(await gate.run(() async => true), true);
    },
  );

  test('normalizes Telegram structured fields carried as FCM strings', () {
    expect(
      firebaseMessageDataToTdPayload(
        data: const {
          'loc_key': 'MESSAGE_TEXT',
          'loc_args': '["Taylor","hello"]',
          'custom': '{"from_id":17,"msg_id":34}',
        },
      ),
      const {
        'loc_key': 'MESSAGE_TEXT',
        'loc_args': ['Taylor', 'hello'],
        'custom': {'from_id': 17, 'msg_id': 34},
      },
    );
    expect(
      firebaseMessageDataToTdPayload(
        data: const {'p': 'opaque', 'custom': 'invalid'},
      ),
      const {'p': 'opaque', 'custom': 'invalid'},
    );
  });

  test('creates the flat encrypted TDLib FCM payload', () {
    final sent = DateTime.fromMillisecondsSinceEpoch(
      1234567890123,
      isUtc: true,
    );
    final payload = firebaseMessageDataToTdPayload(
      data: const {'p': 'encrypted-payload'},
      sentTime: sent,
    );

    expect(payload, {
      'p': 'encrypted-payload',
      'google.sent_time': 1234567890123,
    });
    expect(payload, isNot(contains('data')));
  });

  test('does not overwrite Firebase supplied sent time', () {
    final payload = firebaseMessageDataToTdPayload(
      data: const {'p': 'payload', 'google.sent_time': '42'},
      sentTime: DateTime.fromMillisecondsSinceEpoch(99),
    );
    expect(payload['google.sent_time'], '42');
    expect(
      remoteMessageSentAt(
        const RemoteMessage(data: {'google.sent_time': '42'}),
      ),
      DateTime.fromMillisecondsSinceEpoch(42, isUtc: true),
    );
  });

  test('remote digest is stable across Firebase metadata changes', () {
    final first = normalizedRemotePayloadDigest(const {
      'p': 'encrypted-payload',
      'google.sent_time': 1,
    });
    final second = normalizedRemotePayloadDigest(const {
      'google.sent_time': 2,
      'p': 'encrypted-payload',
    });
    expect(first, second);
    expect(first, hasLength(64));
  });

  test('generic notification is only needed for data-only delivery', () {
    const dataOnly = RemoteMessage(data: {'p': 'payload'});
    const systemPresented = RemoteMessage(
      data: {'p': 'payload'},
      notification: RemoteNotification(title: 'Navo'),
    );

    expect(shouldShowGenericFcmNotification(dataOnly), isTrue);
    expect(shouldShowGenericFcmNotification(systemPresented), isFalse);
    expect(backgroundNotificationIdForReceiver(77), isNot(0));
    expect(
      backgroundNotificationIdForReceiver(77),
      backgroundNotificationIdForReceiver(77),
    );
  });
  test(
    'control and explicit call wakes do not surface as message fallbacks',
    () {
      for (final marker in [
        'MESSAGE_DELETED',
        'READ_HISTORY',
        'SILENT_WAKE',
        'PHONE_CALL_REQUEST',
      ]) {
        expect(
          shouldShowGenericFcmNotification(
            RemoteMessage(data: {'loc_key': marker}),
          ),
          isFalse,
          reason: marker,
        );
      }
      expect(shouldShowGenericFcmNotification(const RemoteMessage()), isFalse);
    },
  );
}
