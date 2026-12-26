import '../theme/app_theme.dart';
import 'dart:async';
import 'dart:convert';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../app/app_navigator.dart';
import '../app/independent_surface_owner.dart';

import '../call/call_session_coordinator.dart';
import '../chat/chat_picker_search.dart';
import '../chat/forward_options.dart';
import '../chat/media_save.dart';
import '../platform/download_file_name.dart';
import '../chat/sticker_set_detail_view.dart';
import '../chat/video_player_view.dart' show TdVideoStreamServer;
import '../l10n/app_localizations.dart';
import '../media/video_resume_store.dart';
import '../platform/navo_clipboard.dart';
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'desktop_aux_peer.dart';
import 'desktop_aux_close_transaction.dart';
import 'desktop_aux_window_protocol.dart';

class DesktopAuxWindowHost extends ChangeNotifier {
  DesktopAuxWindowHost._() {
    CallSessionCoordinator.shared.registerInterruption(this, _protectCallAudio);
    CallSessionCoordinator.shared.addListener(() {
      if (!CallSessionCoordinator.shared.occupied) {
        unawaited(
          _media?.peer
              ?.invokeMethod<void>('protectCallAudio', false)
              .catchError((Object _) {}),
        );
      }
    });
  }
  Future<void> _protectCallAudio() async {
    final window = _media;
    if (window?.peer == null) return;
    try {
      await window!.peer!
          .invokeMethod<void>('protectCallAudio', true)
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      if (identical(window, _media) && window!.visible) rethrow;
    }
  }

  static final DesktopAuxWindowHost instance = DesktopAuxWindowHost._();

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  bool _initialized = false;
  Future<void>? _initializing;
  bool _shuttingDown = false;
  int _generation = 0;
  int _ownerGeneration = -1;
  _AuxWindow? _media;
  _AuxWindow? _call;
  DesktopMediaOpenRequest? _mediaRequest;
  int _mediaGeneration = 0;
  int _mediaIndex = 0;
  TdMediaReports? _mediaReports;
  TdStoryExposure? _storyExposure;
  Future<bool>? _mediaOpening;
  Future<void>? _mediaClosing;
  final _mediaOperations = DesktopAuxOperationQueue();
  Future<bool>? _callOpening;
  Future<void>? _callClosing;
  Future<Object?> Function(String command)? _callCommand;
  CallWindowSnapshot? _callSnapshot;
  int _closedCallGeneration = -1;
  int _callCommandInFlight = 0;
  bool _closeCallAfterCommand = false;
  int _createdWindows = 0;
  int _reusedWindows = 0;
  int _replacedMediaSessions = 0;
  int _startupTimeouts = 0;
  final Map<String, int> _openFailuresByStage = {};
  String? _lastOpenFailureStage;
  String? _lastOpenFailureCode;
  int _staleResults = 0;
  int _activeMediaControllers = 0;
  int _peakMediaControllers = 0;
  int _releaseTimeouts = 0;
  int _forcedDrains = 0;
  int _lastReleaseMs = 0;
  int _peakReleaseMs = 0;
  DesktopAuxResourceSnapshot? _mediaResources;
  DesktopAuxResourceSnapshot? _callResources;
  final Map<String, TdVideoStreamServer> _mediaStreams = {};

  int get activeWindowCount => [_media, _call].whereType<_AuxWindow>().length;
  int get activeMediaWindowCount => _media == null ? 0 : 1;
  int get activeCallWindowCount => _call == null ? 0 : 1;
  int get visibleWindowCount => [
    _media,
    _call,
  ].whereType<_AuxWindow>().where((window) => window.visible).length;
  int get hiddenWindowCount => activeWindowCount - visibleWindowCount;
  int get createdWindowCount => _createdWindows;
  int get reusedWindowCount => _reusedWindows;
  int get replacedMediaSessionCount => _replacedMediaSessions;
  int get startupTimeoutCount => _startupTimeouts;
  Map<String, int> get openFailuresByStage =>
      Map<String, int>.unmodifiable(_openFailuresByStage);
  int get openFailureCount =>
      _openFailuresByStage.values.fold(0, (a, b) => a + b);
  String? get lastOpenFailureStage => _lastOpenFailureStage;
  String? get lastOpenFailureCode => _lastOpenFailureCode;
  int failuresAt(String stage) => _openFailuresByStage[stage] ?? 0;
  int get staleResultCount => _staleResults;
  int get activeMediaControllerCount => _activeMediaControllers;
  int get peakMediaControllerCount => _peakMediaControllers;
  int get releaseTimeoutCount => _releaseTimeouts;
  int get forcedDrainCount => _forcedDrains;
  int get mediaStreamCount => _mediaStreams.length;
  int get lastReleaseMilliseconds => _lastReleaseMs;
  int get peakReleaseMilliseconds => _peakReleaseMs;
  DesktopAuxResourceSnapshot? get mediaResourceSnapshot => _mediaResources;
  DesktopAuxResourceSnapshot? get callResourceSnapshot => _callResources;

  int _latestGlassTint = 50;
  String _latestGlassPerformance = 'auto';

  Future<void> updateGlassAppearance(
    int tint, {
    String performanceMode = 'auto',
  }) async {
    _latestGlassTint = tint;
    _latestGlassPerformance = performanceMode;
    await Future.wait([
      for (final window in [_media, _call].whereType<_AuxWindow>())
        if (window.peer != null) _updateWindowGlass(window.peer!, tint),
    ]);
  }

  Future<void> _updateWindowGlass(DesktopAuxPeer peer, int tint) async {
    try {
      await peer.invokeMethod<void>('updateGlassAppearance', {
        'glassTint': tint,
        'glassPerformanceMode': _latestGlassPerformance,
        'brandColor': AppTheme.brand.toARGB32(),
      });
    } catch (_) {
      // Window teardown can race with a presentation-only update.
    }
  }

  Future<void> ensureInitialized() async {
    if (_initialized || !isSupported) return;
    final current = _initializing;
    if (current != null) return current;
    final task = () async {
      const host = WindowMethodChannel(
        kDesktopAuxHostChannel,
        mode: ChannelMode.unidirectional,
      );
      await host.setMethodCallHandler(_handleGlobalCall);
      // ignore: cancel_subscriptions
      onWindowsChanged.listen((_) => unawaited(_reconcile()));
      _initialized = true;
    }();
    _initializing = task;
    try {
      await task;
    } finally {
      if (identical(_initializing, task)) _initializing = null;
    }
  }

  Future<bool> openMedia(
    BuildContext context,
    DesktopMediaOpenRequest request, {
    required IndependentSurfaceOwner owner,
  }) => _mediaOperations.run(() => _openMedia(context, request, owner: owner));

