import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/tgcalls_media_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const method = MethodChannel('navo/call_media');
  const events = MethodChannel('navo/call_media/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(method, (_) async => null);
    messenger.setMockMethodCallHandler(events, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(method, null);
    messenger.setMockMethodCallHandler(events, null);
    TgcallsMediaEngine.remoteVideoSize.value = null;
  });
  Future<void> emit(Map<String, dynamic> event) async {
    await messenger.handlePlatformMessage(
      'navo/call_media/events',
      const StandardMethodCodec().encodeSuccessEnvelope(event),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'hanging up while mobile consent is pending invalidates the grant',
    () async {
      final engine = TgcallsMediaEngine();
      final consent = Completer<bool>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(method, (call) async {
        calls.add(call.method);
        if (call.method == 'prepareScreenShare') return consent.future;
        return null;
      });
      await engine.start(
        CallReadyConfig(
          callId: 22,
          session: 10,
          servers: [],
          encryptionKey: Uint8List(256),
          config: '',
          customParameters: '',
          libraryVersions: [],
          isOutgoing: true,
          isVideo: false,
          allowP2p: true,
        ),
      );
      final share = engine.startScreenShare('mobile');
      await Future<void>.delayed(Duration.zero);
      await engine.stop().timeout(const Duration(seconds: 2));
      consent.complete(true);
      await expectLater(share, throwsA(isA<PlatformException>()));
      expect(calls, containsAllInOrder(['prepareScreenShare', 'stop']));
      expect(calls, isNot(contains('startScreenShare')));
      await engine.dispose();
    },
  );

  test('mobile screen interruption is scoped to the active call', () async {
    final engine = TgcallsMediaEngine();
    var interruptions = 0;
    engine.onScreenShareStopped = () => interruptions++;
    final calls = <String>[];
    var granted = false;
    messenger.setMockMethodCallHandler(method, (call) async {
      calls.add(call.method);
      if (call.method == 'prepareScreenShare') return granted;
      return null;
    });
    await engine.start(
      CallReadyConfig(
        callId: 23,
        session: 11,
        servers: [],
        encryptionKey: Uint8List(256),
        config: '',
        customParameters: '',
        libraryVersions: [],
        isOutgoing: true,
        isVideo: false,
        allowP2p: true,
      ),
    );
    await expectLater(
      engine.startScreenShare('mobile'),
      throwsA(isA<ScreenShareCancelled>()),
    );
    expect(calls, isNot(contains('startScreenShare')));
    granted = true;
    await engine.startScreenShare('mobile');
    expect(calls.last, 'startScreenShare');
    await emit({'session': 10, 'type': 'screenShareStopped'});
    expect(interruptions, 0);
    await emit({'session': 11, 'type': 'screenShareStopped'});
    expect(interruptions, 1);
    await engine.stop();
    await engine.dispose();
  });

  test(
    'old native state frames and signaling cannot enter a new lease',
    () async {
      final engine = TgcallsMediaEngine();
      final states = <String>[];
      var signals = 0;
      engine.onConnectionState = states.add;
      engine.onSignalingData = (_) => signals++;
      await engine.start(
        CallReadyConfig(
          callId: 7,
          session: 42,
          servers: [],
          encryptionKey: Uint8List(256),
          config: '',
          customParameters: '',
          libraryVersions: [],
          isOutgoing: true,
          isVideo: false,
          allowP2p: true,
        ),
      );
      await emit({'session': 41, 'type': 'state', 'state': 'CONNECTED'});
      await emit({
        'session': 41,
        'type': 'videoSize',
        'role': 'remote',
        'width': 640,
        'height': 480,
      });
      await emit({'session': 41, 'type': 'signaling', 'data': Uint8List(1)});
      expect(states, isEmpty);
      expect(signals, 0);
      expect(TgcallsMediaEngine.remoteVideoSize.value, isNull);
      await emit({'session': 42, 'type': 'state', 'state': 'CONNECTED'});
      expect(states, ['connected']);
      const size = {
        'session': 42,
        'type': 'videoSize',
        'role': 'remote',
        'width': 640,
        'height': 480,
      };
      await emit(size);
      expect(TgcallsMediaEngine.remoteVideoSize.value, isNotNull);
      await emit({'session': 41, 'type': 'remoteVideoStopped'});
      expect(TgcallsMediaEngine.remoteVideoSize.value, isNotNull);
      await emit({'session': 42, 'type': 'remoteVideoStopped'});
      expect(TgcallsMediaEngine.remoteVideoSize.value, isNull);
      await emit(size);
      expect(TgcallsMediaEngine.remoteVideoSize.value, isNotNull);
      await engine.stop();
      await emit({'session': 42, 'type': 'state', 'state': 'FAILED'});
      expect(states, ['connected']);
      await engine.dispose();
    },
  );
}
