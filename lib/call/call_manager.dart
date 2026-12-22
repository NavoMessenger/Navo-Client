//
//  call_manager.dart
//
//  Drives TDLib's 1:1 call lifecycle. Subscribes to the update stream, maps each
//  `updateCall` state onto a UI-facing `CallPhase`, and exposes a single `call`
//  model the call screen observes. Signaling (createCall / acceptCall /
//  discardCall / key exchange / emoji verification) is handled here; the actual
//  audio/video transport is delegated to a `CallMediaEngine` (a
//  `NoopCallMediaEngine` by default). Port of the Swift `CallManager`.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:permission_handler/permission_handler.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'call_connection_diagnostics.dart';
import 'call_device_policy.dart';
import 'call_media_engine.dart';
import 'call_ringtone.dart';
import 'call_session_coordinator.dart';
import 'tgcalls_media_engine.dart';

enum CallPhase {
  requesting, // outgoing, createCall sent, awaiting TDLib's call id
  ringingIncoming, // incoming pending, awaiting accept
  ringingOutgoing, // outgoing pending, peer's phone is ringing
  exchangingKeys, // both sides agreed, deriving the shared key
  connecting,
  reconnecting,
  active, // confirmed by native media connection
  ending, // hanging up / discarded
}

class ActiveCall {
  ActiveCall({
    required this.callId,
    required this.peerUserId,
    this.peerName = '',
    this.peerPhoto,
    required this.isOutgoing,
    required this.isVideo,
    required this.phase,
    this.emojis = const [],
    this.startedAt,
  });
  int callId;
  final int peerUserId;
  String peerName;
  TdFileRef? peerPhoto;
  final bool isOutgoing;
  bool isVideo;
  CallPhase phase;
  List<String> emojis;
  DateTime? startedAt;
}

typedef DirectCallQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>, int);

class CallManager extends ChangeNotifier with WidgetsBindingObserver {
  CallManager({
    CallMediaEngine? engine,
    DirectCallQuery? query,
    Future<bool> Function(Permission)? permission,
    CallSessionCoordinator? coordinator,
    CallConnectionDiagnostics? diagnostics,
  }) : _engine = engine ?? _defaultEngine(),
       _query = query,
       _permission = permission,
       coordinator = coordinator ?? CallSessionCoordinator.shared,
       diagnostics = diagnostics ?? CallConnectionDiagnostics() {
    _bindMediaCallbacks();
  }
  final DirectCallQuery? _query;
  final Future<bool> Function(Permission)? _permission;
  final CallSessionCoordinator coordinator;
  final CallConnectionDiagnostics diagnostics;
  int _signalingSent = 0, _signalingAcknowledged = 0, _signalingReceived = 0;
  static int _nextGeneration = 0;
  int generation = 0, accountSlot = 0, clientId = 0;
  StreamSubscription? _accountSub;
  final Set<String> pendingOperations = {};
  final Map<int, Map<String, dynamic>> _deferredCalls = {};
  final Map<int, List<Uint8List>> _pendingSignaling = {};
  bool _mediaStarted = false;
  bool _microphoneGranted = false;
  bool _cameraGranted = false;
  bool _background = false;
  bool _startingMedia = false;
  int _cameraIntentRevision = 0;
  String? _selectedCameraId;
  Completer<void>? _cameraOperation;
  bool get cameraControlsEnabled =>
      call != null && call!.phase != CallPhase.ending && !_startingMedia;
  bool get cameraWaitingForConnection => isVideoEnabled && !_mediaStarted;
  Timer? _connectionDeadline;
  bool get controlsEnabled =>
      call?.phase == CallPhase.active || call?.phase == CallPhase.reconnecting;
  bool get busy => pendingOperations.isNotEmpty;
  @override
  void notifyListeners() {
    if (!_disposedManager) super.notifyListeners();
  }

  bool _current(int epoch) =>
      !_disposedManager &&
      generation == epoch &&
      call != null &&
      call?.phase != CallPhase.ending;
  Future<Map<String, dynamic>> _request(Map<String, dynamic> args) =>
      (_query ?? _client.queryTo)(args, clientId);
  void _captureAccount() {
    accountSlot = _client.activeSlot;
    clientId = _client.clientId(accountSlot) ?? 0;
  }

  void _bindMediaCallbacks() {
    _engine.onSignalingData = _sendSignaling;
    _engine.onMediaError = (message) {
      if (call != null && !_disposedManager) {
        diagnostics.record('native_error', generation);
        if (message == 'camera_start_failed') {
          isVideoEnabled = false;
          mediaError = AppStrings.t('callCameraStartFailed');
        } else {
          mediaError = AppStrings.t(
            'groupCallError_${_nativeFailureReason(message)}',
          );
        }
        notifyListeners();
      }
    };
    _engine.onScreenShareStopped = () {
      if (call == null || _disposedManager) return;
      _screenInterrupted = true;
      isScreenSharing = false;
      notifyListeners();
    };
    _engine.onConnectionState = _handleConnection;
  }

