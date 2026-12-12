import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'desktop media and Mini Apps use child windows, not helper processes',
    () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      final mediaHost = File(
        'lib/desktop_aux/desktop_aux_window_host.dart',
      ).readAsStringSync();
      final miniAppHost = File(
        'lib/miniapp/mini_app_window_host.dart',
      ).readAsStringSync();
      final macRunner = File(
        'macos/Runner/MainFlutterWindow.swift',
      ).readAsStringSync();
      final windowsRunner = File('windows/runner/main.cpp').readAsStringSync();

      expect(mainSource, isNot(contains('tryRunDesktopHelperProcess')));
      expect(mainSource, isNot(contains('desktop_helper/')));
      expect(mediaHost, contains('final task = _createMedia('));
      expect(mediaHost, contains('WindowController.create('));
      expect(mediaHost, isNot(contains('DesktopHelperProcessHost')));
      expect(miniAppHost, contains('final task = _createWindow('));
      expect(miniAppHost, contains('WindowController.create('));
      expect(miniAppHost, isNot(contains('DesktopHelperProcessHost')));
      expect(macRunner, isNot(contains('--navo-helper=')));
      expect(windowsRunner, isNot(contains('--navo-helper=')));
    },
  );

  test('claimed auxiliary engine never falls through to main bootstrap', () {
    final source = File(
      'lib/desktop_aux/desktop_aux_window_bootstrap_io.dart',
    ).readAsStringSync();
    final parse = source.indexOf('DesktopAuxWindowArgs.tryParse');
    final run = source.indexOf('await runDesktopAuxWindow');
    final claimedReturn = source.lastIndexOf('return true;');

    expect(parse, greaterThanOrEqualTo(0));
    expect(run, greaterThan(parse));
    expect(claimedReturn, greaterThan(run));
    expect(
      source.substring(run),
      isNot(contains('return false;')),
      reason:
          'A recognized child must not start the root app when ready/IPC fails.',
    );
  });

  test('media close drains resources before destroying its child engine', () {
    final source = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    final closeStart = source.indexOf('Future<void> _close() async');
    final suspendStart = source.indexOf(
      'Future<DesktopAuxResourceSnapshot> _suspendMedia(',
    );
    final close = source.substring(closeStart, suspendStart);
    final suspendEnd = source.indexOf(
      'Future<DesktopAuxResourceSnapshot> _suspendCall(',
      suspendStart,
    );
    final suspend = source.substring(suspendStart, suspendEnd);

    expect(
      close.indexOf('await beforeClose?.call()'),
      lessThan(close.indexOf('await prepareDesktopAuxWindowForHide()')),
    );
    expect(
      close.indexOf('await prepareDesktopAuxWindowForHide()'),
      lessThan(close.indexOf('await _suspendMedia(closeGeneration)')),
    );
    expect(close, isNot(contains('onTimeout: () {}')));
    expect(suspend, contains('await fvp.shutdownAndDrain()'));
    expect(suspend, contains('imageCache.clearLiveImages()'));
    expect(suspend, isNot(contains('hideDesktopAuxWindow()')));

    final host = File(
      'lib/desktop_aux/desktop_aux_window_host.dart',
    ).readAsStringSync();
    final closeCase = host.substring(
      host.indexOf("case 'close':"),
      host.indexOf("case 'callCommand':"),
    );
    expect(closeCase, contains('_drop(window.windowId, closeNative: true)'));

    final prepareStart = source.indexOf('Future<void> _prepareShutdown()');
    final prepareEnd = source.indexOf(
      'Future<void> _waitForUnmount()',
      prepareStart,
    );
    final prepare = source.substring(prepareStart, prepareEnd);
    expect(
      prepare,
      contains('await fvp.shutdownAndDrain(terminateWorker: true)'),
    );
    expect(prepare, contains('await TgsDecodePool.shared.shutdown()'));

    final dropStart = host.indexOf('Future<void> _drop(');
    final dropEnd = host.indexOf(
      'Future<void> _closeMediaStreams()',
      dropStart,
    );
    final drop = host.substring(dropStart, dropEnd);
    expect(
      drop.indexOf("invokeMethod<Object?>('prepareShutdown'"),
      lessThan(drop.indexOf('WindowController.fromWindowId(windowId).close()')),
    );
    expect(drop, contains("_recordOpenFailure('window.prepareShutdown'"));
  });

  test('ended call destroys its child engine after projection release', () {
    final host = File(
      'lib/desktop_aux/desktop_aux_window_host.dart',
    ).readAsStringSync();
    final closeStart = host.indexOf('Future<void> closeCallWindow(');
    final reopenStart = host.indexOf(
      'Future<bool> reopenCallWindow(',
      closeStart,
    );
    final close = host.substring(closeStart, reopenStart);
    expect(
      close.indexOf("'setCallVisible'"),
      lessThan(close.indexOf('_drop(window.windowId, closeNative: true)')),
    );
    expect(close, contains('_callSnapshot == null'));
    expect(host, contains('if (closing != null) await closing;'));

    final child = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    final prepareStart = child.indexOf('Future<void> _prepareShutdown()');
    final prepareEnd = child.indexOf(
      'Future<void> _waitForUnmount()',
      prepareStart,
    );
    final prepare = child.substring(prepareStart, prepareEnd);
    expect(prepare, contains('await _suspendCall(generation)'));
    expect(
      prepare,
      contains('await fvp.shutdownAndDrain(terminateWorker: true)'),
    );
    expect(prepare, contains('await TgsDecodePool.shared.shutdown()'));
    expect(prepare, contains('imageCache.clearLiveImages()'));
  });

  test('media pages evict the exact resized image provider', () {
    final source = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    final releaseStart = source.indexOf(
      'Future<void> _releaseMediaResources() async',
    );
    final releaseEnd = source.indexOf(
      '@override\n  Widget build',
      releaseStart,
    );
    final release = source.substring(releaseStart, releaseEnd);

    expect(source, contains('ResizeImagePolicy.fit'));
    expect(release, contains('await decodedImage.evict()'));
    expect(source, contains('_pruneReleasedPageKeys(value)'));
  });

  test('first streamed video retries without leaking failed players', () {
    final desktopSource = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    final retryStart = desktopSource.indexOf(
      'Future<VideoPlayerController> _initializeVideoWithRetry',
    );
    final retryEnd = desktopSource.indexOf(
      'Future<void> _loadPreview',
      retryStart,
    );
    final retry = desktopSource.substring(retryStart, retryEnd);

    expect(retry, contains('attempt <= retryDelays.length'));
    expect(retry, contains('controller.initialize().timeout'));
    expect(
      retry,
      contains('await media.disposeController(controller);'),
      reason: 'a timed-out disposal must not admit a second native decoder',
    );
    final dispose = retry.indexOf('await media.disposeController(controller);');
    final drain = retry.indexOf('await media.waitForNativeReleaseDrain(');
    expect(drain, greaterThan(dispose));
    expect(retry, isNot(contains('shutdownAndDrain')));
    expect(retry, contains('media.createNetworkController('));
    expect(
      desktopSource,
      contains('final failedVideo = openingVideo;'),
      reason: 'post-initialize setup failures must also release the player',
    );
    final release = desktopSource.substring(
      desktopSource.indexOf('Future<void> _releaseMediaResources()'),
    );
    expect(release, contains('await startup;'));

    final mobileSource = File(
      'lib/chat/full_image_viewer.dart',
    ).readAsStringSync();
    expect(mobileSource, contains('_openStreamingSessionWithRetry(uri)'));
    expect(mobileSource, contains('attempt <= retryDelays.length'));
  });

  test('media toolbar omits open-original and video save-to-photos', () {
    final windowSource = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    expect(
      windowSource,
      contains(
        '_currentItem!.kind != DesktopMediaKind.video &&\n'
        '                      _currentItem!.kind != DesktopMediaKind.story',
      ),
    );

    final hostSource = File(
      'lib/desktop_aux/desktop_aux_window_host.dart',
    ).readAsStringSync();
    // Album export is not a child-window protocol action; save exports to a
    // device path. Verify the actual boundary instead of an obsolete branch.
    expect(hostSource, isNot(contains("case 'saveToPhotos':")));
    expect(
      windowSource,
      isNot(contains("_performMediaAction('openOriginal')")),
    );
    expect(hostSource, isNot(contains("case 'openOriginal':")));
  });

  test('macOS acknowledges close and orders out after leaving fullscreen', () {
    final bridge = File(
      'macos/Runner/NavoMiniAppWindow.swift',
    ).readAsStringSync();
    final childWindow = File(
      'packages/desktop_multi_window/macos/Classes/FlutterWindow.swift',
    ).readAsStringSync();
    final mainWindow = File(
      'macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();

    expect(bridge, contains('NSWindow.didExitFullScreenNotification'));
    expect(bridge, contains('navo.desktopAuxCloseAcknowledged'));
    expect(bridge, contains('navo.desktopAuxNativeCloseRequested'));
    expect(bridge, contains('finishHiding(window: window)'));
    expect(bridge, contains('main.makeKeyAndOrderFront(nil)'));
    expect(bridge, contains('DispatchQueue.main.async'));
    expect(bridge, contains('window.orderOut(nil)'));
    expect(childWindow, contains('deliverCloseRequest()'));
    expect(childWindow, contains('navo.desktopAuxNativeCloseRequested'));
    expect(childWindow, contains('acknowledgeCloseRequest()'));
    expect(childWindow, contains('closeRequestAttempt < 20'));
    expect(childWindow, contains('alphaValue = 1'));
    expect(childWindow, contains('ignoresMouseEvents = false'));
    expect(childWindow, contains('closeRequestInFlight = false'));
    expect(
      mainWindow,
      contains('MacSystemLifecycleBridge.emit("mainWindowHidden")'),
    );

    final tray = File(
      'macos/Runner/DesktopStatusTray.swift',
    ).readAsStringSync();
    expect(tray, contains('MacSystemLifecycleBridge.emit("mainWindowShown")'));

    final dartBridge = File(
      'lib/desktop_aux/desktop_aux_window_os.dart',
    ).readAsStringSync();
    expect(dartBridge, contains('registerDesktopAuxNativeCloseHandler'));
    expect(dartBridge, contains("call.method == 'nativeCloseRequested'"));
    expect(
      dartBridge,
      contains("_channel.invokeMethod<void>('prepareForHide')"),
    );
  });

  test('Windows hides a maximized window before media teardown', () {
    final bridge = File(
      'windows/runner/navo_miniapp_window.cpp',
    ).readAsStringSync();
    final prepare = bridge.substring(
      bridge.indexOf('if (method == "prepareForHide")'),
      bridge.indexOf('if (method == "enterFullscreen")'),
    );
    expect(prepare, contains('ShowWindow(hwnd, SW_RESTORE)'));
    expect(prepare, contains('ShowWindow(hwnd, SW_HIDE)'));
  });
}
