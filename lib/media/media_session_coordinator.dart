/// Shared media playback primitives.
///
/// FVP is registered as the app's [VideoPlayerPlatform] implementation during
/// startup, so every controller created here has the same MDK backend on the
/// four supported platforms.  UI owns presentation controls while this class
/// owns player construction, decoder policy and lifetime accounting.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:video_player/video_player.dart';

import '../app/resource_runtime.dart';
import '../app/visual_resource_admission.dart';
import '../call/call_session_coordinator.dart';

enum MediaKind { video, animation, sticker, audio, preview }

/// Lifecycle ownership is independent from the media format. Inline chat
/// resources may be reclaimed on a chat switch, while fullscreen and transfer
/// resources must remain protected.
enum MediaSessionOwner {
  inlineChat,
  chatSticker,
  decorative,
  chatPreview,
  fullscreen,
  userInitiated,
  transfer,
  audioCall,
  recording,
}

enum MediaSessionState { opening, visible, background, releasing, disposed }

@visibleForTesting
bool mediaOwnerRequiresNativeReleaseDrain(MediaSessionOwner owner) =>
    owner == MediaSessionOwner.fullscreen ||
    owner == MediaSessionOwner.userInitiated;

/// Estimate a 16 MiB compressed-packet budget using average bitrate while
/// retaining enough runway for the local TDLib range bridge.
int mediaStreamBufferMaximumMs({
  required int encodedSizeBytes,
  required Duration duration,
}) {
  if (encodedSizeBytes <= 0 || duration <= Duration.zero) return 12000;
  return ((16 << 20) * (duration.inMilliseconds / encodedSizeBytes))
      .round()
      .clamp(4000, 12000);
}

/// Physical texture budget for an inline poster. Fullscreen players keep the
/// normal application limit; a chat-row poster never needs a 4K render target.
Size mediaPreviewTextureBudget({
  required double logicalWidth,
  required double logicalHeight,
  required double devicePixelRatio,
}) {
  const maxEdge = 720.0;
  const maxPixels = 720.0 * 720.0;
  var width = logicalWidth.isFinite && logicalWidth > 0 ? logicalWidth : 320.0;
  var height = logicalHeight.isFinite && logicalHeight > 0
      ? logicalHeight
      : 240.0;
  final dpr = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio.clamp(1.0, 4.0)
      : 1.0;
  width *= dpr;
  height *= dpr;
  final edgeScale = math.min(1.0, maxEdge / math.max(width, height));
  final pixelScale = math.min(1.0, math.sqrt(maxPixels / (width * height)));
  final scale = math.min(edgeScale, pixelScale);
  return Size(
    math.max(1, (width * scale).round()).toDouble(),
    math.max(1, (height * scale).round()).toDouble(),
  );
}

/// A media location independent of whether TDLib has finished the download.
sealed class MediaSource {
  const MediaSource();
  const factory MediaSource.file(String path) = FileMediaSource;
  const factory MediaSource.network(Uri uri) = NetworkMediaSource;
}

class FileMediaSource extends MediaSource {
  const FileMediaSource(this.path);
  final String path;
}

class NetworkMediaSource extends MediaSource {
  const NetworkMediaSource(this.uri);
  final Uri uri;
}

/// A small handle shared by non-visual media consumers.  It deliberately
/// exposes the established VideoPlayerController API so existing controls can
/// migrate without losing platform-specific UI behaviour.
class MediaSession {
  MediaSession._(
    this._coordinator,
    this.kind,
    this.source,
    this.controller,
    this.owner,
  ) : id = _nextId++;

  static int _nextId = 1;

  final MediaSessionCoordinator _coordinator;
  final int id;
  final MediaKind kind;
  final MediaSource source;
  final VideoPlayerController controller;
  final MediaSessionOwner owner;
  bool _released = false;
  Future<void>? _releaseFuture;
  ResourceLease? _runtimeLease;
  Future<void> _nativeReleaseDone = Future<void>.value();
  bool _visible = true;
  MediaSessionState _state = MediaSessionState.opening;
  final Set<VoidCallback> _releaseListeners = <VoidCallback>{};