  void _handleConnection(String state) {
    final active = call;
    if (active == null ||
        ![
          CallPhase.connecting,
          CallPhase.active,
          CallPhase.reconnecting,
        ].contains(active.phase))
      return;
    diagnostics.record(
      'native_state',
      generation,
      state:
          [
            'connected',
            'connecting',
            'reconnecting',
            'failed',
            'closed',
            'timeout',
          ].contains(state)
          ? state
          : 'unknown',
    );
    if (state == 'connected') {
      _connectionDeadline?.cancel();
      active.phase = CallPhase.active;
      active.startedAt ??= DateTime.now();
    } else if (state == 'connecting' || state == 'reconnecting') {
      active.phase = active.startedAt == null
          ? CallPhase.connecting
          : CallPhase.reconnecting;
    } else if (['failed', 'closed', 'timeout'].contains(state)) {
      mediaError = AppStrings.t(
        state == 'timeout'
            ? 'groupCallError_connection_timeout'
            : 'groupCallError_connection_failed',
      );
      end();
      return;
    }
    notifyListeners();
  }

  Future<void> _operation(
    String name,
    Future<void> Function() work, {
    bool propagateFailure = false,
  }) async {
    if (!(name == 'camera' ? cameraControlsEnabled : controlsEnabled) || busy)
      return;
    final cameraOperation = name == 'camera' ? Completer<void>() : null;
    if (cameraOperation != null) _cameraOperation = cameraOperation;
    final epoch = generation;
    pendingOperations.add(name);
    mediaError = null;
    notifyListeners();
    try {
      await work();
    } catch (error) {
      if (_current(epoch)) {
        if (error is PlatformException && error.code == 'cancelled') return;
        final reason =
            error is StateError &&
                ['microphone_denied', 'camera_denied'].contains(error.message)
            ? error.message
            : 'media_operation_failed';
        mediaError =
            error is PlatformException && error.code == 'camera_start_failed'
            ? AppStrings.t('callCameraStartFailed')
            : AppStrings.t('groupCallError_$reason');
      }
      if (propagateFailure) rethrow;
    } finally {
      cameraOperation?.complete();
      if (identical(_cameraOperation, cameraOperation)) _cameraOperation = null;
      if (generation == epoch) {
        pendingOperations.remove(name);
        notifyListeners();
      }
    }
  }

  Future<bool> _grant(Permission permission) async {
    if (_permission != null) return _permission(permission);
    return requestCallCapturePermission(
      permission,
      nativeRequest: _engine.requestPermission,
    );
  }

  /// All mobile/desktop targets use ntgcalls via CallMediaPlugin. On iOS the
  /// native plugin compiles as a stub until scripts/build-ntgcalls-ios.sh
  /// produces a library (start/getProtocol then return a clear channel error,
  /// signaling still works). Linux/web fall back to Noop (signaling only).
  static CallMediaEngine _defaultEngine() {
    if (CallDevicePolicy.current.nativeMedia) {
      return TgcallsMediaEngine();
    }
    return NoopCallMediaEngine();
  }

  final TdClient _client = TdClient.shared;
  final CallMediaEngine _engine;
  final CallRingtonePlayer _ringtone = CallRingtonePlayer();
  StreamSubscription? _sub;
  Future<void>? _mediaStopping;
  bool _disposedManager = false;
  bool _mediaReleasing = false;
  bool _releaseFailed = false;
  Future<bool>? _releaseRetry;
  Future<bool> _readyAfterRelease() async {
    if (!_mediaReleasing) return true;
    if (!_releaseFailed) {
      try {
        await _mediaStopping;
      } catch (_) {
        return false;
      }
      return !_mediaReleasing;
    }
    if (_releaseRetry != null) return _releaseRetry!;
    final epoch = generation;
    final retry = () async {
      try {
        await _leaveForReplacement();
        _releaseFailed = false;
        diagnostics.record('release_retry_completed', epoch);
        return true;
      } catch (_) {
        diagnostics.record('release_retry_failed', epoch);
        mediaError = AppStrings.t('groupCallError_release_failed');
        notifyListeners();
        return false;
      }
    }();
    _releaseRetry = retry;
    try {
      return await retry;
    } finally {
      if (identical(_releaseRetry, retry)) _releaseRetry = null;
    }
  }