  Future<bool> _openMedia(
    BuildContext context,
    DesktopMediaOpenRequest request, {
    required IndependentSurfaceOwner owner,
  }) async {
    // Closing destroys an engine after its resource barrier. Never reuse it
    // while prepareShutdown is still awaiting native decoder teardown.
    final closing = _mediaClosing;
    if (closing != null) await closing;
    _lastOpenFailureStage = null;
    _lastOpenFailureCode = null;
    if (!isSupported || _shuttingDown || request.items.isEmpty) return false;
    if (_ownerGeneration < 0) _ownerGeneration = owner.generation;
    await ensureInitialized();
    if (!context.mounted) return false;
    final accountSlot = owner.accountSlot;
    final clientId = owner.clientId;
    if (!_isCurrentOwner(owner)) {
      _recordOpenFailure(
        'media.staleAccount',
        StateError('client unavailable'),
      );
      return false;
    }
    final effectiveRequest = await _enrichStickerSetMetadata(
      request,
      clientId: clientId,
    );
    if (!context.mounted ||
        TdClient.shared.activeSlot != accountSlot ||
        TdClient.shared.clientId(accountSlot) != clientId) {
      _recordOpenFailure('media.staleAccount', StateError('account changed'));
      return false;
    }
    final retiring = _mediaClosing;
    if (retiring != null) await retiring;
    if (!context.mounted || !_isCurrentOwner(owner)) return false;
    unawaited(_storyExposure?.close());
    _mediaReports = TdMediaReports(accountSlot: accountSlot);
    _storyExposure = TdStoryExposure(_mediaReports!);
    _mediaIndex = effectiveRequest.startIndex;
    _mediaRequest = effectiveRequest;
    final requestGeneration = ++_mediaGeneration;
    final inFlight = _mediaOpening;
    if (inFlight != null) {
      final opened = await inFlight;
      final current = _media;
      if (opened &&
          current != null &&
          _mediaRequest != null &&
          current.lastMediaGeneration < _mediaGeneration) {
        await _sendMedia(current, _mediaRequest!, _mediaGeneration);
      }
      return opened;
    }
    final existing = _media;
    if (existing != null) {
      _reusedWindows++;
      _replacedMediaSessions++;
      try {
        await _sendMedia(existing, effectiveRequest, requestGeneration);
        if (existing.closeTransaction.requested) return true;
        await WindowController.fromWindowId(existing.windowId).show();
        existing.visible = true;
      } catch (error) {
        if (existing.closeTransaction.requested) return true;
        _recordOpenFailure('media.replace', error);
        try {
          await _drop(existing.windowId, closeNative: true);
        } on WindowChannelException catch (error) {
          // A child already removed by AppKit/Win32 has no engine left to
          // drain. Recreate it rather than failing this user's open request.
          if (error.code != 'WINDOW_CLOSED') rethrow;
        }
        // A stale native child is recoverable: recreate it for this request.
      }
      if (_owns(existing)) {
        notifyListeners();
        _lastOpenFailureStage = null;
        return true;
      }
    }
    if (!context.mounted || !_isCurrentOwner(owner)) return false;
    final task = _createMedia(
      context,
      effectiveRequest,
      requestGeneration,
      owner,
    );
    _mediaOpening = task;
    try {
      return await task;
    } finally {
      if (identical(_mediaOpening, task)) _mediaOpening = null;
    }
  }

  Future<DesktopMediaOpenRequest> _enrichStickerSetMetadata(
    DesktopMediaOpenRequest request, {
    required int clientId,
  }) async {
    if (!request.items.any(
      (item) => item.canOpenStickerSet && item.stickerSetTitle.isEmpty,
    )) {
      return request;
    }
    final items = <DesktopMediaItem>[];
    final cache = <int, ({String title, bool installed})>{};
    for (final item in request.items) {
      final setId = item.stickerSetId ?? 0;
      if (setId == 0 || item.stickerSetTitle.isNotEmpty) {
        items.add(item);
        continue;
      }
      var metadata = cache[setId];
      if (metadata == null) {
        try {
          final set = await TdClient.shared.queryTo({
            '@type': 'getStickerSet',
            'set_id': setId,
          }, clientId);
          metadata = (
            title: set.str('title') ?? '',
            installed: set.boolean('is_installed') ?? false,
          );
          cache[setId] = metadata;
        } catch (_) {}
      }
      items.add(
        metadata == null
            ? item
            : item.copyWith(
                stickerSetTitle: metadata.title,
                stickerSetInstalled: metadata.installed,
              ),
      );
    }
    return DesktopMediaOpenRequest(
      items: items,
      startIndex: request.startIndex,
      title: request.title,
      sourceChatId: request.sourceChatId,
    );
  }

  Future<bool> openStories(
    BuildContext context, {
    required int chatId,
    required List<int> storyIds,
    required IndependentSurfaceOwner owner,
  }) async {
    if (storyIds.isEmpty) return false;
    if (_ownerGeneration < 0) _ownerGeneration = owner.generation;
    final accountSlot = owner.accountSlot;
    final clientId = owner.clientId;
    if (!_isCurrentOwner(owner)) return false;
    var chatTitle = '';
    try {
      final chat = await TdClient.shared.queryTo({
        '@type': 'getChat',
        'chat_id': chatId,
      }, clientId);
      chatTitle = chat.str('title') ?? '';
    } catch (_) {}
    final items = <DesktopMediaItem>[];
    for (final storyId in storyIds) {
      try {
        final story = await TdClient.shared
            .queryTo({
              '@type': 'getStory',
              'story_poster_chat_id': chatId,
              'story_id': storyId,
              'only_local': false,
            }, clientId)
            .timeout(const Duration(seconds: 20));
        final content = story.obj('content');
        final caption = story.obj('caption')?.str('text') ?? '';
        switch (content?.type) {
          case 'storyContentPhoto':
            final photo = content?.obj('photo');
            final mini = TDParse.decodeMiniThumb(photo?.obj('minithumbnail'));
            final sizes = photo?.objects('sizes');
            final best = sizes == null || sizes.isEmpty
                ? null
                : sizes.reduce(
                    (a, b) =>
                        (a.integer('width') ?? 0) >= (b.integer('width') ?? 0)
                        ? a
                        : b,
                  );
            final file = TDParse.fileRef(best?.obj('photo'));
            if (file != null) {
              items.add(
                DesktopMediaItem(
                  kind: DesktopMediaKind.storyImage,
                  fileId: file.id,
                  miniThumbnailBase64: mini == null ? null : base64Encode(mini),
                  thumbnailLocalPath: file.localIsCompleted
                      ? file.localPath
                      : null,
                  title: caption,
                  messageId: storyId,
                  sourceChatId: chatId,
                ),
              );
            }
          case 'storyContentVideo':
            final video = content?.obj('video');
            final file = TDParse.fileRef(video?.obj('video'));
            final thumb = TDParse.fileRef(video?.obj('thumbnail')?.obj('file'));
            final mini = TDParse.decodeMiniThumb(video?.obj('minithumbnail'));
            if (file != null) {
              items.add(
                DesktopMediaItem(
                  kind: DesktopMediaKind.story,
                  fileId: file.id,
                  thumbnailFileId: thumb?.id,
                  miniThumbnailBase64: mini == null ? null : base64Encode(mini),
                  thumbnailLocalPath: thumb?.localIsCompleted == true
                      ? thumb?.localPath
                      : null,
                  title: caption,
                  looping: false,
                  messageId: storyId,
                  sourceChatId: chatId,
                ),
              );
            }
        }
      } catch (_) {}
    }
    if (!context.mounted ||
        items.isEmpty ||
        TdClient.shared.activeSlot != accountSlot ||
        TdClient.shared.clientId(accountSlot) != clientId) {
      return false;
    }
    return openMedia(
      context,
      DesktopMediaOpenRequest(
        items: items,
        title: chatTitle,
        sourceChatId: chatId,
      ),
      owner: owner,
    );
  }

