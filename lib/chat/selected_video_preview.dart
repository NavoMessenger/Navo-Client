import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_android/video_player_android.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as platform;

import '../call/call_session_coordinator.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../media/media_session_coordinator.dart';

Future<void> openSelectedVideoPreview(
  BuildContext context,
  Future<File?> Function() load,
) => showFullscreenMediaPage<void>(
  context: context,
  rootNavigator: false,
  builder: (_) => _SelectedVideoPreview(load: load),
);

class _SelectedVideoPreview extends StatefulWidget {
  const _SelectedVideoPreview({required this.load});

  final Future<File?> Function() load;

  @override
  State<_SelectedVideoPreview> createState() => _SelectedVideoPreviewState();
}

class _SelectedVideoPreviewState extends State<_SelectedVideoPreview>
    with WidgetsBindingObserver {
  // Use the Android video_player plugin's Media3 SurfaceView directly. The
  // global FVP texture backend is intentionally disabled for Android previews.
  late final AndroidVideoPlayer? _android =
      defaultTargetPlatform == TargetPlatform.android
      ? AndroidVideoPlayer()
      : null;
  VideoPlayerController? _controller;
  StreamSubscription<platform.VideoEvent>? _events;
  int? _player;
  Size? _size;
  bool _playing = false;
  bool _completed = false;
  bool _failed = false;
  int _generation = 0;
  Timer? _initializationDeadline;

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_android != null) {
      CallSessionCoordinator.shared.registerInterruption(
        this,
        () => _setPlaying(false),
      );
    }
    unawaited(_open());
  }

  Future<void> _open() async {
    final generation = ++_generation;
    bool current() => mounted && _generation == generation;
    try {
      final file = await widget.load();
      if (file == null || !await file.exists()) throw StateError('missing');
      if (!current()) return;
      final android = _android;
      if (android != null) {
        final id = await android.createWithOptions(
          platform.VideoCreationOptions(
            dataSource: platform.DataSource(
              sourceType: platform.DataSourceType.file,
              uri: file.uri.toString(),
            ),
            viewType: platform.VideoViewType.platformView,
          ),
        );
        if (id == null) throw StateError('no player');
        if (!current()) {
          await android.dispose(id);
          return;
        }
        _player = id;
        _initializationDeadline = Timer(const Duration(seconds: 15), _fail);
        _events = android.videoEventsFor(id).listen((event) {
          if (!current()) return;
          switch (event.eventType) {
            case platform.VideoEventType.initialized:
              _initializationDeadline?.cancel();
              final size = event.size;
              if (size == null || size.isEmpty) {
                _fail();
                return;
              }
              setState(() => _size = size);
              if (_foreground) unawaited(_setPlaying(true));
            case platform.VideoEventType.completed:
              setState(() {
                _playing = false;
                _completed = true;
              });
            case platform.VideoEventType.isPlayingStateUpdate:
              setState(() => _playing = event.isPlaying == true);
            default:
              break;
          }
        }, onError: (Object _) => _fail());
        return;
      }

      final controller = MediaSessionCoordinator.shared.createFileController(
        file.path,
      );
      _controller = controller;
      await controller.initialize();
      if (!current()) return;
      controller.addListener(_controllerChanged);
      setState(() => _size = controller.value.size);
      if (_foreground) await _setPlaying(true);
    } catch (_) {
      if (current()) _fail();
    }
  }

  void _controllerChanged() {
    final value = _controller!.value;
    if (value.hasError) {
      _fail();
      return;
    }
    if (value.isPlaying == _playing && value.isCompleted == _completed) return;
    setState(() {
      _playing = value.isPlaying;
      _completed = value.isCompleted;
    });
  }

  Future<void> _setPlaying(bool play) async {
    final generation = _generation;
    try {
      final id = _player;
      final android = _android;
      if (id != null && android != null) {
        if (play) {
          await android.setVolume(
            id,
            CallSessionCoordinator.shared.occupied ? 0 : 1,
          );
          if (!mounted || _generation != generation || !_foreground) return;
          if (_completed) {
            await android.seekTo(id, Duration.zero);
            if (!mounted || _generation != generation || !_foreground) return;
            _completed = false;
          }
          await android.play(id);
        } else {
          await android.pause(id);
        }
      } else if (play) {
        await _controller?.play();
      } else {
        await _controller?.pause();
      }
    } catch (_) {
      if (mounted && _generation == generation) _fail();
    }
  }

  void _fail() {
    if (!mounted || _failed) return;
    setState(() {
      _failed = true;
      _size = null;
      _playing = _completed = false;
    });
    unawaited(_release());
  }

  Future<void> _release() async {
    _generation++;
    _initializationDeadline?.cancel();
    final cancelEvents = _events?.cancel();
    _events = null;
    final id = _player;
    _player = null;
    final controller = _controller;
    _controller = null;
    controller?.removeListener(_controllerChanged);
    try {
      await cancelEvents;
    } catch (_) {
      // A detached native event stream does not prevent player disposal.
    }
    try {
      if (id != null) await _android?.dispose(id);
    } catch (_) {
      // The platform view or engine may already have released the player.
    } finally {
      if (controller != null) {
        await MediaSessionCoordinator.shared.disposeController(controller);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_setPlaying(false));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CallSessionCoordinator.shared.unregisterInterruption(this);
    unawaited(_release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    return CallbackShortcuts(
      bindings: {
        if (size != null)
          const SingleActivator(
            LogicalKeyboardKey.space,
            includeRepeats: false,
          ): () =>
              unawaited(_setPlaying(!_playing)),
        const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: NavoGlassAppBar(
            title: const SizedBox.shrink(),
            leading: NavoGlassIconButton.media(
              icon: const BackButtonIcon(),
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybePop(context),
            ),
          ),
          body: Center(
            child: _failed
                ? TextButton(
                    onPressed: () {
                      setState(() => _failed = false);
                      unawaited(_open());
                    },
                    child: Text(
                      '${AppStrings.t(AppStringKeys.videoPlayerLoadFailed)} · '
                      '${AppStrings.t(AppStringKeys.videoPlayerRetry)}',
                    ),
                  )
                : size == null
                ? const NavoBusyIndicator(foreground: Colors.white)
                : AspectRatio(
                    aspectRatio: size.aspectRatio,
                    child: _player != null
                        ? _android!.buildViewWithOptions(
                            platform.VideoViewOptions(playerId: _player!),
                          )
                        : VideoPlayer(_controller!),
                  ),
          ),
          bottomNavigationBar: size == null
              ? null
              : SafeArea(
                  child: NavoGlassIconButton.media(
                    size: 48,
                    iconSize: 32,
                    tooltip: AppStrings.t(
                      _playing ? 'musicPlayerPause' : 'musicPlayerPlay',
                    ),
                    onPressed: () => unawaited(_setPlaying(!_playing)),
                    icon: Icon(
                      _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
