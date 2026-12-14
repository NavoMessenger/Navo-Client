import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../components/toast.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../desktop_aux/desktop_independent_window_backend.dart';
import '../l10n/app_localizations.dart';
import '../miniapp/mini_app_page.dart';
import '../platform/system_picture_in_picture.dart';
import '../tdlib/td_client.dart';
import 'independent_surface_owner.dart';

enum IndependentSurfaceKind { media, stories, call, miniApp }

enum PictureInPictureOwner { video, videoCall }

enum IndependentWindowFailureStage {
  duplicateInstance,
  backendUnavailable,
  createWindow,
  waitReady,
  sendContent,
  waitContentReady,
  staleAccount,
  cancelled,
}

/// Account ownership alone cannot validate a delayed call-window result: a
/// call can end or be replaced while its account remains active.
class CallWindowRequestLifetime {
  int? _active;
  int _closedThrough = -1;
  bool get hasActiveCall => _active != null;

  void update(CallWindowSnapshot snapshot) {
    if (const {
      'ending',
      'leaving',
      'ended',
      'failed',
      'idle',
    }.contains(snapshot.phase)) {
      close(throughGeneration: snapshot.generation);
    } else if (snapshot.generation > _closedThrough &&
        (_active == null || snapshot.generation >= _active!)) {
      _active = snapshot.generation;
    }
  }

  bool isCurrent(int generation) =>
      generation > _closedThrough && generation == _active;

  void close({int? throughGeneration}) {
    final through = throughGeneration ?? _active;
    if (through == null) return;
    if (through > _closedThrough) _closedThrough = through;
    if (_active != null && _active! <= through) _active = null;
  }
}

@immutable
class IndependentWindowOpenResult {
  const IndependentWindowOpenResult({
    required this.kind,
    required this.opened,
    this.failureStage,
  });

  final IndependentSurfaceKind kind;
  final bool opened;
  final IndependentWindowFailureStage? failureStage;
}

/// Bounded recovery for child-engine creation and readiness failures.
/// Exposed only so the retry contract can be verified without a native shell.
@visibleForTesting
class IndependentWindowOpenRetrier {
  IndependentWindowOpenRetrier({
    this.retryDelay = const Duration(milliseconds: 150),
    Future<void> Function(Duration)? delay,
  }) : delay = delay ?? Future<void>.delayed;

  final Duration retryDelay;
  final Future<void> Function(Duration) delay;

  Future<bool> run({
    required Future<bool> Function() operation,
    required bool Function() isCurrent,
    IndependentSurfaceKind? kind,
    bool Function()? shouldRetry,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0 && !isCurrent()) return false;
      var opened = false;
      try {
        opened = await operation();
      } catch (_) {}
      if (!isCurrent()) return false;
      if (opened) return true;
      // A failed Mini App launch may already have closed its TDLib
      // session. Replaying that signed URL can reopen a dismissed window.
      if (kind == IndependentSurfaceKind.miniApp) return false;
      if (shouldRetry != null && !shouldRetry()) return false;
      if (attempt == 0) await delay(retryDelay);
    }
    return false;
  }
}

sealed class IndependentSurfaceRequest {
  const IndependentSurfaceRequest({required this.accountSlot});

  final int accountSlot;
}

final class MediaSurfaceRequest extends IndependentSurfaceRequest {
  const MediaSurfaceRequest({
    required super.accountSlot,
    required this.payload,
  });

  final DesktopMediaOpenRequest payload;
}

final class StorySurfaceRequest extends IndependentSurfaceRequest {
  const StorySurfaceRequest({
    required super.accountSlot,
    required this.chatId,
    required this.storyIds,
  });

  final int chatId;
  final List<int> storyIds;
}

final class CallSurfaceSnapshot extends IndependentSurfaceRequest {
  const CallSurfaceSnapshot({
    required super.accountSlot,
    required this.snapshot,
    required this.onCommand,
  });

  final CallWindowSnapshot snapshot;
  final Future<Object?> Function(String command) onCommand;
}

final class MiniAppSurfaceRequest extends IndependentSurfaceRequest {
  const MiniAppSurfaceRequest({
    required super.accountSlot,
    required this.launch,
  });

  final MiniAppLaunchArgs launch;
}

@visibleForTesting
String? independentWindowAutomaticFailureSignature(
  IndependentSurfaceRequest request, {
  required int ownerGeneration,
}) => switch (request) {
  CallSurfaceSnapshot() =>
    'call:${request.accountSlot}:$ownerGeneration:${request.snapshot.generation}',
  _ => null,
};

