//
//  app_shutdown.dart
//
//  Orderly process teardown shared by every quit path: tray Quit, Cmd+Q /
//  FlutterEngineTerminationHandler (`onExitRequested`), and mobile detach.
//  Stops MDK/fvp video players (avoids VideoToolbox vs atexit races), call
//  media (ntgcalls), discards any active call, then closes TDLib before the
//  native process exits — avoids tdjson/ntgcalls/mdk mutex aborts during atexit.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;

import '../call/call_manager.dart';
import '../broadcast/broadcast_runtime.dart';
import '../call/call_device_policy.dart';
import '../chat/music_player_controller.dart';
import '../chat/tgs_decode_pool.dart';
import '../media/media_session_coordinator.dart';
import '../notifications/notification_work_lease.dart';
import '../notifications/tdlib_runtime_ownership.dart';
import '../tdlib/td_client.dart';
import '../settings/download_coordinator.dart';
import '../theme/td_background_preview.dart';
import 'independent_window_coordinator.dart';
import 'performance_watchdog.dart';
import 'resource_registry.dart';
import '../call/group/group_call_manager.dart';

class AppShutdown {
  AppShutdown._();
  static final AppShutdown shared = AppShutdown._();

  static const _callMedia = MethodChannel('navo/call_media');

  CallManager? _calls;
  Future<void>? _inFlight;
  bool _done = false;

  void attachCallManager(CallManager manager) {
    _calls = manager;
  }

  void detachCallManager(CallManager manager) {
    if (identical(_calls, manager)) _calls = null;
  }

  /// Idempotent. Safe to await from multiple quit entry points.
  Future<void> prepare() {
    if (_done) return Future.value();
    final current = _inFlight;
    if (current != null) return current;
    late final Future<void> task;
    var succeeded = false;
    task = _run()
        .then((_) {
          succeeded = true;
          _done = true;
        })
        .whenComplete(() {
          if (!succeeded && identical(_inFlight, task)) _inFlight = null;
        });
    _inFlight = task;
    return task;
  }

  Future<void> _run() async {
    // Fail an unwritable local checkpoint before disabling the live runtime.
    await DownloadCoordinator.shared.flushPendingWrites();
    BroadcastRuntime.shared.beginShutdown();
    TdlibRuntimeOwnership.shared.beginShutdown();
    PerformanceWatchdog.shared.stop();
    // TDLib explicitly reports whether delayed/unreceived notification updates
    // are still in flight. Give an orderly quit a bounded chance to drain
    // them before closing tdjson; a timeout is intentionally not reported as
    // successful drain because the next launch/push must reconcile it.
    await NotificationWorkLease.shared.waitForIdle(const Duration(seconds: 5));
    try {
      MusicPlayerController.shared.closeWidget();
    } catch (_) {}
    final registry = ResourceRegistry();
    registry.register<Object?>(
      value: null,
      phase: ResourceShutdownPhase.stopAccepting,
      label: 'resource admission',
      dispose: (_) {
        IndependentWindowCoordinator.instance.beginShutdown();
        MediaSessionCoordinator.shared.beginShutdown();
      },
    );
    registry.register<Object?>(
      value: null,
      phase: ResourceShutdownPhase.miniAppsAndCapture,
      label: 'independent windows and picture-in-picture',
      timeout: null,
      dispose: (_) => IndependentWindowCoordinator.instance.closeAll(),
    );

    registry.register<GroupCallManager>(
      value: GroupCallManager.shared,
      phase: ResourceShutdownPhase.calls,
      label: 'group call manager',
      timeout: null,
      dispose: (manager) => manager.prepareForShutdown(),
    );
    final calls = _calls;
    if (calls != null) {
      registry.register<CallManager>(
        value: calls,
        phase: ResourceShutdownPhase.calls,
        label: 'call manager',
        timeout: null,
        dispose: (manager) => manager.prepareForShutdown(),
      );
    }
    // Belt-and-suspenders: destroy ntgcalls even if CallManager never started.
    if (CallDevicePolicy.current.nativeMedia) {
      registry.register<Object?>(
        value: null,
        phase: ResourceShutdownPhase.calls,
        label: 'native call media',
        timeout: null,
        dispose: (_) => _callMedia.invokeMethod<void>('stop'),
      );
    }

    // Stop every texture producer before MDK/Flutter engine teardown.
    registry.register<MediaSessionCoordinator>(
      value: MediaSessionCoordinator.shared,
      phase: ResourceShutdownPhase.players,
      label: 'media and FVP players',
      timeout: null,
      dispose: (media) async {
        // These operations share one lease intentionally: Future.timeout
        // cannot cancel a controller disposer, so starting global FVP
        // teardown in a second lease could race the still-running player.
        await media.disposeAllManagedControllers();
        await fvp.shutdownAndDrain(terminateWorker: true);
        await TgsDecodePool.shared.shutdown();
        await FreeformGradientCodec.shutdownWorker();
      },
    );
    registry.register<TdClient>(
      value: TdClient.shared,
      phase: ResourceShutdownPhase.tdlib,
      label: 'TDLib clients',
      timeout: null,
      // authorizationStateClosed is the only safe boundary before tdjson's
      // process-global ClientManager/static mutexes may be destroyed.
      dispose: (client) async {
        await client.shutdown(timeout: null);
        // Persist the final intent/state after TDLib stops publishing updates.
        await DownloadCoordinator.shared.flushPendingWrites();
      },
    );
    String? failedLabel;
    await registry.shutdown(
      onError: (label, error, _) {
        failedLabel ??= label;
        debugPrint('[Navo] $label shutdown failed: $error');
      },
    );
    if (failedLabel != null) {
      // Native callers translate this PlatformException into "cancel quit".
      // Do not expose the underlying error (which could contain platform
      // implementation details) and allow a later quit attempt to retry.
      throw StateError('Orderly shutdown incomplete: $failedLabel');
    }
    TdlibRuntimeOwnership.shared.deactivate();
  }
}
