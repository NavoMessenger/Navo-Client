//
//  call_video_view.dart
//
//  Cross-platform video surface for 1:1 calls.
//  Android embeds ntgcalls' TextureViewRenderer via PlatformView; desktop/iOS
//  use a Flutter Texture whose id is allocated by CallMediaPlugin.
//

import '../theme/app_theme.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tgcalls_media_engine.dart';
import 'call_device_policy.dart';

/// Renders either the remote fullscreen feed or the local PiP preview.
class CallVideoView extends StatefulWidget {
  const CallVideoView({super.key, required this.role});

  /// `'remote'` or `'local'`.
  final String role;

  static bool get usesPlatformView => CallDevicePolicy.current.androidVideoView;

  static bool get supportsCameraFlip => CallDevicePolicy.current.cameraFlip;

  @override
  State<CallVideoView> createState() => _CallVideoViewState();
}

class _CallVideoViewState extends State<CallVideoView> {
  int? _textureId;

  ValueNotifier<Size?> get _sizeNotifier => widget.role == 'local'
      ? TgcallsMediaEngine.localVideoSize
      : TgcallsMediaEngine.remoteVideoSize;

  @override
  void initState() {
    super.initState();
    if (!CallVideoView.usesPlatformView) {
      _allocTexture();
    }
  }

  Future<void> _allocTexture() async {
    final session = TgcallsMediaEngine.activeSession;
    final id = await TgcallsMediaEngine.createVideoTexture(widget.role);
    if (!mounted || session != TgcallsMediaEngine.activeSession) {
      if (id != null) {
        await TgcallsMediaEngine.disposeVideoTexture(id);
      }
      return;
    }
    setState(() => _textureId = id);
  }

  @override
  void dispose() {
    final id = _textureId;
    if (id != null) {
      TgcallsMediaEngine.disposeVideoTexture(id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Size?>(
      valueListenable: _sizeNotifier,
      builder: (context, frameSize, _) {
        final hasFrame =
            frameSize != null && frameSize.width > 0 && frameSize.height > 0;
        Widget frame = const SizedBox.expand(key: ValueKey('waiting'));
        if (hasFrame && CallVideoView.usesPlatformView) {
          frame = AndroidView(
            key: ValueKey('android-${widget.role}'),
            viewType: 'navo/video_view',
            creationParams: {'role': widget.role},
            creationParamsCodec: const StandardMessageCodec(),
          );
        } else if (hasFrame && _textureId != null) {
          frame = SizedBox.expand(
            key: ValueKey('texture-${widget.role}'),
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: frameSize.width,
                height: frameSize.height,
                child: Texture(textureId: _textureId!),
              ),
            ),
          );
        }
        return AnimatedSwitcher(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 180),
          ),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: frame,
        );
      },
    );
  }
}