@visibleForTesting
SnackBar independentWindowFailureSnackBar({
  required String message,
  required String retryLabel,
  required VoidCallback onRetry,
}) => SnackBar(
  content: Text(message),
  behavior: SnackBarBehavior.floating,
  // Keep the product timeout explicit if Flutter's default changes.
  // ignore: avoid_redundant_argument_values
  duration: const Duration(seconds: 4),
  // Explicitly override Flutter's action => persistent default.
  // ignore: avoid_redundant_argument_values
  persist: false,
  action: SnackBarAction(label: retryLabel, onPressed: onRetry),
);

/// The only main-isolate entry point for independent presentation surfaces.
///
/// Desktop delegates to the multi-engine implementation. Mobile page layout
/// remains owned by go_router and the existing render hosts, while system PiP
/// is serialized here so a video call can preempt ordinary video playback.
class IndependentWindowCoordinator extends ChangeNotifier {
  IndependentWindowCoordinator._() {
    SystemPictureInPicture.active.addListener(_syncPictureInPictureLifecycle);
  }

  static final IndependentWindowCoordinator instance =
      IndependentWindowCoordinator._();

  Future<void> _accountTransition = Future<void>.value();
  bool _shuttingDown = false;
  bool _mobileCallOverlayCompact = false;
  int _generation = 0;
  int? _accountSlot;
  int? _clientId;
  PictureInPictureOwner? _pictureInPictureOwner;
  final Set<VoidCallback> _closeMobileSurfaces = <VoidCallback>{};
  IndependentWindowOpenResult? _lastOpenResult;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _failurePrompt;
  String? _latchedAutomaticFailureSignature;
  final _callRequests = CallWindowRequestLifetime();
  String? _failurePromptKey;

  bool get isDesktopBackend =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  int get generation => _generation;
  int? get accountSlot => _accountSlot;
  int? get clientId => _clientId;
  PictureInPictureOwner? get pictureInPictureOwner => _pictureInPictureOwner;
  bool get mobileCallOverlayCompact => _mobileCallOverlayCompact;
  IndependentWindowOpenResult? get lastOpenResult => _lastOpenResult;
  DesktopWindowBackendState get desktopBackendState =>
      DesktopIndependentWindowBackend.instance.state;

  void _syncPictureInPictureLifecycle() {
    if (SystemPictureInPicture.active.value || _pictureInPictureOwner == null) {
      return;
    }
    _pictureInPictureOwner = null;
    notifyListeners();
  }

  Map<String, Object> get desktopMetrics =>
      DesktopIndependentWindowBackend.instance.metrics;

  void attachMobileSurfaceCloser(VoidCallback closer) {
    _closeMobileSurfaces.add(closer);
  }

  void detachMobileSurfaceCloser(VoidCallback closer) {
    _closeMobileSurfaces.remove(closer);
  }

  Future<void> updateGlassAppearance(
    int tint, {
    String performanceMode = 'auto',
  }) {
    if (!isDesktopBackend || _shuttingDown) return Future<void>.value();
    return DesktopIndependentWindowBackend.instance.updateGlassAppearance(
      tint,
      performanceMode: performanceMode,
    );
  }

  Future<bool> ensureInitialized() async {
    if (!isDesktopBackend || _shuttingDown) return false;
    final backend = DesktopIndependentWindowBackend.instance;
    final ready = await backend.ensureInitialized();
    if (!ready && kDebugMode) {
      debugPrint(
        '[independent-window] initialization failed: '
        '${backend.lastError}',
      );
    }
    return ready;
  }

  bool _accept(IndependentSurfaceRequest request) {
    if (_shuttingDown) return false;
    final slot = _accountSlot;
    if (slot != null && slot != request.accountSlot) return false;
    if (slot == null) {
      _accountSlot = request.accountSlot;
      _clientId = TdClient.shared.clientId(request.accountSlot);
    }
    return true;
  }

  IndependentSurfaceOwner? _captureOwner(
    IndependentSurfaceRequest request,
    int generation,
  ) {
    if (generation != _generation || !_accept(request)) return null;
    final slot = _accountSlot;
    final clientId =
        _clientId ?? (slot == null ? null : TdClient.shared.clientId(slot));
    if (slot == null ||
        clientId == null ||
        slot != request.accountSlot ||
        TdClient.shared.activeSlot != slot ||
        TdClient.shared.clientId(slot) != clientId) {
      return null;
    }
    _clientId = clientId;
    return IndependentSurfaceOwner(
      accountSlot: slot,
      clientId: clientId,
      generation: generation,
    );
  }

