import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/tgcalls_media_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('navo/call_media');
  const eventControl = MethodChannel('navo/call_media/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(eventControl, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockMethodCallHandler(eventControl, null);
    TgcallsMediaEngine.localVideoSize.value = null;
  });
  CallReadyConfig config(bool video) => CallReadyConfig(
    callId: 1,
    session: 9,
    servers: [],
    encryptionKey: Uint8List(256),
    config: '',
    customParameters: '',
    libraryVersions: [],
    isOutgoing: true,
    isVideo: video,
    allowP2p: true,
  );
  Future<void> frame(int session) async {
    await messenger.handlePlatformMessage(
      'navo/call_media/events',
      const StandardMethodCodec().encodeSuccessEnvelope({
        'session': session,
        'type': 'videoSize',
        'role': 'local',
        'width': 720,
        'height': 1280,
      }),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
  }

  test('initial camera choice reaches the native transport config', () async {
    final engine = TgcallsMediaEngine();
    await engine.start(
      CallReadyConfig(
        callId: 1,
        session: 9,
        servers: [],
        encryptionKey: Uint8List(256),
        config: '',
        customParameters: '',
        libraryVersions: [],
        isOutgoing: true,
        isVideo: false,
        allowP2p: true,
        useFrontCamera: false,
        cameraDeviceId: 'chosen-device',
      ),
    );
    final start = calls.firstWhere((c) => c.method == 'start');
    final native = (start.arguments as Map)['config'] as Map;
    expect(native['front'], false);
    expect(native['cameraDeviceId'], 'chosen-device');
    await engine.stop();
    await engine.dispose();
  });
  test(
    'native command success without a frame fails visibly and rolls back',
    () async {
      final engine = TgcallsMediaEngine(
        cameraStartTimeout: const Duration(milliseconds: 30),
      );
      await engine.start(config(false));
      await expectLater(
        engine.setVideoEnabled(true),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'camera_start_failed',
          ),
        ),
      );
      final toggles = calls
          .where((c) => c.method == 'setVideoEnabled')
          .map((c) => (c.arguments as Map)['enabled']);
      expect(toggles, [true, false]);
      await engine.stop();
      await engine.dispose();
    },
  );
  test(
    'every enable waits for a fresh local frame, rejects old sessions',
    () async {
      final engine = TgcallsMediaEngine();
      await engine.start(config(false));
      await frame(9);
      var done = false;
      final enabling = engine.setVideoEnabled(true).then((_) => done = true);
      await frame(8);
      expect(done, false);
      expect(TgcallsMediaEngine.localVideoSize.value, isNull);
      await frame(9);
      await enabling;
      await engine.setVideoEnabled(false);
      done = false;
      final again = engine.setVideoEnabled(true).then((_) => done = true);
      await Future<void>.delayed(Duration.zero);
      expect(done, false);
      await frame(9);
      await again;
      await engine.stop();
      await engine.dispose();
    },
  );
  test(
    'initial video capture failure keeps media alive and reports camera failure',
    () async {
      final engine = TgcallsMediaEngine(
        cameraStartTimeout: const Duration(milliseconds: 30),
      );
      final failure = Completer<String>();
      engine.onMediaError = failure.complete;
      await engine.start(config(true));
      expect(await failure.future, 'camera_start_failed');
      expect(calls.where((c) => c.method == 'stop'), isEmpty);
      expect(TgcallsMediaEngine.activeSession, 9);
      await engine.stop();
      await engine.dispose();
    },
  );
  test(
    'stop cancels a waiting camera without a late rollback into the next call',
    () async {
      final engine = TgcallsMediaEngine();
      await engine.start(config(false));
      final pending = engine.setVideoEnabled(true);
      final check = expectLater(
        pending,
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      // Let the queued camera start reach the mock transport. A stop in
      // the same microtask instead cancels it before the native call.
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'setVideoEnabled');
      await engine.stop();
      await check;
      expect(calls.where((c) => c.method == 'setVideoEnabled').length, 1);
      await engine.dispose();
    },
  );
}