  Future<bool> showCall(
    BuildContext context,
    CallWindowSnapshot snapshot, {
    required IndependentSurfaceOwner owner,
    required Future<Object?> Function(String command) onCommand,
  }) async {
    _lastOpenFailureStage = null;
    _lastOpenFailureCode = null;
    // An ended call must finish destroying its child engine before a new call
    // can reuse this window slot. Otherwise the late close can hide the next
    // session after its snapshot has already been sent.
    final closing = _callClosing;
    if (closing != null) await closing;
    if (_ownerGeneration < 0) _ownerGeneration = owner.generation;
    if (!isSupported ||
        _shuttingDown ||
        snapshot.generation <= _closedCallGeneration) {
      return false;
    }
    await ensureInitialized();
    if (_shuttingDown || snapshot.generation <= _closedCallGeneration) {
      return false;
    }
    _callCommand = onCommand;
    _callSnapshot = snapshot;
    final existing = _call;
    if (existing != null) {
      _reusedWindows++;
      try {
        await _sendCall(existing, snapshot);
        // A title-bar close is handled natively as hide and intentionally does
        // not cross the Dart peer channel. Routine state updates must not
        // re-show it.
        _lastOpenFailureStage = null;
        return true;
      } catch (error) {
        _recordOpenFailure('call.sendExisting', error);
        await _drop(existing.windowId, closeNative: true);
      }
    }
    final inFlight = _callOpening;
    if (inFlight != null) {
      final opened = await inFlight;
      final currentWindow = _call;
      final currentSnapshot = _callSnapshot;
      if (opened && currentWindow != null && currentSnapshot != null) {
        await _sendCall(currentWindow, currentSnapshot);
      }
      return opened;
    }
    if (!context.mounted) return false;
    final task = _createCall(context, snapshot, owner);
    _callOpening = task;
    try {
      return await task;
    } finally {
      if (identical(_callOpening, task)) _callOpening = null;
    }
  }

