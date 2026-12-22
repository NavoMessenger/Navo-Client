//
//  tgcalls_media_engine.dart
//
//  Android media engine backed by ntgcalls (via the native CallMediaPlugin). It
//  marshals the TDLib `callStateReady` payload over a MethodChannel and runs the
//  signaling loop over an EventChannel:
//    • outbound: ntgcalls emits signaling bytes → 'signaling' event → onSignalingData
//      → CallManager relays via TDLib sendCallSignalingData;
//    • inbound: TDLib updateNewCallSignalingData → receiveSignaling() → ntgcalls.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'call_device_policy.dart';
import 'call_media_devices.dart';
import 'call_media_engine.dart';

class TgcallsMediaEngine implements CallMediaEngine {
  TgcallsMediaEngine({this.cameraStartTimeout = const Duration(seconds: 8)});

  void _listen() {
    _subscription ??= _nativeEvents.listen(
      _onEvent,
      onError: (_) {
        _onMediaError?.call("media_event_failed");
      },
    );
  }

  StreamSubscription<dynamic>? _subscription;
  int? _session;
  Future<void>? _stopping;
  final Duration cameraStartTimeout;
  Completer<void>? _cameraReady;
  int _cameraRevision = 0;
  static int? activeSession;
  VoidCallback? _onScreenShareStopped;
  @override
  set onScreenShareStopped(VoidCallback? callback) =>
      _onScreenShareStopped = callback;
  void Function(String)? _onConnectionState;
  @override
  set onConnectionState(void Function(String state)? callback) =>
      _onConnectionState = callback;
  static const _methods = MethodChannel('navo/call_media');
  static const _events = EventChannel('navo/call_media/events');
  // EventChannel has one platform message handler. Independent streams let
  // disposing an old engine remove the new engine's native event listener.
  static final Stream<dynamic> _nativeEvents = _events.receiveBroadcastStream();
  // The channel owns one native call. A previous asynchronous screen/camera
  // command must settle before stop, and stop must settle before the next start.
  static Future<void> _nativeTail = Future<void>.value();
  static Future<T> _enqueueNative<T>(Future<T> Function() action) {
    final operation = _nativeTail.then((_) => action());
    _nativeTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }

  Future<T?> _invokeForSession<T>(String method, [dynamic arguments]) {
    final session = _session;
    return _enqueueNative(() {
      if (session == null || _session != session || activeSession != session) {
        throw PlatformException(code: 'cancelled');
      }
      return _methods.invokeMethod<T>(method, arguments);
    });
  }

  /// Latest decoded frame size per role (`remote` / `local`), for cover layout.
  static final ValueNotifier<Size?> remoteVideoSize = ValueNotifier<Size?>(
    null,
  );
  static final ValueNotifier<Size?> localVideoSize = ValueNotifier<Size?>(null);

  void Function(Uint8List data)? _onSignalingData;
  void Function(String message)? _onMediaError;

  @override
  set onSignalingData(void Function(Uint8List data)? callback) =>
      _onSignalingData = callback;

  @override
  set onMediaError(void Function(String message)? callback) =>
      _onMediaError = callback;

  static void _clearVideoSizes() {
    remoteVideoSize.value = null;
    localVideoSize.value = null;
  }

  static void _setVideoSize(String role, int width, int height) {
    if (width <= 0 || height <= 0) return;
    final size = Size(width.toDouble(), height.toDouble());
    if (role == 'local') {
      if (localVideoSize.value != size) localVideoSize.value = size;
    } else if (role == 'remote') {
      if (remoteVideoSize.value != size) remoteVideoSize.value = size;
    }
  }

  void _onEvent(dynamic event) {
    if (event is! Map || _session == null || event["session"] != _session)
      return;
    switch (event['type']) {
      case 'signaling':
        final data = event['data'];
        if (data is Uint8List) _onSignalingData?.call(data);
      case 'remoteVideoStopped':
        remoteVideoSize.value = null;
      case 'screenShareStopped':
        _onScreenShareStopped?.call();
      case 'state':
        _onConnectionState?.call(event['state'].toString().toLowerCase());
      case 'error':
        final msg = event['message']?.toString() ?? 'media error';
        debugPrint('📞 [ntgcalls] native media error');
        final pending = _cameraReady;
        if (pending != null && !pending.isCompleted) {
          pending.completeError(
            PlatformException(code: 'camera_start_failed', message: msg),
          );
        }
        _onMediaError?.call(msg);
      case 'videoSize':
        final role = event['role']?.toString() ?? '';
        final w = (event['width'] as num?)?.toInt() ?? 0;
        final h = (event['height'] as num?)?.toInt() ?? 0;
        _setVideoSize(role, w, h);
        if (role == 'local' && w > 0 && h > 0) {
          final pending = _cameraReady;
          if (pending != null && !pending.isCompleted) pending.complete();
        }
    }
  }

