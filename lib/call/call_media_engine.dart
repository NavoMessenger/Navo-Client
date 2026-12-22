//
//  call_media_engine.dart
//
//  Abstraction over the real-time media transport for a 1:1 call. TDLib handles
//  signaling (call setup, key exchange, emoji verification) and hands us a
//  `callStateReady` payload; the media engine is what actually carries audio /
//  video over the negotiated relay servers using the agreed encryption key.
//
//  TDLib itself does NOT ship a media engine. On Android / iOS / macOS / Windows
//  the production engine is `TgcallsMediaEngine` (ntgcalls via CallMediaPlugin).
//  `NoopCallMediaEngine` is the fallback for Linux/web (signaling only).
//  On iOS, until ntgcalls is built, the native plugin stubs `start`/`getProtocol`
//  with a clear MethodChannel error.
//

import 'package:flutter/foundation.dart';

/// The operating system declined or dismissed the request before capture.
class ScreenShareCancelled implements Exception {
  const ScreenShareCancelled();
}

/// A display or window that can be shared in a desktop video call.
class ScreenSource {
  const ScreenSource({
    required this.id,
    required this.name,
    required this.isDisplay,
  });

  final String id;
  final String name;

  /// True for a full display; false for an application window.
  final bool isDisplay;
}

/// Everything a media engine needs to bring up a call, distilled from TDLib's
/// `callStateReady`. Built by `CallManager` and passed to `engine.start`.
class CallReadyConfig {
  CallReadyConfig({
    required this.callId,
    required this.servers,
    required this.encryptionKey,
    required this.config,
    required this.customParameters,
    required this.libraryVersions,
    required this.isOutgoing,
    required this.isVideo,
    required this.allowP2p,
    this.session = 0,
    this.microphoneEnabled = true,
    this.useFrontCamera = true,
    this.cameraDeviceId,
  });

  /// TDLib call id — used as the ntgcalls per-call handle.
  final int callId;
  final int session;
  final bool microphoneEnabled;
  final bool useFrontCamera;
  final String? cameraDeviceId;
  final List<Map<String, dynamic>> servers;
  final Uint8List encryptionKey;
  final String config;
  final String customParameters;
  final List<String> libraryVersions;
  final bool isOutgoing;
  final bool isVideo;
  final bool allowP2p;
}

/// The media transport for an active call. A real implementation owns the
/// audio session, the WebRTC peer connection, and the camera/mic capture.
abstract class CallMediaEngine {
  Future<void> start(CallReadyConfig config);
  Future<void> stop();

  /// Process-exit barrier. Normal UI teardown may remain fire-and-forget, but
  /// application shutdown must wait until the native media handle is gone.
  Future<void> prepareForShutdown() async => stop();
  Future<void> setMuted(bool muted);
  Future<void> setSpeaker(bool speaker);

  /// Enable/disable our outgoing camera.
  Future<void> setVideoEnabled(bool enabled, {bool front = true});

  /// Flip between the front- and back-facing camera during a video call. No-op
  /// for engines without camera control.
  Future<void> switchCamera() async {}

  /// Enumerate displays and windows for desktop screen sharing. Empty on
  /// platforms without capture support.
  Future<List<ScreenSource>> listScreenSources() async => const [];

  /// Replace the outgoing camera track with [sourceId] (display/window).
  Future<void> startScreenShare(String sourceId) async {}

  /// Stop screen sharing. Does not automatically restore the camera.
  Future<void> stopScreenShare() async {}

  /// Inbound TDLib `updateNewCallSignalingData` bytes → fed to the engine so the
  /// WebRTC handshake can complete. No-op for engines that don't signal.
  Future<void> receiveSignaling(Uint8List data) async {}

  /// Outbound signaling the engine emits, to be relayed via TDLib
  /// `sendCallSignalingData`. `CallManager` sets this before `start`.
  set onSignalingData(void Function(Uint8List data)? callback) {}

  /// Native media start/runtime failures (missing ntgcalls, permission, etc.).
  set onMediaError(void Function(String message)? callback) {}

  set onScreenShareStopped(VoidCallback? callback) {}
  set onConnectionState(void Function(String state)? callback) {}
  Future<bool> requestPermission(String kind) async => false;
  Future<Uint8List?> screenSourcePreview(String sourceId, int width) async =>
      null;
  Future<List<Map<String, dynamic>>> listCameraDevices() async => const [];
  Future<void> selectCamera(String deviceId) async {}
  Future<void> dispose() async {}

  /// The media engine's own supported call protocol ({min, max, versions}),
  /// advertised in createCall so TDLib negotiates a version the engine handles.
  /// Null = engine has no opinion (use defaults) or media unavailable.
  Future<Map<String, dynamic>?> queryProtocol() async => null;
}

/// A do-nothing media engine that only logs. Lets the call signaling flow run
/// end to end without any audio transport (used where no native engine exists).
class NoopCallMediaEngine implements CallMediaEngine {
  @override
  Future<List<Map<String, dynamic>>> listCameraDevices() async => const [];
  @override
  Future<void> selectCamera(String deviceId) async {}

  @override
  Future<void> start(CallReadyConfig config) async {
    debugPrint(
      '📞 [media] start outgoing=${config.isOutgoing} '
      'video=${config.isVideo} servers=${config.servers.length} '
      'keyBytes=${config.encryptionKey.length} '
      'versions=${config.libraryVersions.join(",")}',
    );
  }

  @override
  Future<void> stop() async => debugPrint('📞 [media] stop');

  @override
  Future<void> prepareForShutdown() async => stop();

  @override
  Future<void> setMuted(bool muted) async =>
      debugPrint('📞 [media] setMuted $muted');

  @override
  Future<void> setSpeaker(bool speaker) async =>
      debugPrint('📞 [media] setSpeaker $speaker');

  @override
  Future<void> setVideoEnabled(bool enabled, {bool front = true}) async =>
      debugPrint('📞 [media] setVideoEnabled $enabled front=$front');

  @override
  Future<void> switchCamera() async => debugPrint('📞 [media] switchCamera');

  @override
  Future<List<ScreenSource>> listScreenSources() async => const [];

  @override
  Future<void> startScreenShare(String sourceId) async =>
      debugPrint('📞 [media] startScreenShare $sourceId');

  @override
  Future<void> stopScreenShare() async =>
      debugPrint('📞 [media] stopScreenShare');

  @override
  Future<void> receiveSignaling(Uint8List data) async {}

  @override
  Future<Map<String, dynamic>?> queryProtocol() async => null;

  @override
  set onSignalingData(void Function(Uint8List data)? callback) {}

  @override
  set onMediaError(void Function(String message)? callback) {}
  @override
  set onScreenShareStopped(VoidCallback? callback) {}
  @override
  set onConnectionState(void Function(String state)? callback) {}
  @override
  Future<bool> requestPermission(String kind) async => false;
  @override
  Future<Uint8List?> screenSourcePreview(String sourceId, int width) async =>
      null;
  @override
  Future<void> dispose() async {}
}
