import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_version.dart';
import '../app/independent_surface_owner.dart';
import '../miniapp/mini_app_page.dart';
import '../miniapp/mini_app_window_host.dart';
import 'desktop_aux_window_host.dart';
import 'desktop_aux_window_protocol.dart';

enum DesktopWindowBackendState { idle, checking, ready, requiresRestart }

/// Process-scoped readiness gate shared by every desktop surface.
class DesktopWindowBackendReadiness {
  DesktopWindowBackendReadiness({
    required this.initialize,
    this.retryDelay = const Duration(milliseconds: 150),
    Future<void> Function(Duration)? delay,
  }) : delay = delay ?? Future<void>.delayed;

  final Future<DesktopMultiWindowBackendInfo> Function() initialize;
  final Duration retryDelay;
  final Future<void> Function(Duration) delay;
  Future<bool>? _inFlight;
  DesktopWindowBackendState _state = DesktopWindowBackendState.idle;
  DesktopMultiWindowBackendInfo? _info;
  Object? _lastError;
  bool _restartNoticeConsumed = false;

  DesktopWindowBackendState get state => _state;
  DesktopMultiWindowBackendInfo? get info => _info;
  Object? get lastError => _lastError;

  Future<bool> ensureReady() {
    if (_state == DesktopWindowBackendState.ready) {
      return Future<bool>.value(true);
    }
    if (_state == DesktopWindowBackendState.requiresRestart) {
      return Future<bool>.value(false);
    }
    final current = _inFlight;
    if (current != null) return current;
    _state = DesktopWindowBackendState.checking;
    late final Future<bool> task;
    task = _initializeWithRetry()
        .then((info) {
          _info = info;
          if (!info.isReady) {
            _state = DesktopWindowBackendState.requiresRestart;
            _lastError = DesktopWindowBackendUnavailable(info);
            return false;
          }
          _state = DesktopWindowBackendState.ready;
          _lastError = null;
          return true;
        })
        .catchError((Object error, StackTrace stackTrace) {
          _lastError = error;
          if (error is MissingPluginException ||
              error is DesktopWindowBackendUnavailable) {
            _state = DesktopWindowBackendState.requiresRestart;
          } else {
            _state = DesktopWindowBackendState.idle;
          }
          return false;
        })
        .whenComplete(() {
          if (identical(_inFlight, task)) _inFlight = null;
        });
    _inFlight = task;
    return task;
  }

  Future<DesktopMultiWindowBackendInfo> _initializeWithRetry() async {
    try {
      final first = await initialize();
      if (first.isReady) return first;
      await delay(retryDelay);
      return initialize();
    } catch (error) {
      if (error is! MissingPluginException &&
          error is! DesktopWindowBackendUnavailable) {
        rethrow;
      }
      await delay(retryDelay);
      return initialize();
    }
  }

  bool consumeRestartNotice() {
    if (_state != DesktopWindowBackendState.requiresRestart ||
        _restartNoticeConsumed) {
      return false;
    }
    _restartNoticeConsumed = true;
    return true;
  }
}

/// Desktop-only adapter around the retained `desktop_multi_window` fork.
///
/// Main-application features depend on [IndependentWindowCoordinator], never
/// on this adapter or the plugin. That keeps child-engine mechanics and IPC
/// out of business navigation and mobile builds.
class DesktopIndependentWindowBackend {
  DesktopIndependentWindowBackend._();

  static final DesktopIndependentWindowBackend instance =
      DesktopIndependentWindowBackend._();

  DesktopMultiWindowBackendInfo? _backendInfo;
  String? _buildNumber;
  late final DesktopWindowBackendReadiness _readiness =
      DesktopWindowBackendReadiness(initialize: _initialize);

  DesktopMultiWindowBackendInfo? get backendInfo => _backendInfo;
  DesktopWindowBackendState get state => _readiness.state;
  Object? get lastError => _readiness.lastError;
  String? get buildNumber => _buildNumber;
  String? get lastAuxFailureStage =>
      DesktopAuxWindowHost.instance.lastOpenFailureStage;
  String? get lastAuxFailureCode =>
      DesktopAuxWindowHost.instance.lastOpenFailureCode;
  String? get lastMiniAppFailureStage =>
      MiniAppWindowHost.instance.lastOpenFailureStage;
  bool consumeRestartNotice() => _readiness.consumeRestartNotice();

  Future<bool> ensureInitialized() => _readiness.ensureReady();

  Future<DesktopMultiWindowBackendInfo> _initialize() async {
    final existing = _backendInfo;
    if (existing != null && existing.isReady) return existing;

    AppVersion? version;
    try {
      version = await AppVersion.load();
      _buildNumber = version.buildNumber;
    } catch (_) {}
    if (!kReleaseMode) {
      debugPrint(
        '[independent-window] executable=${Platform.resolvedExecutable} '
        'app=${version?.version ?? 'unknown'} '
        'build=${version?.buildNumber ?? 'unknown'} backend=probing',
      );
    }

    // Probe the native owner first. Registering Dart-side peer handlers is not
    // evidence that the main engine has a createWindow implementation.
    final info = await WindowController.getBackendInfo();
    if (!info.isReady) throw DesktopWindowBackendUnavailable(info);
    await Future.wait<void>([
      DesktopAuxWindowHost.instance.ensureInitialized(),
      MiniAppWindowHost.instance.ensureInitialized(),
    ]);
    _backendInfo = info;
    if (!kReleaseMode) {
      debugPrint(
        '[independent-window] executable=${Platform.resolvedExecutable} '
        'app=${version?.version ?? 'unknown'} '
        'build=${version?.buildNumber ?? 'unknown'} '
        'backend=${info.platform} protocol=${info.protocolVersion} ready=true',
      );
    }
    return info;
  }

