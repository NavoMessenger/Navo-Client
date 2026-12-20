//
//  desktop_camera_capture_view.dart
//
//  Desktop composer camera: live preview + shutter (photo) / record (video).
//  Backed by package:camera + camera_desktop (macOS / Windows).
//

import '../components/app_icons.dart';
import '../theme/app_theme.dart';
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/desktop.dart';
import '../components/media_loading_backdrop.dart';
import '../components/toast.dart';
import '../platform/permission_settings_guide.dart';
import 'package:navo/components/navo_glass_components.dart';

enum DesktopCameraMode { photo, video }

/// Opens a desktop camera capture panel. Returns an absolute media path, or
/// `null` if the user cancels / capture fails.
Future<String?> openDesktopCameraCapture(
  BuildContext context, {
  required DesktopCameraMode mode,
  int maxVideoSeconds = 60,
}) {
  return showAdaptiveMediaRoute<String>(
    context: context,
    maxWidthFraction: 0.72,
    minWidth: 420,
    minHeight: 360,
    builder: (ctx) =>
        DesktopCameraCaptureView(mode: mode, maxVideoSeconds: maxVideoSeconds),
  );
}

class DesktopCameraCaptureView extends StatefulWidget {
  const DesktopCameraCaptureView({
    super.key,
    required this.mode,
    this.maxVideoSeconds = 60,
  });

  final DesktopCameraMode mode;
  final int maxVideoSeconds;

  @override
  State<DesktopCameraCaptureView> createState() =>
      _DesktopCameraCaptureViewState();
}

class _DesktopCameraCaptureViewState extends State<DesktopCameraCaptureView> {
  CameraController? _controller;
  String? _error;
  bool _busy = false;
  bool _recording = false;
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  bool get _isVideo => widget.mode == DesktopCameraMode.video;

  int get _maxSeconds => widget.maxVideoSeconds.clamp(3, 120);

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      if (await PermissionSettingsGuide.wasDenied(DevicePermission.camera)) {
        if (!mounted) return;
        setState(
          () => _error = AppStrings.t(AppStringKeys.desktopCameraUnavailable),
        );
        await PermissionSettingsGuide.show(
          context,
          DevicePermission.camera,
          onReturn: () async {
            if (!mounted ||
                await PermissionSettingsGuide.wasDenied(
                  DevicePermission.camera,
                )) {
              return;
            }
            await _init();
          },
        );
        return;
      }
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(
          () => _error = AppStrings.t(AppStringKeys.desktopCameraUnavailable),
        );
        return;
      }
      final preferred = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        preferred,
        ResolutionPreset.high,
        enableAudio: _isVideo,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.description?.trim().isNotEmpty == true
            ? e.description!
            : AppStrings.t(AppStringKeys.desktopCameraUnavailable);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = AppStrings.t(AppStringKeys.desktopCameraUnavailable);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    final c = _controller;
    _controller = null;
    unawaited(c?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  void _close([String? path]) {
    if (!mounted) return;
    Navigator.of(context).pop(path);
  }

  Future<void> _onShutter() async {
    if (_busy) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (_isVideo) {
      if (_recording) {
        await _stopRecording();
      } else {
        await _startRecording();
      }
      return;
    }

    setState(() => _busy = true);
    try {
      final file = await controller.takePicture();
      if (!mounted) return;
      _close(file.path);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(
        context,
        e.description?.trim().isNotEmpty == true
            ? e.description!
            : AppStrings.t(AppStringKeys.composerCamera),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, AppStrings.t(AppStringKeys.composerCamera));
    }
  }

  Future<void> _startRecording() async {
    final controller = _controller;
    if (controller == null || _recording) return;
    setState(() => _busy = true);
    try {
      await controller.startVideoRecording();
      if (!mounted) return;
      _elapsed = Duration.zero;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final next = _elapsed + const Duration(seconds: 1);
        setState(() => _elapsed = next);
        if (next.inSeconds >= _maxSeconds) {
          unawaited(_stopRecording());
        }
      });
      setState(() {
        _recording = true;
        _busy = false;
      });
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(
        context,
        e.description?.trim().isNotEmpty == true
            ? e.description!
            : AppStrings.t(AppStringKeys.composerCamera),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, AppStrings.t(AppStringKeys.composerCamera));
    }
  }

  Future<void> _stopRecording() async {
    final controller = _controller;
    if (controller == null || !_recording) return;
    _timer?.cancel();
    _timer = null;
    setState(() {
      _busy = true;
      _recording = false;
    });
    try {
      final file = await controller.stopVideoRecording();
      if (!mounted) return;
      _close(file.path);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(
        context,
        e.description?.trim().isNotEmpty == true
            ? e.description!
            : AppStrings.t(AppStringKeys.composerCamera),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, AppStrings.t(AppStringKeys.composerCamera));
    }
  }

  String _formatElapsed(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final title = _isVideo
        ? AppStringKeys.mediaSendRecordVideo.l10n(context)
        : AppStringKeys.mediaSendTakePhoto.l10n(context);

    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): EscapeIntent(),
      },
      child: Actions(
        actions: {
          EscapeIntent: CallbackAction<EscapeIntent>(
            onInvoke: (_) {
              if (_recording) {
                unawaited(_stopRecording());
              } else {
                _close();
              }
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: ColoredBox(
            color: Colors.black,
            child: Column(
              children: [
                _header(title),
                Expanded(child: _body()),
                _footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(String title) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          const SizedBox(width: 8),
          NavoGlassIconButton.media(
            tooltip: AppStringKeys.countryPickerCancel.l10n(context),
            onPressed: _busy && !_recording
                ? null
                : () {
                    if (_recording) {
                      unawaited(_stopRecording());
                    } else {
                      _close();
                    }
                  },
            icon: const Icon(NavoGlyph.xmark, color: Colors.white70),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _body() {
    final error = _error;
    if (error != null) {
      return MediaLoadingBackdrop(
        seed: widget.mode.index,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return MediaLoadingBackdrop(
        seed: widget.mode.index,
        child: const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white70,
            ),
          ),
        ),
      );
    }

    Widget preview = CameraPreview(controller);
    // camera_desktop: Windows preview is not mirrored natively.
    if (Platform.isWindows) {
      preview = Transform.flip(flipX: true, child: preview);
    }

    final aspect = controller.value.aspectRatio;
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: aspect <= 0 ? 16 / 9 : aspect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: preview,
            ),
          ),
        ),
        if (_recording)
          Positioned(
            top: 16,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFF3B30),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatElapsed(_elapsed),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _footer() {
    final recording = _recording;
    return SizedBox(
      height: 110,
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: (_controller == null || _error != null || _busy)
              ? null
              : () => unawaited(_onShutter()),
          child: AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 160),
            ),
            width: recording ? 68 : 72,
            height: recording ? 68 : 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 4),
            ),
            alignment: Alignment.center,
            child: AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 160),
              ),
              width: recording ? 28 : 56,
              height: recording ? 28 : 56,
              decoration: BoxDecoration(
                color: _isVideo ? const Color(0xFFFF3B30) : Colors.white,
                borderRadius: BorderRadius.circular(recording ? 6 : 28),
              ),
              child: _busy && !recording
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black54,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