  bool get isReleased => _released;
  MediaSessionState get state => _state;

  /// Completes only after the platform controller, texture and native player
  /// have finished tearing down. Decoder admission must use this barrier, not
  /// the much earlier logical [release] completion.
  Future<void> get nativeReleaseDone => _nativeReleaseDone;

  void setVisible(bool visible) {
    if (_released) return;
    _visible = visible;
    _runtimeLease?.update(priority: _resourcePriority);
    if (_state == MediaSessionState.opening) return;
    _state = visible ? MediaSessionState.visible : MediaSessionState.background;
  }

  void _markOpened() {
    if (!_released) {
      final size = controller.value.size;
      _runtimeLease?.update(
        estimatedBytes: (size.width * size.height * 4).ceil(),
      );
      _state = _visible
          ? MediaSessionState.visible
          : MediaSessionState.background;
    }
  }

  ResourcePriority get _resourcePriority => switch (owner) {
    MediaSessionOwner.userInitiated ||
    MediaSessionOwner.fullscreen ||
    MediaSessionOwner.transfer ||
    MediaSessionOwner.audioCall ||
    MediaSessionOwner.recording => ResourcePriority.userInitiated,
    MediaSessionOwner.inlineChat ||
    MediaSessionOwner.chatSticker ||
    MediaSessionOwner.decorative ||
    MediaSessionOwner.chatPreview =>
      _visible ? ResourcePriority.visible : ResourcePriority.page,
  };

  void _attachRuntimeLease() {
    final size = controller.value.size;
    _runtimeLease = ResourceRuntime.shared.register(
      owner: ResourceOwner(id: 'media-session:$id'),
      key: '${kind.name}:${source.runtimeType}',
      priority: _resourcePriority,
      estimatedBytes: (size.width * size.height * 4).ceil(),
      onRelease: () async {
        await release();
        await nativeReleaseDone;
      },
    );
    _runtimeLease!.markActive();
  }

  void _markDisposed() {
    _released = true;
    _state = MediaSessionState.disposed;
    _runtimeLease?.release();
    _runtimeLease = null;
  }

  /// Visual consumers can drop their [VideoPlayer] before a global memory
  /// reclaim disposes the underlying external texture.  This is deliberately
  /// separate from controller listeners: a disposed controller cannot safely
  /// accept another listener during a rebuild.
  void addReleaseListener(VoidCallback listener) =>
      _releaseListeners.add(listener);

  void removeReleaseListener(VoidCallback listener) =>
      _releaseListeners.remove(listener);

  Future<void> release() {
    if (_releaseFuture != null) return _releaseFuture!;
    if (_released) return Future<void>.value();
    return _releaseFuture = _releaseOnce();
  }

  Future<void> _releaseOnce() {
    _released = true;
    _state = MediaSessionState.releasing;
    if (kDebugMode) {
      debugPrint(
        '[video-session] release id=$id kind=${kind.name} owner=${owner.name}',
      );
    }
    // Logical ownership is released immediately. Mounted consumers must drop
    // their VideoPlayer subtree before native FVP/MDK disposes the controller;
    // otherwise a retained chat row can rebuild with a disposed controller on
    // the first foreground frame.
    _state = MediaSessionState.disposed;
    _coordinator._released(this);
    final hadMountedConsumer = _releaseListeners.isNotEmpty;
    final nativeReleaseCompleter = Completer<void>();
    _nativeReleaseDone = nativeReleaseCompleter.future;
    _runtimeLease?.release();
    _runtimeLease = null;
    for (final listener in _releaseListeners.toList(growable: false)) {
      listener();
    }
    _releaseListeners.clear();
    final nativeRelease = _coordinator.disposeController(
      controller,
      waitForUiDetach: hadMountedConsumer,
    );
    unawaited(
      nativeRelease.then(
        (_) => nativeReleaseCompleter.complete(),
        onError: (Object error, StackTrace stackTrace) =>
            nativeReleaseCompleter.completeError(error, stackTrace),
      ),
    );
    return Future<void>.value();
  }
}