  Future<bool> _createCall(
    BuildContext context,
    CallWindowSnapshot snapshot,
    IndependentSurfaceOwner owner,
  ) async {
    if (!_isCurrentCallGeneration(snapshot.generation)) {
      _recordOpenFailure('call.staleAccount', StateError('stale request'));
      return false;
    }
    final slot = owner.accountSlot;
    final clientId = owner.clientId;
    if (!_isCurrentOwner(owner)) {
      _recordOpenFailure('call.staleAccount', StateError('client unavailable'));
      return false;
    }
    final generation = ++_generation;
    final args = DesktopAuxWindowArgs(
      kind: DesktopAuxWindowKind.call,
      accountSlot: slot,
      clientId: clientId,
      generation: generation,
      localeTag: Intl.getCurrentLocale(),
      glassTint: _latestGlassTint = glassPreferredTintOf(context),
      glassPerformanceMode: _latestGlassPerformance =
          glassPreferredPerformanceModeOf(context).name,
      brandColor: AppTheme.brand.toARGB32(),
      themeMode: Theme.brightnessOf(context) == Brightness.dark
          ? 'dark'
          : 'light',
    );
    WindowController? controller;
    var stage = 'call.createWindow';
    try {
      controller = await WindowController.create(
        WindowConfiguration(arguments: args.encode(), hiddenAtLaunch: true),
      );
      _createdWindows++;
      stage = 'call.registerPeer';
      final window = _AuxWindow(
        windowId: controller.windowId,
        kind: DesktopAuxWindowKind.call,
        accountSlot: slot,
        clientId: clientId,
        generation: generation,
        ownerGeneration: owner.generation,
      );
      final peer = DesktopAuxWindowMethodPeer(
        WindowMethodChannel(
          desktopAuxPeerChannel(window.windowId),
          mode: ChannelMode.bidirectional,
        ),
      );
      window.peer = peer;
      _call = window;
      await peer.setMethodCallHandler((call) => _handlePeerCall(window, call));
      notifyListeners();
      stage = 'call.waitReady';
      if (!await window.ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      )) {
        _startupTimeouts++;
        throw StateError('call child not ready');
      }
      if (!_isCurrentCallGeneration(snapshot.generation)) {
        _recordOpenFailure('call.staleAccount', StateError('stale request'));
        await _drop(window.windowId, closeNative: true);
        return false;
      }
      await _updateWindowGlass(peer, _latestGlassTint);
      stage = 'call.sendSnapshot';
      final latest = _callSnapshot;
      await _sendCall(
        window,
        latest != null && latest.generation == snapshot.generation
            ? latest
            : snapshot,
      );
      // An occluded macOS engine may stop producing frames. Show only after
      // the child accepted its snapshot, but before awaiting its first frame.
      stage = 'call.show';
      await controller.show();
      window.visible = true;
      stage = 'call.waitContentReady';
      if (!await window.contentReady.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      )) {
        _startupTimeouts++;
        throw StateError('call child content not ready');
      }
      if (!_isCurrentCallGeneration(snapshot.generation)) {
        _recordOpenFailure('call.staleAccount', StateError('stale request'));
        await _drop(window.windowId, closeNative: true);
        return false;
      }
      _lastOpenFailureStage = null;
      return true;
    } catch (error) {
      _recordOpenFailure(stage, error);
      if (controller != null) {
        try {
          if (_call?.windowId == controller.windowId) {
            await _drop(controller.windowId, closeNative: true);
          } else {
            // A peer-registration failure occurs before _call is assigned.
            // That native child still has to be destroyed.
            await controller.close();
          }
        } catch (releaseError) {
          _recordOpenFailure('call.createCleanup', releaseError);
        }
      }
      return false;
    }
  }

  Future<void> _sendCall(_AuxWindow window, CallWindowSnapshot snapshot) async {
    if (!_owns(window)) return;
    final firstSnapshot = window.lastCallGeneration < 0;
    if (snapshot.generation < window.lastCallGeneration ||
        (snapshot.generation == window.lastCallGeneration &&
            snapshot.revision <= window.lastCallRevision)) {
      _staleResults++;
      return;
    }
    window.lastCallGeneration = snapshot.generation;
    window.lastCallRevision = snapshot.revision;
    window.resetContentReady(snapshot.generation);
    await window.peer?.invokeMethod<void>('replaceCall', {
      ...snapshot.toJson(),
      'windowVisible': window.visible || firstSnapshot,
    });
  }

  Future<void> closeCallWindow({int? throughGeneration}) async {
    if (throughGeneration != null &&
        throughGeneration > _closedCallGeneration) {
      _closedCallGeneration = throughGeneration;
    }
    final currentGeneration = _callSnapshot?.generation;
    if (throughGeneration != null &&
        currentGeneration != null &&
        currentGeneration > throughGeneration)
      return;
    final window = _call;
    _callCommand = null;
    _callSnapshot = null;
    final closing = _callClosing;
    if (closing != null) {
      await closing;
      return;
    }
    if (window == null) return;
    if (_callCommandInFlight > 0) {
      _closeCallAfterCommand = true;
      return;
    }
    final operation = () async {
      try {
        final raw = await window.peer?.invokeMethod<Object?>('setCallVisible', {
          'generation': throughGeneration ?? window.lastCallGeneration,
          'visible': false,
        });
        if (raw is Map) {
          _callResources = DesktopAuxResourceSnapshot.fromJson(raw);
        }
        await WindowController.fromWindowId(window.windowId).hide();
        window.visible = false;
        // Title-bar close only hides the surface. This path means the owning
        // call ended; release the child Flutter engine after its projections.
        if (identical(_call, window) && _callSnapshot == null) {
          await _drop(window.windowId, closeNative: true);
        }
      } catch (error) {
        _recordOpenFailure('call.suspend', error);
      }
      notifyListeners();
    }();
    _callClosing = operation;
    try {
      await operation;
    } finally {
      if (identical(_callClosing, operation)) _callClosing = null;
    }
  }

  Future<bool> reopenCallWindow(BuildContext context) async {
    final closing = _callClosing;
    if (closing != null) await closing;
    final window = _call;
    if (window != null) {
      try {
        final snapshot = _callSnapshot;
        if (snapshot != null) {
          await window.peer?.invokeMethod<void>('setCallVisible', {
            'generation': snapshot.generation,
            'visible': true,
          });
        }
        await WindowController.fromWindowId(window.windowId).show();
        window.visible = true;
        notifyListeners();
        return true;
      } catch (error) {
        _recordOpenFailure('call.reopenExisting', error);
        await _drop(window.windowId, closeNative: true);
      }
    }
    final snapshot = _callSnapshot;
    final command = _callCommand;
    if (snapshot != null && command != null && context.mounted) {
      final slot = TdClient.shared.activeSlot;
      final clientId = TdClient.shared.clientId(slot);
      if (clientId != null) {
        return showCall(
          context,
          snapshot,
          owner: IndependentSurfaceOwner(
            accountSlot: slot,
            clientId: clientId,
            generation: _ownerGeneration < 0 ? 0 : _ownerGeneration,
          ),
          onCommand: command,
        );
      }
    }
    return false;
  }

  Future<bool> _createMedia(
    BuildContext context,
    DesktopMediaOpenRequest request,
    int requestGeneration,
    IndependentSurfaceOwner owner,
  ) async {
    final slot = owner.accountSlot;
    final clientId = owner.clientId;
    if (!_isCurrentOwner(owner)) {
      _recordOpenFailure(
        'media.staleAccount',
        StateError('client unavailable'),
      );
      return false;
    }
    var themeMode = Theme.brightnessOf(context) == Brightness.dark
        ? 'dark'
        : 'light';
    try {
      themeMode = switch (context.read<ThemeController>().themeMode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };
    } catch (_) {}
    final generation = ++_generation;
    final args = DesktopAuxWindowArgs(
      kind: DesktopAuxWindowKind.media,
      accountSlot: slot,
      clientId: clientId,
      generation: generation,
      localeTag: Intl.getCurrentLocale(),
      glassTint: _latestGlassTint = glassPreferredTintOf(context),
      glassPerformanceMode: _latestGlassPerformance =
          glassPreferredPerformanceModeOf(context).name,
      brandColor: AppTheme.brand.toARGB32(),
      themeMode: themeMode,
    );
    WindowController? controller;
    _AuxWindow? createdWindow;
    DesktopAuxPeer? peer;
    var stage = 'media.createWindow';
    try {
      controller = await WindowController.create(
        WindowConfiguration(arguments: args.encode(), hiddenAtLaunch: true),
      );
      _createdWindows++;
      stage = 'media.registerPeer';
      final window = _AuxWindow(
        windowId: controller.windowId,
        kind: DesktopAuxWindowKind.media,
        accountSlot: slot,
        clientId: clientId,
        generation: generation,
        ownerGeneration: owner.generation,
      );
      createdWindow = window;
      peer = DesktopAuxWindowMethodPeer(
        WindowMethodChannel(
          desktopAuxPeerChannel(window.windowId),
          mode: ChannelMode.bidirectional,
        ),
      );
      window.peer = peer;
      _media = window;
      await peer.setMethodCallHandler((call) => _handlePeerCall(window, call));
      notifyListeners();
      stage = 'media.waitReady';
      final ready = await window.ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
      if (!ready || !_owns(window)) {
        _startupTimeouts++;
        throw StateError('media child not ready');
      }
      await _updateWindowGlass(peer, _latestGlassTint);
      stage = 'media.sendSnapshot';
      await _sendMedia(window, request, requestGeneration);
      if (window.closeTransaction.requested) return true;
      // An occluded macOS engine may stop producing frames. Show only after
      // the child accepted its snapshot, but before awaiting its first frame.
      if (!_owns(window)) {
        throw StateError('media owner changed before show');
      }
      stage = 'media.show';
      await controller.show();
      window.visible = true;
      stage = 'media.waitContentReady';
      final contentReady = await window.contentReady.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
      if (window.closeTransaction.requested) return true;
      if (!contentReady || !_owns(window)) {
        _startupTimeouts++;
        throw StateError('media child content not ready');
      }
      _lastOpenFailureStage = null;
      return true;
    } catch (error) {
      if (createdWindow?.closeTransaction.requested == true) return true;
      _recordOpenFailure(stage, error);
      if (controller != null) await _drop(controller.windowId);
      try {
        await peer?.setMethodCallHandler(null);
        await controller?.close();
      } catch (_) {}
      return false;
    }
  }

  void _recordOpenFailure(String stage, Object error) {
    _lastOpenFailureStage = stage;
    _lastOpenFailureCode = switch (error) {
      PlatformException(:final code, :final details) =>
        details is num ? '$code:${details.toInt()}' : code,
      WindowChannelException(:final code) => code,
      MissingPluginException() => 'missing_plugin',
      TimeoutException() => 'timeout',
      StateError() => 'invalid_state',
      _ => error.runtimeType.toString(),
    };
    _openFailuresByStage[stage] = (_openFailuresByStage[stage] ?? 0) + 1;
    debugPrint(
      '[desktop-aux] open failed stage=$stage '
      'code=$_lastOpenFailureCode active=$activeWindowCount '
      'visible=$visibleWindowCount',
    );
    notifyListeners();
  }

  Future<void> _sendMedia(
    _AuxWindow window,
    DesktopMediaOpenRequest request,
    int generation,
  ) async {
    if (!_owns(window)) return;
    final oldGeneration = window.lastMediaGeneration;
    if (oldGeneration >= 0) {
      final stopwatch = Stopwatch()..start();
      Object? raw;
      try {
        raw = await window.peer
            ?.invokeMethod<Object?>('suspendMedia', {
              'generation': oldGeneration,
            })
            .timeout(const Duration(seconds: 8));
      } on TimeoutException {
        _releaseTimeouts++;
        _forcedDrains++;
        _recordOpenFailure('media.releaseTimeout', oldGeneration);
        rethrow;
      }
      if (raw is Map) {
        _mediaResources = DesktopAuxResourceSnapshot.fromJson(raw);
        if (_mediaResources!.hasHeavyMediaResources) {
          _forcedDrains++;
          throw StateError('old media generation did not release completely');
        }
      }
      stopwatch.stop();
      _lastReleaseMs = stopwatch.elapsedMilliseconds;
      if (_lastReleaseMs > _peakReleaseMs) _peakReleaseMs = _lastReleaseMs;
    }
    await _closeMediaStreams();
    window.lastMediaGeneration = generation;
    window.resetContentReady(generation);
    await window.peer?.invokeMethod<void>(
      'replaceMedia',
      request.toJson(generation: generation),
    );
  }

  Future<dynamic> _handleGlobalCall(MethodCall call) async {
    final map = _map(call.arguments);
    final window = _window(map['windowId']?.toString());
    if (window == null || !_owns(window)) return null;
    if (map['kind']?.toString() != window.kind.name ||
        (map['windowGeneration'] as num?)?.toInt() != window.generation) {
      _staleResults++;
      return null;
    }
    switch (call.method) {
      case 'ready':
        window.completeReady();
        return true;
      case 'contentReady':
        final generation = (map['generation'] as num?)?.toInt() ?? -1;
        if (generation == window.expectedContentGeneration) {
          window.completeContentReady();
        } else {
          _staleResults++;
        }
      case 'closing':
        if (window.kind != DesktopAuxWindowKind.media ||
            (map['generation'] as num?)?.toInt() !=
                window.lastMediaGeneration) {
          return false;
        }
        _beginMediaClose(window);
        return true;
      case 'closeCancelled':
        if (window.kind == DesktopAuxWindowKind.media &&
            (map['generation'] as num?)?.toInt() ==
                window.lastMediaGeneration) {
          window.closeTransaction.cancel();
        }
        return null;
      case 'closed':
        await _drop(window.windowId);
      case 'resourcesReleased':
        final raw = map['snapshot'];
        if (raw is Map) {
          final snapshot = DesktopAuxResourceSnapshot.fromJson(raw);
          if (window.kind == DesktopAuxWindowKind.media) {
            _mediaResources = snapshot;
          } else {
            _callResources = snapshot;
          }
          window.completeResourcesReleased(snapshot.generation, snapshot);
          notifyListeners();
        }
      case 'visibilityChanged':
        window.visible = map['visible'] == true;
        notifyListeners();
    }
    return null;
  }

  Future<dynamic> _handlePeerCall(_AuxWindow window, MethodCall call) async {
    if (!_owns(window)) return null;
    final map = _map(call.arguments);
    switch (call.method) {
      case 'callAudioOccupied':
        return CallSessionCoordinator.shared.occupied;
      case 'requestAudibleMedia':
        if (window.kind != DesktopAuxWindowKind.media) return false;
        return CallSessionCoordinator.shared.requestStop();
      case 'resolveCallPhoto':
        if (window.kind != DesktopAuxWindowKind.call) return null;
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != _callSnapshot?.generation) {
          _staleResults++;
          return null;
        }
        final fileId = (map['fileId'] as num?)?.toInt() ?? 0;
        if (fileId <= 0) return null;
        final path = await TdFileCenter.shared.path(
          fileId,
          accountSlot: window.accountSlot,
        );
        if (!_owns(window) || requestGeneration != _callSnapshot?.generation) {
          _staleResults++;
          return null;
        }
        return path;
      case 'resolveFile':
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != _mediaGeneration) return null;
        final fileId = (map['fileId'] as num?)?.toInt() ?? 0;
        if (fileId <= 0) return null;
        final sourceId =
            map['sourceId']?.toString() ?? '$requestGeneration:$fileId';
        final stream = map['stream'] == true;
        final thumbnail = map['thumbnail'] == true;
        String? path;
        if (stream) {
          final resolution = await TdFileCenter.shared.resolveUsableFile(
            fileId,
            accountSlot: window.accountSlot,
          );
          final file = resolution.file;
          final local = file.obj('local');
          final completed = local?.boolean('is_downloading_completed') == true;
          final localPath = resolution.path;
          if (completed && localPath != null) {
            path = localPath;
          } else {
            final server = TdVideoStreamServer(
              fileId,
              accountSlot: window.accountSlot,
              durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
            );
            final previous = _mediaStreams.remove(sourceId);
            await previous?.close();
            _mediaStreams[sourceId] = server;
            final uri = await server.start();
            if (uri == null) {
              _mediaStreams.remove(sourceId);
              await server.close();
            } else {
              path = uri.toString();
            }
          }
        } else {
          path = await TdFileCenter.shared
              .path(
                fileId,
                accountSlot: window.accountSlot,
                intent: thumbnail
                    ? MediaImageLoadIntent.thumbnail
                    : MediaImageLoadIntent.visiblePreview,
              )
              .timeout(
                thumbnail
                    ? const Duration(seconds: 20)
                    : const Duration(seconds: 60),
              );
        }
        if (!_owns(window) || requestGeneration != _mediaGeneration) {
          _staleResults++;
          final stale = _mediaStreams.remove(sourceId);
          await stale?.close();
          return null;
        }
        return path;
      case 'releaseMediaSource':
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != _mediaGeneration) return null;
        final sourceId = map['sourceId']?.toString() ?? '';
        final server = _mediaStreams.remove(sourceId);
        await server?.close();
        return null;
      case 'loadMediaResume':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != window.lastMediaGeneration) {
          _staleResults++;
          return null;
        }
        final identity = _videoResumeIdentity(window, map);
        if (identity == null) return null;
        final duration = Duration(
          milliseconds: (map['durationMilliseconds'] as num?)?.toInt() ?? 0,
        );
        final position = await VideoResumeStore(identity).load(duration);
        if (!_owns(window) || requestGeneration != window.lastMediaGeneration) {
          _staleResults++;
          return null;
        }
        return position.inMilliseconds;
      case 'saveMediaResume':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != window.lastMediaGeneration) {
          _staleResults++;
          return null;
        }
        final identity = _videoResumeIdentity(window, map);
        if (identity == null) return null;
        await VideoResumeStore(identity).save(
          Duration(
            milliseconds: (map['positionMilliseconds'] as num?)?.toInt() ?? 0,
          ),
          Duration(
            milliseconds: (map['durationMilliseconds'] as num?)?.toInt() ?? 0,
          ),
        );
        return null;
      case 'close':
        if (window.kind == DesktopAuxWindowKind.media &&
            (map['generation'] as num?)?.toInt() !=
                window.lastMediaGeneration) {
          _staleResults++;
          return null;
        }
        final raw = map['resources'];
        if (raw is Map) {
          final snapshot = DesktopAuxResourceSnapshot.fromJson(raw);
          if (window.kind == DesktopAuxWindowKind.media) {
            _mediaResources = snapshot;
          } else {
            _callResources = snapshot;
          }
        }
        if (window.kind == DesktopAuxWindowKind.media) {
          window.closeTransaction.retire();
          unawaited(_storyExposure?.close());
          _mediaRequest = null;
          _activeMediaControllers = 0;
          // A hidden child engine retains its Dart heap, Skia resource cache
          // and decoder allocator high-water mark. Media windows are therefore
          // destroyed after their resource barrier has completed; otherwise a
          // large album can keep hundreds of MiB resident indefinitely.
          window.visible = false;
          late final Future<void> closing;
          closing =
              Future<void>.delayed(const Duration(milliseconds: 50), () async {
                try {
                  await _closeMediaStreams();
                } catch (error) {
                  _recordOpenFailure('media.closeStreams', error);
                }
                if (_owns(window) && !window.visible) {
                  try {
                    await _drop(window.windowId, closeNative: true);
                  } catch (_) {
                    // _drop records teardown errors and detaches the old child.
                  }
                }
              }).whenComplete(() {
                window.closeTransaction.complete();
                if (identical(_mediaClosing, closing)) _mediaClosing = null;
              });
          _mediaClosing = closing;
        } else {
          await WindowController.fromWindowId(window.windowId).hide();
          window.visible = false;
        }
        notifyListeners();
        return null;
      case 'callCommand':
        if (window.kind != DesktopAuxWindowKind.call) return null;
        final request = CallWindowCommand.tryParse(map);
        final current = _callSnapshot;
        if (request == null ||
            current == null ||
            request.windowGeneration != window.generation ||
            request.callGeneration != current.generation ||
            request.callId != current.callId ||
            request.snapshotRevision > current.revision ||
            request.requestId <= window.lastCallCommandRequestId) {
          _staleResults++;
          return null;
        }
        window.lastCallCommandRequestId = request.requestId;
        final handler = _callCommand;
        if (handler == null) return null;
        _callCommandInFlight++;
        try {
          return await handler(request.command);
        } finally {
          _callCommandInFlight--;
          if (_callCommandInFlight == 0 && _closeCallAfterCommand) {
            _closeCallAfterCommand = false;
            unawaited(
              Future<void>.delayed(Duration.zero, () async {
                final currentWindow = _call;
                if (currentWindow != null && _callSnapshot == null) {
                  await closeCallWindow(
                    throughGeneration: currentWindow.lastCallGeneration,
                  );
                }
              }),
            );
          }
        }
      case 'setCompact':
        return null;
      case 'mediaIndexChanged':
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (window.kind != DesktopAuxWindowKind.media ||
            requestGeneration != _mediaGeneration)
          return false;
        final index = (map['index'] as num?)?.toInt() ?? -1;
        if (index < 0 || index >= (_mediaRequest?.items.length ?? 0))
          return false;
        _mediaIndex = index;
        await _storyExposure?.hide();
        return true;
      case 'mediaPresented':
        final requestGeneration = (map['generation'] as num?)?.toInt();
        final index = (map['index'] as num?)?.toInt() ?? -1;
        final request = _mediaRequest;
        final reports = _mediaReports;
        if (window.kind != DesktopAuxWindowKind.media ||
            !window.visible ||
            requestGeneration != _mediaGeneration ||
            request == null ||
            reports == null ||
            !reports.isCurrent ||
            index < 0 ||
            index != _mediaIndex ||
            index >= request.items.length)
          return false;
        final item = request.items[index];
        final chatId = item.sourceChatId ?? request.sourceChatId;
        final messageId = item.messageId;
        if (chatId == null || messageId == null) return false;
        if (item.kind == DesktopMediaKind.story ||
            item.kind == DesktopMediaKind.storyImage) {
          await _storyExposure?.show(chatId, messageId);
          return true;
        }
        return reports.opened(chatId, messageId);
      case 'mediaControllerChanged':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        final requestGeneration = (map['generation'] as num?)?.toInt();
        if (requestGeneration != _mediaGeneration) {
          _staleResults++;
          return null;
        }
        final active = map['active'] == true;
        _activeMediaControllers = active ? 1 : 0;
        if (_activeMediaControllers > _peakMediaControllers) {
          _peakMediaControllers = _activeMediaControllers;
        }
        assert(_activeMediaControllers <= 1);
        notifyListeners();
        return null;
      case 'forwardTargets':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        return _loadForwardTargets(window, map);
      case 'forwardMedia':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        return _forwardMediaToTargets(window, map);
      case 'mediaAction':
        if (window.kind != DesktopAuxWindowKind.media) return null;
        return _handleMediaAction(window, map);
    }
    return null;
  }

  VideoResumeIdentity? _videoResumeIdentity(
    _AuxWindow window,
    Map<String, dynamic> map,
  ) {
    final fileId = (map['fileId'] as num?)?.toInt() ?? 0;
    if (fileId <= 0) return null;
    return VideoResumeIdentity(
      accountSlot: window.accountSlot,
      fileId: fileId,
      sourceChatId: (map['sourceChatId'] as num?)?.toInt(),
      messageId: (map['messageId'] as num?)?.toInt(),
    );
  }

  Future<Map<String, dynamic>> _handleMediaAction(
    _AuxWindow window,
    Map<String, dynamic> map,
  ) async {
    final requestGeneration = (map['generation'] as num?)?.toInt() ?? -1;
    final index = (map['index'] as num?)?.toInt() ?? -1;
    final request = _mediaRequest;
    if (requestGeneration != _mediaGeneration ||
        request == null ||
        index < 0 ||
        index >= request.items.length) {
      _staleResults++;
      return const {'ok': false, 'code': 'stale'};
    }
    final item = request.items[index];
    final action = map['action']?.toString() ?? '';
    if (!item.canSave && const {'download', 'save', 'copy'}.contains(action)) {
      return const {'ok': false, 'code': 'protected'};
    }
    final isVideo =
        item.kind == DesktopMediaKind.video ||
        item.kind == DesktopMediaKind.story;
    try {
      switch (action) {
        case 'download':
        case 'save':
          final key = DownloadKey(window.accountSlot, item.fileId);
          final record = await DownloadCoordinator.shared.prepareExport(
            fileId: item.fileId,
            kind: isVideo ? DownloadMediaKind.video : DownloadMediaKind.photo,
            accountSlot: window.accountSlot,
            chatId: item.sourceChatId,
            messageId: item.messageId,
            fileName: null,
            mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
          );
          if (record.cachedPath == null ||
              !await DownloadCoordinator.shared.beginExport(key)) {
            return const {'ok': false, 'code': 'download_failed'};
          }
          String? savedPath;
          final error = isVideo
              ? await saveVideoToDevice(
                  TdFileRef(id: item.fileId),
                  suggestedName: record.fileName,
                  accountSlot: window.accountSlot,
                  onSaved: (path) => savedPath = path,
                )
              : await saveImageToDevice(
                  TdFileRef(id: item.fileId),
                  suggestedName: record.fileName,
                  accountSlot: window.accountSlot,
                  onSaved: (path) => savedPath = path,
                );
          if (!_owns(window) || requestGeneration != _mediaGeneration) {
            _staleResults++;
            return const {'ok': false, 'code': 'stale'};
          }
          if (error == null) {
            await DownloadCoordinator.shared.markExportCompleted(
              key,
              exportedPath: savedPath,
              exportedFileName: exportedNameFromLocation(savedPath),
            );
            return {
              'ok': true,
              'message': AppStrings.t(AppStringKeys.chatImageSaved),
            };
          }
          if (error == 'cancelled') {
            await DownloadCoordinator.shared.markExportCancelled(key);
            return const {'ok': true};
          }
          await DownloadCoordinator.shared.markExportFailed(key, error);
          return {
            'ok': false,
            'message': AppStrings.t(AppStringKeys.chatImageSaveFailed, {
              'value1': error,
            }),
          };
        case 'copy':
          final path = await TdFileCenter.shared.path(
            item.fileId,
            accountSlot: window.accountSlot,
          );
          if (!_owns(window) || requestGeneration != _mediaGeneration) {
            _staleResults++;
            return const {'ok': false, 'code': 'stale'};
          }
          if (path == null || path.isEmpty) {
            return {
              'ok': false,
              'message': AppStrings.t(AppStringKeys.mediaClipboardNotReady),
            };
          }
          final copied = await NavoClipboard.writeFiles([path]);
          return {
            'ok': copied,
            'message': AppStrings.t(
              copied
                  ? AppStringKeys.mediaClipboardCopied
                  : AppStringKeys.mediaClipboardCopyFailed,
            ),
          };
        case 'forward':
          return {'ok': false, 'code': 'useInlineForwardPicker'};
        case 'openStickerSet':
          if (!item.canOpenStickerSet) return const {'ok': false};
          if (!_owns(window) || requestGeneration != _mediaGeneration) {
            _staleResults++;
            return const {'ok': false, 'code': 'stale'};
          }
          final navigator = appNavigatorKey.currentState;
          if (navigator == null) return const {'ok': false};
          await openStickerSetDetail(navigator.context, item.stickerSetId!);
          return const {'ok': true};
      }
    } catch (error) {
      return {
        'ok': false,
        'message': action == 'forward'
            ? AppStrings.t(
                isForwardProtectedError(error)
                    ? AppStringKeys.chatForwardProtected
                    : AppStringKeys.chatForwardFailed,
                {'value1': error},
              )
            : error.toString(),
      };
    }
    return const {'ok': false};
  }

  Future<Map<String, dynamic>> _loadForwardTargets(
    _AuxWindow window,
    Map<String, dynamic> map,
  ) async {
    final requestGeneration = (map['generation'] as num?)?.toInt() ?? -1;
    if (requestGeneration != _mediaGeneration || _mediaRequest == null) {
      _staleResults++;
      return const {'ok': false, 'code': 'stale'};
    }
    final query = map['query']?.toString().trim() ?? '';
    try {
      bool current() => _owns(window) && requestGeneration == _mediaGeneration;
      Future<Map<String, dynamic>> read(Map<String, dynamic> request) {
        if (!current()) throw StateError('stale');
        return TdClient.shared.queryTo(request, window.clientId);
      }

      final known = (map['known'] as List? ?? const [])
          .whereType<int>()
          .toSet();
      final ids = <int>{};
      final contacts = <int>{};
      var more = false;
      var meUserId = 0;
      try {
        meUserId = (await read({'@type': 'getMe'})).int64('id') ?? 0;
      } catch (_) {}
      final savedTitle = AppStrings.t(AppStringKeys.savedMessagesTitle);
      if (meUserId != 0 &&
          (query.isEmpty ||
              savedTitle.toLowerCase().contains(query.toLowerCase()) ||
              'saved messages'.contains(query.toLowerCase()))) {
        ids.add(meUserId);
        contacts.add(meUserId);
      }
      if (query.isEmpty) {
        final limit = (map['limit'] as int? ?? 80).clamp(1, 0x7fffffff);
        for (final type in ['chatListMain', 'chatListArchive']) {
          final page = await pickerChatPage(read, type, limit);
          ids.addAll(page.ids);
          more = more || (page.more && limit < 0x7fffffff);
        }
        if (!more) {
          final users =
              (await read({'@type': 'getContacts'})).int64Array('user_ids') ??
              const [];
          final unseen = users
              .where((id) => !ids.contains(id) && !known.contains(id))
              .take(81)
              .toList();
          contacts.addAll(unseen.take(80));
          more = unseen.length > 80;
        }
      } else {
        try {
          await searchPickerTargets(
            query,
            query: read,
            current: current,
            append: (values, users) async =>
                (users ? contacts : ids).addAll(values),
          );
        } catch (_) {
          if (ids.isEmpty && contacts.isEmpty) rethrow;
        }
      }
      ids.addAll(contacts);
      ids.removeAll(known);
      ids.remove(0);
      final ordered = ids.toList();
      final targets = <DesktopForwardTarget>[];
      const batchSize = 12;
      for (var offset = 0; offset < ids.length; offset += batchSize) {
        if (!_owns(window) || requestGeneration != _mediaGeneration) {
          _staleResults++;
          return const {'ok': false, 'code': 'stale'};
        }
        final batch = ordered.skip(offset).take(batchSize);
        final resolved = await Future.wait<DesktopForwardTarget?>([
          for (final chatId in batch)
            _forwardTargetForChat(
              window,
              chatId: chatId,
              meUserId: meUserId,
              contact: contacts.contains(chatId),
            ),
        ]);
        targets.addAll(resolved.whereType<DesktopForwardTarget>());
      }
      if (!current()) return const {'ok': false, 'code': 'stale'};
      return {
        'ok': true,
        'more': more,
        'scanned': ordered,
        'targets': targets.map((target) => target.toJson()).toList(),
      };
    } catch (error) {
      return {
        'ok': false,
        'message': AppStrings.t(AppStringKeys.chatForwardFailed, {
          'value1': error,
        }),
      };
    }
  }

  Future<DesktopForwardTarget?> _forwardTargetForChat(
    _AuxWindow window, {
    required int chatId,
    required int meUserId,
    required bool contact,
  }) async {
    try {
      if (contact) {
        final user = await TdClient.shared.queryTo({
          '@type': 'getUser',
          'user_id': chatId,
        }, window.clientId);
        if (user.obj('type')?.type == 'userTypeDeleted') return null;
        final saved = chatId == meUserId;
        return DesktopForwardTarget(
          chatId: chatId,
          title: saved
              ? AppStrings.t(AppStringKeys.savedMessagesTitle)
              : TDParse.userName(user),
          kind: saved
              ? DesktopForwardTargetKind.saved
              : DesktopForwardTargetKind.privateChat,
          photoFileId: TDParse.smallPhoto(user.obj('profile_photo'))?.id,
        );
      }
      final chat = await TdClient.shared.queryTo({
        '@type': 'getChat',
        'chat_id': chatId,
      }, window.clientId);
      final type = chat.obj('type');
      final kind = TDParse.chatKind(chat);
      final peerUserId = switch (type?.type) {
        'chatTypePrivate' || 'chatTypeSecret' => type?.int64('user_id') ?? 0,
        _ => 0,
      };
      final saved = meUserId != 0 && peerUserId == meUserId;
      var targetKind = switch (kind) {
        ChatKind.group => DesktopForwardTargetKind.group,
        ChatKind.channel => DesktopForwardTargetKind.channel,
        ChatKind.privateChat ||
        ChatKind.secret => DesktopForwardTargetKind.privateChat,
        _ => DesktopForwardTargetKind.privateChat,
      };
      if (saved) {
        targetKind = DesktopForwardTargetKind.saved;
      } else if (peerUserId != 0) {
        try {
          final user = await TdClient.shared.queryTo({
            '@type': 'getUser',
            'user_id': peerUserId,
          }, window.clientId);
          if (user.obj('type')?.type == 'userTypeBot') {
            targetKind = DesktopForwardTargetKind.bot;
          }
        } catch (_) {}
      }
      if (!await canForwardToChat(
        chat,
        (request) => TdClient.shared.queryTo(request, window.clientId),
      )) {
        return null;
      }
      final photo = TDParse.smallPhoto(chat.obj('photo'));
      return DesktopForwardTarget(
        chatId: chatId,
        title: saved
            ? AppStrings.t(AppStringKeys.savedMessagesTitle)
            : (chat.str('title') ?? '—'),
        kind: targetKind,
        photoFileId: photo?.id,
        miniThumbnailBase64: photo?.miniThumb == null
            ? null
            : base64Encode(photo!.miniThumb!),
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _forwardMediaToTargets(
    _AuxWindow window,
    Map<String, dynamic> map,
  ) async {
    final requestGeneration = (map['generation'] as num?)?.toInt() ?? -1;
    final index = (map['index'] as num?)?.toInt() ?? -1;
    final request = _mediaRequest;
    if (requestGeneration != _mediaGeneration ||
        request == null ||
        index < 0 ||
        index >= request.items.length) {
      _staleResults++;
      return const {'ok': false, 'code': 'stale'};
    }
    final item = request.items[index];
    if (!item.canForward) {
      return {
        'ok': false,
        'message': AppStrings.t(AppStringKeys.videoPlayerForwardUnsupported),
      };
    }
    final targetIds = (map['targetChatIds'] as List? ?? const [])
        .whereType<num>()
        .map((value) => value.toInt())
        .where((value) => value != 0)
        .toSet()
        .toList(growable: false);
    if (targetIds.isEmpty) return const {'ok': false, 'code': 'empty'};
    final options = ForwardOptions(
      removeCaption: map['removeCaption'] == true,
      removeSender: map['removeSender'] == true,
    );
    final comment = map['comment']?.toString().trim() ?? '';
    final completed = <int>[];
    bool current() => _owns(window) && requestGeneration == _mediaGeneration;
    Future<Map<String, dynamic>> read(Map<String, dynamic> request) {
      if (!current()) throw StateError('stale');
      return TdClient.shared.queryTo(request, window.clientId);
    }

    for (final targetChatId in targetIds) {
      try {
        final target = await read(
          targetChatId > 0
              ? {
                  '@type': 'createPrivateChat',
                  'user_id': targetChatId,
                  'force': false,
                }
              : {'@type': 'getChat', 'chat_id': targetChatId},
        );
        if (target.int64('id') != targetChatId) {
          throw StateError('Invalid chat');
        }
        await submitForward(
          query: read,
          targetChatId: targetChatId,
          fromChatId: item.sourceChatId!,
          messageIds: item.effectiveForwardMessageIds,
          secret: TDParse.chatKind(target) == ChatKind.secret,
          options: options,
        );
        completed.add(targetChatId);
        if (comment.isNotEmpty) {
          await read({
            '@type': 'sendMessage',
            'chat_id': targetChatId,
            'input_message_content': {
              '@type': 'inputMessageText',
              'text': {'@type': 'formattedText', 'text': comment},
            },
          });
        }
      } catch (error) {
        final commentFailed = completed.contains(targetChatId);
        if (error is ForwardIncomplete && error.sent > 0) {
          completed.add(targetChatId);
        }
        return {
          'ok': false,
          'completed': completed,
          'message': commentFailed
              ? AppStrings.t('forwardCommentFailed')
              : AppStrings.t(
                  isForwardProtectedError(error)
                      ? AppStringKeys.chatForwardProtected
                      : AppStringKeys.chatForwardFailed,
                  {'value1': error},
                ),
        };
      }
    }
    return {
      'ok': true,
      'forwardedCount': completed.length,
      'failedCount': 0,
      'message': AppStrings.t(AppStringKeys.chatMessagesForwardedCount, {
        'value1': item.effectiveForwardMessageIds.length,
      }),
    };
  }

  bool _owns(_AuxWindow window) =>
      !_shuttingDown &&
      window.ownerGeneration == _ownerGeneration &&
      TdClient.shared.activeSlot == window.accountSlot &&
      TdClient.shared.clientId(window.accountSlot) == window.clientId &&
      (_media?.windowId == window.windowId ||
          _call?.windowId == window.windowId);

  bool _isCurrentOwner(IndependentSurfaceOwner owner) =>
      !_shuttingDown &&
      owner.generation == _ownerGeneration &&
      TdClient.shared.activeSlot == owner.accountSlot &&
      TdClient.shared.clientId(owner.accountSlot) == owner.clientId;

  bool _isCurrentCallGeneration(int generation) =>
      !_shuttingDown &&
      generation > _closedCallGeneration &&
      _callSnapshot?.generation == generation;

  _AuxWindow? _window(String? id) {
    if (id == null) return null;
    if (_media?.windowId == id) return _media;
    if (_call?.windowId == id) return _call;
    return null;
  }

  Map<String, dynamic> _map(Object? value) => value is Map
      ? Map<String, dynamic>.from(
          value.map((key, item) => MapEntry(key.toString(), item)),
        )
      : <String, dynamic>{};

  Future<void> _reconcile() async {
    if (activeWindowCount == 0) return;
    try {
      final alive = {
        for (final item in await WindowController.getAll()) item.windowId,
      };
      for (final window in [_media, _call].whereType<_AuxWindow>().toList()) {
        if (!alive.contains(window.windowId)) await _drop(window.windowId);
      }
    } catch (_) {}
  }

  void _beginMediaClose(_AuxWindow window) {
    if (window.closeTransaction.requested) return;
    late final Future<void> closing;
    closing = window.closeTransaction
        .begin()
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () async {
            _recordOpenFailure(
              'media.closeTimeout',
              StateError('close acknowledgement timeout'),
            );
            try {
              if (_owns(window))
                await _drop(window.windowId, closeNative: true);
            } catch (error) {
              _recordOpenFailure('media.closeRecovery', error);
            }
          },
        )
        .whenComplete(() {
          if (identical(_mediaClosing, closing)) _mediaClosing = null;
        });
    _mediaClosing = closing;
  }

  Future<void> _drop(String windowId, {bool closeNative = false}) async {
    final window = _window(windowId);
    if (window == null) return;
    if (window.kind == DesktopAuxWindowKind.media)
      unawaited(_storyExposure?.close());
    Object? teardownError;
    StackTrace? teardownStack;
    if (closeNative) {
      try {
        final raw = await window.peer
            ?.invokeMethod<Object?>('prepareShutdown', {
              'windowGeneration': window.generation,
            })
            .timeout(const Duration(seconds: 20));
        if (raw is Map) {
          final snapshot = DesktopAuxResourceSnapshot.fromJson(raw);
          if (snapshot.hasEngineScopedResources) {
            throw StateError(
              'auxiliary engine still owns heavy resources after shutdown',
            );
          }
        }
      } catch (error, stack) {
        _recordOpenFailure('window.prepareShutdown', error);
        teardownError = error;
        teardownStack = stack;
      }
    }
    if (_media?.windowId == windowId) {
      _media = null;
      _activeMediaControllers = 0;
      await _closeMediaStreams();
    }
    if (_call?.windowId == windowId) _call = null;
    window.completeReady(false);
    window.completeContentReady(false);
    try {
      await window.peer?.setMethodCallHandler(null);
    } catch (_) {}
    if (closeNative) {
      try {
        await WindowController.fromWindowId(windowId).close();
      } catch (error, stack) {
        _recordOpenFailure('window.closeNative', error);
        teardownError ??= error;
        teardownStack ??= stack;
      }
    }
    window.closeTransaction.complete();
    notifyListeners();
    if (teardownError != null) {
      Error.throwWithStackTrace(teardownError, teardownStack!);
    }
  }

  Future<void> _closeMediaStreams() async {
    final streams = _mediaStreams.values.toList(growable: false);
    _mediaStreams.clear();
    await Future.wait([for (final stream in streams) stream.close()]);
  }

  Future<void> trimHiddenWindows() async {
    final media = _media;
    if (media != null && !media.visible && media.lastMediaGeneration >= 0) {
      try {
        final raw = await media.peer?.invokeMethod<Object?>('suspendMedia', {
          'generation': media.lastMediaGeneration,
        });
        if (raw is Map) {
          _mediaResources = DesktopAuxResourceSnapshot.fromJson(raw);
        }
      } catch (_) {}
      await _closeMediaStreams();
    }
    final call = _call;
    if (call != null && !call.visible && call.lastCallGeneration >= 0) {
      try {
        final raw = await call.peer?.invokeMethod<Object?>('setCallVisible', {
          'generation': call.lastCallGeneration,
          'visible': false,
        });
        if (raw is Map) {
          _callResources = DesktopAuxResourceSnapshot.fromJson(raw);
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  void beginShutdown() {
    unawaited(_storyExposure?.close());
    _shuttingDown = true;
    _generation++;
    _mediaGeneration++;
  }

  void invalidateOwner(int generation) {
    unawaited(_storyExposure?.close());
    _ownerGeneration = generation;
    _generation++;
    _mediaGeneration++;
  }

  Future<void> closeAll() async {
    await _storyExposure?.close();
    _generation++;
    _mediaGeneration++;
    _mediaRequest = null;
    _callSnapshot = null;
    _callCommand = null;
    final openings = <Future<bool>>[
      if (_mediaOpening case final opening?) opening,
      if (_callOpening case final opening?) opening,
    ];
    Object? firstError;
    StackTrace? firstStack;
    var windows = [_media, _call].whereType<_AuxWindow>().toList();
    for (final window in windows) {
      try {
        await _drop(window.windowId, closeNative: true);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    for (final opening in openings) {
      try {
        await opening.timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
    windows = [_media, _call].whereType<_AuxWindow>().toList();
    for (final window in windows) {
      try {
        await _drop(window.windowId, closeNative: true);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }
}

class _AuxWindow {
  _AuxWindow({
    required this.windowId,
    required this.kind,
    required this.accountSlot,
    required this.clientId,
    required this.generation,
    required this.ownerGeneration,
  });

  final String windowId;
  final DesktopAuxWindowKind kind;
  final int accountSlot;
  final int clientId;
  final int generation;
  final int ownerGeneration;
  DesktopAuxPeer? peer;
  final closeTransaction = DesktopAuxCloseTransaction();
  Completer<bool> ready = Completer<bool>();
  Completer<bool> contentReady = Completer<bool>();
  int expectedContentGeneration = -1;
  int lastCallGeneration = -1;
  int lastCallRevision = -1;
  int lastCallCommandRequestId = -1;
  int lastMediaGeneration = -1;
  bool visible = false;
  final Map<int, Completer<DesktopAuxResourceSnapshot>> _releaseAcks = {};

  void completeReady([bool value = true]) {
    if (!ready.isCompleted) ready.complete(value);
  }

  void completeContentReady([bool value = true]) {
    if (!contentReady.isCompleted) contentReady.complete(value);
  }

  void resetContentReady(int generation) {
    expectedContentGeneration = generation;
    if (contentReady.isCompleted) contentReady = Completer<bool>();
  }

  void completeResourcesReleased(
    int generation,
    DesktopAuxResourceSnapshot snapshot,
  ) {
    final completer = _releaseAcks.remove(generation);
    if (completer != null && !completer.isCompleted)
      completer.complete(snapshot);
  }
}
