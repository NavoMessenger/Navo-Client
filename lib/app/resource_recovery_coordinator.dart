import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../chat/animated_sticker_view.dart';
import '../chat/inline_emoji_paragraph.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/connection_status.dart';
import '../tdlib/td_client.dart';
import 'background_resource_cooldown.dart';
import 'macos_render_target_retirement.dart';
import 'memory_budget_controller.dart';
import 'performance_watchdog.dart';
import 'visual_activity.dart';
import 'visual_resource_admission.dart';

enum ResourceRecoveryPhase { active, background, recovering }

/// Coordinates lifecycle recovery on all native platforms. It deliberately
/// releases only reconstructible visual resources; audio, transfers and
/// message mutations remain alive across a background transition.
class ResourceRecoveryCoordinator with WidgetsBindingObserver {
  ResourceRecoveryCoordinator._();
  static final shared = ResourceRecoveryCoordinator._();

  static const _nativeLifecycle = EventChannel('navo/system_lifecycle');

  StreamSubscription<dynamic>? _nativeSubscription;
  DateTime? _backgroundAt;
  bool _started = false;
  bool _recovering = false;
  bool _resourcesReclaimed = false;
  bool _wakePending = false;
  bool _mainWindowHidden = false;
  bool _mainWindowIsKey = true;
  MacosRenderTargetRetirement? _renderTargetRetirement;
  late final _cooldown = BackgroundResourceCooldown(
    releaseIdleResources: _releaseIdleResources,
    trimColdCaches: () => MemoryBudgetController.shared.trimBackgroundCaches(),
    onError: (error, stack) {
      if (kDebugMode)
        debugPrint(
          '[resource-recovery] background cooldown failed: ${error.runtimeType}',
        );
    },
  );
  // Visual resources must never be recreated while the process is hidden, or
  // while the previous FVP/native-lottie release barrier is still draining.
  // macOS can keep Flutter's retained IndexedStack alive for an entire sleep
  // cycle; without this gate every mounted chat can recreate its media at
  // once when the workspace wakes.
  bool _visualAdmissionOpen = true;
  ResourceRecoveryPhase _phase = ResourceRecoveryPhase.active;
  int _generation = 0;
  final StreamController<void> _recovered = StreamController<void>.broadcast(
    sync: true,
  );

  ResourceRecoveryPhase get phase => _phase;
  int get generation => _generation;
  bool get isRecovering => _recovering;
  bool get visualAdmissionOpen => _visualAdmissionOpen;
  bool get isMainWindowVisibleAndKey => !_mainWindowHidden && _mainWindowIsKey;
  final _previewVisibility = StreamController<bool>.broadcast(sync: true);
  Stream<bool> get onPreviewVisibilityChanged => _previewVisibility.stream;
  bool get isMainWindowVisible => !_mainWindowHidden;
  Stream<void> get onRecovered => _recovered.stream;

  Future<void> _releaseIdleResources() async {
    final generation = _generation;
    await Future.wait<void>([
      SharedVideoAnimationRepository.shared.releaseIdleDecoders(),
      if (_renderTargetRetirement case final retirement?)
        retirement.retireOffscreenWhile(
          () =>
              _generation == generation &&
              _phase == ResourceRecoveryPhase.background &&
              _visualAdmissionOpen,
        ),
    ]);
  }

