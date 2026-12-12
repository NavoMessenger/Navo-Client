import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_manager.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/call_screen.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/call_video_view.dart';
import 'package:navo/call/tgcalls_media_engine.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CameraEngine extends NoopCallMediaEngine {
  final enabled = <bool>[];
  CallReadyConfig? started;
  @override
  Future<void> start(CallReadyConfig config) async {
    started = config;
  }

  @override
  Future<void> setVideoEnabled(bool value, {bool front = true}) async =>
      enabled.add(value);
  @override
  Future<void> selectCamera(String id) async =>
      throw PlatformException(code: 'device_missing');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/call_media');
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TgcallsMediaEngine.remoteVideoSize.value = null;
    TgcallsMediaEngine.localVideoSize.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'createVideoTexture' ? 41 : null,
        );
  });
  tearDown(() {
    TgcallsMediaEngine.remoteVideoSize.value = null;
    TgcallsMediaEngine.localVideoSize.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test(
    'inactive permission overlay does not silently disable a camera start',
    () async {
      final engine = CameraEngine();
      final manager = CallManager(
        engine: engine,
        permission: (Permission _) async => true,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.call = ActiveCall(
        callId: 1,
        peerUserId: 2,
        peerName: 'Synthetic peer',
        isOutgoing: true,
        isVideo: false,
        phase: CallPhase.active,
      );
      manager.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await manager.enableVideo(true);
      expect(engine.enabled, [true]);
      expect(manager.isVideoEnabled, true);
      await expectLater(
        manager.selectCamera('missing'),
        throwsA(isA<PlatformException>()),
      );
      expect(manager.mediaError, isNotNull);
      expect(manager.busy, false);
      manager.dispose();
    },
  );
  for (final phase in [CallPhase.ringingOutgoing, CallPhase.exchangingKeys]) {
    test('camera choice during $phase survives media startup', () async {
      final engine = CameraEngine();
      final manager = CallManager(
        engine: engine,
        permission: (_) async => true,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.call = ActiveCall(
        callId: 7,
        peerUserId: 8,
        isOutgoing: true,
        isVideo: false,
        phase: phase,
      );
      await manager.selectCamera('chosen-before-connect');
      await manager.enableVideo(false);
      expect(manager.isVideoEnabled, true);
      expect(manager.cameraWaitingForConnection, true);
      expect(
        engine.enabled,
        isEmpty,
      ); // No capture command before media exists.
      manager.handleUpdate({
        '@type': 'updateCall',
        'call': {
          'id': 7,
          'user_id': 8,
          'is_outgoing': true,
          'is_video': true,
          'state': {
            '@type': 'callStateReady',
            'servers': [],
            'protocol': {},
            'encryption_key': '',
            'emojis': [],
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(engine.started?.isVideo, true);
      expect(engine.started?.useFrontCamera, false);
      expect(engine.started?.cameraDeviceId, 'chosen-before-connect');
      expect(manager.cameraWaitingForConnection, false);
      manager.dispose();
    });
  }
  test(
    'turning camera off before accepting stays off after permissions',
    () async {
      final engine = CameraEngine();
      final manager = CallManager(
        engine: engine,
        permission: (_) async => true,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.call = ActiveCall(
        callId: 7,
        peerUserId: 8,
        isOutgoing: false,
        isVideo: true,
        phase: CallPhase.ringingIncoming,
      );
      await manager.enableVideo(true);
      await manager.disableVideo();
      await manager.accept();
      expect(manager.isVideoEnabled, false);
      expect(engine.enabled, isEmpty);
      manager.dispose();
    },
  );
  test(
    'permission completion during key exchange reconciles camera intent',
    () async {
      final grant = Completer<bool>();
      final engine = CameraEngine();
      final manager = CallManager(
        engine: engine,
        permission: (_) => grant.future,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.call = ActiveCall(
        callId: 7,
        peerUserId: 8,
        isOutgoing: true,
        isVideo: false,
        phase: CallPhase.ringingOutgoing,
      );
      final enabling = manager.enableVideo(false);
      manager.handleUpdate({
        '@type': 'updateCall',
        'call': {
          'id': 7,
          'user_id': 8,
          'is_outgoing': true,
          'is_video': false,
          'state': {
            '@type': 'callStateReady',
            'servers': [],
            'protocol': {},
            'encryption_key': '',
            'emojis': [],
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(engine.started?.isVideo, false);
      grant.complete(true);
      await enabling;
      await Future<void>.delayed(Duration.zero);
      expect(engine.enabled, [true]);
      expect(manager.isVideoEnabled, true);
      manager.dispose();
    },
  );
  testWidgets(
    'late texture allocation is released when the call generation changes',
    (tester) async {
      final theme = ThemeController(await SharedPreferences.getInstance());
      final manager = CallManager(
        engine: NoopCallMediaEngine(),
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.generation = 1;
      manager.call = ActiveCall(
        callId: 7,
        peerUserId: 8,
        isOutgoing: true,
        isVideo: false,
        phase: CallPhase.active,
      );
      final oldAllocation = Completer<int>();
      final disposed = <int>[];
      var creates = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'createVideoTexture')
              return ++creates == 1 ? await oldAllocation.future : 43;
            if (call.method == 'disposeVideoTexture')
              disposed.add((call.arguments as Map)['textureId'] as int);
            return null;
          });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(home: CallScreen(manager: manager)),
        ),
      );
      await tester.pump();
      manager.generation = 2;
      manager.notifyListeners();
      await tester.pump();
      await tester.pump();
      oldAllocation.complete(41);
      await tester.pump();
      TgcallsMediaEngine.remoteVideoSize.value = const Size(640, 480);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(creates, 2);
      expect(disposed, contains(41));
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 43);
      await tester.pumpWidget(const SizedBox());
      manager.dispose();
      theme.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  for (final compact in [false, true]) {
    testWidgets(
      'voice call receives a mid-call camera, compact=$compact',
      (tester) async {
        final theme = ThemeController(await SharedPreferences.getInstance());
        final manager = CallManager(
          engine: NoopCallMediaEngine(),
          coordinator: CallSessionCoordinator(),
          query: (_, _) async => {},
        );
        manager.call = ActiveCall(
          callId: 7,
          peerUserId: 8,
          peerName: 'Synthetic peer',
          isOutgoing: true,
          isVideo: false,
          phase: CallPhase.active,
        );
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              home: SizedBox(
                width: 600,
                height: 800,
                child: CallScreen(manager: manager, compactOverlay: compact),
              ),
            ),
          ),
        );
        await tester.pump();
        // Receiving is allocated even when this call was negotiated as voice.
        expect(
          find.byWidgetPredicate(
            (w) => w is CallVideoView && w.role == 'remote',
          ),
          findsOneWidget,
        );
        expect(find.byType(Texture), findsNothing);
        TgcallsMediaEngine.remoteVideoSize.value = const Size(640, 480);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(Texture), findsOneWidget);
        expect(
          manager.call!.isVideo,
          false,
        ); // The peer does not enable our camera.
        expect(manager.isVideoEnabled, false);
        await tester.pumpWidget(const SizedBox());
        manager.dispose();
        theme.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
}