  Future<void> _leaveForReplacement() async {
    if (call != null) {
      end();
      await _mediaStopping;
    } else if (_mediaReleasing) {
      await _engine.prepareForShutdown();
      _mediaReleasing = false;
      coordinator.release(this);
    }
  }

  bool _started = false;

  ActiveCall? call;
  bool isMuted = false;
  bool isSpeaker = false;
  bool isVideoEnabled = false;
  bool isScreenSharing = false;
  bool _screenInterrupted = false;
  bool useFrontCamera = true; // last-selected lens (front by default)

  /// Desktop (macOS/Windows) replaces speakerphone with screen share.
  static bool get supportsScreenShare => CallDevicePolicy.current.screenSharing;

  /// True when native ntgcalls reported a usable protocol (media can start).
  /// Desktop/iOS start false until `getProtocol` succeeds; Android assumes Maven.
  bool mediaAvailable =
      CallDevicePolicy.current.platform == TargetPlatform.android && !kIsWeb;

  /// Last native media failure (missing ntgcalls, start error, …). Cleared on
  /// a successful new call attempt.
  String? mediaError;

  // Protocol advertised in createCall/acceptCall. Defaults are overwritten at
  // start() with the media engine's own supported protocol (so TDLib negotiates
  // a version ntgcalls actually implements).
  int _minLayer = 65;
  int _maxLayer = 92;
  List<String> _libraryVersions = const ['4.0.0', '3.0.0'];

  Map<String, dynamic> get _callProtocol => {
    '@type': 'callProtocol',
    'udp_p2p': true,
    'udp_reflector': true,
    'min_layer': _minLayer,
    'max_layer': _maxLayer,
    'library_versions': _libraryVersions,
  };

  // MARK: - Lifecycle

  /// Subscribes to TDLib updates and starts dispatching `updateCall`. Idempotent.
  void start() {
    if (_started || _disposedManager) return;
    _started = true;
    // Advertise the engine's own protocol so TDLib negotiates a compatible version.
    _engine.queryProtocol().then((p) {
      if (_disposedManager) return;
      if (p == null) {
        // iOS stub / missing desktop fetch → no media; keep signaling defaults.
        if (CallDevicePolicy.current.nativeMedia) {
          mediaAvailable = false;
          mediaError ??= CallDevicePolicy.current.platform == TargetPlatform.iOS
              ? AppStrings.t(AppStringKeys.callMediaUnavailableIOS)
              : AppStrings.t(AppStringKeys.callMediaUnavailableDesktop);
          notifyListeners();
        }
        return;
      }
      mediaAvailable = true;
      mediaError = null;
      final v = (p['versions'] as List?)?.whereType<String>().toList();
      if (v != null && v.isNotEmpty) _libraryVersions = v;
      if (p['min'] is int) _minLayer = p['min'] as int;
      if (p['max'] is int) _maxLayer = p['max'] as int;
      debugPrint(
        '📞 ntgcalls protocol versions=$_libraryVersions '
        'min=$_minLayer max=$_maxLayer',
      );
      notifyListeners();
    });
    WidgetsBinding.instance.addObserver(this);
    _accountSub = _client.onActiveClientChanged.listen((client) {
      if (call != null && client != clientId) end();
    });
    _sub = _client.subscribeAll().listen((event) {
      if (call == null) {
        if (event.slot != _client.activeSlot) return;
        accountSlot = event.slot;
        clientId = event.clientId;
      } else if (event.slot != accountSlot || event.clientId != clientId) {
        return;
      }
      handleUpdate(event.update);
    });
  }