  bool _isCurrentOwner(IndependentSurfaceOwner owner) =>
      !_shuttingDown &&
      owner.generation == _generation &&
      owner.accountSlot == _accountSlot &&
      owner.clientId == _clientId &&
      TdClient.shared.activeSlot == owner.accountSlot &&
      TdClient.shared.clientId(owner.accountSlot) == owner.clientId;

  Future<bool> openMedia(BuildContext context, MediaSurfaceRequest request) =>
      _openDesktopSurface(
        context: context,
        request: request,
        failureKey: AppStringKeys.mediaWindowOpenFailed,
        operation: (owner) => DesktopIndependentWindowBackend.instance
            .openMedia(context, request.payload, owner: owner),
      );

  Future<bool> openStories(BuildContext context, StorySurfaceRequest request) =>
      _openDesktopSurface(
        context: context,
        request: request,
        failureKey: AppStringKeys.mediaWindowOpenFailed,
        operation: (owner) =>
            DesktopIndependentWindowBackend.instance.openStories(
              context,
              chatId: request.chatId,
              storyIds: request.storyIds,
              owner: owner,
            ),
      );

  Future<bool> openMiniApp(
    BuildContext context,
    MiniAppSurfaceRequest request,
  ) => _openDesktopSurface(
    context: context,
    request: request,
    failureKey: AppStringKeys.miniAppOpenFailed,
    operation: (owner) => DesktopIndependentWindowBackend.instance.openMiniApp(
      context,
      request.launch,
      owner: owner,
    ),
  );

  Future<bool> syncCall(BuildContext context, CallSurfaceSnapshot request) {
    _callRequests.update(request.snapshot);
    return _openDesktopSurface(
      context: context,
      request: request,
      failureKey: AppStringKeys.callWindowOpenFailed,
      operation: (owner) => DesktopIndependentWindowBackend.instance.syncCall(
        context,
        request.snapshot,
        owner: owner,
        onCommand: request.onCommand,
      ),
    );
  }

  bool _requestIsCurrent(IndependentSurfaceRequest request) =>
      request is! CallSurfaceSnapshot ||
      _callRequests.isCurrent(request.snapshot.generation);

  Future<bool> _openDesktopSurface({
    required BuildContext context,
    required IndependentSurfaceRequest request,
    required String failureKey,
    required Future<bool> Function(IndependentSurfaceOwner owner) operation,
    bool explicitRetry = false,
  }) async {
    final kind = _kindOf(request);
    if (!_requestIsCurrent(request)) return false;
    final failureSignature = _automaticFailureSignature(request);
    if (!explicitRetry &&
        failureSignature != null &&
        failureSignature == _latchedAutomaticFailureSignature) {
      return false;
    }
    if (!_accept(request) || !isDesktopBackend) {
      if (isDesktopBackend) {
        _recordOpenResult(kind, IndependentWindowFailureStage.staleAccount);
      }
      return false;
    }
    final requestGeneration = _generation;
    await _accountTransition;
    if (!_requestIsCurrent(request)) return false;
    var owner = _captureOwner(request, requestGeneration);
    if (owner == null) {
      _recordOpenResult(kind, IndependentWindowFailureStage.staleAccount);
      return false;
    }
    void retry() {
      if (!context.mounted) return;
      _clearAutomaticFailure(failureSignature);
      unawaited(
        _openDesktopSurface(
          context: context,
          request: request,
          failureKey: failureKey,
          operation: operation,
          explicitRetry: true,
        ),
      );
    }

    try {
      final ready = await ensureInitialized();
      owner = _captureOwner(request, requestGeneration);
      if (!_requestIsCurrent(request)) return false;
      if (!context.mounted || owner == null) {
        _recordOpenResult(kind, IndependentWindowFailureStage.staleAccount);
        return false;
      }
      if (!ready) {
        _recordOpenResult(
          kind,
          IndependentWindowFailureStage.backendUnavailable,
        );
        if (DesktopIndependentWindowBackend.instance.consumeRestartNotice()) {
          showToast(context, AppStringKeys.desktopWindowRestartRequired);
        } else {
          _showRetryFailure(context, failureKey, onRetry: retry);
        }
        _latchAutomaticFailure(failureSignature);
        return false;
      }

      final opened = await IndependentWindowOpenRetrier().run(
        kind: kind,
        operation: () => operation(owner!),
        isCurrent: () =>
            context.mounted &&
            _isCurrentOwner(owner!) &&
            _requestIsCurrent(request),
        shouldRetry: () {
          final failure = DesktopIndependentWindowBackend.instance;
          final code = failure.lastAuxFailureCode;
          final stage = failure.lastAuxFailureStage;
          return code != 'missing_plugin' &&
              code != 'invalid_arguments' &&
              code != 'not_main_window' &&
              code != 'child_callback_missing' &&
              !(stage?.contains('staleAccount') ?? false);
        },
      );
      if (!_requestIsCurrent(request)) {
        _recordOpenResult(kind, IndependentWindowFailureStage.cancelled);
        return false;
      }
      if (!context.mounted || !_isCurrentOwner(owner)) {
        _recordOpenResult(kind, IndependentWindowFailureStage.staleAccount);
        return false;
      }
      if (opened) {
        _clearAutomaticFailure(failureSignature);
        _dismissFailurePrompt();
        _lastOpenResult = IndependentWindowOpenResult(kind: kind, opened: true);
        notifyListeners();
        return true;
      }
      final stage = _mapFailureStage(kind);
      _recordOpenResult(kind, stage);
      _latchAutomaticFailure(failureSignature);
      if (context.mounted &&
          _requestIsCurrent(request) &&
          _isCurrentOwner(owner)) {
        _showRetryFailure(context, failureKey, onRetry: retry);
      }
      return false;
    } catch (error) {
      if (!_requestIsCurrent(request)) {
        _recordOpenResult(kind, IndependentWindowFailureStage.cancelled);
        return false;
      }
      if (!context.mounted || owner == null || !_isCurrentOwner(owner)) {
        _recordOpenResult(kind, IndependentWindowFailureStage.staleAccount);
        return false;
      }
      debugPrint(
        '[independent-window] uncaught open error '
        'type=${error.runtimeType}',
      );
      _recordOpenResult(kind, IndependentWindowFailureStage.createWindow);
      _latchAutomaticFailure(failureSignature);
      if (context.mounted &&
          _requestIsCurrent(request) &&
          _isCurrentOwner(owner)) {
        _showRetryFailure(context, failureKey, onRetry: retry);
      }
      return false;
    }
  }

