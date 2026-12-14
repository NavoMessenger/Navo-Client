import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/tgcalls_media_engine.dart';

CallReadyConfig config(int session) => CallReadyConfig(
  callId: session,
  session: session,
  servers: [],
  encryptionKey: Uint8List(256),
  config: '',
  customParameters: '',
  libraryVersions: [],
  isOutgoing: true,
  isVideo: false,
  allowP2p: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('navo/call_media');
  const events = MethodChannel('navo/call_media/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  Completer<void>? share;
  Completer<void>? release;
  setUp(() {
    calls.clear();
    share = null;
    release = null;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(
        call.method == 'start'
            ? 'start:${call.arguments['config']['session']}'
            : call.method,
      );
      if (call.method == 'startScreenShare') await share?.future;
      if (call.method == 'stop') await release?.future;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockMethodCallHandler(events, null);
  });
  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('idle engines do not keep native event handlers alive', () async {
    final subscriptions = <String>[];
    messenger.setMockMethodCallHandler(events, (call) async {
      subscriptions.add(call.method);
      return null;
    });
    final engine = TgcallsMediaEngine();
    await flush();
    expect(subscriptions, isEmpty);
    for (var session = 1; session <= 2; ++session) {
      await engine.start(config(session));
      await engine.stop();
    }
    await engine.dispose();
    await flush();
    expect(subscriptions, ['listen', 'cancel', 'listen', 'cancel']);
  });

  test(
    'a second call waits for pending share and the full native release',
    () async {
      final engine = TgcallsMediaEngine();
      await engine.start(config(1));
      share = Completer<void>();
      final sharing = engine.startScreenShare('screen');
      await flush();
      release = Completer<void>();
      final stopping = engine.stop();
      final starting = engine.start(config(2));
      await flush();
      expect(calls, ['start:1', 'startScreenShare']);
      share!.complete();
      await sharing;
      await flush();
      expect(calls, ['start:1', 'startScreenShare', 'stop']);
      release!.complete();
      await stopping;
      await starting;
      expect(calls.last, 'start:2');
      await engine.dispose();
    },
  );

  test(
    'queued controls from the old call cannot mutate the next call',
    () async {
      final engine = TgcallsMediaEngine();
      await engine.start(config(1));
      share = Completer<void>();
      final sharing = engine.startScreenShare('screen');
      await flush();
      final stale = engine.setMuted(true);
      final rejected = expectLater(
        stale,
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      final stopping = engine.stop();
      final starting = engine.start(config(2));
      share!.complete();
      await Future.wait([sharing, rejected, stopping, starting]);
      expect(calls, ['start:1', 'startScreenShare', 'stop', 'start:2']);
      await engine.dispose();
    },
  );

  test(
    '30 calls release once per session including duplicate stop and dispose',
    () async {
      final engine = TgcallsMediaEngine();
      for (int session = 1; session <= 30; ++session) {
        await engine.start(config(session));
        await engine.startScreenShare('screen');
        await engine.stopScreenShare();
        await Future.wait([engine.stop(), engine.stop()]);
        expect(TgcallsMediaEngine.activeSession, isNull);
      }
      await engine.dispose();
      expect(calls.where((c) => c == 'stop'), hasLength(30));
    },
  );

  test(
    'disposing an old engine preserves the new native call and events',
    () async {
      int listens = 0;
      int cancels = 0;
      messenger.setMockMethodCallHandler(events, (call) async {
        if (call.method == 'listen') listens++;
        if (call.method == 'cancel') cancels++;
        return null;
      });
      final old = TgcallsMediaEngine();
      await old.start(config(1));
      final current = TgcallsMediaEngine();
      await current.start(config(2));
      final states = <String>[];
      current.onConnectionState = states.add;
      await old.dispose();
      expect(calls, ['start:1', 'start:2']);
      expect(listens, 1);
      expect(cancels, 0);
      await messenger.handlePlatformMessage(
        'navo/call_media/events',
        const StandardMethodCodec().encodeSuccessEnvelope({
          'session': 2,
          'type': 'state',
          'state': 'CONNECTED',
        }),
        (_) {},
      );
      await flush();
      expect(states, ['connected']);
      await current.dispose();
      expect(cancels, 1);
    },
  );
}