/// Explicit ownership name for new call sites; kept source-compatible with the
/// existing [MediaSession] API used throughout the app.
typedef MediaSessionLease = MediaSession;

/// One place for cross-platform decoder choices and decoder lifetime budget.
///
/// The MDK decoder names are intentionally explicit.  `FFmpeg`/`dav1d` stay
/// last as compatibility fallbacks; the former Android configuration put them
/// first and inadvertently disabled MediaCodec for normal playback.
class MediaSessionCoordinator {
  MediaSessionCoordinator._() {
    CallSessionCoordinator.shared.registerInterruption(this, () async {
      for (final controller in List.of(_managedControllers)) {
        if (controller.value.isInitialized) {
          await controller.pause();
          await controller.setVolume(0);
        }
      }
    });
  }
  static final shared = MediaSessionCoordinator._();

  final Set<MediaSession> _sessions = <MediaSession>{};
  final Set<VideoPlayerController> _managedControllers =
      <VideoPlayerController>{};
  final _pendingNativeReleases = <VideoPlayerController, Future<void>>{};
  int _lastReportedPendingNativeReleases = 0;
  bool _acceptingNewControllers = true;
  bool _visualAdmissionOpen = true;
  static const _hardwareInitTimeout = Duration(seconds: 30);
  static const _softwareInitTimeout = Duration(seconds: 20);
  static const _controllerCommandTimeout = Duration(seconds: 4);
  static const bool _macosVideoToolboxEnabled = bool.fromEnvironment(
    'NAVO_MACOS_VT',
    defaultValue: true,
  );

  static bool get macosVideoToolboxEnabled => _macosVideoToolboxEnabled;

  /// Permanently closes admission before process teardown begins.
  void beginShutdown() {
    _acceptingNewControllers = false;
    _visualAdmissionOpen = false;
  }

  /// Closes decoder admission without affecting protected audio, transfer or
  /// fullscreen sessions.  Used around a system sleep/wake boundary so a
  /// retained chat tree cannot recreate FVP textures while its previous
  /// native players are still tearing down.
  void setVisualAdmissionOpen(bool value) {
    _visualAdmissionOpen = value;
  }

  // iOS 15's VideoToolbox path can block in native initialization rather than
  // report a recoverable error. Starting FVP with the software path there is
  // preferable to leaving the fullscreen route unresponsive for its timeout.
  static bool get _ios15NeedsSoftwareDecode =>
      defaultTargetPlatform == TargetPlatform.iOS &&
      RegExp(r'(^|\s)15(?:[._\s]|$)').hasMatch(Platform.operatingSystemVersion);

  static List<String> hardwareDecodersFor(TargetPlatform platform) {
    switch (platform) {
      case TargetPlatform.android:
        // Match FVP/MDK's supported Android default. The extra FFmpeg-backed
        // `MediaCodec` entry can block without producing frames on some OEM
        // devices; AMediaCodec already provides the hardware path.
        return const ['AMediaCodec', ...softwareDecoders];
      case TargetPlatform.iOS:
        return const ['VT', ...softwareDecoders];
      case TargetPlatform.macOS:
        return _macosVideoToolboxEnabled
            ? const ['VT', ...softwareDecoders]
            : softwareDecoders;
      case TargetPlatform.windows:
        return const ['MFT:d3d=11', 'D3D11', 'DXVA', ...softwareDecoders];
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return softwareDecoders;
    }
  }

  // Auto-sized software thread pools can retain extra decode surfaces, even
  // while paused. Hardware decoders retain their existing priority.
  static const _ffmpegDecoder = 'FFmpeg:threads=4';
  static const List<String> softwareDecoders = [
    _ffmpegDecoder,
    'dav1d:threads=4',
  ];