  IndependentSurfaceKind _kindOf(IndependentSurfaceRequest request) =>
      switch (request) {
        MediaSurfaceRequest() => IndependentSurfaceKind.media,
        StorySurfaceRequest() => IndependentSurfaceKind.stories,
        CallSurfaceSnapshot() => IndependentSurfaceKind.call,
        MiniAppSurfaceRequest() => IndependentSurfaceKind.miniApp,
      };

  IndependentWindowFailureStage _mapFailureStage(IndependentSurfaceKind kind) {
    final backend = DesktopIndependentWindowBackend.instance;
    final raw = kind == IndependentSurfaceKind.miniApp
        ? backend.lastMiniAppFailureStage
        : backend.lastAuxFailureStage;
    if (raw?.contains('staleAccount') ?? false) {
      return IndependentWindowFailureStage.staleAccount;
    }
    if (raw?.contains('waitContentReady') ?? false) {
      return IndependentWindowFailureStage.waitContentReady;
    }
    if (raw?.contains('waitReady') ?? false) {
      return IndependentWindowFailureStage.waitReady;
    }
    if ((raw?.contains('send') ?? false) ||
        (raw?.contains('replace') ?? false)) {
      return IndependentWindowFailureStage.sendContent;
    }
    return IndependentWindowFailureStage.createWindow;
  }

  void _recordOpenResult(
    IndependentSurfaceKind kind,
    IndependentWindowFailureStage stage,
  ) {
    _lastOpenResult = IndependentWindowOpenResult(
      kind: kind,
      opened: false,
      failureStage: stage,
    );
    final backend = DesktopIndependentWindowBackend.instance;
    if (kDebugMode) {
      debugPrint(
        '[independent-window] open failed '
        'platform=${defaultTargetPlatform.name} '
        'build=${backend.buildNumber ?? 'unknown'} stage=${stage.name} '
        'code=${backend.lastAuxFailureCode ?? 'unknown'}',
      );
    }
    notifyListeners();
  }