  void start() {
    if (_started || kIsWeb) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      _renderTargetRetirement = MacosRenderTargetRetirement(
        () => !_mainWindowHidden && _backgroundAt == null,
        watchIdle: true,
      );
      _nativeSubscription = _nativeLifecycle.receiveBroadcastStream().listen((
        event,
      ) {
        if (event == 'willSleep') {
          _previewVisibility.add(false);
          _enterBackground(force: true);
        } else if (event == 'didWake') {
          _previewVisibility.add(!_mainWindowHidden);
          // This is a real system sleep/wake boundary, unlike an ordinary
          // window/app resume, so stale macOS sockets may be rebuilt here.
          if (_mainWindowHidden) {
            unawaited(ConnectionStatus.shared.handleSystemWake());
          } else {
            // Foreground recovery already refreshes the shared network path.
            unawaited(_recover('macos_wake'));
          }
        } else if (event == 'mainWindowHidden') {
          _previewVisibility.add(false);
          _mainWindowHidden = true;
          _mainWindowIsKey = false;
          _enterBackground();
        } else if (event == 'mainWindowShown') {
          _previewVisibility.add(true);
          _mainWindowHidden = false;
          _mainWindowIsKey = true;
          unawaited(_recover('macos_window_shown'));
        } else if (event == 'mainWindowBecameKey') {
          _mainWindowHidden = false;
          _mainWindowIsKey = true;
        } else if (event == 'mainWindowResignedKey') {
          _mainWindowIsKey = false;
        }
      }, onError: (_) {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _enterBackground();
      case AppLifecycleState.resumed:
        unawaited(_recover('lifecycle_resume'));
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        // Inactive also covers permission dialogs and system sheets. Do not
        // release media for that short-lived state.
        break;
    }
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(_recover('memory_pressure', force: true));
  }

  void _enterBackground({bool force = false}) {
    final wasAlreadyBackground = _backgroundAt != null;
    // Quick returns keep everything warm. Longer hidden intervals retire only
    // paused shared decoders and cold caches, keeping mounted frames/timelines.
    if (force) {
      _cooldown.cancel();
    } else {
      _cooldown.hide();
    }
    final preserveWarmVisuals = !force;
    _backgroundAt ??= DateTime.now();
    _phase = ResourceRecoveryPhase.background;
    if (force) {
      _visualAdmissionOpen = false;
      VisualResourceAdmission.shared.setOpen(false);
      MediaSessionCoordinator.shared.setVisualAdmissionOpen(false);
    }
    // Invalidate completions for real suspend/pressure only. Ordinary hiding
    // pauses the shared governor without invalidating static image lookups.
    if (!wasAlreadyBackground) {
      _generation++;
      if (!preserveWarmVisuals) {
        TdClient.shared.advanceRecoveryGeneration();
      }
    }
    // Sampling RSS and media counters is useful in profile mode, but it is
    // not a foreground feature.  Stop the 10s timer while the process is
    // hidden so background history/media work cannot be accompanied by
    // diagnostic wakeups.
    PerformanceWatchdog.shared.stop();
    ConnectionStatus.shared.setAppBackgrounded(true);
    MemoryBudgetController.shared.enterBackground(
      preserveWarmVisuals: preserveWarmVisuals,
    );
    if (force) {
      unawaited(_reclaimResources('system_sleep'));
      return;
    }
    // The cooldown never enters the destructive system-recovery path.
  }

  Future<void> _reclaimResources(
    String reason, {
    bool preserveWarmStaticImages = false,
  }) async {
    if (_resourcesReclaimed || _recovering) return;
    _recovering = true;
    _phase = ResourceRecoveryPhase.recovering;
    _generation++;
    final generation = _generation;
    try {
      if (!preserveWarmStaticImages) {
        TdClient.shared.advanceRecoveryGeneration();
      }
      await MemoryBudgetController.shared.recoverVisualResources(
        preserveWarmStaticImages: preserveWarmStaticImages,
      );
      _resourcesReclaimed = true;
      _phase = ResourceRecoveryPhase.background;
      if (kDebugMode) {
        debugPrint('[resource-recovery] $reason generation=$generation');
      }
    } finally {
      _recovering = false;
      if (_wakePending) {
        _wakePending = false;
        unawaited(_recover('pending_wake'));
      }
    }
  }

  Future<void> _recover(String reason, {bool force = false}) async {
    _cooldown.cancel();
    if (_recovering) {
      if (!force) _wakePending = true;
      return;
    }
    final wasBackground = _backgroundAt != null;
    if (!force && !wasBackground) return;
    if (force) {
      await _reclaimResources(reason);
      if (!wasBackground) {
        MemoryBudgetController.shared.scheduleForegroundBudgetRestore();
        PerformanceWatchdog.shared.start();
        _phase = ResourceRecoveryPhase.active;
        _resourcesReclaimed = false;
        unawaited(_openVisualAdmissionAfterStableFrames());
      }
      return;
    }
    _recovering = true;
    _phase = ResourceRecoveryPhase.recovering;
    _generation++;
    final generation = _generation;
    _backgroundAt = null;
    final shouldRebuildVisualResources =
        _resourcesReclaimed || !_visualAdmissionOpen;
    try {
      // Releasing visual resources after a long background must not itself
      // tear down a healthy TDLib socket. ConnectivityStatus will reroute
      // only when the OS path actually changed; explicit native sleep/wake
      // events remain the sole lifecycle path for forced socket recovery.
      ConnectionStatus.shared.handleAppResumed();
      ConnectionStatus.shared.setAppBackgrounded(false);
      PerformanceWatchdog.shared.resetMemoryBaseline();
      if (kDebugMode) {
        debugPrint('[resource-recovery] $reason generation=$generation');
      }
      MemoryBudgetController.shared.resumeForegroundActivity();
      MemoryBudgetController.shared.scheduleForegroundBudgetRestore();
      PerformanceWatchdog.shared.start();
      _phase = ResourceRecoveryPhase.active;
      _resourcesReclaimed = false;
    } finally {
      _recovering = false;
    }
    // `_openVisualAdmissionAfterStableFrames` deliberately rejects calls
    // while `_recovering` is true. Calling it from inside the try block above
    // therefore kept the gate permanently closed after every normal resume,
    // leaving all reclaimed Lottie/GIF/sticker widgets on an empty fallback.
    if (shouldRebuildVisualResources) {
      await _openVisualAdmissionAfterStableFrames();
    } else {
      // Retained resources need only a fresh foreground frame. Avoid sending
      // them through release/reload hooks after every phone lock or desktop
      // minimize.
      await waitForVisualFrames();
      if (_phase == ResourceRecoveryPhase.active && !_recovering) {
        _recovered.add(null);
      }
    }
  }

  /// Do not broadcast recovery until Flutter has completed a stable layout
  /// after wake.  The individual views re-check their real visibility before
  /// requesting a decoder, so retained but hidden tabs stay dormant.
  Future<void> _openVisualAdmissionAfterStableFrames() async {
    if (_phase != ResourceRecoveryPhase.active) return;
    final admissionGeneration = _generation;
    // Keep decoder admission closed until either native releases drain or a
    // short bounded wait expires.  The latter intentionally favors a static
    // poster over recreating dozens of MDK players on the same wake frame.
    final nativeDrainComplete = await MediaSessionCoordinator.shared
        .waitForNativeReleaseDrain(timeout: const Duration(seconds: 4));
    await waitForVisualFrames(2);
    if (_phase != ResourceRecoveryPhase.active || _recovering) return;
    _visualAdmissionOpen = true;
    VisualResourceAdmission.shared.setOpen(true);
    // If FVP/MDK is still tearing down after a system wake, keep only video
    // admission closed. Native Lottie can safely resume; GIF/WebM stay on
    // their posters instead of creating a second wave of video decoders.
    MediaSessionCoordinator.shared.setVisualAdmissionOpen(nativeDrainComplete);
    if (kDebugMode && !nativeDrainComplete) {
      debugPrint(
        '[resource-recovery] visual decoder admission remains closed; '
        'native release backlog is still draining',
      );
    }
    restoreMountedAnimatedStickerResources();
    restoreMountedInlineEmojiAnimations();
    _recovered.add(null);
    if (!nativeDrainComplete) {
      // A slow MDK destructor must not leave GIF/WebM admission closed for the
      // rest of the process. Reopen it once the real native release barrier
      // drains, but only if this is still the same foreground generation.
      unawaited(_openMediaAdmissionWhenDrained(admissionGeneration));
    }
  }

  Future<void> _openMediaAdmissionWhenDrained(int generation) async {
    final drained = await MediaSessionCoordinator.shared
        .waitForNativeReleaseDrain(timeout: const Duration(seconds: 30));
    if (!drained ||
        generation != _generation ||
        _phase != ResourceRecoveryPhase.active ||
        _recovering ||
        !VisualResourceAdmission.shared.isOpen) {
      return;
    }
    MediaSessionCoordinator.shared.setVisualAdmissionOpen(true);
    // Only still-mounted, visible consumers respond. Hidden chat trees keep
    // their static posters and do not recreate decoders.
    _recovered.add(null);
  }

  void dispose() {
    _renderTargetRetirement?.dispose();
    _renderTargetRetirement = null;
    _cooldown.cancel();
    _nativeSubscription?.cancel();
    _recovered.close();
    WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }
}
