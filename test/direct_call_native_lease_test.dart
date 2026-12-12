import 'dart:async';
import 'dart:typed_data';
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
      await engine.stop();
      await emit({'session': 42, 'type': 'state', 'state': 'FAILED'});
      expect(states, ['connected']);
      await engine.dispose();
    },
  );
}