  @visibleForTesting
  void handleUpdate(Map<String, dynamic> update) {
    if (update.type == 'updateCall') {
      final value = update.obj('call');
      if (value != null) {
        if (call?.callId == 0 && call?.isOutgoing == true) {
          final id = value.integer('id');
          if (id != null) _deferredCalls[id] = value;
        } else {
          _handle(value);
        }
      }
    } else if (update.type == 'updateNewCallSignalingData' && call != null) {
      final id = update.integer('call_id');
      if (id == null || (call!.callId != 0 && id != call!.callId)) return;
      final data = update.str('data');
      if (data != null) {
        try {
          final bytes = base64.decode(data);
          diagnostics.record(
            'signaling_received',
            generation,
            count: ++_signalingReceived,
          );
          if (!_mediaStarted) {
            final queue = _pendingSignaling.putIfAbsent(id, () => []);
            // Bound early packets while the call ID or native startup is pending.
            if (queue.length < 128) queue.add(bytes);
          } else {
            unawaited(_deliverSignaling(bytes, generation));
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _deliverSignaling(Uint8List bytes, int epoch) async {
    if (!_current(epoch)) return;
    try {
      await _engine.receiveSignaling(bytes);
      if (_current(epoch)) diagnostics.record('signaling_delivered', epoch);
    } catch (_) {
      if (_current(epoch)) {
        diagnostics.record('signaling_delivery_failed', epoch);
        mediaError = AppStrings.t('groupCallError_signaling_failed');
        notifyListeners();
      }
    }
  }

  void _sendSignaling(Uint8List data) {
    final callId = call?.callId;
    final epoch = generation;
    if (callId == null || callId == 0 || !_current(epoch)) return;
    diagnostics.record('signaling_submitted', epoch, count: ++_signalingSent);
    // Submit without waiting for the previous ACK, preserving handshake speed.
    // Observe each response with the captured lease; never log the packet.
    unawaited(() async {
      try {
        final response = await _request({
          '@type': 'sendCallSignalingData',
          'call_id': callId,
          'data': base64.encode(data),
        });
        if (response.type == 'error') throw TdError(response);
        if (_current(epoch))
          diagnostics.record(
            'signaling_acknowledged',
            epoch,
            count: ++_signalingAcknowledged,
          );
      } catch (error) {
        if (!_current(epoch)) return;
        diagnostics.record(
          'signaling_send_failed',
          epoch,
          code: error is TdError ? error.code : 0,
        );
        mediaError = AppStrings.t('groupCallError_signaling_failed');
        end();
      }
    }());
  }

  String _nativeFailureReason(String message) {
    final text = message.toLowerCase();
    if (text.contains('timed out') || text.contains('timeout'))
      return 'connection_timeout';
    if (text.contains('encryption key') ||
        text.contains('protocol') ||
        text.contains('invalid parameter'))
      return 'native_parameters_failed';
    return 'media_operation_failed';
  }

  @override
  void dispose() {
    _disposedManager = true;
    WidgetsBinding.instance.removeObserver(this);
    _connectionDeadline?.cancel();
    unawaited(_accountSub?.cancel());
    _sub?.cancel();
    _sub = null;
    // Widget teardown (account switch) must not leave ntgcalls running.
    if (call != null) {
      end();
    }
    unawaited(
      (_mediaStopping ?? _engine.stop())
          .whenComplete(_engine.dispose)
          .catchError((Object _) {}),
    );
    unawaited(_ringtone.dispose());
    super.dispose();
  }

  /// Process-exit path: discard any active call, stop media, drop subscriptions.
  Future<void> prepareForShutdown() async {
    WidgetsBinding.instance.removeObserver(this);
    final subscriptions = Future.wait<void>([
      if (_sub != null) _sub!.cancel(),
      if (_accountSub != null) _accountSub!.cancel(),
    ]);
    _sub = _accountSub = null;
    _started = false;
    final current = call;
    if (current != null) {
      final duration = current.startedAt == null
          ? 0
          : DateTime.now().difference(current.startedAt!).inSeconds;
      final callId = current.callId;
      final isVideo = current.isVideo;
      current.phase = CallPhase.ending;
      notifyListeners();
      // Stop capture immediately, even while TDLib is discarding the call.
      _clear();
      if (callId != 0) {
        try {
          await _request({
            '@type': 'discardCall',
            'call_id': callId,
            'is_disconnected': false,
            'invite_link': '',
            'duration': duration,
            'is_video': isVideo,
            'connection_id': 0,
          }).timeout(const Duration(milliseconds: 800));
        } catch (_) {}
      }
    }
    try {
      await Future.wait<void>([
        subscriptions.then<void>((_) {}),
        _mediaStopping ?? _engine.prepareForShutdown(),
      ]);
    } finally {
      try {
        await _ringtone.dispose();
      } catch (_) {}
    }
  }

  // MARK: - User actions

  /// Places an outgoing call. Sets a `.requesting` placeholder immediately and
  /// resolves the peer's name/photo in the background.
  Future<void> startCall(int userId, bool isVideo) async {
    if (call != null ||
        !await _readyAfterRelease() ||
        !await coordinator.requestStop() ||
        _disposedManager ||
        call != null)
      return;
    if (!coordinator.claim(this, _leaveForReplacement)) return;
    if (!mediaAvailable) {
      coordinator.release(this);
      mediaError = AppStrings.t(AppStringKeys.callMediaUnavailable);
      notifyListeners();
      return;
    }
    _captureAccount();
    final epoch = generation = ++_nextGeneration;
    _signalingSent = _signalingAcknowledged = _signalingReceived = 0;
    diagnostics.record('call_start', epoch);
    isMuted = true;
    isSpeaker = false;
    isVideoEnabled = false;
    _cameraIntentRevision = 0;
    _selectedCameraId = null;
    useFrontCamera = true;
    isScreenSharing = false;
    mediaError = null;
    call = ActiveCall(
      callId: 0,
      peerUserId: userId,
      isOutgoing: true,
      isVideo: isVideo,
      phase: CallPhase.requesting,
    );
    notifyListeners();
    unawaited(_resolvePeer(userId));
    final targetClient = clientId;
    try {
      await coordinator.prepareMedia();
      if (!_current(epoch)) return;
      await _ensureCallPermissions(isVideo);
      if (!_current(epoch)) return;
      call!.isVideo = isVideo && _cameraGranted;
      final result = await _request({
        '@type': 'createCall',
        'user_id': userId,
        'protocol': _callProtocol,
        'is_video': call!.isVideo,
      });
      if (!_current(epoch)) {
        final id = result.integer('id');
        if (id != null) {
          await (_query ?? _client.queryTo)({
            '@type': 'discardCall',
            'call_id': id,
            'is_disconnected': false,
            'invite_link': '',
            'duration': 0,
            'is_video': isVideo,
            'connection_id': 0,
          }, targetClient);
        }
        return;
      }
      // TDLib createCall returns CallId, not a full Call. The associated
      // updateCall can arrive before this response, including callStateReady.
      final id = result.integer('id');
      if (result.type != 'callId' || id == null || id == 0) {
        diagnostics.record('call_create_invalid_response', epoch);
        throw StateError('invalid createCall response');
      }
      _bindCallId(id);
      diagnostics.record('call_id_bound', epoch);
      final pending = _deferredCalls[id];
      _deferredCalls.clear();
      if (pending != null && _current(epoch)) _handle(pending);
    } catch (_) {
      if (_current(epoch)) {
        mediaError = AppStrings.t('groupCallError_connection_failed');
        end();
      }
    }
  }

  Future<void> accept() async {
    final active = call;
    if (active == null ||
        active.phase != CallPhase.ringingIncoming ||
        pendingOperations.contains('accept'))
      return;
    final epoch = generation;
    pendingOperations.add('accept');
    notifyListeners();
    try {
      await coordinator.prepareMedia();
      if (!_current(epoch)) return;
      await _ensureCallPermissions(active.isVideo);
      if (!_current(epoch)) return;
      await _request({
        '@type': 'acceptCall',
        'call_id': active.callId,
        'protocol': _callProtocol,
      });
    } catch (_) {
      if (_current(epoch))
        mediaError = AppStrings.t('groupCallError_connection_failed');
    } finally {
      if (generation == epoch) {
        pendingOperations.remove('accept');
        notifyListeners();
      }
    }
  }

  Future<void> _ensureCallPermissions(bool video) async {
    final epoch = generation;
    final cameraRevision = _cameraIntentRevision;
    final mic = await _grant(Permission.microphone);
    if (!_current(epoch)) return;
    final camera = (video || isVideoEnabled) && await _grant(Permission.camera);
    if (!_current(epoch)) return;
    _microphoneGranted = mic;
    _cameraGranted = camera;
    isMuted = !mic;
    if (_cameraIntentRevision == cameraRevision && cameraRevision == 0) {
      isVideoEnabled = camera;
    } else if (!camera) {
      isVideoEnabled = false;
    }
    if (!mic)
      mediaError = AppStrings.t('groupCallError_microphone_denied');
    else if (video && !camera)
      mediaError = AppStrings.t('groupCallError_camera_denied');
    notifyListeners();
  }

  void end() {
    final current = call;
    if (current == null) return;
    final duration = current.startedAt == null
        ? 0
        : DateTime.now().difference(current.startedAt!).inSeconds;
    final callId = current.callId;
    final isVideo = current.isVideo;
    current.phase = CallPhase.ending;
    notifyListeners();

    if (callId != 0) {
      _request({
        '@type': 'discardCall',
        'call_id': callId,
        'is_disconnected': false,
        'invite_link': '',
        'duration': duration,
        'is_video': isVideo,
        'connection_id': 0,
      }).catchError((_) => <String, dynamic>{});
    }
    _clear();
  }

  Future<void> toggleMute() => setMuted(!isMuted);
  Future<void> setMuted(bool muted) => _operation('mute', () async {
    if (isMuted == muted) return;
    final epoch = generation;
    if (!muted) {
      _microphoneGranted = await _grant(Permission.microphone);
      if (!_current(epoch)) return;
      if (!_microphoneGranted) throw StateError('microphone_denied');
    }
    await _engine.setMuted(muted);
    if (_current(epoch)) {
      isMuted = muted;
      notifyListeners();
    }
  });
  Future<void> toggleSpeaker() => _operation('speaker', () async {
    final epoch = generation, value = !isSpeaker;
    await _engine.setSpeaker(value);
    if (_current(epoch)) {
      isSpeaker = value;
      notifyListeners();
    }
  });
  Future<void> enableVideo(bool front) => _operation('camera', () async {
    final epoch = generation;
    _cameraIntentRevision++;
    _cameraGranted = await _grant(Permission.camera);
    if (!_current(epoch)) return;
    if (!_cameraGranted) throw StateError('camera_denied');
    if (isScreenSharing) {
      await _engine.stopScreenShare();
      if (!_current(epoch)) return;
      isScreenSharing = false;
    }
    if ((_mediaStarted || controlsEnabled) && !_startingMedia) {
      await _engine.setVideoEnabled(!_background, front: front);
    }
    if (_current(epoch)) {
      isVideoEnabled = true;
      call?.isVideo = true;
      useFrontCamera = front;
      notifyListeners();
    }
  });
  Future<void> disableVideo() => _operation('camera', () async {
    final epoch = generation;
    _cameraIntentRevision++;
    if ((_mediaStarted || controlsEnabled) && !_startingMedia)
      await _engine.setVideoEnabled(false);
    if (_current(epoch)) {
      isVideoEnabled = false;
      notifyListeners();
    }
  });
  Future<void> setVideoEnabled(bool enabled) =>
      enabled ? enableVideo(useFrontCamera) : disableVideo();
  Future<void> switchCamera() => _operation('camera', () async {
    if (isScreenSharing || !isVideoEnabled) return;
    final epoch = generation;
    await _engine.switchCamera();
    if (_current(epoch)) {
      useFrontCamera = !useFrontCamera;
      notifyListeners();
    }
  });
  Future<Uint8List?> screenSourcePreview(String source, int width) async {
    final epoch = generation;
    if (!supportsScreenShare || !_current(epoch)) return null;
    final bytes = await _engine.screenSourcePreview(
      source,
      width.clamp(160, 1120),
    );
    return _current(epoch) && bytes != null && bytes.length <= 8 * 1024 * 1024
        ? bytes
        : null;
  }

  Future<List<Map<String, dynamic>>> listCameraDevices() async {
    final epoch = generation;
    if (!CallDevicePolicy.current.cameraSelection || !_current(epoch))
      return const [];
    final devices = await _engine.listCameraDevices();
    return _current(epoch) ? devices : const [];
  }

  Future<void> selectCamera(String id) => _operation('camera', () async {
    final epoch = generation;
    if (_mediaStarted || controlsEnabled) await _engine.selectCamera(id);
    if (_current(epoch)) _selectedCameraId = id;
  }, propagateFailure: true);
  Future<List<ScreenSource>> listScreenSources() async {
    final epoch = generation;
    if (!supportsScreenShare || !_current(epoch)) return const [];
    final sources = await _engine.listScreenSources();
    return _current(epoch) ? sources : const [];
  }

  /// Replace the outgoing camera with [source]. Stops the camera first.
  Future<void> startScreenShare(ScreenSource source) async {
    if (!controlsEnabled || busy) return;
    final epoch = generation;
    _screenInterrupted = false;
    pendingOperations.add("screen");
    notifyListeners();
    try {
      await _engine.startScreenShare(source.id);
      if (!_current(epoch)) return;
      isScreenSharing = !_screenInterrupted;
      call?.isVideo = true;
      isVideoEnabled = false;
      mediaError = null;
      notifyListeners();
    } on ScreenShareCancelled {
      return;
    } catch (e) {
      if (!_current(epoch)) return;
      mediaError = AppStrings.t(AppStringKeys.callScreenShareFailed);
      debugPrint('📞 startScreenShare failed: $e');
      notifyListeners();
      rethrow;
    } finally {
      if (generation == epoch) {
        pendingOperations.remove("screen");
        notifyListeners();
      }
    }
  }

  Future<void> stopScreenShare() async {
    if (busy) return;
    final epoch = generation;
    pendingOperations.add("screen");
    try {
      await _engine.stopScreenShare();
      if (_current(epoch)) isScreenSharing = false;
    } catch (e) {
      if (_current(epoch))
        mediaError = AppStrings.t(AppStringKeys.callScreenShareFailed);
    } finally {
      if (generation == epoch) {
        pendingOperations.remove('screen');
        notifyListeners();
      }
    }
  }

  // MARK: - Update handling

  void _handle(Map<String, dynamic> tdCall) {
    final callId = tdCall.integer('id');
    if (callId == null) return;
    final peerUserId = tdCall.int64('user_id') ?? 0;
    final isOutgoing = tdCall.boolean('is_outgoing') ?? false;
    final isVideo = tdCall.boolean('is_video') ?? false;
    final state = tdCall.obj('state');
    if (call != null && call!.callId != 0 && call!.callId != callId) return;
    if (call != null &&
        call!.callId == 0 &&
        (peerUserId != call!.peerUserId || !isOutgoing))
      return;

    final stateType = state?.type;
    if (const {
      'callStatePending',
      'callStateExchangingKeys',
      'callStateReady',
      'callStateHangingUp',
      'callStateDiscarded',
      'callStateError',
    }.contains(stateType)) {
      diagnostics.record('call_state', generation, state: stateType);
    }
    switch (stateType) {
      case 'callStatePending':
        final isReceived = state?.boolean('is_received') ?? false;
        if (isOutgoing) {
          _bindCallId(callId);
          _updatePhase(
            isReceived ? CallPhase.ringingOutgoing : CallPhase.requesting,
            callId,
          );
        } else if (call?.callId != callId) {
          if (call != null ||
              _mediaReleasing ||
              !coordinator.claim(this, _leaveForReplacement)) {
            _client.sendTo({
              '@type': 'discardCall',
              'call_id': callId,
              'is_disconnected': false,
              'duration': 0,
              'is_video': isVideo,
              'connection_id': 0,
              'invite_link': '',
            }, clientId);
            return;
          }
          generation = ++_nextGeneration;
          _signalingSent = _signalingAcknowledged = _signalingReceived = 0;
          diagnostics.record('call_incoming', generation);
          call = ActiveCall(
            callId: callId,
            peerUserId: peerUserId,
            isOutgoing: false,
            isVideo: isVideo,
            phase: CallPhase.ringingIncoming,
          );
          isMuted = true;
          isSpeaker = false;
          isVideoEnabled = false;
          _cameraIntentRevision = 0;
          _selectedCameraId = null;
          useFrontCamera = true;
          isScreenSharing = false;
          unawaited(_ringtone.syncPhase(CallPhase.ringingIncoming));
          notifyListeners();
          unawaited(_prepareIncoming(generation));
          _resolvePeer(peerUserId);
        } else {
          _updatePhase(CallPhase.ringingIncoming, callId);
        }

      case 'callStateExchangingKeys':
        _bindCallId(callId);
        _updatePhase(CallPhase.exchangingKeys, callId);

      case 'callStateReady':
        _bindCallId(callId);
        final active = call;
        if (active == null || active.callId != callId) break;
        if (_startingMedia ||
            [
              CallPhase.connecting,
              CallPhase.active,
              CallPhase.reconnecting,
            ].contains(active.phase))
          break;
        active.phase = CallPhase.connecting;
        final emojis = state?['emojis'];
        active.emojis = emojis is List
            ? emojis.whereType<String>().toList()
            : const [];
        _startingMedia = true;
        final epoch = generation;
        notifyListeners();
        unawaited(
          _startMedia(
            epoch,
            CallReadyConfig(
              callId: callId,
              servers:
                  state?.objects('servers') ?? const <Map<String, dynamic>>[],
              encryptionKey: _decodeKey(state?.str('encryption_key')),
              config: state?.str('config') ?? '',
              customParameters: state?.str('custom_parameters') ?? '',
              libraryVersions: () {
                final v = state?.obj('protocol')?['library_versions'];
                return v is List ? v.whereType<String>().toList() : <String>[];
              }(),
              isOutgoing: active.isOutgoing,
              isVideo: isVideoEnabled && !_background,
              useFrontCamera: useFrontCamera,
              cameraDeviceId: _selectedCameraId,
              session: epoch,
              microphoneEnabled: _microphoneGranted,
              allowP2p: state?.boolean('allow_p2p') ?? true,
            ),
          ),
        );

      case 'callStateHangingUp':
        _updatePhase(CallPhase.ending, callId);

      case 'callStateDiscarded':
      case 'callStateError':
        _clear();
    }
  }

  Future<void> _prepareIncoming(int epoch) async {
    try {
      await coordinator.prepareMedia();
    } catch (_) {
      if (_current(epoch) && call?.phase == CallPhase.ringingIncoming) {
        mediaError = AppStrings.t('groupCallError_media_operation_failed');
      }
    }
  }

  Future<void> _startMedia(int epoch, CallReadyConfig config) async {
    try {
      if (!_current(epoch)) return;
      await _ringtone.stop();
      if (!_current(epoch)) return;
      diagnostics.record('native_start', epoch, count: config.servers.length);
      await _engine.start(config);
      if (!_current(epoch)) return;
      // A permission prompt may still be open when TDLib supplies the key.
      // Its camera choice must settle before reconciling the initial capture.
      await _cameraOperation?.future;
      if (!_current(epoch)) return;
      if (_selectedCameraId != config.cameraDeviceId &&
          _selectedCameraId != null) {
        await _engine.selectCamera(_selectedCameraId!);
        if (!_current(epoch)) return;
      }
      final cameraEnabled = isVideoEnabled && !_background;
      if (cameraEnabled != config.isVideo ||
          (cameraEnabled && useFrontCamera != config.useFrontCamera)) {
        try {
          await _engine.setVideoEnabled(cameraEnabled, front: useFrontCamera);
        } catch (_) {
          if (!_current(epoch)) return;
          isVideoEnabled = false;
          mediaError = AppStrings.t('callCameraStartFailed');
        }
      }
      if (!_current(epoch)) return;
      final pending = _pendingSignaling.putIfAbsent(config.callId, () => []);
      _pendingSignaling.removeWhere((id, _) => id != config.callId);
      // Keep buffering until the queue is drained so arrivals during an await
      // cannot overtake the earlier negotiation packets.
      while (pending.isNotEmpty) {
        await _deliverSignaling(pending.removeAt(0), epoch);
        if (!_current(epoch)) return;
      }
      _mediaStarted = true;
      _pendingSignaling.clear();
      await _engine.setMuted(isMuted);
      if (!_current(epoch)) return;
      if (isSpeaker) await _engine.setSpeaker(true);
      if (_current(epoch) && call?.phase != CallPhase.active) {
        _connectionDeadline = Timer(const Duration(seconds: 30), () {
          if (_current(epoch) && call?.phase != CallPhase.active) {
            diagnostics.record('connection_deadline', epoch);
            mediaError = AppStrings.t('groupCallError_connection_timeout');
            end();
          }
        });
      }
    } catch (error) {
      if (_current(epoch)) {
        diagnostics.record('native_start_failed', epoch);
        mediaError = AppStrings.t(
          'groupCallError_${_nativeFailureReason(error is PlatformException ? error.message ?? '' : '')}',
        );
        end();
      }
    } finally {
      if (generation == epoch) {
        _startingMedia = false;
        notifyListeners();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background = CallDevicePolicy.current.backgroundFor(state);
    if (background == null || background == _background) return;
    _background = background;
    if (call != null && isVideoEnabled && controlsEnabled) {
      final epoch = generation;
      unawaited(
        _engine.setVideoEnabled(!_background, front: useFrontCamera).catchError(
          (Object _) {
            if (_current(epoch) && !_background) {
              isVideoEnabled = false;
              mediaError = AppStrings.t('callCameraStartFailed');
              notifyListeners();
            }
          },
        ),
      );
    }
  }

  // MARK: - Helpers

  Uint8List _decodeKey(String? b64) {
    if (b64 == null || b64.isEmpty) return Uint8List(0);
    try {
      return base64.decode(b64);
    } catch (_) {
      return Uint8List(0);
    }
  }

  void _bindCallId(int callId) {
    final active = call;
    if (active == null || active.callId != 0) return;
    active.callId = callId;
    notifyListeners();
  }

  void _updatePhase(CallPhase phase, int callId) {
    if (call?.callId != callId) return;
    call?.phase = phase;
    unawaited(_ringtone.syncPhase(phase));
    notifyListeners();
  }

  void _clear() {
    final stoppedEpoch = generation;
    diagnostics.record('release_start', stoppedEpoch);
    generation = ++_nextGeneration;
    _connectionDeadline?.cancel();
    pendingOperations.clear();
    _deferredCalls.clear();
    _pendingSignaling.clear();
    _mediaStarted = false;
    _startingMedia = false;
    _mediaReleasing = true;
    _releaseFailed = false;
    final ringtoneStopped = _ringtone.stop();
    _mediaStopping = Future.wait([
      ringtoneStopped,
      _engine.prepareForShutdown(),
    ]).then<void>((_) {});
    unawaited(
      _mediaStopping!
          .then((_) {
            _mediaReleasing = false;
            _releaseFailed = false;
            coordinator.release(this);
            diagnostics.record('release_completed', stoppedEpoch);
          })
          .catchError((_) {
            _releaseFailed = true;
            diagnostics.record('release_failed', stoppedEpoch);
            mediaError = AppStrings.t('groupCallError_release_failed');
            notifyListeners();
          }),
    );
    call = null;
    isMuted = false;
    isSpeaker = false;
    isVideoEnabled = false;
    isScreenSharing = false;
    notifyListeners();
  }

  Future<void> _resolvePeer(int userId) async {
    try {
      final epoch = generation;
      final user = await _request({'@type': 'getUser', 'user_id': userId});
      if (!_current(epoch) || call?.peerUserId != userId) return;
      call?.peerName = TDParse.userName(user);
      call?.peerPhoto = TDParse.smallPhoto(user.obj('profile_photo'));
      notifyListeners();
    } catch (_) {}
  }
}