  void _showRetryFailure(
    BuildContext context,
    String failureKey, {
    required VoidCallback onRetry,
  }) {
    try {
      _dismissFailurePrompt();
      _failurePromptKey = failureKey;
      final controller = ScaffoldMessenger.of(context).showSnackBar(
        independentWindowFailureSnackBar(
          message: AppStrings.t(failureKey),
          retryLabel: AppStrings.t(AppStringKeys.videoPlayerRetry),
          onRetry: () {
            _dismissFailurePrompt();
            onRetry();
          },
        ),
      );
      _failurePrompt = controller;
      unawaited(
        controller.closed.whenComplete(() {
          if (identical(_failurePrompt, controller)) {
            _failurePrompt = null;
            _failurePromptKey = null;
          }
        }),
      );
    } catch (_) {
      _failurePrompt = null;
      _failurePromptKey = null;
    }
  }

  String? _automaticFailureSignature(IndependentSurfaceRequest request) =>
      independentWindowAutomaticFailureSignature(
        request,
        ownerGeneration: _generation,
      );

  void _latchAutomaticFailure(String? signature) {
    if (signature != null) _latchedAutomaticFailureSignature = signature;
  }

  void _clearAutomaticFailure(String? signature) {
    if (signature == null || _latchedAutomaticFailureSignature == signature) {
      _latchedAutomaticFailureSignature = null;
    }
  }

  void _dismissFailurePrompt() {
    final prompt = _failurePrompt;
    _failurePrompt = null;
    _failurePromptKey = null;
    prompt?.close();
  }

  Future<void> closeCall({int? throughGeneration}) {
    _callRequests.close(throughGeneration: throughGeneration);
    if (!_callRequests.hasActiveCall &&
        _failurePromptKey == AppStringKeys.callWindowOpenFailed) {
      _dismissFailurePrompt();
    }
    if (!isDesktopBackend) return Future<void>.value();
    return DesktopIndependentWindowBackend.instance.closeCall(
      throughGeneration: throughGeneration,
    );
  }

  Future<bool> reopenCall(BuildContext context) {
    if (!isDesktopBackend) return Future<bool>.value(false);
    return DesktopIndependentWindowBackend.instance.reopenCall(context);
  }

  Future<bool> isSystemPictureInPictureSupported() =>
      SystemPictureInPicture.isSupported();

  Future<bool> enterVideoPictureInPicture({
    required String id,
    required Uri uri,
    required Duration position,
    required double speed,
    required bool muted,
    double? aspectRatio,
    Future<void> Function()? onStop,
    Future<void> Function()? onRestore,
  }) async {
    if (_pictureInPictureOwner == PictureInPictureOwner.videoCall) return false;
    final started = await SystemPictureInPicture.start(
      id: id,
      uri: uri,
      position: position,
      speed: speed,
      muted: muted,
      aspectRatio: aspectRatio,
      onStop: onStop,
      onRestore: onRestore,
    );
    if (started) {
      _pictureInPictureOwner = PictureInPictureOwner.video;
      notifyListeners();
    }
    return started;
  }

  Future<bool> enterCallPictureInPicture({required double aspectRatio}) async {
    await stopPictureInPicture();
    final started = await SystemPictureInPicture.enterCall(
      aspectRatio: aspectRatio,
    );
    if (started) {
      _pictureInPictureOwner = PictureInPictureOwner.videoCall;
      _mobileCallOverlayCompact = false;
      notifyListeners();
      return true;
    }
    // The call surface remains in the current Flutter engine when native PiP
    // is unavailable. Compacting it here provides one consistent fallback
    // instead of making individual call screens own competing overlay state.
    _mobileCallOverlayCompact = true;
    notifyListeners();
    return false;
  }

  void expandMobileCallOverlay() {
    if (!_mobileCallOverlayCompact) return;
    _mobileCallOverlayCompact = false;
    notifyListeners();
  }

  void clearMobileCallOverlay() {
    if (!_mobileCallOverlayCompact &&
        _pictureInPictureOwner != PictureInPictureOwner.videoCall) {
      return;
    }
    _mobileCallOverlayCompact = false;
    final wasSystemCallPiP =
        _pictureInPictureOwner == PictureInPictureOwner.videoCall;
    if (wasSystemCallPiP) {
      _pictureInPictureOwner = null;
    }
    notifyListeners();
    if (wasSystemCallPiP) unawaited(SystemPictureInPicture.stop());
  }

  bool get systemPictureInPictureActive => SystemPictureInPicture.active.value;

