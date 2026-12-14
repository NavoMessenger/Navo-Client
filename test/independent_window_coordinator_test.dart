import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/independent_window_coordinator.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';
import 'package:navo/desktop_aux/desktop_independent_window_backend.dart';
import 'package:navo/platform/system_picture_in_picture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('navo/system_picture_in_picture');
  final calls = <MethodCall>[];
  var callPiPResult = true;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    callPiPResult = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'isSupported' => true,
            'start' || 'startPrepared' => true,
            'enterCall' => callPiPResult,
            _ => null,
          };
        });
  });

  tearDown(() async {
    await IndependentWindowCoordinator.instance.closeAll();
    SystemPictureInPicture.active.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('video call preempts video PiP and becomes the sole owner', () async {
    final windows = IndependentWindowCoordinator.instance;
    final videoStarted = await windows.enterVideoPictureInPicture(
      id: 'video',
      uri: Uri.parse('http://127.0.0.1/video'),
      position: const Duration(seconds: 3),
      speed: 1,
      muted: false,
    );
    expect(videoStarted, isTrue);
    expect(windows.pictureInPictureOwner, PictureInPictureOwner.video);

    final callStarted = await windows.enterCallPictureInPicture(
      aspectRatio: 16 / 9,
    );

    expect(callStarted, isTrue);
    expect(windows.pictureInPictureOwner, PictureInPictureOwner.videoCall);
    expect(
      calls.map((call) => call.method),
      containsAllInOrder(<String>['start', 'stop', 'enterCall']),
    );
  });

  group('desktop backend readiness', () {
    DesktopMultiWindowBackendInfo readyInfo() =>
        const DesktopMultiWindowBackendInfo(
          protocolVersion: desktopMultiWindowBackendProtocolVersion,
          platform: 'macos',
          mainWindowAttached: true,
          supportsCreateWindow: true,
          supportsChildEngines: true,
        );

    test('concurrent initialization is singleflight', () async {
      var calls = 0;
      final completer = Completer<DesktopMultiWindowBackendInfo>();
      final readiness = DesktopWindowBackendReadiness(
        initialize: () {
          calls++;
          return completer.future;
        },
      );

      final first = readiness.ensureReady();
      final second = readiness.ensureReady();
      expect(calls, 1);
      completer.complete(readyInfo());

      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(readiness.state, DesktopWindowBackendState.ready);
    });

    test(
      'missing native channel is latched and notice is consumed once',
      () async {
        var calls = 0;
        final readiness = DesktopWindowBackendReadiness(
          retryDelay: Duration.zero,
          delay: (_) async {},
          initialize: () async {
            calls++;
            throw MissingPluginException('createWindow');
          },
        );

        expect(await readiness.ensureReady(), isFalse);
        expect(await readiness.ensureReady(), isFalse);
        expect(calls, 2);
        expect(readiness.state, DesktopWindowBackendState.requiresRestart);
        expect(readiness.consumeRestartNotice(), isTrue);
        expect(readiness.consumeRestartNotice(), isFalse);
      },
    );

    test('protocol mismatch requires restart', () async {
      final readiness = DesktopWindowBackendReadiness(
        retryDelay: Duration.zero,
        delay: (_) async {},
        initialize: () async => const DesktopMultiWindowBackendInfo(
          protocolVersion: desktopMultiWindowBackendProtocolVersion + 1,
          platform: 'macos',
          mainWindowAttached: true,
          supportsCreateWindow: true,
          supportsChildEngines: true,
        ),
      );

      expect(await readiness.ensureReady(), isFalse);
      expect(readiness.state, DesktopWindowBackendState.requiresRestart);
    });

    test('unavailable first probe is retried once before latching', () async {
      var calls = 0;
      final readiness = DesktopWindowBackendReadiness(
        retryDelay: Duration.zero,
        delay: (_) async {},
        initialize: () async {
          calls++;
          if (calls == 1) {
            return const DesktopMultiWindowBackendInfo(
              protocolVersion: desktopMultiWindowBackendProtocolVersion,
              platform: 'macos',
              mainWindowAttached: false,
              supportsCreateWindow: false,
              supportsChildEngines: false,
            );
          }
          return readyInfo();
        },
      );

      expect(await readiness.ensureReady(), isTrue);
      expect(calls, 2);
      expect(readiness.state, DesktopWindowBackendState.ready);
    });

    test('transient initialization failure can retry', () async {
      var calls = 0;
      final readiness = DesktopWindowBackendReadiness(
        initialize: () async {
          calls++;
          if (calls == 1) throw StateError('temporary failure');
          return readyInfo();
        },
      );

      expect(await readiness.ensureReady(), isFalse);
      expect(readiness.state, DesktopWindowBackendState.idle);
      expect(await readiness.ensureReady(), isTrue);
      expect(calls, 2);
    });
  });

  group('desktop child window recovery', () {
    test('retries one failed creation and then succeeds', () async {
      var calls = 0;
      final retrier = IndependentWindowOpenRetrier(
        retryDelay: Duration.zero,
        delay: (_) async {},
      );

      final opened = await retrier.run(
        operation: () async => ++calls == 2,
        isCurrent: () => true,
      );

      expect(opened, isTrue);
      expect(calls, 2);
    });

    test('a failed Mini App must not replay its launch URL', () async {
      var calls = 0;
      final opened = await IndependentWindowOpenRetrier().run(
        kind: IndependentSurfaceKind.miniApp,
        operation: () async => ++calls == 2,
        isCurrent: () => true,
        shouldRetry: () => true,
      );
      expect(opened, isFalse);
      expect(calls, 1);
    });

    test('does not retry after an account request becomes stale', () async {
      var calls = 0;
      final retrier = IndependentWindowOpenRetrier(
        retryDelay: Duration.zero,
        delay: (_) async {},
      );

      final opened = await retrier.run(
        operation: () async {
          calls++;
          return false;
        },
        isCurrent: () => false,
      );

      expect(opened, isFalse);
      expect(calls, 1);
    });

    test('does not retry a nonrecoverable native failure', () async {
      var calls = 0;
      final retrier = IndependentWindowOpenRetrier(
        retryDelay: Duration.zero,
        delay: (_) async {},
      );
      final opened = await retrier.run(
        operation: () async {
          calls++;
          return false;
        },
        isCurrent: () => true,
        shouldRetry: () => false,
      );
      expect(opened, isFalse);
      expect(calls, 1);
    });
  });

  test('release-style empty native window ID is rejected', () async {
    const channel = MethodChannel('mixin.one/desktop_multi_window');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => '');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await expectLater(
      WindowController.create(const WindowConfiguration(arguments: '{}')),
      throwsStateError,
    );
  });

  test('retry failure SnackBar is bounded even though it has an action', () {
    final snackBar = independentWindowFailureSnackBar(
      message: 'failed',
      retryLabel: 'retry',
      onRetry: () {},
    );

    expect(snackBar.duration, const Duration(seconds: 4));
    expect(snackBar.persist, isFalse);
    expect(snackBar.action, isNotNull);
  });

  test('call failure signature ignores state revisions within one call', () {
    CallSurfaceSnapshot request(int revision, {int callGeneration = 7}) =>
        CallSurfaceSnapshot(
          accountSlot: 3,
          snapshot: CallWindowSnapshot(
            generation: callGeneration,
            revision: revision,
            callId: 5,
            peerUserId: 44,
            peerName: 'Alice',
            phase: 'active',
            isVideo: true,
            isMuted: false,
            isVideoEnabled: true,
            isScreenSharing: false,
            isIncoming: false,
          ),
          onCommand: (_) async => null,
        );

    final first = independentWindowAutomaticFailureSignature(
      request(1),
      ownerGeneration: 9,
    );
    expect(
      independentWindowAutomaticFailureSignature(
        request(99),
        ownerGeneration: 9,
      ),
      first,
    );
    expect(
      independentWindowAutomaticFailureSignature(
        request(1, callGeneration: 8),
        ownerGeneration: 9,
      ),
      isNot(first),
    );
  });

  test('failed native call PiP falls back to one compact overlay', () async {
    callPiPResult = false;
    final windows = IndependentWindowCoordinator.instance;

    expect(
      await windows.enterCallPictureInPicture(aspectRatio: 4 / 3),
      isFalse,
    );
    expect(windows.mobileCallOverlayCompact, isTrue);
    expect(windows.pictureInPictureOwner, isNull);

    windows.expandMobileCallOverlay();
    expect(windows.mobileCallOverlayCompact, isFalse);
  });

  test('account changes invalidate earlier surface generations', () {
    final windows = IndependentWindowCoordinator.instance;
    final before = windows.generation;

    windows.onAccountChanged(
      previousAccountSlot: windows.accountSlot ?? 201,
      accountSlot: 201,
      clientId: 1201,
    );
    expect(windows.accountSlot, 201);
    expect(windows.clientId, 1201);
    expect(windows.generation, greaterThan(before));
    final first = windows.generation;

    windows.onAccountChanged(
      previousAccountSlot: 201,
      accountSlot: 201,
      clientId: 1201,
    );
    expect(windows.generation, first);
    windows.onAccountChanged(
      previousAccountSlot: 201,
      accountSlot: 202,
      clientId: 1202,
    );
    expect(windows.accountSlot, 202);
    expect(windows.clientId, 1202);
    expect(windows.generation, greaterThan(first));
  });

  test('same slot with a replacement client invalidates old callbacks', () {
    final windows = IndependentWindowCoordinator.instance;
    windows.onAccountChanged(
      previousAccountSlot: windows.accountSlot ?? 301,
      accountSlot: 301,
      clientId: 1301,
    );
    final before = windows.generation;

    windows.onAccountChanged(
      previousAccountSlot: 301,
      accountSlot: 301,
      clientId: 2301,
    );

    expect(windows.accountSlot, 301);
    expect(windows.clientId, 2301);
    expect(windows.generation, greaterThan(before));
  });

  test(
    'rapid A-B-A keeps the final immutable owner and closes mobile surfaces',
    () async {
      final windows = IndependentWindowCoordinator.instance;
      var closeCalls = 0;
      void closer() => closeCalls++;
      windows.attachMobileSurfaceCloser(closer);
      try {
        windows.onAccountChanged(
          previousAccountSlot: windows.accountSlot ?? 401,
          accountSlot: 401,
          clientId: 1401,
        );
        windows.onAccountChanged(
          previousAccountSlot: 401,
          accountSlot: 402,
          clientId: 1402,
        );
        windows.onAccountChanged(
          previousAccountSlot: 402,
          accountSlot: 401,
          clientId: 1401,
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(windows.accountSlot, 401);
        expect(windows.clientId, 1401);
        expect(closeCalls, greaterThanOrEqualTo(2));
      } finally {
        windows.detachMobileSurfaceCloser(closer);
      }
    },
  );
}