  /// Called before a controller is initialized.  It is also used by legacy
  /// views during migration, so all visual media follows one decoder policy.
  VideoPlayerController createFileController(
    String path, {
    Size? textureBudget,
    bool allowHap = false,
  }) => _configure(
    VideoPlayerController.file(
      File(path),
      httpHeaders: _textureOptions(textureBudget),
    ),
    allowHap: allowHap,
  );

  VideoPlayerController createNetworkController(
    Uri uri, {
    Size? textureBudget,
    bool allowHap = false,
  }) => _configure(
    VideoPlayerController.networkUrl(
      uri,
      httpHeaders: _textureOptions(textureBudget),
    ),
    allowHap: allowHap,
  );

  static Map<String, String> _textureOptions(Size? budget) {
    if (budget == null) return const <String, String>{};
    return fvp.fvpTextureSizeOptions(
      maxWidth: budget.width.round(),
      maxHeight: budget.height.round(),
    );
  }

  VideoPlayerController _configure(
    VideoPlayerController controller, {
    bool forceSoftware = false,
    bool allowHap = false,
  }) {
    // A native video texture may outlive the widget that created it.  Never
    // create one while the Flutter engine is being torn down: MDK would then
    // attempt to mark a frame on an invalid engine handle.
    if (!_acceptingNewControllers) {
      throw StateError('Cannot create a media controller during shutdown');
    }
    _managedControllers.add(controller);
    void protectCallAudio() {
      if (CallSessionCoordinator.shared.occupied &&
          controller.value.volume > 0) {
        unawaited(controller.setVolume(0).catchError((Object _) {}));
      }
    }

    controller.addListener(protectCallAudio);
    protectCallAudio();
    // FVP exposes per-controller decoder selection.  Do not make a failure to
    // apply an optional backend capability prevent a normal player startup.
    try {
      final platform = defaultTargetPlatform;
      final decoders = forceSoftware || _ios15NeedsSoftwareDecode
          ? softwareDecoders
          : hardwareDecodersFor(platform);
      controller.setVideoDecoders(
        allowHap && decoders.first == 'VT' && platform == TargetPlatform.macOS
            ? [decoders.first, 'hap', ...decoders.skip(1)]
            : decoders,
      );
    } catch (_) {}
    return controller;
  }