  void syncMobileCall({required bool active, required bool hasVideo}) {
    if (!active) {
      clearMobileCallOverlay();
      return;
    }
    if (!hasVideo || _pictureInPictureOwner != PictureInPictureOwner.video) {
      return;
    }
    if (SystemPictureInPicture.usesActivitySurface &&
        SystemPictureInPicture.active.value) {
      // Android PiP is the current Activity. Switch its minimal Flutter
      // surface to the higher-priority call without creating another owner.
      _pictureInPictureOwner = PictureInPictureOwner.videoCall;
      notifyListeners();
      return;
    }
    unawaited(stopPictureInPicture());
  }

  Future<bool> prepareVideoPictureInPicture({
    required String id,
    required Uri uri,
    required Duration position,
    required double speed,
    required bool muted,
    double? aspectRatio,
    Future<void> Function()? onStop,
    Future<void> Function()? onRestore,
  }) => SystemPictureInPicture.prepare(
    id: id,
    uri: uri,
    position: position,
    speed: speed,
    muted: muted,
    aspectRatio: aspectRatio,
    onStop: onStop,
    onRestore: onRestore,
  );

  Future<bool> startPreparedVideoPictureInPicture({
    required String id,
    required Duration position,
    required double speed,
    required bool muted,
    double? aspectRatio,
  }) async {
    if (_pictureInPictureOwner == PictureInPictureOwner.videoCall) return false;
    final started = await SystemPictureInPicture.startPrepared(
      id: id,
      position: position,
      speed: speed,
      muted: muted,
      aspectRatio: aspectRatio,
    );
    if (started) {
      _pictureInPictureOwner = PictureInPictureOwner.video;
      notifyListeners();
    }
    return started;
  }

  Future<void> updatePreparedVideoPictureInPicture({
    required String id,
    required Duration position,
    required double speed,
    required bool muted,
    required bool playing,
  }) => SystemPictureInPicture.updatePrepared(
    id: id,
    position: position,
    speed: speed,
    muted: muted,
    playing: playing,
  );

  Future<void> cancelPreparedVideoPictureInPicture(String id) =>
      SystemPictureInPicture.cancelPrepared(id);

  Future<void> stopPictureInPicture() async {
    await SystemPictureInPicture.stop();
    if (_pictureInPictureOwner != null) {
      _pictureInPictureOwner = null;
      notifyListeners();
    }
  }

  Future<void> trimHiddenWindows() {
    if (!isDesktopBackend) return Future<void>.value();
    return DesktopIndependentWindowBackend.instance.trimHiddenWindows();
  }

  void onAccountChanged({
    required int previousAccountSlot,
    required int accountSlot,
    required int? clientId,
  }) {
    if (_accountSlot == accountSlot &&
        _clientId == clientId &&
        previousAccountSlot == accountSlot &&
        !_shuttingDown) {
      return;
    }
    final accountActuallyChanged =
        previousAccountSlot != accountSlot ||
        (_accountSlot != null && _accountSlot != accountSlot) ||
        (_clientId != null && _clientId != clientId);
    _generation++;
    _accountSlot = accountSlot;
    _clientId = clientId;
    _lastOpenResult = null;
    _latchedAutomaticFailureSignature = null;
    _dismissFailurePrompt();
    if (isDesktopBackend) {
      DesktopIndependentWindowBackend.instance.invalidateOwner(_generation);
    }
    if (accountActuallyChanged) {
      final previousTransition = _accountTransition;
      _accountTransition = previousTransition
          .catchError((_) {})
          .then((_) => _closeSurfaces())
          .catchError((Object error) {
            if (kDebugMode) {
              debugPrint('[independent-window] account cleanup failed: $error');
            }
          });
    }
    notifyListeners();
  }

  void beginShutdown() {
    if (_shuttingDown) return;
    _shuttingDown = true;
    _generation++;
    _latchedAutomaticFailureSignature = null;
    _dismissFailurePrompt();
    if (isDesktopBackend) {
      DesktopIndependentWindowBackend.instance.beginShutdown();
    }
  }

  Future<void> closeAll({bool clearAccount = true}) async {
    _callRequests.close();
    _generation++;
    _latchedAutomaticFailureSignature = null;
    _dismissFailurePrompt();
    await _closeSurfaces();
    if (clearAccount) {
      _accountSlot = null;
      _clientId = null;
    }
  }

  Future<void> _closeSurfaces() async {
    _mobileCallOverlayCompact = false;
    for (final closer in _closeMobileSurfaces.toList(growable: false)) {
      try {
        closer();
      } catch (_) {}
    }
    final tasks = <Future<void>>[stopPictureInPicture()];
    if (isDesktopBackend) {
      tasks.add(DesktopIndependentWindowBackend.instance.closeAll());
    }
    await Future.wait<void>(tasks);
  }
}