  @override
  Future<void> start(CallReadyConfig config) async {
    _cancelCameraStart();
    _stopping = null;
    _session = config.session;
    _listen();
    final revision = _cameraRevision;
    final initialCamera = config.isVideo ? Completer<void>() : null;
    _cameraReady = initialCamera;
    // Listen immediately: a native error can arrive while start() is awaited.
    if (initialCamera != null)
      unawaited(initialCamera.future.catchError((Object _) {}));
    activeSession = config.session;
    _clearVideoSizes();
    await _enqueueNative(() {
      if (_session != config.session || activeSession != config.session) {
        throw PlatformException(code: 'cancelled');
      }
      return _methods.invokeMethod('start', {
        'config': {
          'session': config.session,
          'microphoneEnabled': config.microphoneEnabled,
          'callId': config.callId,
          'isOutgoing': config.isOutgoing,
          'isVideo': config.isVideo,
          'front': config.useFrontCamera,
          if (config.cameraDeviceId != null)
            'cameraDeviceId': config.cameraDeviceId,
          'p2pAllowed': config.allowP2p,
          'encryptionKey': config.encryptionKey,
          'libraryVersions': config.libraryVersions,
          'config': config.config,
          'customParameters': config.customParameters,
          'servers': config.servers
              .map(_normalizeServer)
              .whereType<Map<String, dynamic>>()
              .toList(),
        },
      });
    });
    if (initialCamera != null) {
      unawaited(_monitorInitialCamera(initialCamera, config.session, revision));
    }
  }

  Future<void> _monitorInitialCamera(
    Completer<void> ready,
    int session,
    int revision,
  ) async {
    try {
      await ready.future.timeout(cameraStartTimeout);
    } catch (_) {
      if (_session != session || _cameraRevision != revision) return;
      try {
        await _invokeForSession<void>('setVideoEnabled', {
          'enabled': false,
        }).timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (_session != session || _cameraRevision != revision) return;
      localVideoSize.value = null;
      _onMediaError?.call('camera_start_failed');
    } finally {
      if (!ready.isCompleted) ready.complete();
      if (identical(_cameraReady, ready)) _cameraReady = null;
    }
  }

  @override
  Future<void> stop() async {
    if (_session == null && _stopping != null) return _stopping!;
    final session = _session;
    final ownsNative = activeSession == null || activeSession == session;
    _cancelCameraStart();
    _session = null;
    final subscription = _subscription;
    _subscription = null;
    // Detach this lease before another engine can start on the shared stream.
    unawaited(subscription?.cancel());
    if (activeSession == session) activeSession = null;
    if (!ownsNative) return;
    _clearVideoSizes();
    final stopping = _enqueueNative(() => _methods.invokeMethod<void>('stop'));
    _stopping = stopping;
    try {
      await stopping;
    } catch (_) {
      if (identical(_stopping, stopping)) _stopping = null;
      rethrow;
    }
  }

  @override
  Future<void> prepareForShutdown() => stop();
  @override
  Future<void> setMuted(bool muted) =>
      _invokeForSession<void>('setMuted', muted);
  @override
  Future<void> setSpeaker(bool speaker) =>
      _invokeForSession<void>('setSpeaker', speaker);
  @override
  Future<void> setVideoEnabled(bool enabled, {bool front = true}) async {
    _cancelCameraStart();
    final revision = _cameraRevision;
    final session = _session;
    if (!enabled) {
      await _invokeForSession<void>('setVideoEnabled', {
        'enabled': false,
        'front': front,
      });
      localVideoSize.value = null;
      return;
    }
    if (session == null) throw PlatformException(code: 'camera_start_failed');
    final ready = Completer<void>();
    _cameraReady = ready;
    localVideoSize.value = null;
    try {
      await Future.wait<void>([
        _invokeForSession<void>('setVideoEnabled', {
          'enabled': true,
          'front': front,
        }),
        ready.future,
      ], eagerError: true).timeout(cameraStartTimeout);
      if (_session != session || _cameraRevision != revision) {
        throw PlatformException(code: 'cancelled');
      }
    } catch (error) {
      if (_session != session || _cameraRevision != revision) rethrow;
      // A queued native start is not proof of capture. Roll back a failed
      // attempt so the button stays off and the next tap can retry.
      try {
        await _invokeForSession<void>('setVideoEnabled', {
          'enabled': false,
          'front': front,
        }).timeout(const Duration(seconds: 2));
      } catch (_) {}
      localVideoSize.value = null;
      throw PlatformException(code: 'camera_start_failed');
    } finally {
      if (!ready.isCompleted) ready.complete();
      if (identical(_cameraReady, ready)) _cameraReady = null;
    }
  }

  void _cancelCameraStart() {
    _cameraRevision++;
    final pending = _cameraReady;
    _cameraReady = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(PlatformException(code: 'cancelled'));
    }
  }

  @override
  Future<void> switchCamera() => _invokeForSession<void>('switchCamera');
  @override
  Future<bool> requestPermission(String kind) async =>
      await _methods.invokeMethod<bool>('requestPermission', {'kind': kind}) ==
      true;
  @override
  Future<Uint8List?> screenSourcePreview(String sourceId, int width) =>
      _methods.invokeMethod<Uint8List>('getScreenSourcePreview', {
        'sourceId': sourceId,
        'width': width,
      });
  @override
  Future<List<Map<String, dynamic>>> listCameraDevices() async {
    final devices =
        await _methods.invokeListMethod<dynamic>('listCameraDevices') ??
        const [];
    return callMediaDevices(devices);
  }

