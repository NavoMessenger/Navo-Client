import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:fvp/fvp.dart' as fvp;
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';
import 'package:video_player/video_player.dart';
import '../chat/navo_links.dart';
import '../call/call_media_devices.dart';
import '../call/call_duration_text.dart';
import '../call/call_session_coordinator.dart';
import '../call/group/group_call_screen_picker.dart';
import '../chat/dart_tgs_path_player.dart';
import '../chat/tgs_decode_pool.dart';

import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/first_frame_image.dart';
import '../components/glass_popup_menu.dart';
import '../components/media_loading_backdrop.dart';
import '../components/navo_glass_components.dart';
import '../components/search_field.dart';
import '../components/navo_glass_dialog.dart';
import '../components/toast.dart';
import '../media/media_session_coordinator.dart';
import '../media/video_resume_store.dart';
import '../theme/app_theme.dart';
import '../theme/child_engine_glass.dart';
import '../theme/glass_profile.dart';
import '../theme/glass_performance_controller.dart';
import '../theme/glass_surface_style.dart';
import '../theme/system_appearance.dart';
import 'desktop_aux_peer.dart';
import 'desktop_aux_close_transaction.dart';
import 'desktop_aux_window_os.dart';
import 'desktop_aux_window_protocol.dart';

Future<void> runDesktopAuxWindow(
  WindowController controller,
  DesktopAuxWindowArgs args,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeChildEngineGlass();
  childGlassTint.value = args.effectiveGlassTint;
  childGlassPerformance.value = GlassPerformanceMode.decode(
    args.glassPerformanceMode,
  );
  applyChildAccent(args.brandColor);
  final locale =
      AppLocalizations.localeFromTag(args.localeTag) ??
      AppLocalizations.fallbackLocale;
  final resolvedLocale = AppLocalizations.resolve(locale);
  // Intl expects a BCP-47 locale tag (for example zh-Hans), not the internal
  // message-table key (zhHans). Using the table key made a child engine's
  // first frame fall back to English until the localization delegate loaded.
  Intl.defaultLocale = resolvedLocale.toLanguageTag();
  final client = _DesktopAuxClient.window(
    controller.windowId,
    accountSlot: args.accountSlot,
    kind: args.kind,
    windowGeneration: args.generation,
  );
  await client.initialize();
  switch (args.kind) {
    case DesktopAuxWindowKind.media:
      // Child-engine-only limits. The main engine and Android/iOS player
      // configuration are intentionally untouched.
      fvp.registerWith(
        options: <String, dynamic>{
          'platforms': <String>[Platform.operatingSystem],
          'video.decoders': MediaSessionCoordinator.hardwareDecodersFor(
            defaultTargetPlatform,
          ),
          'maxWidth': 1920,
          'maxHeight': 1920,
        },
      );
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.maximumSize = 16;
      imageCache.maximumSizeBytes = 48 << 20;
      await configureDesktopAuxWindow(
        width: 1040,
        height: 760,
        title: 'Navo Media',
      );
      runApp(
        wrapChildEngineGlass(
          tint: args.effectiveGlassTint,
          liveTint: childGlassTint,
          livePerformanceMode: childGlassPerformance,
          windowRole: args.kind.name,
          _DesktopMediaWindowApp(
            args: args,
            client: client,
            locale: resolvedLocale,
          ),
        ),
      );
    case DesktopAuxWindowKind.call:
      await configureDesktopAuxWindow(
        width: 520,
        height: 720,
        title: AppStrings.t(AppStringKeys.callWindowTitle),
      );
      runApp(
        wrapChildEngineGlass(
          tint: args.effectiveGlassTint,
          liveTint: childGlassTint,
          livePerformanceMode: childGlassPerformance,
          windowRole: args.kind.name,
          _PlaceholderCallWindowApp(
            args: args,
            client: client,
            locale: resolvedLocale,
          ),
        ),
      );
  }
  await client.ready();
}

/// Boots a media/call renderer in a real helper process. The helper does not
/// initialize TDLib and its only business connection is the authenticated
/// loopback peer supplied by the main process.
class _AuxResourceToken {
  _AuxResourceToken(this._registry, this.generation, this.kind, this._release);

  final _AuxResourceRegistry _registry;
  final int generation;
  final String kind;
  final Future<void> Function() _release;
  Future<void>? _releaseFuture;

  Future<void> release() {
    final existing = _releaseFuture;
    if (existing != null) return existing;
    late final Future<void> task;
    task = Future<void>.sync(_release).whenComplete(() {
      _registry._completed(this);
    });
    _releaseFuture = task;
    return task;
  }
}

class _AuxResourceRegistry {
  final Set<_AuxResourceToken> _tokens = {};

  _AuxResourceToken register(
    int generation,
    String kind,
    Future<void> Function() release,
  ) {
    final token = _AuxResourceToken(this, generation, kind, release);
    _tokens.add(token);
    return token;
  }

  void _completed(_AuxResourceToken token) => _tokens.remove(token);

  Future<void> releaseGeneration(int generation) => Future.wait<void>([
    for (final token
        in _tokens
            .where((token) => token.generation == generation)
            .toList(growable: false))
      token.release(),
  ]);

  Future<void> releaseAll() => Future.wait<void>([
    for (final token in _tokens.toList(growable: false)) token.release(),
  ]);

  int count(String kind) => _tokens.where((token) => token.kind == kind).length;
  int get pending => _tokens.length;
}

class _DesktopAuxClient extends ChangeNotifier {
  _DesktopAuxClient.window(
    this.windowId, {
    required this.accountSlot,
    required this.kind,
    required this.windowGeneration,
  }) : _peer = DesktopAuxWindowMethodPeer(
         WindowMethodChannel(desktopAuxPeerChannel(windowId)),
       ),
       _host = DesktopAuxWindowMethodPeer(
         const WindowMethodChannel(
           kDesktopAuxHostChannel,
           mode: ChannelMode.unidirectional,
         ),
       );

  final String windowId;
  final int accountSlot;
  final DesktopAuxWindowKind kind;
  final int windowGeneration;
  final DesktopAuxPeer _peer;
  final DesktopAuxPeer _host;
  int generation = -1;
  List<DesktopMediaItem> mediaItems = const [];
  int mediaIndex = 0;
  String title = '';
  DesktopMediaResumeState? mediaResumeState;
  CallWindowSnapshot? call;
  String? lastCallCommandError;
  int _callCommandRequestId = 0;
  final Map<String, ({int generation, int revision})> _pendingCallCommands = {};
  final Map<String, Timer> _callCommandTimeouts = {};
  final _AuxResourceRegistry _resources = _AuxResourceRegistry();
  StreamSubscription<MethodCall>? _windowEvents;
  Future<void>? _closeFuture;
  final DesktopAuxSerialResourceGate _mediaActivationGate =
      DesktopAuxSerialResourceGate();
  bool callVisible = true;
  Future<void> Function()? beforeClose;

  Future<void> initialize() async {
    await _peer.setMethodCallHandler(_onCall);
    CallSessionCoordinator.shared.confirmStop = () async {
      final allowed =
          await _peer.invokeMethod<bool>('requestAudibleMedia') ?? false;
      if (allowed) CallSessionCoordinator.shared.release(this);
      return allowed;
    };
    if (await invokeDesktopAuxStartup<bool>(
          () => _peer.invokeMethod<bool>('callAudioOccupied'),
          accepted: (value) => value != null,
        ) ==
        true) {
      CallSessionCoordinator.shared.claim(this, () async {});
    }
    // The package window event remains for Windows and compatibility. macOS
    // also delivers a dedicated child-engine method call so a title-bar close
    // can never be lost to the broadcast listener registration race.
    await registerDesktopAuxNativeCloseHandler(close);
    _windowEvents = onWindowEvents.listen((event) {
      if (event.method == 'onCloseRequested') unawaited(close());
    });
  }

  _AuxResourceToken registerResource(
    int resourceGeneration,
    String kind,
    Future<void> Function() cleanup,
  ) => _resources.register(resourceGeneration, kind, cleanup);