  Future<MediaSession> open(
    MediaSource source, {
    required MediaKind kind,
    MediaSessionOwner owner = MediaSessionOwner.inlineChat,
    Size? textureBudget,
    Duration? initializationTimeout,
    int encodedSizeBytes = 0,
  }) async {
    final isVisual =
        kind != MediaKind.audio &&
        owner != MediaSessionOwner.audioCall &&
        owner != MediaSessionOwner.recording &&
        owner != MediaSessionOwner.transfer;
    if (isVisual &&
        (!_visualAdmissionOpen || !VisualResourceAdmission.shared.isOpen)) {
      throw StateError('Visual media admission is suspended');
    }
    // MDK destroys its FrameReader on a native worker after the Dart
    // controller has already been released logically. Starting a new
    // user-facing player during that window can race FrameReaderImpl::load
    // and crash in mdk.read. Inline animations remain concurrent; only a
    // user-requested playback transition waits for prior native teardown.
    if (mediaOwnerRequiresNativeReleaseDrain(owner) &&
        _hasPendingNativeReleases) {
      final drained = await waitForNativeReleaseDrain(
        timeout: const Duration(seconds: 5),
      );
      if (!drained) {
        throw StateError('Native media texture release is still in progress');
      }
    }
    final controller = switch (source) {
      FileMediaSource(:final path) => createFileController(
        path,
        textureBudget: textureBudget,
      ),
      NetworkMediaSource(:final uri) => createNetworkController(
        uri,
        textureBudget: textureBudget,
      ),
    };
    final session = MediaSession._(this, kind, source, controller, owner);
    session._attachRuntimeLease();
    _sessions.add(session);
    try {
      await controller.initialize().timeout(
        initializationTimeout ?? _hardwareInitTimeout,
      );
      if (source is NetworkMediaSource && kind == MediaKind.video) {
        _configureStreamBuffer(controller, encodedSizeBytes: encodedSizeBytes);
      }
      session._markOpened();
      if (kDebugMode) {
        debugPrint(
          '[video-session] open id=${session.id} kind=${kind.name} '
          'owner=${owner.name} source=${source.runtimeType}',
        );
      }
      return session;
    } catch (error, stackTrace) {
      await disposeController(controller);
      _sessions.remove(session);
      session._markDisposed();
      // Network, file and malformed-source errors must not globally disable
      // hardware decode. Retry only failures attributable to the decoder,
      // texture path or an initialization stall.
      if (!_isRecoverableDecoderFailure(error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      if (isVisual && _hasPendingNativeReleases) {
        final drained = await waitForNativeReleaseDrain(
          timeout: const Duration(seconds: 5),
        );
        if (!drained) Error.throwWithStackTrace(error, stackTrace);
      }
      final fallback = switch (source) {
        FileMediaSource(:final path) => _configure(
          VideoPlayerController.file(
            File(path),
            httpHeaders: _textureOptions(textureBudget),
          ),
          forceSoftware: true,
        ),
        NetworkMediaSource(:final uri) => _configure(
          VideoPlayerController.networkUrl(
            uri,
            httpHeaders: _textureOptions(textureBudget),
          ),
          forceSoftware: true,
        ),
      };
      final recovered = MediaSession._(this, kind, source, fallback, owner);
      recovered._attachRuntimeLease();
      _sessions.add(recovered);
      try {
        await fallback.initialize().timeout(
          initializationTimeout ?? _softwareInitTimeout,
        );
        if (source is NetworkMediaSource && kind == MediaKind.video) {
          _configureStreamBuffer(fallback, encodedSizeBytes: encodedSizeBytes);
        }
        recovered._markOpened();
        if (kDebugMode) {
          debugPrint(
            '[video-session] software-fallback id=${recovered.id} '
            'kind=${kind.name} owner=${owner.name}',
          );
        }
        return recovered;
      } catch (_) {
        await disposeController(fallback);
        _sessions.remove(recovered);
        recovered._markDisposed();
        rethrow;
      }
    }
  }

  /// Reserve extra runway for TDLib's sparse-file stream. Use the known
  /// encoded size to shorten the packet queue only for high-bitrate media.
  static void _configureStreamBuffer(
    VideoPlayerController controller, {
    int encodedSizeBytes = 0,
  }) {
    try {
      fvp.FVPControllerExtensions(controller).setBufferRange(
        min: 2500,
        max: mediaStreamBufferMaximumMs(
          encodedSizeBytes: encodedSizeBytes,
          duration: controller.value.duration,
        ),
      );
    } catch (_) {
      // Advanced FVP controls are optional on unsupported/test backends.
    }
  }

  static bool _isRecoverableDecoderFailure(Object error) {
    if (error is TimeoutException) return true;
    final text = switch (error) {
      PlatformException(:final code, :final message) =>
        '$code ${message ?? ''}',
      _ => error.toString(),
    }.toLowerCase();
    return const <String>[
      'decoder',
      'codec',
      'videotoolbox',
      'mediacodec',
      'texture',
      'render',
      'gpu',
      'video size',
      'prepare timeout',
    ].any(text.contains);
  }

  /// Releases non-visible video textures during app memory pressure / hidden
  /// window events. Audio sessions are intentionally left alone.
  Future<void> releaseInactiveVisualSessions() async {
    final stale = _sessions
        .where(
          (session) =>
              session.kind != MediaKind.audio &&
              (session.owner == MediaSessionOwner.inlineChat ||
                  session.owner == MediaSessionOwner.chatSticker ||
                  session.owner == MediaSessionOwner.decorative ||
                  session.owner == MediaSessionOwner.chatPreview) &&
              session.state == MediaSessionState.background,
        )
        .toList(growable: false);
    for (final session in stale) {
      await session.release();
    }
  }

  /// Releases chat animation sessions when the app is backgrounded without
  /// touching user-facing video playback or audio. Chat rows are rebuilt from
  /// thumbnails on resume, so retaining their native decoders while hidden
  /// only inflates signed-build RSS.
  Future<void> releaseBackgroundChatSessions() async {
    final stale = _sessions
        .where(
          (session) =>
              (session.kind == MediaKind.animation ||
                  session.kind == MediaKind.sticker ||
                  session.kind == MediaKind.preview) &&
              (session.owner == MediaSessionOwner.inlineChat ||
                  session.owner == MediaSessionOwner.chatSticker ||
                  session.owner == MediaSessionOwner.decorative ||
                  session.owner == MediaSessionOwner.chatPreview),
        )
        .toList(growable: false);
    for (final session in stale) {
      session.setVisible(false);
      await session.release();
    }
  }

  /// Drops picker/inline-preview players without touching media that belongs
  /// to the visible chat transcript. Candidate panels are short-lived and can
  /// otherwise leave native teardown work queued after their route is gone.
  Future<void> releaseChatPreviewSessions() async {
    final stale = _sessions
        .where((session) => session.owner == MediaSessionOwner.chatPreview)
        .toList(growable: false);
    for (final session in stale) {
      session.setVisible(false);
      await session.release();
    }
  }

  bool get _hasPendingNativeReleases =>
      _pendingNativeReleases.isNotEmpty || fvp.quarantinedPlayerCount != 0;

  /// Waits briefly for logically released preview textures to leave the
  /// native FVP queue. A picker should remain on its poster rather than create
  /// a new decoder while an old candidate is still being torn down.
  Future<bool> waitForNativeReleaseDrain({
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    if (!_hasPendingNativeReleases) return true;
    final deadline = DateTime.now().add(timeout);
    while (_hasPendingNativeReleases && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 24));
    }
    return !_hasPendingNativeReleases;
  }

  /// Releases every visual decoder after a long system suspend. Audio is
  /// intentionally excluded so calls and recordings keep their ownership.
  /// Mounted visual consumers receive the existing release callback and can
  /// recreate their controller when they become visible again.
  Future<void> releaseAllVisualSessions() async {
    final sessions = _sessions
        .where(
          (session) =>
              session.kind != MediaKind.audio &&
              session.owner != MediaSessionOwner.audioCall &&
              session.owner != MediaSessionOwner.recording &&
              session.owner != MediaSessionOwner.transfer,
        )
        .toList(growable: false);
    for (var i = 0; i < sessions.length; i += 4) {
      final end = i + 4 < sessions.length ? i + 4 : sessions.length;
      await Future.wait([
        for (final session in sessions.sublist(i, end))
          // `release` detaches the widget synchronously and starts native
          // teardown. Do not wait for each player here: with dozens of
          // retained chat rows that made wake serially wait four seconds per
          // batch.
          session.release(),
      ]);
    }
    // The caller keeps visual admission closed while this bounded global
    // barrier drains. A stuck driver is quarantined by the controller path;
    // it must not turn system wake into an unbounded UI freeze.
    await waitForNativeReleaseDrain(timeout: const Duration(seconds: 4));
  }

  void _released(MediaSession session) {
    _sessions.remove(session);
    _managedControllers.remove(session.controller);
  }

  void forgetLegacyController(VideoPlayerController controller) {
    _managedControllers.remove(controller);
  }

  /// Stops every known source of external texture frames before FVP tears
  /// down its native player registry.  This order is important on macOS: a
  /// decoder callback after the engine is gone logs `Invalid engine handle`.
  Future<void> disposeAllManagedControllers() async {
    beginShutdown();
    final sessions = _sessions.toList(growable: false);
    for (final session in sessions) {
      await session.release();
    }
    final controllers = _managedControllers.toList(growable: false);
    for (final controller in controllers) {
      await disposeController(controller);
    }
    _sessions.clear();
    final pending = _pendingNativeReleases.values.toList(growable: false);
    if (pending.isNotEmpty) {
      try {
        await Future.wait(pending).timeout(const Duration(seconds: 15));
      } catch (_) {
        // FVP quarantine keeps native ownership safe; shutdown must not hang.
      }
    }
  }

  /// Idempotent best-effort release for legacy users of VideoPlayerController.
  /// New visual call sites should use this instead of disposing directly so a
  /// controller cannot keep a stale texture registration in the shutdown set.
  Future<void> disposeController(
    VideoPlayerController controller, {
    bool waitForUiDetach = false,
  }) async {
    final pending = _pendingNativeReleases[controller];
    if (pending != null) return pending;
    _managedControllers.remove(controller);
    final operation = () async {
      if (waitForUiDetach) {
        // A release listener clears the controller synchronously via setState,
        // but Flutter commits that new subtree on the next frame. Give it one
        // bounded frame before disposing the ChangeNotifier/texture. Hidden
        // apps may not render, so the timeout keeps reclamation finite.
        await Future.any<void>([
          WidgetsBinding.instance.endOfFrame,
          Future<void>.delayed(const Duration(milliseconds: 100)),
        ]);
      }
      try {
        await controller.pause().timeout(_controllerCommandTimeout);
      } catch (_) {}
      try {
        await controller.dispose();
      } catch (_) {}
    }();
    _pendingNativeReleases[controller] = operation;
    if (kDebugMode &&
        _pendingNativeReleases.length >= 8 &&
        _lastReportedPendingNativeReleases < 8) {
      _lastReportedPendingNativeReleases = _pendingNativeReleases.length;
      debugPrint(
        '[media-release] native teardown backlog=${_pendingNativeReleases.length}',
      );
    }
    unawaited(
      operation.whenComplete(() {
        _pendingNativeReleases.remove(controller);
        if (_pendingNativeReleases.length < 2) {
          _lastReportedPendingNativeReleases = 0;
        }
      }),
    );
    await operation;
  }

  bool get hasForegroundPlayback => _sessions.any((session) =>
      !session.isReleased &&
      (session.owner == MediaSessionOwner.recording ||
          (mediaOwnerRequiresNativeReleaseDrain(session.owner) &&
              session.controller.value.isPlaying)));

  int get activeSessionCount => _sessions.length;

  int get activeAnimationSessionCount =>
      _sessions.where((session) => session.kind == MediaKind.animation).length;

  int get activePreviewSessionCount =>
      _sessions.where((session) => session.kind == MediaKind.preview).length;

  int get inlineStickerSessionCount => _sessions
      .where(
        (session) =>
            session.owner == MediaSessionOwner.inlineChat &&
            session.kind == MediaKind.sticker,
      )
      .length;

  int get chatStickerSessionCount => _sessions
      .where(
        (session) =>
            session.owner == MediaSessionOwner.chatSticker &&
            session.kind == MediaKind.sticker,
      )
      .length;

  int get decorativeStickerSessionCount => _sessions
      .where(
        (session) =>
            session.owner == MediaSessionOwner.decorative &&
            session.kind == MediaKind.sticker,
      )
      .length;

  int get backgroundSessionCount => _sessions
      .where((session) => session.state == MediaSessionState.background)
      .length;

  int get managedControllerCount => _managedControllers.length;

  /// Native FVP releases which have logically detached from the UI but are
  /// still waiting for decoder/texture teardown. A sustained non-zero value
  /// indicates a platform release barrier problem rather than a Dart cache.
  int get pendingNativeReleaseCount => _pendingNativeReleases.length;
}
