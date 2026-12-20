import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../app/resource_recovery_coordinator.dart';
import '../../components/app_icons.dart';
import '../../components/navo_feedback.dart';
import '../../l10n/app_localizations.dart';
import '../../media/media_session_coordinator.dart';
import '../media_preview_policy.dart';

/// A controller only exists while this page and the app are active.
class LivePhotoPlayer extends StatefulWidget {
  const LivePhotoPlayer({
    super.key,
    required this.load,
    required this.placeholder,
  });
  final Future<File> Function() load;
  final Widget placeholder;
  @override
  State<LivePhotoPlayer> createState() => _LivePhotoPlayerState();
}

class _LivePhotoPlayerState extends State<LivePhotoPlayer>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  int _generation = 0;
  bool _failed = false;
  bool _foreground = true, _routeVisible = true, _windowVisible = true;
  StreamSubscription<bool>? _windowSubscription;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _windowVisible = ResourceRecoveryCoordinator.shared.isMainWindowVisible;
    _windowSubscription = ResourceRecoveryCoordinator
        .shared
        .onPreviewVisibilityChanged
        .listen((visible) {
          _windowVisible = visible;
          if (visible && _foreground && _routeVisible) {
            unawaited(_load());
          } else {
            unawaited(_release());
            if (mounted) setState(() {});
          }
        });
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (_foreground && supportsLocalVideoTexturePreview) unawaited(_load());
  }

  Future<void> _release() async {
    _generation++;
    final old = _controller;
    _controller = null;
    if (old != null) {
      await MediaSessionCoordinator.shared.disposeController(old);
    }
  }

  Future<void> _load() async {
    if (!_foreground ||
        !_windowVisible ||
        !_routeVisible ||
        !supportsLocalVideoTexturePreview) {
      return;
    }
    final generation = ++_generation;
    VideoPlayerController? controller;
    try {
      final file = await widget.load();
      if (!mounted ||
          generation != _generation ||
          !_foreground ||
          !_routeVisible) {
        return;
      }
      controller = MediaSessionCoordinator.shared.createFileController(
        file.path,
      );
      await controller.initialize();
      await controller.setVolume(0);
      await controller.setLooping(true);
      if (!mounted ||
          generation != _generation ||
          !_foreground ||
          !_routeVisible) {
        await MediaSessionCoordinator.shared.disposeController(controller);
        return;
      }
      setState(() {
        _controller = controller;
        _failed = false;
      });
      await controller.play();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          if (identical(_controller, controller)) _controller = null;
          _failed = true;
        });
      }
      if (controller != null) {
        await MediaSessionCoordinator.shared.disposeController(controller);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (visible == _routeVisible) return;
    _routeVisible = visible;
    if (visible && _foreground) {
      unawaited(_load());
    } else {
      unawaited(_release());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _windowVisible && _routeVisible) {
      unawaited(_load());
    } else {
      unawaited(_release());
      setState(() {});
    }
  }

  @override
  void dispose() {
    _windowSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!supportsLocalVideoTexturePreview) {
      return Stack(
        fit: StackFit.expand,
        children: [
          widget.placeholder,
          Positioned(
            top: 64,
            left: 16,
            right: 16,
            child: Text(
              AppStrings.t('mediaStaticPreview'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                backgroundColor: Colors.black54,
              ),
            ),
          ),
        ],
      );
    }
    final controller = _controller;
    if (controller != null) {
      return Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio,
          child: VideoPlayer(controller),
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.placeholder,
        Center(
          child: _failed
              ? TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.black87,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(NavoGlyph.arrowsRotate),
                  onPressed: () {
                    setState(() => _failed = false);
                    unawaited(_load());
                  },
                  label: Text(AppStrings.t('galleryLiveFailed')),
                )
              : _foreground
              ? const NavoBusyIndicator(foreground: Colors.white)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