  Future<bool> openMedia(
    BuildContext context,
    DesktopMediaOpenRequest request, {
    required IndependentSurfaceOwner owner,
  }) => DesktopAuxWindowHost.instance.openMedia(context, request, owner: owner);

  Future<bool> openStories(
    BuildContext context, {
    required int chatId,
    required List<int> storyIds,
    required IndependentSurfaceOwner owner,
  }) => DesktopAuxWindowHost.instance.openStories(
    context,
    chatId: chatId,
    storyIds: storyIds,
    owner: owner,
  );

  Future<bool> openMiniApp(
    BuildContext context,
    MiniAppLaunchArgs request, {
    required IndependentSurfaceOwner owner,
  }) => MiniAppWindowHost.instance.open(context, request, owner: owner);

  Future<bool> syncCall(
    BuildContext context,
    CallWindowSnapshot snapshot, {
    required IndependentSurfaceOwner owner,
    required Future<Object?> Function(String command) onCommand,
  }) => DesktopAuxWindowHost.instance.showCall(
    context,
    snapshot,
    owner: owner,
    onCommand: onCommand,
  );

  Future<void> closeCall({int? throughGeneration}) => DesktopAuxWindowHost
      .instance
      .closeCallWindow(throughGeneration: throughGeneration);

  Future<bool> reopenCall(BuildContext context) =>
      DesktopAuxWindowHost.instance.reopenCallWindow(context);

  Future<void> trimHiddenWindows() =>
      DesktopAuxWindowHost.instance.trimHiddenWindows();

  void invalidateOwner(int generation) {
    DesktopAuxWindowHost.instance.invalidateOwner(generation);
    MiniAppWindowHost.instance.invalidateOwner(generation);
  }

  void beginShutdown() {
    DesktopAuxWindowHost.instance.beginShutdown();
    MiniAppWindowHost.instance.beginShutdown();
  }

  Future<void> closeAll() => Future.wait<void>([
    DesktopAuxWindowHost.instance.closeAll(),
    MiniAppWindowHost.instance.closeAll(),
  ]).then<void>((_) {});

  Future<void> updateGlassAppearance(
    int tint, {
    String performanceMode = 'auto',
  }) async {
    await Future.wait([
      DesktopAuxWindowHost.instance.updateGlassAppearance(
        tint,
        performanceMode: performanceMode,
      ),
      MiniAppWindowHost.instance.updateGlassAppearance(
        tint,
        performanceMode: performanceMode,
      ),
    ]);
  }

  Map<String, Object> get metrics {
    final host = DesktopAuxWindowHost.instance;
    return <String, Object>{
      'mini_app_windows': MiniAppWindowHost.instance.activeWindowCount,
      'desktop_aux_windows': host.activeWindowCount,
      'desktop_aux_media_windows': host.activeMediaWindowCount,
      'desktop_aux_call_windows': host.activeCallWindowCount,
      'desktop_aux_visible_windows': host.visibleWindowCount,
      'desktop_aux_hidden_windows': host.hiddenWindowCount,
      'desktop_aux_created': host.createdWindowCount,
      'desktop_aux_reused': host.reusedWindowCount,
      'desktop_aux_media_replaced': host.replacedMediaSessionCount,
      'desktop_aux_startup_timeouts': host.startupTimeoutCount,
      'desktop_aux_open_failures': host.openFailureCount,
      'desktop_aux_call_ready_failures': host.failuresAt('call.waitReady'),
      'desktop_aux_call_content_failures': host.failuresAt(
        'call.waitContentReady',
      ),
      'desktop_aux_call_channel_failures':
          host.failuresAt('call.sendSnapshot') +
          host.failuresAt('call.sendExisting'),
      'desktop_aux_call_show_failures': host.failuresAt('call.show'),
      'desktop_aux_stale_results': host.staleResultCount,
      'desktop_aux_media_controllers': host.activeMediaControllerCount,
      'desktop_aux_media_controllers_peak': host.peakMediaControllerCount,
      'desktop_aux_release_timeouts': host.releaseTimeoutCount,
      'desktop_aux_forced_drains': host.forcedDrainCount,
      'desktop_aux_last_release_ms': host.lastReleaseMilliseconds,
      'desktop_aux_peak_release_ms': host.peakReleaseMilliseconds,
      'desktop_aux_media_live_players':
          host.mediaResourceSnapshot?.players ?? 0,
      'desktop_aux_media_disposing_players':
          host.mediaResourceSnapshot?.disposingPlayers ?? 0,
      'desktop_aux_media_quarantine_players':
          host.mediaResourceSnapshot?.quarantinedPlayers ?? 0,
      'desktop_aux_media_textures': host.mediaResourceSnapshot?.textures ?? 0,
      'desktop_aux_media_image_cache_bytes':
          host.mediaResourceSnapshot?.imageCacheBytes ?? 0,
      'desktop_aux_media_pending_releases':
          host.mediaResourceSnapshot?.pendingReleases ?? 0,
      'desktop_aux_media_streams': host.mediaStreamCount,
      'desktop_aux_call_projections':
          host.callResourceSnapshot?.callProjections ?? 0,
    };
  }
}

class DesktopWindowBackendUnavailable implements Exception {
  const DesktopWindowBackendUnavailable(this.info);

  final DesktopMultiWindowBackendInfo info;

  @override
  String toString() =>
      'DesktopWindowBackendUnavailable('
      'platform=${info.platform}, protocol=${info.protocolVersion}, '
      'mainWindowAttached=${info.mainWindowAttached}, '
      'supportsCreateWindow=${info.supportsCreateWindow}, '
      'supportsChildEngines=${info.supportsChildEngines})';
}