  Future<void> activateMediaPage(
    int requestGeneration,
    Future<void> Function() activate,
  ) {
    return _mediaActivationGate.transition(
      canActivate: () =>
          requestGeneration == generation && mediaItems.isNotEmpty,
      // This is the per-window hard barrier that also covers PageView swipes
      // inside one media group, not just replaceMedia calls.
      releasePrevious: () async {
        await _resources.releaseGeneration(requestGeneration);
        if (fvp.activePlayerCount != 0) await fvp.shutdownAndDrain();
      },
      activate: activate,
    );
  }

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'protectCallAudio') {
      if (call.arguments == true) {
        CallSessionCoordinator.shared.claim(this, () async {});
        await CallSessionCoordinator.shared.prepareMedia();
      } else {
        CallSessionCoordinator.shared.release(this);
      }
      return null;
    }
    if (call.method == 'updateGlassAppearance' && call.arguments is Map) {
      if ((call.arguments as Map).containsKey('brandColor'))
        applyChildAccent((call.arguments as Map)['brandColor']);
      if ((call.arguments as Map).containsKey('glassPerformanceMode')) {
        childGlassPerformance.value = GlassPerformanceMode.decode(
          (call.arguments as Map)['glassPerformanceMode'],
        );
      }
      childGlassTint.value = decodeGlassTint(
        tint: (call.arguments as Map)['glassTint'],
      );
      return null;
    }
    if (call.method == 'updateGlassPreset' && call.arguments is String) {
      childGlassTint.value = decodeGlassTint(preset: call.arguments);
      return null;
    }
    if (call.method == 'replaceCall') {
      final json = Map<dynamic, dynamic>.from(call.arguments as Map);
      final snapshot = CallWindowSnapshot.fromJson(json);
      final current = this.call;
      if (snapshot.generation < generation ||
          (snapshot.generation == generation &&
              current != null &&
              snapshot.revision < current.revision)) {
        return null;
      }
      generation = snapshot.generation;
      this.call = snapshot;
      if (snapshot.group != null && current?.group == null) {
        await configureDesktopAuxWindow(
          width: 1100,
          height: 760,
          title: snapshot.peerName,
        );
      } else if (snapshot.group == null && current?.group != null) {
        await configureDesktopAuxWindow(
          width: 520,
          height: 720,
          title: AppStrings.t(AppStringKeys.callWindowTitle),
        );
      }
      callVisible = json['windowVisible'] != false;
      for (final entry in _pendingCallCommands.entries.toList()) {
        final pending = entry.value;
        if (snapshot.generation != pending.generation ||
            snapshot.revision > pending.revision) {
          _clearPendingCallCommand(entry.key, notify: false);
        }
      }
      notifyListeners();
      WidgetsBinding.instance.addPostFrameCallback((_) => contentReady());
      return null;
    }
    if (call.method == 'suspendMedia') {
      final map = Map<dynamic, dynamic>.from(
        call.arguments as Map? ?? const {},
      );
      final target = (map['generation'] as num?)?.toInt() ?? generation;
      final resume = mediaResumeState?.index == mediaIndex
          ? mediaResumeState
          : DesktopMediaResumeState(
              index: mediaIndex,
              positionMilliseconds: 0,
              wasPlaying: false,
              volume: 1,
              speed: 1,
            );
      final snapshot = await _suspendMedia(target);
      mediaResumeState = null;
      return {
        ...snapshot.toJson(),
        if (resume != null) 'resumeState': resume.toJson(),
      };
    }
    if (call.method == 'setCallVisible') {
      final map = Map<dynamic, dynamic>.from(
        call.arguments as Map? ?? const {},
      );
      final target = (map['generation'] as num?)?.toInt() ?? -1;
      if (target != generation) return resourceSnapshot().toJson();
      callVisible = map['visible'] == true;
      notifyListeners();
      await _waitForUnmount();
      if (!callVisible) await _resources.releaseGeneration(target);
      await _reportVisibility(callVisible);
      return resourceSnapshot().toJson();
    }
    if (call.method == 'resourceSnapshot') return resourceSnapshot().toJson();
    if (call.method == 'prepareShutdown') {
      await _prepareShutdown();
      return resourceSnapshot().toJson();
    }
    if (call.method != 'replaceMedia')
      throw MissingPluginException(call.method);
    final map = Map<dynamic, dynamic>.from(call.arguments as Map);
    final nextGeneration = (map['generation'] as num?)?.toInt() ?? -1;
    if (nextGeneration < generation) return null;
    if (generation >= 0) await _suspendMedia(generation);
    generation = nextGeneration;
    final rawItems = map['items'] as List? ?? const [];
    mediaItems = rawItems
        .whereType<Map>()
        .map(DesktopMediaItem.fromJson)
        .where((item) => item.fileId > 0)
        .toList(growable: false);
    mediaIndex = ((map['startIndex'] as num?)?.toInt() ?? 0).clamp(
      0,
      mediaItems.isEmpty ? 0 : mediaItems.length - 1,
    );
    title = map['title']?.toString() ?? '';
    mediaResumeState = DesktopMediaResumeState.tryParse(map['resumeState']);
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => contentReady());
    return null;
  }

  Future<String?> resolveFile(
    int fileId,
    int requestGeneration, {
    bool stream = false,
    bool thumbnail = false,
    int durationSeconds = 0,
    String? sourceId,
  }) => _peer.invokeMethod<String>('resolveFile', {
    'fileId': fileId,
    'generation': requestGeneration,
    'stream': stream,
    'thumbnail': thumbnail,
    'durationSeconds': durationSeconds,
    'sourceId': sourceId,
  });

  Future<String?> resolveCallPhoto(int fileId, int requestGeneration) =>
      _peer.invokeMethod<String>('resolveCallPhoto', {
        'fileId': fileId,
        'generation': requestGeneration,
      });

  Future<void> releaseMediaSource(
    int fileId,
    int requestGeneration, {
    required String sourceId,
  }) => _peer.invokeMethod<void>('releaseMediaSource', {
    'fileId': fileId,
    'generation': requestGeneration,
    'sourceId': sourceId,
  });

  Future<Duration> loadMediaResume(
    DesktopMediaItem item,
    int requestGeneration,
    Duration duration,
  ) async {
    try {
      final milliseconds = await _peer.invokeMethod<int>('loadMediaResume', {
        'generation': requestGeneration,
        'fileId': item.fileId,
        'sourceChatId': item.sourceChatId,
        'messageId': item.messageId,
        'durationMilliseconds': duration.inMilliseconds,
      });
      return VideoResumeStore.normalize(
        Duration(milliseconds: milliseconds ?? 0),
        duration,
      );
    } catch (_) {
      return Duration.zero;
    }
  }

  Future<void> saveMediaResume(
    DesktopMediaItem item,
    int requestGeneration,
    Duration position,
    Duration duration,
  ) async {
    try {
      await _peer.invokeMethod<void>('saveMediaResume', {
        'generation': requestGeneration,
        'fileId': item.fileId,
        'sourceChatId': item.sourceChatId,
        'messageId': item.messageId,
        'positionMilliseconds': position.inMilliseconds,
        'durationMilliseconds': duration.inMilliseconds,
      });
    } catch (_) {}
  }

  Future<void> ready() async {
    await invokeDesktopAuxStartup<bool>(
      () => _host.invokeMethod<bool>('ready', {
        'windowId': windowId,
        'kind': kind.name,
        'windowGeneration': windowGeneration,
      }),
      accepted: (value) => value == true,
    );
  }

  Future<void> contentReady() => _host.invokeMethod<void>('contentReady', {
    'windowId': windowId,
    'kind': kind.name,
    'windowGeneration': windowGeneration,
    'generation': generation,
  });

  Future<void> close() => _closeFuture ??= _close().whenComplete(() {
    _closeFuture = null;
  });

  Future<void> _close() async {
    final closeGeneration = generation;
    if (kind != DesktopAuxWindowKind.media) {
      await _closeAccepted(closeGeneration);
      return;
    }
    final identity = {
      'windowId': windowId,
      'kind': kind.name,
      'windowGeneration': windowGeneration,
      'generation': closeGeneration,
    };
    await runDesktopAuxCloseTransaction(
      begin: () async =>
          await _host.invokeMethod<bool>('closing', identity) == true,
      close: () => _closeAccepted(closeGeneration),
      cancel: () => _host.invokeMethod<void>('closeCancelled', identity),
    );
  }

  Future<void> _closeAccepted(int closeGeneration) async {
    for (final timer in _callCommandTimeouts.values) {
      timer.cancel();
    }
    _callCommandTimeouts.clear();
    _pendingCallCommands.clear();
    await beforeClose?.call();
    // Keep the final Flutter frame and paused controller alive until AppKit or
    // Win32 confirms that fullscreen has been exited and the child window is
    // hidden. Continuing after a timeout is what produces a permanent black
    // fullscreen surface.
    await prepareDesktopAuxWindowForHide().timeout(const Duration(seconds: 7));
    final released = kind == DesktopAuxWindowKind.media
        ? await _suspendMedia(closeGeneration)
        : await _suspendCall(closeGeneration);
    try {
      await _peer.invokeMethod<void>('close', {
        'generation': closeGeneration,
        'resources': released.toJson(),
      });
    } catch (_) {
      await hideDesktopAuxWindow();
      if (kind == DesktopAuxWindowKind.media) rethrow;
    }
  }

  Future<DesktopAuxResourceSnapshot> _suspendMedia(int target) async {
    if (target != generation && generation >= 0) {
      return resourceSnapshot(generation: target);
    }
    // The close transaction pauses the active page and hides the native window
    // before entering here. Resource disposal is registry-owned and does not
    // depend on Flutter painting another frame, so it remains safe while the
    // window is hidden and cannot expose a destroyed texture as a black frame.
    await _mediaActivationGate.drain();
    await _resources.releaseGeneration(target);
    await fvp.shutdownAndDrain();
    final drainDeadline = DateTime.now().add(const Duration(seconds: 5));
    while ((fvp.activePlayerCount != 0 || _resources.pending != 0) &&
        DateTime.now().isBefore(drainDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    mediaItems = const [];
    mediaIndex = 0;
    title = '';
    notifyListeners();
    await _waitForUnmount();
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clear();
    imageCache.clearLiveImages();
    final snapshot = resourceSnapshot(generation: target);
    await _reportResourcesReleased(snapshot);
    return snapshot;
  }

  Future<DesktopAuxResourceSnapshot> _suspendCall(int target) async {
    if (target == generation) {
      callVisible = false;
      notifyListeners();
      await _waitForUnmount();
      await _resources.releaseGeneration(target);
    }
    await _reportVisibility(false);
    final snapshot = resourceSnapshot(generation: target);
    await _reportResourcesReleased(snapshot);
    return snapshot;
  }

  Future<void> _prepareShutdown() async {
    if (kind == DesktopAuxWindowKind.media) {
      await _suspendMedia(generation);
    } else {
      await _suspendCall(generation);
    }
    await _resources.releaseAll();
    // Both media and call children can create image decoders, animated emoji
    // workers and native players. Drain them before the child Flutter engine
    // is removed; the main engine and its active call own separate resources.
    await fvp.shutdownAndDrain(terminateWorker: true);
    await TgsDecodePool.shared.shutdown();
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clear();
    imageCache.clearLiveImages();
    await _windowEvents?.cancel();
    _windowEvents = null;
    await registerDesktopAuxNativeCloseHandler(null);
  }

  Future<void> _waitForUnmount() async {
    // Occluded desktop engines are allowed to stop producing frames. Resource
    // registry release is the hard barrier; this short layout grace period is
    // only to let visible windows unmount normally first.
    await Future.any<void>([
      WidgetsBinding.instance.endOfFrame,
      Future<void>.delayed(const Duration(milliseconds: 100)),
    ]);
  }

  DesktopAuxResourceSnapshot resourceSnapshot({int? generation}) {
    final imageCache = PaintingBinding.instance.imageCache;
    return DesktopAuxResourceSnapshot(
      generation: generation ?? this.generation,
      players: fvp.livePlayerCount,
      disposingPlayers: fvp.disposingPlayerCount,
      quarantinedPlayers: fvp.quarantinedPlayerCount,
      textures: fvp.livePlayerCount,
      lottieLeases: _resources.count('lottie'),
      imageCacheItems: imageCache.currentSize,
      imageCacheBytes: imageCache.currentSizeBytes,
      pendingReleases: _resources.pending,
      nativeWorkerCount: fvp.nativeDeleteWorkerCount,
      pendingNativeDeletes: fvp.pendingNativeDeleteCount,
      callProjections: _resources.count('callTexture'),
    );
  }

  Future<void> _reportResourcesReleased(DesktopAuxResourceSnapshot snapshot) =>
      _host.invokeMethod<void>('resourcesReleased', {
        'windowId': windowId,
        'kind': kind.name,
        'windowGeneration': windowGeneration,
        'generation': snapshot.generation,
        'snapshot': snapshot.toJson(),
      });

  Future<void> _reportVisibility(bool visible) =>
      _host.invokeMethod<void>('visibilityChanged', {
        'windowId': windowId,
        'kind': kind.name,
        'windowGeneration': windowGeneration,
        'generation': generation,
        'visible': visible,
      });

  Future<bool> mediaPresented(int index, int requestGeneration) async =>
      await _peer.invokeMethod<bool>('mediaPresented', {
        'generation': requestGeneration,
        'index': index,
      }) ??
      false;

  Future<void> mediaIndexChanged(int index) => _peer.invokeMethod<void>(
    'mediaIndexChanged',
    {'generation': generation, 'index': index},
  );

  Future<void> mediaControllerChanged({
    required int requestGeneration,
    required bool active,
  }) => _peer.invokeMethod<void>('mediaControllerChanged', {
    'generation': requestGeneration,
    'active': active,
  });

  Future<Map<String, dynamic>> mediaAction(String action, int index) async {
    final raw = await _peer.invokeMethod<Object?>('mediaAction', {
      'generation': generation,
      'action': action,
      'index': index,
    });
    if (raw is Map) {
      return Map<String, dynamic>.from(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return const <String, dynamic>{'ok': false};
  }

  Future<Map<String, dynamic>> forwardTargets({
    required String query,
    required int limit,
    required List<int> known,
  }) async {
    final raw = await _peer.invokeMethod<Object?>('forwardTargets', {
      'generation': generation,
      'limit': limit,
      'known': known,
      'query': query,
    });
    if (raw is Map) {
      return Map<String, dynamic>.from(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return const <String, dynamic>{'ok': false};
  }

  Future<Map<String, dynamic>> forwardMedia({
    required int index,
    required Iterable<int> targetChatIds,
    required bool removeCaption,
    required bool removeSender,
    required String comment,
  }) async {
    final raw = await _peer.invokeMethod<Object?>('forwardMedia', {
      'generation': generation,
      'index': index,
      'targetChatIds': targetChatIds.toList(growable: false),
      'removeCaption': removeCaption,
      'removeSender': removeSender,
      'comment': comment,
    });
    if (raw is Map) {
      return Map<String, dynamic>.from(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return const <String, dynamic>{'ok': false};
  }

  void recordMediaPlayback({
    required int requestGeneration,
    required int index,
    required VideoPlayerValue value,
    required double volume,
    required double speed,
  }) {
    if (requestGeneration != generation || index != mediaIndex) return;
    mediaResumeState = DesktopMediaResumeState(
      index: index,
      positionMilliseconds: value.position.inMilliseconds,
      wasPlaying: value.isPlaying,
      volume: volume,
      speed: speed,
    );
  }

  DesktopMediaResumeState? resumeStateFor(int requestGeneration, int index) {
    final state = mediaResumeState;
    if (requestGeneration != generation || state?.index != index) return null;
    return state;
  }

  bool callCommandPending(String command) =>
      _pendingCallCommands.containsKey(_callCommandFamily(command));

  Future<T?> callCommand<T>(String command) async {
    final snapshot = call;
    if (snapshot == null) return null;
    final family = _callCommandFamily(command);
    final isQuery =
        family == 'listScreenSources' ||
        family == 'listCameraDevices' ||
        command.startsWith('getScreenSourcePreview:');
    if (!isQuery && _pendingCallCommands.containsKey(family)) return null;
    if (!isQuery) {
      _pendingCallCommands[family] = (
        generation: snapshot.generation,
        revision: snapshot.revision,
      );
      _callCommandTimeouts[family]?.cancel();
      _callCommandTimeouts[family] = Timer(
        const Duration(seconds: 2),
        () => _clearPendingCallCommand(family),
      );
      notifyListeners();
    }
    try {
      final result = await _peer.invokeMethod<T>(
        'callCommand',
        CallWindowCommand(
          command: command,
          windowGeneration: windowGeneration,
          callGeneration: snapshot.generation,
          callId: snapshot.callId,
          snapshotRevision: snapshot.revision,
          requestId: ++_callCommandRequestId,
        ).toJson(),
      );
      if (lastCallCommandError != null) {
        lastCallCommandError = null;
        notifyListeners();
      }
      return result;
    } catch (error) {
      lastCallCommandError = error is PlatformException
          ? error.code
          : error.runtimeType.toString();
      notifyListeners();
      if (!isQuery) _clearPendingCallCommand(family);
      return null;
    }
  }

  String _callCommandFamily(String command) {
    if (command == 'accept' || command == 'reject' || command == 'end') {
      return 'callLifecycle';
    }
    if (command.startsWith('startScreenShare:') ||
        command == 'stopScreenShare') {
      return 'screenShare';
    }
    if (command == 'toggleMute' || command.startsWith('setMuted:')) {
      return 'mute';
    }
    if (command == 'toggleVideo' || command.startsWith('setVideoEnabled:')) {
      return 'video';
    }
    return command;
  }

  void _clearPendingCallCommand(String family, {bool notify = true}) {
    _callCommandTimeouts.remove(family)?.cancel();
    if (_pendingCallCommands.remove(family) != null && notify) {
      notifyListeners();
    }
  }
}

class _DesktopMediaWindowApp extends StatefulWidget {
  const _DesktopMediaWindowApp({
    required this.args,
    required this.client,
    required this.locale,
  });

  final DesktopAuxWindowArgs? args;
  final _DesktopAuxClient client;
  final Locale locale;

  @override
  State<_DesktopMediaWindowApp> createState() => _DesktopMediaWindowAppState();
}

class _DesktopMediaWindowAppState extends State<_DesktopMediaWindowApp> {
  late final GoRouter _router = GoRouter(
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (context, state) => _DesktopMediaWindow(client: widget.client),
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: childAccent,
    builder: (context, _, _) => _buildApp(context),
  );

  Widget _buildApp(BuildContext context) {
    final mode = switch (widget.args?.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp.router(
      builder: (context, child) =>
          SystemAppearanceMedia(child: child ?? const SizedBox.shrink()),
      debugShowCheckedModeBanner: false,
      locale: widget.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: mode,
      routerConfig: _router,
    );
  }

  ThemeData _theme(Brightness brightness) => ThemeData(
    brightness: brightness,
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppTheme.brand,
      brightness: brightness,
    ),
    scaffoldBackgroundColor: const Color(0xFF090B0F),
    extensions: [
      (brightness == Brightness.dark ? AppColors.dark : AppColors.light)
          .withAccent(AppTheme.brand),
    ],
  );
}

class _DesktopMediaWindow extends StatefulWidget {
  const _DesktopMediaWindow({required this.client});
  final _DesktopAuxClient client;

  @override
  State<_DesktopMediaWindow> createState() => _DesktopMediaWindowState();
}

class _DesktopMediaWindowState extends State<_DesktopMediaWindow> {
  late PageController _pages;
  int _seenGeneration = -1;
  bool _fullscreen = false;
  bool _alwaysOnTop = false;
  double _storyProgress = 0;
  final Map<int, GlobalKey<_DesktopMediaPageState>> _pageKeys = {};
  final Set<String> _pendingMediaActions = {};
  late final Future<void> Function() _closePreparation;

  DesktopMediaItem? get _currentItem {
    final items = widget.client.mediaItems;
    final index = widget.client.mediaIndex;
    if (index < 0 || index >= items.length) return null;
    return items[index];
  }

  @override
  void initState() {
    super.initState();
    _closePreparation = _pauseForClose;
    widget.client.beforeClose = _closePreparation;
    _pages = PageController(initialPage: widget.client.mediaIndex);
    widget.client.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    if (_seenGeneration != widget.client.generation) {
      _seenGeneration = widget.client.generation;
      _pages.dispose();
      _pages = PageController(initialPage: widget.client.mediaIndex);
      _pageKeys.clear();
      _storyProgress = 0;
      _fullscreen = false;
    }
    setState(() {});
  }

  void _pruneReleasedPageKeys(int center) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pageKeys.removeWhere(
        (index, key) => (index - center).abs() > 2 && key.currentState == null,
      );
    });
  }

  @override
  void dispose() {
    if (identical(widget.client.beforeClose, _closePreparation)) {
      widget.client.beforeClose = null;
    }
    widget.client.removeListener(_changed);
    _pages.dispose();
    super.dispose();
  }

  Future<void> _pauseForClose() async {
    await _pageKeys[widget.client.mediaIndex]?.currentState?.pauseForOverlay();
  }

  void _goTo(int index) {
    if (index < 0 || index >= widget.client.mediaItems.length) return;
    _pages.animateToPage(
      index,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final command =
        pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight) ||
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight);
    if (command && key == LogicalKeyboardKey.keyC) {
      unawaited(_performMediaAction('copy'));
      return KeyEventResult.handled;
    }
    final page = _pageKeys[widget.client.mediaIndex]?.currentState;
    final isVideo =
        _currentItem?.kind == DesktopMediaKind.video ||
        _currentItem?.kind == DesktopMediaKind.story;
    if (key == LogicalKeyboardKey.space && isVideo) {
      page?.togglePlayback();
      return KeyEventResult.handled;
    }
    if (widget.client.mediaItems.length == 1 && isVideo) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        page?.seekBy(const Duration(seconds: -10));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        page?.seekBy(const Duration(seconds: 10));
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goTo(widget.client.mediaIndex - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goTo(widget.client.mediaIndex + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && isVideo) {
      page?.nudgeVolume(0.1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && isVideo) {
      page?.nudgeVolume(-0.1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      setState(() => _fullscreen = !_fullscreen);
      unawaited(setDesktopAuxWindowFullscreen(_fullscreen));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _performMediaAction(String action) async {
    final item = _currentItem;
    if (item == null || !_pendingMediaActions.add(action)) return;
    setState(() {});
    if (action == 'download' || action == 'save') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppStrings.t(AppStringKeys.downloadManagerAdded)),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    try {
      final result = await widget.client.mediaAction(
        action,
        widget.client.mediaIndex,
      );
      if (!mounted) return;
      final message = result['message']?.toString();
      if (message != null && message.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pendingMediaActions.remove(action));
      } else {
        _pendingMediaActions.remove(action);
      }
    }
  }

  Future<void> _openForwardPicker() async {
    final item = _currentItem;
    if (item == null ||
        !item.canForward ||
        !_pendingMediaActions.add('forward')) {
      return;
    }
    setState(() {});
    final page = _pageKeys[widget.client.mediaIndex]?.currentState;
    final resumeVideo = await page?.pauseForOverlay() ?? false;
    try {
      if (!mounted) return;
      final result = await showGlassModalPanel<Map<String, dynamic>>(
        context: context,
        maxWidth: 720,
        builder: (_) => _DesktopForwardPicker(
          client: widget.client,
          mediaIndex: widget.client.mediaIndex,
        ),
      );
      if (!mounted || result == null) return;
      final message = result['message']?.toString();
      if (message != null && message.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (resumeVideo) await page?.resumeAfterOverlay();
      if (mounted) {
        setState(() => _pendingMediaActions.remove('forward'));
      } else {
        _pendingMediaActions.remove('forward');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.client.mediaItems;
    // A hidden engine can receive a frame before its media snapshot. Avoid
    // building backdrop passes for chrome that cannot be shown yet.
    if (items.isEmpty) return const ColoredBox(color: Colors.black);
    final content = Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: const Color(0xFF090B0F),
        body: Stack(
          children: [
            if (items.isEmpty)
              const Center(child: CircularProgressIndicator())
            else
              PageView.builder(
                controller: _pages,
                itemCount: items.length,
                onPageChanged: (value) {
                  setState(() {
                    widget.client.mediaIndex = value;
                    _storyProgress = 0;
                  });
                  _pruneReleasedPageKeys(value);
                  unawaited(widget.client.mediaIndexChanged(value));
                },
                itemBuilder: (_, index) => _DesktopMediaPage(
                  key: _pageKeys.putIfAbsent(index, GlobalKey.new),
                  item: items[index],
                  pageIndex: index,
                  generation: widget.client.generation,
                  client: widget.client,
                  active: index == widget.client.mediaIndex,
                  sourceId: '${widget.client.generation}:$index',
                  pagingEnabled: items.length > 1,
                  onProgress: (value) {
                    if (!mounted || index != widget.client.mediaIndex) {
                      return;
                    }
                    final next = value.clamp(0.0, 1.0);
                    if ((next - _storyProgress).abs() < 0.005) return;
                    setState(() => _storyProgress = next);
                  },
                  onCompleted: () {
                    if (index != widget.client.mediaIndex) return;
                    if (index < items.length - 1) {
                      _goTo(index + 1);
                    } else if (items[index].kind == DesktopMediaKind.story ||
                        items[index].kind == DesktopMediaKind.storyImage) {
                      unawaited(widget.client.close());
                    }
                  },
                ),
              ),
            Positioned(
              top: 14,
              left: 14,
              right: 14,
              child: NavoMediaToolbar(
                children: [
                  if ((_currentItem?.kind == DesktopMediaKind.video ||
                          _currentItem?.kind == DesktopMediaKind.story) &&
                      _currentItem?.canOpenOriginal == true)
                    _AuxGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.fileDetailDownload),
                      onPressed: () =>
                          unawaited(_performMediaAction('download')),
                      icon: const Icon(Icons.cloud_download_outlined),
                    ),
                  if (_currentItem != null &&
                      _currentItem!.kind != DesktopMediaKind.sticker &&
                      _currentItem!.kind != DesktopMediaKind.video &&
                      _currentItem!.kind != DesktopMediaKind.story) ...[
                    _AuxGlassIconButton(
                      tooltip: AppStrings.t(
                        AppStringKeys.messageActionSaveImage,
                      ),
                      onPressed: () => unawaited(_performMediaAction('save')),
                      icon: const Icon(Icons.download_outlined),
                    ),
                  ],
                  if (_currentItem != null) ...[
                    _AuxGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.messageActionCopy),
                      onPressed: () => unawaited(_performMediaAction('copy')),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                  if (_currentItem?.canForward == true) ...[
                    _AuxGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.messageActionForward),
                      onPressed: _pendingMediaActions.contains('forward')
                          ? null
                          : () => unawaited(_openForwardPicker()),
                      icon: _pendingMediaActions.contains('forward')
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.forward_outlined),
                    ),
                  ],
                  if (_currentItem?.canOpenStickerSet == true) ...[
                    _AuxGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.stickerViewerView),
                      onPressed: () =>
                          unawaited(_performMediaAction('openStickerSet')),
                      icon: const Icon(Icons.grid_view_outlined),
                    ),
                  ],
                  _AuxGlassIconButton(
                    tooltip: AppStrings.t(
                      AppStringKeys.videoPlayerPictureInPicture,
                    ),
                    onPressed: () {
                      setState(() => _alwaysOnTop = !_alwaysOnTop);
                      unawaited(setDesktopAuxWindowAlwaysOnTop(_alwaysOnTop));
                    },
                    icon: Icon(
                      _alwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined,
                    ),
                  ),
                  _AuxGlassIconButton(
                    tooltip: AppStrings.t(AppStringKeys.videoPlayerFullscreen),
                    onPressed: () {
                      setState(() => _fullscreen = !_fullscreen);
                      unawaited(setDesktopAuxWindowFullscreen(_fullscreen));
                    },
                    icon: Icon(
                      _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    ),
                  ),
                  _AuxGlassIconButton(
                    tooltip: AppStrings.t(AppStringKeys.callCloseWindow),
                    onPressed: () => unawaited(widget.client.close()),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            if (items.length > 1 &&
                _currentItem?.kind != DesktopMediaKind.story &&
                _currentItem?.kind != DesktopMediaKind.storyImage)
              Positioned(
                top: 16,
                left: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Text(
                      '${widget.client.mediaIndex + 1} / ${items.length}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (_currentItem?.kind == DesktopMediaKind.story ||
                _currentItem?.kind == DesktopMediaKind.storyImage)
              Positioned(
                top: 10,
                left: 14,
                right: 214,
                child: Row(
                  children: [
                    for (var index = 0; index < items.length; index++) ...[
                      if (index != 0) const SizedBox(width: 4),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            minHeight: 3,
                            value: index < widget.client.mediaIndex
                                ? 1
                                : index == widget.client.mediaIndex
                                ? _storyProgress
                                : 0,
                            backgroundColor: Colors.white30,
                            valueColor: const AlwaysStoppedAnimation(
                              Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if ((_currentItem?.kind == DesktopMediaKind.story ||
                    _currentItem?.kind == DesktopMediaKind.storyImage) &&
                widget.client.title.trim().isNotEmpty)
              Positioned(
                top: 24,
                left: 16,
                right: 440,
                child: Text(
                  widget.client.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    shadows: [Shadow(blurRadius: 5)],
                  ),
                ),
              ),
            if (items.length > 1)
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                height: 72,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => _DesktopMediaThumbnail(
                    item: items[index],
                    generation: widget.client.generation,
                    client: widget.client,
                    selected: index == widget.client.mediaIndex,
                    shouldLoad: (index - widget.client.mediaIndex).abs() <= 2,
                    onTap: () => _goTo(index),
                  ),
                ),
              ),
            if ((_currentItem?.title ?? '').trim().isNotEmpty)
              Positioned(
                left: 24,
                right: 24,
                bottom:
                    (_currentItem!.kind == DesktopMediaKind.video ||
                        _currentItem!.kind == DesktopMediaKind.story)
                    ? (items.length > 1 ? 164 : 84)
                    : (items.length > 1 ? 94 : 22),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.48),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Text(
                      _currentItem!.title,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (_currentItem?.canOpenStickerSet == true)
              Positioned(
                left: 72,
                right: 72,
                bottom: 24,
                child: Material(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () =>
                        unawaited(_performMediaAction('openStickerSet')),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.grid_view_outlined),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _currentItem!.stickerSetTitle.isEmpty
                                  ? AppStrings.t(
                                      AppStringKeys.messageActionSticker,
                                    )
                                  : _currentItem!.stickerSetTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            AppStrings.t(
                              _currentItem!.stickerSetInstalled
                                  ? AppStringKeys.stickerViewerInCollection
                                  : AppStringKeys.stickerViewerView,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final kind = _currentItem?.kind;
    final style =
        ChildGlassStyleScope.maybeOf(context) ?? childEngineGlassStyle;
    // Live backdrops can recapture the playing texture on every video frame.
    // Keep the window controls readable using the existing opaque material.
    return ChildGlassStyleScope(
      style:
          defaultTargetPlatform == TargetPlatform.macOS &&
              (kind == DesktopMediaKind.video || kind == DesktopMediaKind.story)
          ? GlassStyleSnapshot.reduced(style.tint)
          : style,
      child: content,
    );
  }
}

class _DesktopForwardPicker extends StatefulWidget {
  const _DesktopForwardPicker({required this.client, required this.mediaIndex});

  final _DesktopAuxClient client;
  final int mediaIndex;

  @override
  State<_DesktopForwardPicker> createState() => _DesktopForwardPickerState();
}

class _DismissForwardPickerIntent extends Intent {
  const _DismissForwardPickerIntent();
}

class _DesktopForwardPickerState extends State<_DesktopForwardPicker> {
  final _search = TextEditingController();
  final _comment = TextEditingController();
  final Set<int> _selected = {};
  final _targetAvatarImages = <String, MemoryImage>{};
  List<DesktopForwardTarget> _targets = const [];
  DesktopForwardTargetKind? _filter;
  Timer? _searchDebounce;
  int _searchRevision = 0;
  int _limit = 80;
  bool _more = false;
  final _known = <int>{};
  bool _loading = true;
  bool _sending = false;
  bool _removeCaption = false;
  bool _removeSender = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTargets());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    _comment.dispose();
    super.dispose();
  }

  List<DesktopForwardTarget> get _visibleTargets {
    final filter = _filter;
    if (filter == null) return _targets;
    return _targets.where((target) => target.kind == filter).toList();
  }

  Future<void> _loadTargets({bool more = false}) async {
    if (more && _loading) return;
    if (!more) {
      _known.clear();
      _limit = 80;
    }
    final revision = ++_searchRevision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.client.forwardTargets(
        query: _search.text,
        limit: _limit,
        known: _known.toList(),
      );
      if (!mounted || revision != _searchRevision) return;
      final parsed = <DesktopForwardTarget>[];
      for (final raw in result['targets'] as List? ?? const []) {
        final target = DesktopForwardTarget.tryParse(raw);
        if (target != null) parsed.add(target);
      }
      setState(() {
        _loading = false;
        if (result['ok'] == true) {
          _targets = more ? [..._targets, ...parsed] : parsed;
          _known.addAll(
            (result['scanned'] as List? ?? const []).whereType<int>(),
          );
          _more = result['more'] == true;
          _limit += 80;
        } else {
          _error =
              result['message']?.toString() ??
              AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': ''});
        }
      });
    } catch (error) {
      if (!mounted || revision != _searchRevision) return;
      setState(() {
        _loading = false;
        _error = AppStrings.t(AppStringKeys.chatForwardFailed, {
          'value1': error,
        });
      });
    }
  }

  void _queryChanged(String _) {
    _searchRevision++;
    setState(() {
      _targets = const [];
      _more = false;
      _loading = true;
    });
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(_loadTargets()),
    );
  }

  Future<void> _send() async {
    if (_selected.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await widget.client.forwardMedia(
        index: widget.mediaIndex,
        targetChatIds: _selected,
        removeCaption: _removeCaption,
        removeSender: _removeSender,
        comment: _comment.text,
      );
      if (!mounted) return;
      if (result['ok'] == true) {
        Navigator.of(context).pop(result);
        return;
      }
      setState(() {
        _sending = false;
        _selected.removeAll(
          (result['completed'] as List? ?? const []).whereType<int>(),
        );
        _error =
            result['message']?.toString() ??
            AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': ''});
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = AppStrings.t(AppStringKeys.chatForwardFailed, {
          'value1': error,
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape):
            _DismissForwardPickerIntent(),
      },
      child: Actions(
        actions: {
          _DismissForwardPickerIntent:
              CallbackAction<_DismissForwardPickerIntent>(
                onInvoke: (_) {
                  if (!_sending) Navigator.of(context).pop();
                  return null;
                },
              ),
        },
        child: SizedBox(
          height: 760,
          child: Column(
            children: [
              _header(),
              _filters(colors),
              const Divider(height: 1),
              Expanded(child: _body(colors)),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                  child: Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.error),
                  ),
                ),
              _options(colors),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 18, 8),
    child: Row(
      children: [
        NavoGlassIconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: NavoSearchField(
            controller: _search,
            autofocus: true,
            onChanged: _queryChanged,
            onSubmitted: (_) {
              _searchDebounce?.cancel();
              unawaited(_loadTargets());
            },
            placeholder: AppStrings.t(AppStringKeys.chatForwardToTitle),
          ),
        ),
      ],
    ),
  );

  Widget _filters(ColorScheme colors) {
    final entries = <(DesktopForwardTargetKind?, String)>[
      (null, AppStrings.t(AppStringKeys.topicChatAllFilter)),
      (
        DesktopForwardTargetKind.privateChat,
        AppStrings.t(AppStringKeys.notificationPrivateMessages),
      ),
      (
        DesktopForwardTargetKind.group,
        AppStrings.t(AppStringKeys.chatInfoGroupChat),
      ),
      (
        DesktopForwardTargetKind.channel,
        AppStrings.t(AppStringKeys.chatFoldersIncludeChannels),
      ),
      (
        DesktopForwardTargetKind.bot,
        AppStrings.t(AppStringKeys.resourceKindBot),
      ),
    ];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, index) {
          final entry = entries[index];
          final selected = entry.$1 == _filter;
          return ChoiceChip(
            label: Text(entry.$2),
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => setState(() => _filter = entry.$1),
          );
        },
      ),
    );
  }

  Widget _body(ColorScheme colors) {
    if (_loading && _targets.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final targets = _visibleTargets;
    if (targets.isEmpty && !_more) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.chatsSearchNoResults),
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      );
    }
    return Stack(
      children: [
        ListView.separated(
          padding: EdgeInsets.zero,
          itemCount: targets.length + (_more ? 1 : 0),
          separatorBuilder: (_, _) => const Divider(height: 1, indent: 76),
          itemBuilder: (_, index) {
            if (index == targets.length) {
              return AutoPaginationTrigger(
                hasMore: _more,
                loading: _loading,
                failed: _error != null,
                pageKey: _limit,
                scopeKey: (_search.text, _filter),
                onLoadMore: () => _loadTargets(more: true),
              );
            }
            final target = targets[index];
            final selected = _selected.contains(target.chatId);
            return ListTile(
              minTileHeight: 66,
              leading: _targetAvatar(target, colors),
              title: Text(
                target.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_targetKindLabel(target.kind)),
              trailing: Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: selected ? colors.primary : colors.outline,
              ),
              onTap: _sending
                  ? null
                  : () => setState(() {
                      if (!selected) {
                        _selected.add(target.chatId);
                      } else {
                        _selected.remove(target.chatId);
                      }
                    }),
            );
          },
        ),
        if (_loading)
          const Positioned(
            top: 8,
            right: 16,
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    );
  }

  Widget _targetAvatar(DesktopForwardTarget target, ColorScheme colors) {
    if (target.isSaved) {
      return CircleAvatar(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        child: const Icon(Icons.bookmark),
      );
    }
    final encoded = target.miniThumbnailBase64;
    if (encoded != null && encoded.isNotEmpty) {
      try {
        var image = _targetAvatarImages[encoded];
        if (image == null) {
          if (_targetAvatarImages.length >= 64) {
            _targetAvatarImages.remove(_targetAvatarImages.keys.first);
          }
          image = MemoryImage(base64Decode(encoded));
          _targetAvatarImages[encoded] = image;
        }
        return CircleAvatar(backgroundImage: image);
      } catch (_) {}
    }
    final initial = target.title.trim().isEmpty
        ? '?'
        : target.title.trim().characters.first.toUpperCase();
    return CircleAvatar(
      backgroundColor: colors.secondaryContainer,
      foregroundColor: colors.onSecondaryContainer,
      child: Text(initial),
    );
  }

  String _targetKindLabel(DesktopForwardTargetKind kind) => switch (kind) {
    DesktopForwardTargetKind.saved => AppStrings.t(
      AppStringKeys.savedMessagesTitle,
    ),
    DesktopForwardTargetKind.privateChat => AppStrings.t(
      AppStringKeys.notificationPrivateMessages,
    ),
    DesktopForwardTargetKind.group => AppStrings.t(
      AppStringKeys.chatInfoGroupChat,
    ),
    DesktopForwardTargetKind.channel => AppStrings.t(
      AppStringKeys.chatFoldersIncludeChannels,
    ),
    DesktopForwardTargetKind.bot => AppStrings.t(AppStringKeys.resourceKindBot),
  };

  Widget _options(ColorScheme colors) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        FilterChip(
          label: Text(AppStrings.t(AppStringKeys.chatForwardRemoveCaption)),
          selected: _removeCaption,
          onSelected: _sending
              ? null
              : (value) => setState(() {
                  _removeCaption = value;
                  if (value) _removeSender = true;
                }),
        ),
        FilterChip(
          label: Text(AppStrings.t(AppStringKeys.chatForwardRemoveSender)),
          selected: _removeSender,
          onSelected: _sending
              ? null
              : (value) => setState(() {
                  _removeSender = value;
                  if (!value) _removeCaption = false;
                }),
        ),
      ],
    ),
  );

  Widget _footer() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _comment,
            enabled: !_sending,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: AppStrings.t('forwardComment'),
              filled: true,
              fillColor: glassFieldFill(context),
              border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        NavoGlassButton(
          prominent: true,
          onPressed: _selected.isEmpty || _sending
              ? null
              : () => unawaited(_send()),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_sending)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(Icons.send),
              const SizedBox(width: 8),
              Text(
                _selected.isEmpty
                    ? AppStrings.t(AppStringKeys.composerSend)
                    : '${AppStrings.t(AppStringKeys.composerSend)} (${_selected.length})',
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DesktopMediaThumbnail extends StatefulWidget {
  const _DesktopMediaThumbnail({
    required this.item,
    required this.generation,
    required this.client,
    required this.selected,
    required this.shouldLoad,
    required this.onTap,
  });

  final DesktopMediaItem item;
  final int generation;
  final _DesktopAuxClient client;
  final bool selected;
  final bool shouldLoad;
  final VoidCallback onTap;

  @override
  State<_DesktopMediaThumbnail> createState() => _DesktopMediaThumbnailState();
}

class _DesktopMediaThumbnailState extends State<_DesktopMediaThumbnail> {
  String? _miniEncoded;
  MemoryImage? _miniImage;

  String? _path;
  int _loadToken = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.shouldLoad) _load();
  }

  @override
  void didUpdateWidget(covariant _DesktopMediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.generation != widget.generation ||
        oldWidget.item.fileId != widget.item.fileId ||
        oldWidget.item.thumbnailFileId != widget.item.thumbnailFileId ||
        oldWidget.item.miniThumbnailBase64 != widget.item.miniThumbnailBase64 ||
        oldWidget.item.thumbnailLocalPath != widget.item.thumbnailLocalPath) {
      _path = null;
      _failed = false;
      _load();
    } else if ((!oldWidget.shouldLoad && widget.shouldLoad ||
            !oldWidget.selected && widget.selected) &&
        _path == null) {
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final localPath = widget.item.thumbnailLocalPath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        await File(localPath).exists()) {
      if (mounted && token == _loadToken) setState(() => _path = localPath);
      return;
    }
    if (!mounted || token != _loadToken) return;
    final fileId =
        widget.item.thumbnailFileId ??
        (widget.item.kind == DesktopMediaKind.image ||
                widget.item.kind == DesktopMediaKind.storyImage
            ? widget.item.fileId
            : 0);
    if (fileId <= 0) return;
    String? path;
    for (var attempt = 0; attempt < 3; attempt++) {
      path = await widget.client.resolveFile(
        fileId,
        widget.generation,
        thumbnail: true,
      );
      if (!mounted || token != _loadToken) return;
      if (path != null && path.isNotEmpty) break;
      if (attempt < 2) {
        await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
      }
    }
    if (!mounted || token != _loadToken) return;
    if (path == null || path.isEmpty) {
      setState(() => _failed = true);
      return;
    }
    setState(() {
      _path = path;
      _failed = false;
    });
  }

  ImageProvider<Object>? _placeholder() {
    final encoded = widget.item.miniThumbnailBase64;
    if (encoded == _miniEncoded) return _miniImage;
    _miniEncoded = encoded;
    _miniImage = null;
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return _miniImage = MemoryImage(base64Decode(encoded));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: widget.onTap,
    child: AnimatedContainer(
      duration: AppMotion.duration(context, const Duration(milliseconds: 140)),
      width: 58,
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: widget.selected ? Colors.white : Colors.white24,
          width: widget.selected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: FirstFrameImage(
        image: _path == null
            ? null
            : ResizeImage(
                FileImage(File(_path!)),
                width: 160,
                height: 160,
                policy: ResizeImagePolicy.fit,
              ),
        fit: BoxFit.cover,
        placeholder: Stack(
          fit: StackFit.expand,
          children: [
            if (_placeholder() case final image?)
              Image(image: image, fit: BoxFit.cover)
            else
              Icon(
                widget.item.kind == DesktopMediaKind.video ||
                        widget.item.kind == DesktopMediaKind.story
                    ? Icons.play_arrow
                    : Icons.image_outlined,
                color: Colors.white70,
              ),
            if (_failed)
              Material(
                color: Colors.black26,
                child: InkWell(
                  onTap: () {
                    setState(() => _failed = false);
                    _load();
                  },
                  child: const Center(
                    child: Icon(Icons.refresh_rounded, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _DesktopMediaPage extends StatefulWidget {
  const _DesktopMediaPage({
    super.key,
    required this.item,
    required this.pageIndex,
    required this.generation,
    required this.client,
    required this.active,
    required this.sourceId,
    required this.pagingEnabled,
    required this.onProgress,
    required this.onCompleted,
  });
  final DesktopMediaItem item;
  final int pageIndex;
  final int generation;
  final _DesktopAuxClient client;
  final bool active;
  final String sourceId;
  final bool pagingEnabled;
  final ValueChanged<double> onProgress;
  final VoidCallback onCompleted;

  @override
  State<_DesktopMediaPage> createState() => _DesktopMediaPageState();
}

class _DesktopMediaPageState extends State<_DesktopMediaPage> {
  int _reportedActivation = -1;
  void _reportPresented() {
    if (!mounted ||
        !widget.active ||
        _reportedActivation == _activation ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    final activation = _activation;
    _reportedActivation = activation;
    unawaited(
      widget.client
          .mediaPresented(widget.pageIndex, widget.generation)
          .then((ok) {
            if (!ok && _reportedActivation == activation)
              _reportedActivation = -1;
          })
          .catchError((Object _) {
            if (_reportedActivation == activation) _reportedActivation = -1;
          }),
    );
  }

  String? _miniEncoded;
  MemoryImage? _miniImage;

  String? _path;
  String? _fallbackPath;
  String? _previewPath;
  VideoPlayerController? _video;
  Future<void>? _videoStartupDone;
  Object? _error;
  _AuxResourceToken? _resourceToken;
  bool _released = false;
  int _activation = 0;
  String? _activeSourceId;
  Timer? _storyTimer;
  DateTime? _storyStartedAt;
  bool _completionReported = false;
  double _volume = 1;
  double _speed = 1;
  int _speedChangeRevision = 0;
  int _lastPersistedPositionMs = 0;

  bool get _isVideo =>
      widget.item.kind == DesktopMediaKind.video ||
      widget.item.kind == DesktopMediaKind.story;

  bool get _isSticker => widget.item.kind == DesktopMediaKind.sticker;

  @override
  void initState() {
    super.initState();
    CallSessionCoordinator.shared.registerInterruption(this, _pauseForCall);
    _volume = widget.item.muted || CallSessionCoordinator.shared.occupied
        ? 0
        : 1;
    if (widget.active) _activate();
  }

  @override
  void didUpdateWidget(covariant _DesktopMediaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      unawaited(_releaseMedia());
    } else if (!oldWidget.active && widget.active) {
      _activate();
    }
  }

  void _activate() {
    final previousRelease = _resourceToken?.release();
    final activation = ++_activation;
    unawaited(_activateAfterRelease(activation, previousRelease));
  }

  Future<void> _activateAfterRelease(
    int activation,
    Future<void>? previousRelease,
  ) async {
    await previousRelease;
    await widget.client.activateMediaPage(widget.generation, () async {
      if (!mounted || !widget.active || activation != _activation) return;
      _released = false;
      _error = null;
      _path = null;
      _fallbackPath = null;
      final localPreview = widget.item.thumbnailLocalPath;
      final previewPath =
          localPreview != null &&
              localPreview.isNotEmpty &&
              await File(localPreview).exists()
          ? localPreview
          : null;
      if (!mounted || !widget.active || activation != _activation) return;
      _previewPath = previewPath;
      _completionReported = false;
      widget.onProgress(0);
      _resourceToken = widget.client.registerResource(
        widget.generation,
        _isVideo ? 'player' : (_isSticker ? 'lottie' : 'image'),
        _releaseMediaResources,
      );
      unawaited(_loadPreview(activation));
      unawaited(_load(activation));
    });
  }

  bool _isCurrent(int activation) =>
      mounted &&
      widget.active &&
      !_released &&
      activation == _activation &&
      widget.client.generation == widget.generation;

  Future<void> _releaseSource(String sourceId) async {
    if (_activeSourceId == sourceId) _activeSourceId = null;
    await widget.client.releaseMediaSource(
      widget.item.fileId,
      widget.generation,
      sourceId: sourceId,
    );
  }

  Future<void> _load(int activation) async {
    final sourceId = '${widget.sourceId}:$activation';
    VideoPlayerController? openingVideo;
    Completer<void>? startup;
    try {
      if (!_isCurrent(activation)) return;
      if (_isVideo) _activeSourceId = sourceId;
      final path = await widget.client.resolveFile(
        widget.item.fileId,
        widget.generation,
        stream: _isVideo,
        durationSeconds: widget.item.durationSeconds,
        sourceId: sourceId,
      );
      if (!_isCurrent(activation)) {
        if (_isVideo) await _releaseSource(sourceId);
        return;
      }
      if (path == null || path.isEmpty) throw StateError('media unavailable');
      if (_isVideo) {
        startup = Completer<void>();
        _videoStartupDone = startup.future;
        final uri = Uri.tryParse(path);
        final isNetwork =
            uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
        final controller = await _initializeVideoWithRetry(
          activation: activation,
          uri: uri,
          path: path,
          isNetwork: isNetwork,
        );
        openingVideo = controller;
        await controller.setLooping(widget.item.looping);
        final sessionResume = widget.client.resumeStateFor(
          widget.generation,
          widget.pageIndex,
        );
        final persistedPosition = _remembersPlaybackPosition
            ? await widget.client.loadMediaResume(
                widget.item,
                widget.generation,
                controller.value.duration,
              )
            : Duration.zero;
        if (!_isCurrent(activation)) {
          await MediaSessionCoordinator.shared.disposeController(controller);
          openingVideo = null;
          await _releaseSource(sourceId);
          return;
        }
        _volume = sessionResume?.volume ?? (widget.item.muted ? 0 : 1);
        _speed = sessionResume?.speed ?? _speed;
        if (CallSessionCoordinator.shared.occupied) _volume = 0;
        await controller.setVolume(_volume);
        await controller.setPlaybackSpeed(_speed);
        final sessionPosition = VideoResumeStore.normalize(
          Duration(milliseconds: sessionResume?.positionMilliseconds ?? 0),
          controller.value.duration,
        );
        final resumePosition = sessionPosition > Duration.zero
            ? sessionPosition
            : persistedPosition;
        if (resumePosition > Duration.zero) {
          await controller.seekTo(resumePosition);
          _lastPersistedPositionMs = resumePosition.inMilliseconds;
        }
        controller.addListener(_videoChanged);
        if (sessionResume?.wasPlaying != false) await controller.play();
        if (!_isCurrent(activation)) {
          controller.removeListener(_videoChanged);
          await MediaSessionCoordinator.shared.disposeController(controller);
          openingVideo = null;
          await _releaseSource(sourceId);
          return;
        }
        _video = controller;
        openingVideo = null;
        unawaited(
          widget.client.mediaControllerChanged(
            requestGeneration: widget.generation,
            active: true,
          ),
        );
      } else if (_isSticker) {
        await _loadStickerFallback(activation);
      }
      if (_isCurrent(activation)) setState(() => _path = path);
      if (_isCurrent(activation) &&
          widget.item.kind == DesktopMediaKind.storyImage) {
        _storyTimer?.cancel();
        _storyStartedAt = DateTime.now();
        _storyTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
          if (!_isCurrent(activation)) return;
          final elapsed = DateTime.now().difference(_storyStartedAt!);
          final progress = elapsed.inMilliseconds / 5000;
          widget.onProgress(progress.clamp(0.0, 1.0));
          if (progress >= 1) _completeOnce();
        });
      }
    } catch (error) {
      final failedVideo = openingVideo;
      if (failedVideo != null) {
        try {
          failedVideo.removeListener(_videoChanged);
          await MediaSessionCoordinator.shared.disposeController(failedVideo);
        } catch (_) {}
      }
      if (_isVideo) await _releaseSource(sourceId);
      if (!_isCurrent(activation)) return;
      if (_isSticker && await _loadStickerFallback(activation)) {
        if (_isCurrent(activation)) setState(() => _path = _fallbackPath);
      } else if (_isCurrent(activation)) {
        setState(() => _error = error);
      }
    } finally {
      if (startup != null) {
        if (identical(_videoStartupDone, startup.future)) {
          _videoStartupDone = null;
        }
        startup.complete();
      }
    }
  }

  /// A new Telegram stream can still be filling its MP4 header or tail when
  /// the child engine creates the first decoder. Keep the same HTTP/download
  /// source alive and retry with a fresh native player; an MDK player that has
  /// failed initialize is not reusable. Cached videos bypass this path.
  Future<VideoPlayerController> _initializeVideoWithRetry({
    required int activation,
    required Uri? uri,
    required String path,
    required bool isNetwork,
  }) async {
    const retryDelays = <Duration>[
      Duration(milliseconds: 700),
      Duration(milliseconds: 1400),
    ];
    Object? lastError;
    StackTrace? lastStackTrace;
    final media = MediaSessionCoordinator.shared;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      if (!_isCurrent(activation)) {
        throw StateError('media page became inactive during video startup');
      }
      final controller = isNetwork
          ? media.createNetworkController(uri!, allowHap: true)
          : media.createFileController(path, allowHap: true);
      try {
        await controller.initialize().timeout(const Duration(seconds: 30));
        return controller;
      } catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;
        await media.disposeController(controller);
        if (attempt >= retryDelays.length || !_isCurrent(activation)) break;
        if (!await media.waitForNativeReleaseDrain(
          timeout: const Duration(seconds: 5),
        )) {
          break;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
    Error.throwWithStackTrace(
      lastError ?? StateError('video initialization failed'),
      lastStackTrace ?? StackTrace.current,
    );
  }

  Future<void> _loadPreview(int activation) async {
    final fileId = widget.item.thumbnailFileId;
    if (fileId == null || fileId <= 0) return;
    final path = await widget.client.resolveFile(
      fileId,
      widget.generation,
      thumbnail: true,
    );
    if (!_isCurrent(activation) || path == null || path.isEmpty) return;
    setState(() => _previewPath = path);
  }

  Future<bool> _loadStickerFallback(int activation) async {
    final fileId = widget.item.thumbnailFileId;
    if (fileId == null || fileId <= 0) return false;
    final path = await widget.client.resolveFile(
      fileId,
      widget.generation,
      thumbnail: true,
    );
    if (!_isCurrent(activation)) return false;
    if (path == null || path.isEmpty) return false;
    _fallbackPath = path;
    return true;
  }

  void _videoChanged() {
    if (_video?.value.isInitialized == true &&
        _video!.value.position > Duration.zero)
      _reportPresented();
    final protected = _video;
    if (CallSessionCoordinator.shared.occupied &&
        protected != null &&
        protected.value.volume > 0) {
      _volume = 0;
      unawaited(protected.setVolume(0));
    }
    final video = _video;
    if (video != null) {
      widget.client.recordMediaPlayback(
        requestGeneration: widget.generation,
        index: widget.pageIndex,
        value: video.value,
        volume: _volume,
        speed: _speed,
      );
      _persistPlaybackPositionIfNeeded(video.value);
    }
    if (video != null &&
        video.value.isInitialized &&
        video.value.duration > Duration.zero) {
      widget.onProgress(
        (video.value.position.inMilliseconds /
                video.value.duration.inMilliseconds)
            .clamp(0.0, 1.0),
      );
    }
    if (video != null &&
        widget.item.kind == DesktopMediaKind.story &&
        !widget.item.looping &&
        video.value.isInitialized &&
        video.value.duration > Duration.zero &&
        video.value.position >= video.value.duration) {
      _completeOnce();
    }
    if (mounted) setState(() {});
  }

  bool get _remembersPlaybackPosition =>
      widget.item.kind == DesktopMediaKind.video && !widget.item.looping;

  void _persistPlaybackPositionIfNeeded(VideoPlayerValue value) {
    if (!_remembersPlaybackPosition || !value.isInitialized) return;
    final positionMs = value.position.inMilliseconds;
    if ((positionMs - _lastPersistedPositionMs).abs() <
        VideoResumeStore.saveStep.inMilliseconds) {
      return;
    }
    _lastPersistedPositionMs = positionMs;
    unawaited(
      widget.client.saveMediaResume(
        widget.item,
        widget.generation,
        value.position,
        value.duration,
      ),
    );
  }

  Future<void> _persistPlaybackPosition(VideoPlayerValue value) async {
    if (!_remembersPlaybackPosition || !value.isInitialized) return;
    _lastPersistedPositionMs = value.position.inMilliseconds;
    await widget.client.saveMediaResume(
      widget.item,
      widget.generation,
      value.position,
      value.duration,
    );
  }

  void _completeOnce() {
    if (_completionReported || !mounted || !widget.active) return;
    _completionReported = true;
    _storyTimer?.cancel();
    widget.onCompleted();
  }

  Future<void> _seekBy(Duration delta) async {
    final video = _video;
    if (video == null) return;
    final duration = video.value.duration;
    final target = video.value.position + delta;
    await video.seekTo(
      target < Duration.zero
          ? Duration.zero
          : (target > duration ? duration : target),
    );
  }

  void seekBy(Duration delta) => unawaited(_seekBy(delta));

  void togglePlayback() {
    final video = _video;
    if (video == null) return;
    unawaited(video.value.isPlaying ? video.pause() : video.play());
  }

  Future<bool> pauseForOverlay() async {
    final video = _video;
    if (video == null || !video.value.isPlaying) return false;
    await video.pause();
    return true;
  }

  Future<void> resumeAfterOverlay() async {
    final video = _video;
    if (video == null || !mounted || !widget.active || _released) return;
    await video.play();
  }

  void nudgeVolume(double delta) =>
      unawaited(_setVolume((_volume + delta).clamp(0.0, 1.0)));

  Future<void> _setSpeed(double value) async {
    final video = _video;
    if (video == null || !video.value.isInitialized) return;
    final previous = _speed;
    final revision = ++_speedChangeRevision;
    // Commit the requested value before video_player synchronously notifies
    // listeners, otherwise the playback-resume snapshot records the old rate.
    if (mounted) setState(() => _speed = value);
    try {
      await video.setPlaybackSpeed(value).timeout(const Duration(seconds: 3));
      if (!mounted ||
          revision != _speedChangeRevision ||
          !identical(video, _video)) {
        return;
      }
      if ((video.value.playbackSpeed - value).abs() > 0.001) {
        throw StateError('playback speed was not committed');
      }
      _videoChanged();
    } catch (error) {
      if (!mounted ||
          revision != _speedChangeRevision ||
          !identical(video, _video)) {
        return;
      }
      setState(() => _speed = previous);
      try {
        await video
            .setPlaybackSpeed(previous)
            .timeout(const Duration(seconds: 1));
      } catch (_) {}
      if (!mounted ||
          revision != _speedChangeRevision ||
          !identical(video, _video)) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.t(AppStringKeys.videoPlayerSpeedChangeFailed),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      if (kDebugMode) {
        debugPrint('[desktop-media] playback speed failed: $error');
      }
    }
  }

  Widget _speedMenu() {
    final colors = context.colors;
    return GlassPopupMenu<double>(
      tooltip: AppStringKeys.videoPlayerPlaybackSpeed.l10n(context),
      menuWidth: 148,
      menuBorderRadius: 16,
      itemBorderRadius: 10,
      trigger: SizedBox(
        width: 64,
        child: glassPill(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          fill: Colors.white.withValues(alpha: 0.14),
          child: Center(
            child: Text(
              '${_speed}x',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
      items: [
        for (final value in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          glass.GlassMenuItem(
            title: '${value}x',
            isSelected: value == _speed,
            titleStyle: TextStyle(
              color: value == _speed
                  ? colors.textPrimary
                  : colors.textSecondary,
              fontWeight: value == _speed ? FontWeight.w700 : FontWeight.w500,
            ),
            onTap: () => unawaited(_setSpeed(value)),
          ),
      ],
    );
  }

  Future<void> _setVolume(double value) async {
    if (value > 0 && !await CallSessionCoordinator.shared.requestStop()) return;
    if (!mounted) return;
    final video = _video;
    if (video == null) return;
    final next = value.clamp(0.0, 1.0);
    await video.setVolume(next);
    if (mounted) setState(() => _volume = next);
  }

  String _durationText(Duration value) {
    final seconds = value.inSeconds.clamp(0, 359999);
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final rest = seconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${rest.toString().padLeft(2, '0')}';
    }
    return '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  Future<void> _pauseForCall() async {
    _volume = 0;
    final video = _video;
    if (video != null) {
      await video.pause();
      await video.setVolume(0);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    CallSessionCoordinator.shared.unregisterInterruption(this);
    unawaited(_releaseMedia());
    super.dispose();
  }

  Future<void> _releaseMedia() async {
    final token = _resourceToken;
    if (token != null) return token.release();
  }

  Future<void> _releaseMediaResources() async {
    if (_released) return;
    _released = true;
    _activation++;
    final video = _video;
    final startup = _videoStartupDone;
    _video = null;
    final sourceId = _activeSourceId;
    _activeSourceId = null;
    _storyTimer?.cancel();
    _storyTimer = null;
    _storyStartedAt = null;
    final previewImage = _previewPath == null
        ? null
        : _previewProviderFor(_previewPath!);
    final imagePaths = <String>{
      if (_path != null) _path!,
      if (_fallbackPath != null) _fallbackPath!,
      if (_previewPath != null) _previewPath!,
    };
    final decodedImage = !_isVideo && !_isSticker && _path != null
        ? _imageProviderFor(_fallbackPath ?? _path!)
        : null;
    _path = null;
    _fallbackPath = null;
    _previewPath = null;
    try {
      if (video != null) {
        try {
          await _persistPlaybackPosition(video.value);
        } finally {
          video.removeListener(_videoChanged);
          await MediaSessionCoordinator.shared.disposeController(video);
        }
        await widget.client.mediaControllerChanged(
          requestGeneration: widget.generation,
          active: false,
        );
      }
    } finally {
      try {
        if (sourceId != null) await _releaseSource(sourceId);
      } finally {
        // Initialization owns a native controller before _video is assigned.
        await startup;
        // The window activation gate drains any quarantined native texture
        // before opening another page. Leave window-wide shutdown to its owner.
      }
    }
    if (decodedImage != null) await decodedImage.evict();
    if (previewImage != null) await previewImage.evict();
    for (final path in imagePaths) {
      await FileImage(File(path)).evict();
    }
    _resourceToken = null;
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _loadingBackdrop(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.broken_image_outlined,
                color: Colors.white70,
                size: 64,
              ),
              const SizedBox(height: 16),
              NavoGlassButton(
                onPressed: _activate,
                child: Text(AppStrings.t(AppStringKeys.videoPlayerRetry)),
              ),
            ],
          ),
        ),
      );
    }
    if (_isVideo) {
      final video = _video;
      if (video == null || !video.value.isInitialized) {
        return _loadingBackdrop(
          child: const Center(child: CircularProgressIndicator()),
        );
      }
      final duration = video.value.duration;
      final position = video.value.position;
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => video.value.isPlaying ? video.pause() : video.play(),
              child: Center(
                child: AspectRatio(
                  aspectRatio: video.value.aspectRatio > 0
                      ? video.value.aspectRatio
                      : 1,
                  child: VideoPlayer(video),
                ),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: widget.pagingEnabled ? 92 : 20,
              child: Row(
                children: [
                  _AuxGlassIconButton(
                    onPressed: () =>
                        unawaited(_seekBy(const Duration(seconds: -10))),
                    icon: const Icon(Icons.replay_10),
                  ),
                  const SizedBox(width: 8),
                  _AuxGlassIconButton(
                    onPressed: () =>
                        video.value.isPlaying ? video.pause() : video.play(),
                    icon: Icon(
                      video.value.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _AuxGlassIconButton(
                    onPressed: () =>
                        unawaited(_seekBy(const Duration(seconds: 10))),
                    icon: const Icon(Icons.forward_10),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 10,
                        ),
                        overlayColor: Colors.white12,
                      ),
                      child: Slider(
                        value: position.inMilliseconds
                            .clamp(0, duration.inMilliseconds)
                            .toDouble(),
                        max: duration.inMilliseconds <= 0
                            ? 1
                            : duration.inMilliseconds.toDouble(),
                        onChanged: (value) =>
                            video.seekTo(Duration(milliseconds: value.round())),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 96,
                    child: Text(
                      '${_durationText(position)} / ${_durationText(duration)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  NavoGlassIconButton(
                    tooltip: AppStrings.t(
                      _volume <= 0.01
                          ? AppStringKeys.callUnmute
                          : AppStringKeys.callMute,
                    ),
                    onPressed: () =>
                        unawaited(_setVolume(_volume <= 0.01 ? 1 : 0)),
                    icon: Icon(
                      _volume <= 0.01 ? Icons.volume_off : Icons.volume_up,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(
                    width: 92,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 10,
                        ),
                        overlayColor: Colors.white12,
                      ),
                      child: Slider(
                        value: _volume,
                        onChanged: (value) => unawaited(_setVolume(value)),
                      ),
                    ),
                  ),
                  _speedMenu(),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (_isSticker && _path != null) {
      final fallbackPath = _fallbackPath;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 512, maxHeight: 512),
          child: AspectRatio(
            aspectRatio: 1,
            child: DartTgsPathPlayer(
              cacheKey:
                  'desktop:${widget.client.accountSlot}:${widget.item.fileId}',
              path: _path!,
              active: widget.active,
              loop: widget.item.looping,
              fallback: fallbackPath == null
                  ? const SizedBox.expand()
                  : Image.file(File(fallbackPath), fit: BoxFit.contain),
              onCompleted: widget.onCompleted,
            ),
          ),
        ),
      );
    }
    final imagePath = _fallbackPath ?? _path;
    return ColoredBox(
      color: Colors.black,
      child: _DesktopZoomableImage(
        onFrame: _reportPresented,
        path: imagePath,
        provider: imagePath == null ? null : _imageProviderFor(imagePath),
        placeholder: _loadingBackdrop(
          child: const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  }

  Widget _loadingBackdrop({required Widget child}) => MediaViewerPlaceholder(
    mediaIdentity: (widget.generation, widget.sourceId, widget.item.fileId),
    image: _previewPath == null
        ? _miniThumbnailProvider()
        : _previewProviderFor(_previewPath!),
    child: child,
  );

  ImageProvider<Object> _previewProviderFor(String path) => ResizeImage(
    FileImage(File(path)),
    width: 720,
    height: 720,
    policy: ResizeImagePolicy.fit,
  );

  ImageProvider<Object>? _miniThumbnailProvider() {
    final encoded = widget.item.miniThumbnailBase64;
    if (encoded == _miniEncoded) return _miniImage;
    _miniEncoded = encoded;
    _miniImage = null;
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return _miniImage = MemoryImage(base64Decode(encoded));
    } catch (_) {
      return null;
    }
  }

  ImageProvider<Object> _imageProviderFor(String path) {
    const limit = 2048;
    return ResizeImage(
      FileImage(File(path)),
      width: limit,
      height: limit,
      policy: ResizeImagePolicy.fit,
    );
  }
}

class _DesktopZoomableImage extends StatefulWidget {
  const _DesktopZoomableImage({
    required this.onFrame,
    required this.path,
    required this.provider,
    required this.placeholder,
  });

  final VoidCallback onFrame;
  final String? path;
  final ImageProvider<Object>? provider;
  final Widget placeholder;

  @override
  State<_DesktopZoomableImage> createState() => _DesktopZoomableImageState();
}

class _DesktopZoomableImageState extends State<_DesktopZoomableImage> {
  final TransformationController _transform = TransformationController();

  @override
  void didUpdateWidget(covariant _DesktopZoomableImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _transform.value = Matrix4.identity();
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final scale = _transform.value.getMaxScaleOnAxis();
    setState(() {
      _transform.value = scale > 1.05
          ? Matrix4.identity()
          : (Matrix4.identity()..scaleByDouble(2, 2, 1, 1));
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: _toggleZoom,
    child: InteractiveViewer(
      transformationController: _transform,
      minScale: 1,
      maxScale: 8,
      panEnabled: _transform.value.getMaxScaleOnAxis() > 1.01,
      onInteractionUpdate: (_) => setState(() {}),
      child: SizedBox.expand(
        child: FirstFrameImage(
          image: widget.provider,
          onFrame: widget.onFrame,
          placeholder: widget.placeholder,
        ),
      ),
    ),
  );
}

class _PlaceholderCallWindowApp extends StatefulWidget {
  const _PlaceholderCallWindowApp({
    required this.args,
    required this.client,
    required this.locale,
  });
  final DesktopAuxWindowArgs? args;
  final _DesktopAuxClient client;
  final Locale locale;

  @override
  State<_PlaceholderCallWindowApp> createState() =>
      _PlaceholderCallWindowAppState();
}

class _PlaceholderCallWindowAppState extends State<_PlaceholderCallWindowApp> {
  late final GoRouter _router = GoRouter(
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (context, state) => _DesktopCallWindow(client: widget.client),
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: childAccent,
    builder: (context, _, _) => _buildApp(context),
  );

  Widget _buildApp(BuildContext context) => MaterialApp.router(
    builder: (context, child) =>
        SystemAppearanceMedia(child: child ?? const SizedBox.shrink()),
    debugShowCheckedModeBanner: false,
    locale: widget.locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppTheme.brand,
        brightness: Brightness.dark,
      ),
      extensions: [AppColors.dark.withAccent(AppTheme.brand)],
    ),
    routerConfig: _router,
  );
}

class _DesktopCallWindow extends StatelessWidget {
  const _DesktopCallWindow({required this.client});
  final _DesktopAuxClient client;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: client,
    builder: (context, _) {
      final call = client.call;
      if (call?.group != null) {
        return _DesktopGroupCallWindow(call: call!, client: client);
      }
      return Scaffold(
        backgroundColor: const Color(0xFF18222E),
        body: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: _DesktopCallBackdrop(call: call, client: client),
              ),
              if (client.callVisible &&
                  call != null &&
                  (call.phase == 'active' || call.phase == 'reconnecting'))
                Positioned.fill(
                  child: _CallViewTexture(
                    client: client,
                    role: 'remote',
                    generation: call.generation,
                    frameSize: Size(
                      call.remoteVideoWidth.toDouble(),
                      call.remoteVideoHeight.toDouble(),
                    ),
                  ),
                ),
              if (client.callVisible &&
                  call != null &&
                  call.isVideo &&
                  call.isVideoEnabled &&
                  call.phase == 'active')
                Positioned(
                  top: 184,
                  left: 58,
                  child: _AuxGlassIconButton(
                    tooltip: AppStrings.t(AppStringKeys.callSelectCamera),
                    onPressed: client.callCommandPending('switchCamera')
                        ? null
                        : () => client.callCommand('switchCamera'),
                    icon: const Icon(Icons.cameraswitch_outlined),
                  ),
                ),
              if (client.callVisible &&
                  call != null &&
                  (call.isVideoEnabled || call.isScreenSharing) &&
                  (call.phase == 'active' || call.phase == 'reconnecting'))
                Positioned(
                  top: 22,
                  left: 22,
                  width: 112,
                  height: 154,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.all(Radius.circular(14)),
                    child: _CallViewTexture(
                      client: client,
                      role: 'local',
                      generation: call.generation,
                      frameSize: Size(
                        call.localVideoWidth.toDouble(),
                        call.localVideoHeight.toDouble(),
                      ),
                    ),
                  ),
                ),
              Center(
                child: call == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircleAvatar(
                            radius: 58,
                            backgroundColor: const Color(0xFF2A3542),
                            child: Text(
                              call.peerName.isEmpty
                                  ? '?'
                                  : call.peerName.characters.first,
                              style: const TextStyle(fontSize: 42),
                            ),
                          ),
                          const SizedBox(height: 22),
                          Text(
                            call.peerName,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 8),
                          _DesktopCallPhaseText(call: call),
                          if (call.isVideoEnabled &&
                              !['active', 'reconnecting'].contains(call.phase))
                            Text(AppStrings.t('callCameraOnAfterConnect')),
                          if (call.phase == 'active' &&
                              call.emojis.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _DesktopCallSecurityRow(emojis: call.emojis),
                          ],
                          if (call.mediaError != null) ...[
                            const SizedBox(height: 12),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                              ),
                              child: Text(
                                call.mediaError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.orangeAccent,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 54),
                          if (call.isIncoming &&
                              call.phase == 'ringingIncoming')
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _CallAction(
                                  tooltip: AppStrings.t(
                                    AppStringKeys.callDecline,
                                  ),
                                  icon: Icons.call_end,
                                  color: Colors.red,
                                  onPressed: client.callCommandPending('reject')
                                      ? null
                                      : () => client.callCommand('reject'),
                                ),
                                const SizedBox(width: 54),
                                _CallAction(
                                  tooltip: AppStrings.t(
                                    AppStringKeys.callAccept,
                                  ),
                                  icon: Icons.call,
                                  color: Colors.green,
                                  onPressed: client.callCommandPending('accept')
                                      ? null
                                      : () => client.callCommand('accept'),
                                ),
                              ],
                            )
                          else ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _CallAction(
                                  tooltip: AppStrings.t(
                                    call.isMuted
                                        ? AppStringKeys.callUnmute
                                        : AppStringKeys.callMute,
                                  ),
                                  icon: call.isMuted
                                      ? Icons.mic_off
                                      : Icons.mic,
                                  color: call.isMuted
                                      ? Colors.white
                                      : Colors.white24,
                                  foreground: call.isMuted
                                      ? Colors.black
                                      : Colors.white,
                                  onPressed:
                                      (![
                                            'active',
                                            'reconnecting',
                                          ].contains(call.phase) ||
                                          client.callCommandPending(
                                            'setMuted:true',
                                          ))
                                      ? null
                                      : () => client.callCommand(
                                          'setMuted:${!call.isMuted}',
                                        ),
                                ),
                                ...[
                                  const SizedBox(width: 28),
                                  _CallAction(
                                    tooltip: AppStrings.t(
                                      call.isVideoEnabled
                                          ? AppStringKeys.callDisableCamera
                                          : AppStringKeys.callEnableCamera,
                                    ),
                                    icon: call.isVideoEnabled
                                        ? Icons.videocam
                                        : Icons.videocam_off,
                                    color: call.isVideoEnabled
                                        ? Colors.white
                                        : Colors.white24,
                                    foreground: call.isVideoEnabled
                                        ? Colors.black
                                        : Colors.white,
                                    onPressed:
                                        (call.phase == 'ending' ||
                                            call.phase == 'connecting' ||
                                            client.callCommandPending(
                                              'setVideoEnabled:true',
                                            ) ||
                                            client.callCommandPending(
                                              'setVideoEnabled:false',
                                            ) ||
                                            client.callCommandPending(
                                              'selectCamera',
                                            ))
                                        ? null
                                        : () => call.isVideoEnabled
                                              ? client.callCommand(
                                                  'setVideoEnabled:false',
                                                )
                                              : _chooseCamera(context, client),
                                  ),
                                  const SizedBox(width: 28),
                                  _CallAction(
                                    tooltip: AppStrings.t(
                                      call.isScreenSharing
                                          ? AppStringKeys.callStopScreenShare
                                          : AppStringKeys.callScreenShare,
                                    ),
                                    icon: call.isScreenSharing
                                        ? Icons.stop_screen_share
                                        : Icons.screen_share,
                                    color: call.isScreenSharing
                                        ? Colors.white
                                        : Colors.white24,
                                    foreground: call.isScreenSharing
                                        ? Colors.black
                                        : Colors.white,
                                    onPressed:
                                        (![
                                              'active',
                                              'reconnecting',
                                            ].contains(call.phase) ||
                                            client.callCommandPending(
                                              'stopScreenShare',
                                            ))
                                        ? null
                                        : () => call.isScreenSharing
                                              ? client.callCommand(
                                                  'stopScreenShare',
                                                )
                                              : _chooseScreenSource(
                                                  context,
                                                  client,
                                                ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 30),
                            _CallAction(
                              tooltip: AppStrings.t(AppStringKeys.callHangUp),
                              icon: Icons.call_end,
                              color: Colors.red,
                              onPressed: client.callCommandPending('end')
                                  ? null
                                  : () => client.callCommand('end'),
                            ),
                          ],
                        ],
                      ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: NavoGlassIconButton.media(
                  tooltip: AppStrings.t(AppStringKeys.callCloseWindow),
                  onPressed: client.close,
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _chooseCamera(
    BuildContext context,
    _DesktopAuxClient client,
  ) async {
    final generation = client.call?.generation;
    bool current() =>
        context.mounted &&
        generation != null &&
        client.call?.generation == generation;
    final raw = await client.callCommand<List<dynamic>>('listCameraDevices');
    if (!current()) return;
    final devices = callMediaDevices(raw);
    if (devices.isEmpty) {
      showToast(context, 'groupCallError_camera_denied');
      return;
    }
    final id = await showNavoGlassActionSheet<String>(
      context: context,
      title: AppStringKeys.callSelectCamera,
      actions: [
        for (final d in devices)
          NavoGlassAction<String>(
            label: d['name'] as String,
            value: d['id'] as String,
          ),
      ],
    );
    if (id == null || !current()) return;
    await client.callCommand<void>('selectCamera:$id');
    if (!current()) return;
    await client.callCommand<void>('setVideoEnabled:true');
  }

  Future<void> _chooseScreenSource(
    BuildContext context,
    _DesktopAuxClient client,
  ) async {
    final generation = client.call?.generation;
    final raw = await client.callCommand<List<dynamic>>('listScreenSources');
    if (!context.mounted ||
        generation == null ||
        generation != client.call?.generation)
      return;
    final sources = callMediaDevices(raw, screens: true);
    if (sources.isEmpty) {
      showToast(
        context,
        client.lastCallCommandError != null
            ? AppStringKeys.callScreenShareFailed
            : AppStringKeys.callScreenShareNoSources,
      );
      return;
    }
    final id = await showNavoGlassDialog<String>(
      context: context,
      builder: (_) => GroupCallScreenPicker(
        sources: sources,
        replacesCamera: client.call?.isVideoEnabled == true,
        preview: (sourceId, width) async {
          if (generation != client.call?.generation) return null;
          final data = await client.callCommand<String>(
            'getScreenSourcePreview:${jsonEncode({'sourceId': sourceId, 'width': width})}',
          );
          return data == null || generation != client.call?.generation
              ? null
              : base64Decode(data);
        },
      ),
    );
    if (id == null ||
        id.isEmpty ||
        !context.mounted ||
        generation != client.call?.generation)
      return;
    await client.callCommand<void>('startScreenShare:$id');
  }
}

class _DesktopGroupCallWindow extends StatefulWidget {
  const _DesktopGroupCallWindow({required this.call, required this.client});
  final CallWindowSnapshot call;
  final _DesktopAuxClient client;

  @override
  State<_DesktopGroupCallWindow> createState() =>
      _DesktopGroupCallWindowState();
}

class _DesktopGroupCallWindowState extends State<_DesktopGroupCallWindow> {
  bool? _showParticipants;
  bool _loadingParticipants = false;
  bool _participantsLoadFailed = false;
  bool _leaving = false;

  Future<void> _loadMoreParticipants() async {
    if (_loadingParticipants || group['loadedAllParticipants'] == true) return;
    setState(() {
      _loadingParticipants = true;
      _participantsLoadFailed = false;
    });
    try {
      await command('loadMoreParticipants');
      if (mounted && widget.client.lastCallCommandError != null) {
        setState(() => _participantsLoadFailed = true);
      }
    } catch (_) {
      if (mounted) setState(() => _participantsLoadFailed = true);
    } finally {
      if (mounted) setState(() => _loadingParticipants = false);
    }
  }

  String tr(String key) => AppLocalizations.of(context).t('groupCall$key');
  Map<String, dynamic> get group => widget.call.group!;
  bool get managing => group['canManage'] == true;
  bool get rtmp => group['rtmp'] == true;
  bool get speaking => group['canSpeak'] == true;
  bool get publishing => group['canBroadcastVideo'] == true;
  List<Map<String, dynamic>> get videos =>
      (group['videos'] as List? ?? const [])
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList(growable: false);
  List<Map<String, dynamic>> get participants =>
      (group['participants'] as List? ?? const [])
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList(growable: false);

  Future<void> command(String value) async {
    await widget.client.callCommand<void>(value);
  }

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      if (!managing) {
        await command('leave');
        return;
      }
      final choice = await showNavoGlassDialog<String>(
        context: context,
        builder: (context) => NavoGlassDialog(
          title: Text(tr('LeaveTitle')),
          content: Text(tr('LeaveBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'leave'),
              child: Text(tr('LeaveOnly')),
            ),
            NavoGlassButton(
              prominent: true,
              onPressed: () => Navigator.pop(context, 'endAll'),
              child: Text(tr('EndAll')),
            ),
          ],
        ),
      );
      if (choice != null) await command(choice);
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _camera() async {
    if (widget.call.isVideoEnabled) {
      await command('setVideoEnabled:false');
      return;
    }
    final generation = widget.call.generation;
    bool current() => mounted && widget.client.call?.generation == generation;
    final raw = await widget.client.callCommand<List<dynamic>>(
      'listCameraDevices',
    );
    if (!current()) return;
    final devices = callMediaDevices(raw);
    if (devices.isEmpty) {
      showToast(context, 'groupCallError_camera_denied');
      return;
    }
    final selected = await showNavoGlassActionSheet<String>(
      context: context,
      title: AppStringKeys.callSelectCamera,
      actions: [
        for (final device in devices)
          NavoGlassAction<String>(
            label: device['name'] as String,
            value: device['id'] as String,
          ),
      ],
    );
    if (selected == null || !current()) return;
    await command('selectCamera:$selected');
    if (!current()) return;
    await command('setVideoEnabled:true');
  }

  Future<void> _screen() async {
    if (widget.call.isScreenSharing) {
      await command('stopScreenShare');
      return;
    }
    final generation = widget.call.generation;
    final raw = await widget.client.callCommand<List<dynamic>>(
      'listScreenSources',
    );
    if (!mounted || widget.client.call?.generation != generation) return;
    final sources = callMediaDevices(raw, screens: true);
    if (sources.isEmpty) {
      showToast(
        context,
        widget.client.lastCallCommandError != null
            ? AppStringKeys.callScreenShareFailed
            : 'groupCallNoScreenSources',
      );
      return;
    }
    final selected = await showNavoGlassDialog<String>(
      context: context,
      builder: (_) => GroupCallScreenPicker(
        sources: sources,
        preview: (sourceId, width) async {
          if (widget.client.call?.generation != generation) return null;
          final encoded = await widget.client.callCommand<String>(
            'getScreenSourcePreview:${jsonEncode({'sourceId': sourceId, 'width': width})}',
          );
          return encoded == null || widget.client.call?.generation != generation
              ? null
              : base64Decode(encoded);
        },
      ),
    );
    if (!mounted ||
        selected == null ||
        widget.client.call?.generation != generation)
      return;
    await command('startScreenShare:$selected');
  }

  Future<void> _manage(String action) async {
    switch (action) {
      case 'copyLink':
        final link = await widget.client.callCommand<String>('copyLink');
        if (link != null) await Clipboard.setData(ClipboardData(text: NavoLinks.share(link)));
      case 'invite':
        await command('openMain');
        await widget.client.close();
      case 'setTitle':
        final controller = TextEditingController(text: widget.call.peerName);
        try {
          final title = await showNavoGlassDialog<String>(
            context: context,
            builder: (context) => NavoGlassDialog(
              title: Text(tr('Title')),
              content: TextField(controller: controller, autofocus: true),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Cancel')),
                ),
                NavoGlassButton(
                  prominent: true,
                  onPressed: () =>
                      Navigator.pop(context, controller.text.trim()),
                  child: Text(MaterialLocalizations.of(context).okButtonLabel),
                ),
              ],
            ),
          );
          if (title != null && title.isNotEmpty)
            await command('setTitle:$title');
        } finally {
          controller.dispose();
        }
      case 'muteNew':
        await command('muteNew');
      case 'record':
        if (group['recording'] == true) {
          await command('stopRecording');
          if (mounted) showToast(context, 'groupCallRecordingSaved');
        } else {
          final mode = await showNavoGlassDialog<int>(
            context: context,
            builder: (context) => NavoGlassDialog(
              title: Text(tr('Record')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in <(int, String)>[
                    (0, 'RecordAudio'),
                    (1, 'RecordLandscape'),
                    (2, 'RecordPortrait'),
                  ])
                    ListTile(
                      title: Text(tr(item.$2)),
                      onTap: () => Navigator.pop(context, item.$1),
                    ),
                ],
              ),
            ),
          );
          if (mode != null) await command('startRecording:$mode');
        }
    }
  }

  Widget _tile(Map<String, dynamic> video) {
    final endpoint = video['endpoint']?.toString() ?? '';
    final local = endpoint == 'local' || endpoint == 'local_screen';
    final label = endpoint == 'local'
        ? tr('LocalPreview')
        : endpoint == 'local_screen'
        ? tr('LocalScreenPreview')
        : video['screen'] == true
        ? tr('Screen')
        : tr('VideoSource');
    final width = (video['width'] as num?)?.toDouble() ?? 0;
    final height = (video['height'] as num?)?.toDouble() ?? 0;
    final session = (group['session'] as num?)?.toInt() ?? 0;
    return InkWell(
      onTap: local || rtmp ? null : () => command('pin:$endpoint'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black,
                child: width > 0 && height > 0
                    ? _CallViewTexture(
                        key: ValueKey('$session:$endpoint'),
                        client: widget.client,
                        role: 'group:$session:$endpoint',
                        generation: widget.call.generation,
                        frameSize: Size(width, height),
                      )
                    : Center(child: Text(tr('Waiting'))),
              ),
            ),
            Positioned(
              left: 8,
              bottom: 8,
              child: NavoGlassCard(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: Text(label, maxLines: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _participantPanel() => NavoGlassCard(
    padding: const EdgeInsets.all(10),
    child: Column(
      children: [
        ListTile(
          title: Text(tr('Participants')),
          trailing: Text('${participants.length}'),
        ),
        Expanded(
          child: ListView.builder(
            itemCount:
                participants.length +
                (group['loadedAllParticipants'] == true ? 0 : 1),
            itemBuilder: (context, index) {
              if (index == participants.length) {
                return AutoPaginationTrigger(
                  hasMore: true,
                  loading: _loadingParticipants,
                  failed: _participantsLoadFailed,
                  pageKey: participants.length,
                  scopeKey: '${widget.call.generation}:${group['session']}',
                  onLoadMore: _loadMoreParticipants,
                  onRetry: () => unawaited(_loadMoreParticipants()),
                );
              }
              final participant = participants[index];
              final key = participant['key']?.toString() ?? '';
              return ListTile(
                dense: true,
                leading: Icon(
                  participant['raised'] == true
                      ? Icons.front_hand
                      : participant['speaking'] == true
                      ? Icons.graphic_eq
                      : Icons.person_outline,
                ),
                title: Text(
                  (participant['name']?.toString().isNotEmpty == true)
                      ? participant['name'].toString()
                      : tr('Participant'),
                ),
                subtitle: participant['self'] == true ? Text(tr('Self')) : null,
                trailing:
                    managing &&
                        participant['self'] != true &&
                        (participant['canMute'] == true ||
                            participant['canUnmute'] == true)
                    ? GlassPopupMenu<String>(
                        tooltip: tr('Manage'),
                        onSelected: (value) =>
                            command('participant:$value:$key'),
                        trigger: const Icon(Icons.more_vert),
                        items: [
                          if (participant['canMute'] == true)
                            NavoMenuItem(value: 'mute', title: tr('Mute')),
                          if (participant['canUnmute'] == true)
                            NavoMenuItem(
                              value: 'unmute',
                              title: tr('AllowSpeak'),
                            ),
                        ],
                      )
                    : null,
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _controls() => NavoActionWrap(
    onMedia: true,
    alignment: WrapAlignment.center,
    spacing: 10,
    runSpacing: 8,
    children: [
      if (!rtmp) ...[
        if (speaking || !widget.call.isMuted)
          _groupButton(
            widget.call.isMuted ? Icons.mic_off : Icons.mic,
            widget.call.isMuted ? 'Unmute' : 'Mute',
            speaking && !widget.client.callCommandPending('setMuted:true')
                ? () => command('setMuted:${!widget.call.isMuted}')
                : null,
          ),
        _groupButton(
          group['handRaised'] == true
              ? Icons.front_hand
              : Icons.front_hand_outlined,
          group['handRaised'] == true ? 'LowerHand' : 'RaiseHand',
          group['handBusy'] == true ||
                  widget.client.callCommandPending('toggleHand')
              ? null
              : () => command('toggleHand'),
        ),
        if (publishing || widget.call.isVideoEnabled)
          _groupButton(
            widget.call.isVideoEnabled ? Icons.videocam : Icons.videocam_off,
            'Camera',
            widget.client.callCommandPending('setVideoEnabled:true')
                ? null
                : _camera,
          ),
        if (publishing || widget.call.isScreenSharing)
          _groupButton(
            widget.call.isScreenSharing
                ? Icons.stop_screen_share
                : Icons.screen_share,
            'Screen',
            widget.client.callCommandPending('stopScreenShare')
                ? null
                : _screen,
          ),
      ],
      _groupButton(Icons.call_end, 'Leave', _leaving ? null : _leave),
    ],
  );

  Widget _groupButton(IconData icon, String label, VoidCallback? action) =>
      Tooltip(
        message: tr(label),
        child: NavoGlassIconButton.media(
          semanticLabel: tr(label),
          icon: Icon(icon),
          onPressed: group['controlsBusy'] == true && label != 'Leave'
              ? null
              : action,
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!widget.client.callVisible) return const SizedBox.shrink();
    final entries = videos;
    final visual = entries.isNotEmpty;
    final showParticipants = _showParticipants ?? !visual;
    final size = MediaQuery.sizeOf(context);
    final sideBySide = size.width >= 760 && visual && showParticipants;
    final pinned = group['pinned']?.toString();
    final focus =
        entries.where((v) => v['endpoint'] == pinned).firstOrNull ??
        entries.where((v) => v['screen'] == true).firstOrNull ??
        entries.firstOrNull;
    final rest = entries.where((v) => !identical(v, focus)).toList();
    final stage = focus == null
        ? Center(child: Text(tr('Phase_${widget.call.phase}')))
        : rest.isEmpty
        ? _tile(focus)
        : Column(
            children: [
              Expanded(flex: 4, child: _tile(focus)),
              const SizedBox(height: 8),
              SizedBox(
                height: (size.height * 0.22).clamp(110, 190),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: rest.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) =>
                      SizedBox(width: 220, child: _tile(rest[index])),
                ),
              ),
            ],
          );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              NavoActionRow(
                onMedia: true,
                children: [
                  Icon(
                    rtmp || group['channel'] == true
                        ? Icons.live_tv
                        : Icons.groups,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.call.peerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(tr('Phase_${widget.call.phase}')),
                      ],
                    ),
                  ),
                  if (group['recording'] == true)
                    Tooltip(
                      message: tr('Recording'),
                      child: const Icon(
                        Icons.fiber_manual_record,
                        color: Colors.redAccent,
                      ),
                    ),
                  NavoGlassIconButton.media(
                    tooltip: showParticipants
                        ? tr('HideParticipants')
                        : tr('ShowParticipants'),
                    onPressed: () =>
                        setState(() => _showParticipants = !showParticipants),
                    icon: Icon(
                      showParticipants ? Icons.people : Icons.people_outline,
                    ),
                  ),
                  GlassPopupMenu<String>(
                    tooltip: tr('Manage'),
                    onSelected: (value) => _manage(value),
                    trigger: const Icon(Icons.more_vert),
                    items: [
                      NavoMenuItem(value: 'copyLink', title: tr('CopyLink')),
                      if (managing) ...[
                        NavoMenuItem(value: 'invite', title: tr('Invite')),
                        NavoMenuItem(value: 'setTitle', title: tr('Title')),
                        if (group['canMuteNew'] == true)
                          NavoMenuItem(value: 'muteNew', title: tr('MuteNew')),
                        NavoMenuItem(value: 'record', title: tr('Record')),
                      ],
                    ],
                  ),
                  NavoGlassIconButton.media(
                    tooltip: tr('Minimize'),
                    onPressed: widget.client.close,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if ((group['error']?.toString() ?? '').isNotEmpty)
                Text(
                  group['error'].toString(),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (widget.client.lastCallCommandError != null)
                Text(
                  tr('Error_media_operation_failed'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Expanded(
                child: sideBySide
                    ? Row(
                        children: [
                          Expanded(child: stage),
                          const SizedBox(width: 10),
                          SizedBox(width: 280, child: _participantPanel()),
                        ],
                      )
                    : showParticipants && !visual
                    ? _participantPanel()
                    : stage,
              ),
              if (visual && showParticipants && !sideBySide)
                SizedBox(height: 190, child: _participantPanel()),
              if (entries.isNotEmpty && !rtmp)
                NavoActionRow(
                  onMedia: true,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    NavoGlassIconButton.media(
                      onPressed: (group['page'] as num? ?? 0) > 0
                          ? () => command(
                              'page:${(group['page'] as num).toInt() - 1}',
                            )
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('${(group['page'] as num? ?? 0).toInt() + 1}'),
                    NavoGlassIconButton.media(
                      onPressed: group['hasMore'] == true
                          ? () => command(
                              'page:${(group['page'] as num? ?? 0).toInt() + 1}',
                            )
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              _controls(),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopCallPhaseText extends StatelessWidget {
  const _DesktopCallPhaseText({required this.call});
  final CallWindowSnapshot call;

  String _text() {
    switch (call.phase) {
      case 'requesting':
      case 'ringingOutgoing':
        return AppStrings.t(AppStringKeys.callWaitingForInviteAccept);
      case 'ringingIncoming':
        return AppStrings.t(AppStringKeys.callIncomingCallInvite, {
          'value1': AppStrings.t(
            call.isVideo
                ? AppStringKeys.sharedMediaVideos
                : AppStringKeys.sharedMediaVoice,
          ),
        });
      case 'connecting':
      case 'reconnecting':
        return AppStrings.t('groupCallPhase_reconnecting');
      case 'exchangingKeys':
        return AppStrings.t(AppStringKeys.callConnecting);
      case 'active':
        final started = call.startedAtMilliseconds;
        if (started == null) return '00:00';
        final elapsed = DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(started))
            .inSeconds
            .clamp(0, 359999);
        return '${(elapsed ~/ 60).toString().padLeft(2, '0')}:'
            '${(elapsed % 60).toString().padLeft(2, '0')}';
      case 'ending':
        return AppStrings.t(AppStringKeys.callEnded);
      default:
        return AppStrings.t(AppStringKeys.callConnecting);
    }
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white70);
    if (call.phase == 'active') {
      final started = call.startedAtMilliseconds;
      return CallDurationText(
        startedAt: started == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(started),
        maxSeconds: 359999,
        style: style,
      );
    }
    return Text(_text(), style: style);
  }
}

class _DesktopCallSecurityRow extends StatelessWidget {
  const _DesktopCallSecurityRow({required this.emojis});

  final List<String> emojis;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in emojis.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(emoji, style: const TextStyle(fontSize: 20)),
            ),
          const SizedBox(width: 6),
          Text(
            AppStrings.t(AppStringKeys.callEndToEndEncrypted),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

class _DesktopCallBackdrop extends StatefulWidget {
  const _DesktopCallBackdrop({required this.call, required this.client});

  final CallWindowSnapshot? call;
  final _DesktopAuxClient client;

  @override
  State<_DesktopCallBackdrop> createState() => _DesktopCallBackdropState();
}

class _DesktopCallBackdropState extends State<_DesktopCallBackdrop> {
  String? _photoPath;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _DesktopCallBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.call?.generation != widget.call?.generation ||
        oldWidget.call?.peerPhotoFileId != widget.call?.peerPhotoFileId) {
      _photoPath = null;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final call = widget.call;
    final fileId = call?.peerPhotoFileId;
    final token = ++_loadToken;
    if (call == null || fileId == null || fileId <= 0) return;
    final path = await widget.client.resolveCallPhoto(fileId, call.generation);
    if (!mounted || token != _loadToken || path == null || path.isEmpty) return;
    setState(() => _photoPath = path);
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    ImageProvider? image;
    if (_photoPath != null) {
      image = FileImage(File(_photoPath!));
    } else if (call?.peerPhotoMiniThumb != null) {
      image = MemoryImage(call!.peerPhotoMiniThumb!);
    }
    return MediaLoadingBackdrop(
      image: image,
      seed: call?.peerUserId ?? 0,
      scrim: 0.34,
    );
  }
}

class _CallViewTexture extends StatefulWidget {
  const _CallViewTexture({
    super.key,
    required this.client,
    required this.role,
    required this.generation,
    required this.frameSize,
  });
  final _DesktopAuxClient client;
  final String role;
  final int generation;
  final Size frameSize;

  @override
  State<_CallViewTexture> createState() => _CallViewTextureState();
}

class _CallViewTextureState extends State<_CallViewTexture> {
  static const _channel = MethodChannel('navo/call_media_view');
  int? _textureId;
  int _textureRevision = 0;
  _AuxResourceToken? _resourceToken;

  @override
  void initState() {
    super.initState();
    unawaited(_allocate(++_textureRevision));
  }

  @override
  void didUpdateWidget(covariant _CallViewTexture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.generation != widget.generation ||
        oldWidget.role != widget.role) {
      unawaited(_resetTexture());
    }
  }

  Future<void> _resetTexture() async {
    final revision = ++_textureRevision;
    await _disposeTexture();
    if (mounted && revision == _textureRevision) {
      setState(() {});
      await _allocate(revision);
    }
  }

  Future<void> _allocate(int revision) async {
    final generation = widget.generation;
    final role = widget.role;
    try {
      final id = await _channel.invokeMethod<int>('createVideoTexture', {
        'role': role,
      });
      if (!mounted ||
          revision != _textureRevision ||
          generation != widget.generation ||
          role != widget.role) {
        if (id != null) {
          await _channel.invokeMethod<void>('disposeVideoTexture', {
            'textureId': id,
          });
        }
        return;
      }
      if (id != null) {
        _resourceToken = widget.client.registerResource(
          generation,
          'callTexture',
          _disposeTextureResource,
        );
      }
      setState(() => _textureId = id);
    } catch (_) {}
  }

  @override
  void dispose() {
    ++_textureRevision;
    unawaited(_disposeTexture());
    super.dispose();
  }

  Future<void> _disposeTexture() async {
    final token = _resourceToken;
    if (token != null) return token.release();
    await _disposeTextureResource();
  }

  Future<void> _disposeTextureResource() async {
    final id = _textureId;
    _textureId = null;
    _resourceToken = null;
    if (id != null) {
      await _channel.invokeMethod<void>('disposeVideoTexture', {
        'textureId': id,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _textureId;
    final size = widget.frameSize;
    if (id == null || size.width <= 0 || size.height <= 0) {
      return const SizedBox.expand();
    }
    return AnimatedOpacity(
      opacity: 1,
      duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Texture(textureId: id),
          ),
        ),
      ),
    );
  }
}

class _CallAction extends StatelessWidget {
  const _CallAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.foreground = Colors.white,
  });
  final String tooltip;
  final IconData icon;
  final Color color;
  final Color foreground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: NavoGlassIconButton.media(
      semanticLabel: tooltip,
      onPressed: onPressed,
      size: 66,
      tint: color,
      icon: Icon(icon, color: foreground, size: 28),
    ),
  );
}

class _AuxGlassIconButton extends StatelessWidget {
  const _AuxGlassIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => NavoGlassIconButton.media(
    icon: icon,
    onPressed: onPressed,
    tooltip: tooltip,
  );
}