  @override
  Future<void> selectCamera(String deviceId) => _invokeForSession<void>(
    'selectCamera',
    {'deviceId': deviceId, 'session': _session},
  );
  @override
  Future<void> dispose() async {
    try {
      await stop();
    } finally {
      _onMediaError = null;
      _onConnectionState = null;
      _onSignalingData = null;
    }
  }

  @override
  Future<List<ScreenSource>> listScreenSources() async {
    try {
      final raw = await _methods.invokeMethod<List<dynamic>>(
        'listScreenSources',
      );
      if (raw == null) return const [];
      return callMediaDevices(raw, screens: true)
          .map(
            (m) => ScreenSource(
              id: m['id'] as String,
              name: m['name'] as String,
              isDisplay: m['isDisplay'] == true,
            ),
          )
          .toList();
    } catch (e) {
      debugPrint('📞 [ntgcalls] listScreenSources failed: $e');
      rethrow;
    }
  }

  @override
  Future<void> startScreenShare(String sourceId) async {
    if (sourceId != CallDevicePolicy.mobileScreen) {
      await _invokeForSession<void>('startScreenShare', {'sourceId': sourceId});
      return;
    }
    final session = _session;
    if (session == null || activeSession != session) {
      throw PlatformException(code: 'cancelled');
    }
    // Consent must not hold the serialized queue used by hang-up and signaling.
    final granted = await _methods.invokeMethod<bool>('prepareScreenShare', {
      'session': session,
    });
    if (session != _session || activeSession != session) {
      throw PlatformException(code: 'cancelled');
    }
    if (granted != true) throw const ScreenShareCancelled();
    try {
      await _invokeForSession<void>('startScreenShare', {
        'sourceId': sourceId,
        'session': session,
      });
      _cancelCameraStart();
      localVideoSize.value = null;
    } catch (_) {
      if (session == _session && activeSession == session) {
        try {
          await stopScreenShare();
        } catch (_) {}
      }
      rethrow;
    }
  }

  @override
  Future<void> stopScreenShare() async {
    await _invokeForSession<void>('stopScreenShare');
  }

  @override
  Future<void> receiveSignaling(Uint8List data) =>
      _invokeForSession<void>('receiveSignaling', data);

  @override
  Future<Map<String, dynamic>?> queryProtocol() async {
    try {
      final r = await _methods.invokeMethod('getProtocol');
      return (r as Map?)?.cast<String, dynamic>();
    } catch (e) {
      debugPrint('📞 [ntgcalls] getProtocol failed: $e');
      return null;
    }
  }

  /// Allocates a Flutter Texture for [role] (`remote` / `local`). Returns null
  /// when the native plugin has no texture support (e.g. Android PlatformView).
  static Future<int?> createVideoTexture(String role) async {
    try {
      final id = await _methods.invokeMethod<int>('createVideoTexture', {
        'role': role,
      });
      return id;
    } catch (e) {
      debugPrint('📞 [ntgcalls] createVideoTexture($role) failed: $e');
      return null;
    }
  }

  static Future<void> disposeVideoTexture(int textureId) async {
    try {
      await _methods.invokeMethod('disposeVideoTexture', {
        'textureId': textureId,
      });
    } catch (_) {}
  }

  /// TDLib `callServer` → the flat shape CallMediaPlugin turns into an RTCServer.
  /// TDLib JSON encodes int64 (`id`) as a string and bytes (`peer_tag`) as base64.
  static Map<String, dynamic>? _normalizeServer(Map<String, dynamic> s) {
    final rawId = s['id'];
    final id = rawId is String ? int.tryParse(rawId) : (rawId as num?)?.toInt();
    if (id == null) return null;
    final type = (s['type'] as Map?)?.cast<String, dynamic>();
    final base = <String, dynamic>{
      'id': id,
      'ipv4': s['ip_address'] ?? '',
      'ipv6': s['ipv6_address'] ?? '',
      'port': (s['port'] as num?)?.toInt() ?? 0,
    };
    if (type?['@type'] == 'callServerTypeWebrtc') {
      return {
        ...base,
        'username': type?['username'] ?? '',
        'password': type?['password'] ?? '',
        'turn': type?['supports_turn'] ?? false,
        'stun': type?['supports_stun'] ?? false,
        'tcp': false,
        'peerTag': null,
      };
    }
    // callServerTypeTelegramReflector
    Uint8List? peerTag;
    final pt = type?['peer_tag'];
    if (pt is String && pt.isNotEmpty) {
      try {
        peerTag = base64.decode(pt);
      } catch (_) {}
    }
    return {
      ...base,
      'username': '',
      'password': '',
      'turn': true,
      'stun': false,
      'tcp': type?['is_tcp'] ?? false,
      'peerTag': peerTag,
    };
  }
}
