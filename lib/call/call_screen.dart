//
//  call_screen.dart
//
//  Full-screen 1:1 call UI driven by a `CallManager`, styled after the reference app's voice /
//  video call screens: a blurred-avatar backdrop, a large rounded-square avatar
//  with name + status, the端到端 verification emojis, and a row of frosted
//  translucent controls (mute / speaker / camera) over a red 挂断 — with
//  green 接听 / red 拒绝 for an incoming call. Video calls fill the screen with
//  the remote feed and a small local preview (PiP).
//

import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';

import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import '../app/independent_window_coordinator.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart'
    show NavoGlassAction, showNavoGlassActionSheet;
import '../components/media_loading_backdrop.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../components/photo_avatar.dart'; // PhotoAvatar + TDImage
import '../components/toast.dart';
import '../platform/permission_settings_guide.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'call_action_control.dart';
import 'call_device_policy.dart';
import 'call_duration_text.dart';
import 'call_manager.dart';
import 'call_media_engine.dart';
import 'call_video_view.dart';
import 'group/group_call_screen_picker.dart';
import 'mobile_screen_consent.dart';
import 'tgcalls_media_engine.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.manager,
    this.compactOverlay = false,
  });
  final CallManager manager;
  final bool compactOverlay;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  bool _screenShareAttempted = false;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Size?>(
    valueListenable: TgcallsMediaEngine.remoteVideoSize,
    builder: (context, remoteSize, _) => _buildCall(context, remoteSize),
  );

  Widget _buildCall(BuildContext context, Size? remoteSize) {
    final call = widget.manager.call;
    if (call == null) return const SizedBox.shrink();
    final connected =
        call.phase == CallPhase.active || call.phase == CallPhase.reconnecting;
    final isVideoActive =
        connected &&
        (call.isVideo ||
            widget.manager.isVideoEnabled ||
            widget.manager.isScreenSharing ||
            remoteSize != null);
    final windows = IndependentWindowCoordinator.instance;
    if (widget.compactOverlay) return _compactCall(call, isVideoActive);
    if (isVideoActive &&
        windows.pictureInPictureOwner == PictureInPictureOwner.videoCall &&
        windows.systemPictureInPictureActive) {
      return ColoredBox(
        color: Colors.black,
        child: CallVideoView(
          key: ValueKey('remote-${widget.manager.generation}'),
          role: 'remote',
        ),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _backdrop(call, isVideoActive),
          // Local camera preview (PiP) during a video call.
          if (isVideoActive) _localPreview(),
          // Flip front/back camera while the camera is on (mobile).
          if (isVideoActive &&
              widget.manager.isVideoEnabled &&
              CallVideoView.supportsCameraFlip)
            Positioned(top: 54, left: 16, child: _flipCameraButton()),
          if (isVideoActive)
            Positioned(top: 54, right: 16, child: _pictureInPictureButton()),
          SafeArea(
            child: Column(
              children: [
                SizedBox(height: isVideoActive ? 12 : 56),
                _header(call, compact: isVideoActive),
                if (!isVideoActive &&
                    call.phase == CallPhase.active &&
                    call.emojis.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: _secureRow(call.emojis),
                  ),
                const Spacer(),
                if (widget.manager.busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                if (widget.manager.mediaError != null)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                      child: Text(
                        widget.manager.mediaError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: .35),
                          borderRadius: BorderRadius.circular(28),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 14,
                          ),
                          child: _controls(call),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _compactCall(ActiveCall call, bool isVideoActive) {
    return Material(
      color: Colors.black,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      elevation: 12,
      child: InkWell(
        onTap: IndependentWindowCoordinator.instance.expandMobileCallOverlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isVideoActive)
              CallVideoView(
                key: ValueKey('remote-${widget.manager.generation}'),
                role: 'remote',
              )
            else
              _backdrop(call, false),
            if (widget.manager.mediaError != null)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    widget.manager.mediaError!,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            Positioned(
              left: 12,
              right: 46,
              bottom: 10,
              child: Text(
                call.peerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Positioned(
              right: 6,
              bottom: 4,
              child: NavoGlassIconButton.media(
                tooltip: AppStrings.t(AppStringKeys.callHangUp),
                onPressed: widget.manager.end,
                tint: AppTheme.dangerFill,
                icon: Icon(HeroAppIcons.phoneSlash.data, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pictureInPictureButton() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final remote = TgcallsMediaEngine.remoteVideoSize.value;
        final ratio = remote == null || remote.height <= 0
            ? 16 / 9
            : remote.width / remote.height;
        await IndependentWindowCoordinator.instance.enterCallPictureInPicture(
          aspectRatio: ratio,
        );
      },
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: const Icon(
          Icons.picture_in_picture_alt_rounded,
          size: 22,
          color: Colors.white,
        ),
      ),
    );
  }

  /// the reference app's blurred-avatar backdrop (falls back to a dark gradient). For an active
  /// video call this is the (placeholder) remote feed area.
  Widget _backdrop(ActiveCall call, bool isVideoActive) {
    final hasPhoto = call.peerPhoto != null;
    final strength = context.watch<ThemeController>().glassStrengthFactor;
    final sigma = AppGlassBlur.thick(context, strength);
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaLoadingBackdrop(
          seed: call.peerUserId,
          image: call.peerPhoto?.miniThumb == null
              ? null
              : MemoryImage(call.peerPhoto!.miniThumb!),
          scrim: 0.18,
        ),
        if (hasPhoto)
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: Transform.scale(
              scale: 1.04,
              child: TDImage(photo: call.peerPhoto, cornerRadius: 0),
            ),
          ),
        // Keep the avatar/gradient visible until native reports a decoded
        // frame. CallVideoView itself enforces that first-frame barrier.
        // Allocate reception during voice calls too: the peer can enable a
        // camera later, and native frame metadata must not depend on this view.
        if (call.phase == CallPhase.active ||
            call.phase == CallPhase.reconnecting)
          CallVideoView(
            key: ValueKey('remote-${widget.manager.generation}'),
            role: 'remote',
          ),
        // Darkening scrim so white text/controls stay legible.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.black.withValues(alpha: isVideoActive ? 0.35 : 0.45),
                Colors.black.withValues(alpha: isVideoActive ? 0.55 : 0.7),
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ],
    );
  }

  Widget _localPreview() {
    // Show our own camera/screen feed when it's on; otherwise a placeholder.
    final showVideo =
        widget.manager.isVideoEnabled ||
        (widget.manager.isScreenSharing && CallDevicePolicy.current.desktop);
    return Positioned(
      top: 56,
      right: 16,
      child: Container(
        width: 96,
        height: 132,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: showVideo
                  ? CallVideoView(
                      key: ValueKey('local-${widget.manager.generation}'),
                      role: 'local',
                    )
                  : Center(
                      child: AppIcon(
                        widget.manager.isScreenSharing
                            ? HeroAppIcons.computerDesktop
                            : HeroAppIcons.video,
                        color: Colors.white.withValues(alpha: 0.5),
                        size: 26,
                      ),
                    ),
            ),
            Positioned(
              left: 4,
              right: 4,
              bottom: 4,
              child: Text(
                AppStrings.t(
                  widget.manager.isScreenSharing
                      ? AppStringKeys.callScreenShare
                      : AppStringKeys.callCamera,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _flipCameraButton() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.manager.busy ? null : widget.manager.switchCamera,
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: const AppIcon(
          HeroAppIcons.rotate,
          size: 22,
          color: Colors.white,
        ),
      ),
    );
  }

  /// 摄像头 toggle: turning the camera ON first asks which lens to use;
  /// turning it OFF is immediate.
  Future<void> _onCameraToggle() async {
    final m = widget.manager;
    if (m.isVideoEnabled) {
      await m.disableVideo();
      return;
    }
    if (CallDevicePolicy.current.cameraSelection) {
      final epoch = m.generation;
      try {
        final devices = await m.listCameraDevices();
        if (!mounted || epoch != m.generation) return;
        if (devices.isEmpty) {
          showToast(context, 'groupCallError_camera_denied');
          return;
        }
        final id = await showNavoGlassActionSheet<String>(
          context: context,
          title: AppStringKeys.callSelectCamera,
          actions: devices
              .map(
                (d) => NavoGlassAction<String>(
                  label: d['name'].toString(),
                  value: d['id'].toString(),
                ),
              )
              .toList(),
        );
        if (id == null || !mounted || epoch != m.generation) return;
        await m.selectCamera(id);
        if (!mounted || epoch != m.generation) return;
      } catch (_) {
        if (mounted)
          showToast(context, 'groupCallError_media_operation_failed');
        return;
      }
    }
    await m.enableVideo(m.useFrontCamera);
    if (mounted && m.mediaError != null) showToast(context, m.mediaError!);
  }

  Future<void> _onScreenShareToggle() async {
    final m = widget.manager;
    if (m.isScreenSharing) {
      await m.stopScreenShare();
      return;
    }
    if (CallDevicePolicy.current.mobile) {
      final epoch = m.generation;
      if (!await confirmMobileScreenShare(context) ||
          !mounted ||
          epoch != m.generation) {
        return;
      }
      try {
        await m.startScreenShare(
          const ScreenSource(
            id: CallDevicePolicy.mobileScreen,
            name: '',
            isDisplay: true,
          ),
        );
      } catch (_) {
        if (mounted && epoch == m.generation) {
          showToast(context, AppStringKeys.callScreenShareFailed);
        }
      }
      return;
    }
    await _showScreenSourcePicker();
  }

  Future<void> _showScreenSourcePicker() async {
    if (_screenShareAttempted &&
        await PermissionSettingsGuide.explainPriorDenial(
          context,
          DevicePermission.screenRecording,
        )) {
      return;
    }
    _screenShareAttempted = true;
    List<ScreenSource> sources;
    try {
      sources = await widget.manager.listScreenSources();
    } catch (error) {
      debugPrint('Screen source enumeration failed: $error');
      if (mounted) showToast(context, AppStringKeys.callScreenShareFailed);
      return;
    }
    if (!mounted) return;
    if (sources.isEmpty) {
      showToast(context, AppStringKeys.callScreenShareNoSources);
      return;
    }
    final session = widget.manager.generation;
    final sourceId = await showNavoGlassDialog<String>(
      context: context,
      builder: (_) => GroupCallScreenPicker(
        sources: sources
            .map(
              (s) => <String, dynamic>{
                'id': s.id,
                'name': s.name,
                'isDisplay': s.isDisplay,
              },
            )
            .toList(),
        preview: widget.manager.screenSourcePreview,
        replacesCamera: widget.manager.isVideoEnabled,
      ),
    );
    if (!mounted || session != widget.manager.generation) return;
    final selected = sources.where((s) => s.id == sourceId).firstOrNull;
    if (selected == null || !mounted) return;
    try {
      await widget.manager.startScreenShare(selected);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.callScreenShareFailed);
    }
  }

  Widget _header(ActiveCall call, {required bool compact}) {
    final name = Text(
      call.peerName.isEmpty ? ' ' : call.peerName,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 18 : 26,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    );
    final statusStyle = TextStyle(
      fontSize: compact ? 13 : 15,
      color: Colors.white.withValues(alpha: 0.75),
    );
    final status =
        call.phase == CallPhase.active &&
            (widget.manager.mediaAvailable ||
                widget.manager.mediaError == null) &&
            !widget.manager.cameraWaitingForConnection
        ? CallDurationText(startedAt: call.startedAt, style: statusStyle)
        : Text(_statusLine(call), style: statusStyle);
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(children: [name, const SizedBox(height: 4), status]),
      );
    }
    return Column(
      children: [
        MotionCue(
          initial: true,
          event: call.phase,
          kind: MotionKind.call,
          child: PhotoAvatar(
            title: call.peerName,
            photo: call.peerPhoto,
            size: 104,
            square: true,
          ),
        ),
        const SizedBox(height: 18),
        name,
        const SizedBox(height: 8),
        status,
      ],
    );
  }

  String _statusLine(ActiveCall call) {
    final mediaError = widget.manager.mediaError;
    if (!widget.manager.mediaAvailable && mediaError != null) {
      return mediaError;
    }
    if (widget.manager.cameraWaitingForConnection) {
      return AppStrings.t('callCameraOnAfterConnect');
    }
    switch (call.phase) {
      case CallPhase.requesting:
      case CallPhase.ringingOutgoing:
        return AppStrings.t(AppStringKeys.callWaitingForInviteAccept);
      case CallPhase.ringingIncoming:
        return AppStrings.t(AppStringKeys.callIncomingCallInvite, {
          'value1': AppStrings.t(
            call.isVideo
                ? AppStringKeys.sharedMediaVideos
                : AppStringKeys.sharedMediaVoice,
          ),
        });
      case CallPhase.connecting:
        return AppStrings.t(AppStringKeys.callConnecting);
      case CallPhase.reconnecting:
        return AppStrings.t('groupCallPhase_reconnecting');
      case CallPhase.exchangingKeys:
        return AppStrings.t(AppStringKeys.callConnecting);
      case CallPhase.active:
        return _durationText(call.startedAt);
      case CallPhase.ending:
        return AppStrings.t(AppStringKeys.callEnded);
    }
  }

  String _durationText(DateTime? startedAt) {
    if (startedAt == null) return '00:00';
    final e = DateTime.now().difference(startedAt).inSeconds;
    final s = e < 0 ? 0 : e;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _secureRow(List<String> emojis) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in emojis.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(e, style: const TextStyle(fontSize: 22)),
            ),
          const SizedBox(width: 6),
          Text(
            AppStrings.t(AppStringKeys.callEndToEndEncrypted),
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls(ActiveCall call) {
    final m = widget.manager;
    if (call.phase == CallPhase.ringingIncoming) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _CallButton(
            icon: HeroAppIcons.phoneSlash.data,
            label: AppStrings.t(AppStringKeys.callDecline),
            background: AppTheme.dangerFill,
            onTap: m.end,
          ),
          _CallButton(
            icon: call.isVideo
                ? HeroAppIcons.video.data
                : HeroAppIcons.phone.data,
            label: AppStrings.t(AppStringKeys.callAccept),
            background: AppColors.light.success,
            onTap: m.accept,
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        NavoActionWrap(
          onMedia: true,
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            _CallToggle(
              icon: m.isMuted
                  ? HeroAppIcons.microphoneSlash.data
                  : HeroAppIcons.microphone.data,
              label: AppStrings.t(
                m.isMuted ? AppStringKeys.callUnmute : AppStringKeys.callMute,
              ),
              isOn: !m.isMuted,
              onTap: m.controlsEnabled && !m.busy ? m.toggleMute : null,
            ),
            _CallToggle(
              icon: HeroAppIcons.video.data,
              label: AppStrings.t(AppStringKeys.callCamera),
              isOn: m.isVideoEnabled,
              busy: m.pendingOperations.contains('camera'),
              onTap: m.cameraControlsEnabled && !m.busy
                  ? _onCameraToggle
                  : null,
            ),
            if (CallManager.supportsScreenShare &&
                (CallDevicePolicy.current.desktop || m.controlsEnabled))
              _CallToggle(
                icon: HeroAppIcons.computerDesktop.data,
                label: AppStrings.t(
                  m.isScreenSharing
                      ? AppStringKeys.callStopScreenShare
                      : AppStringKeys.callScreenShare,
                ),
                busy: m.pendingOperations.contains('screen'),
                isOn: m.isScreenSharing,
                onTap: m.controlsEnabled && !m.busy
                    ? () {
                        unawaited(_onScreenShareToggle());
                      }
                    : null,
              ),
            if (CallDevicePolicy.current.speakerToggle)
              _CallToggle(
                icon: HeroAppIcons.volumeHigh.data,
                label: AppStrings.t(AppStringKeys.callSpeakerphone),
                isOn: m.isSpeaker,
                onTap: m.controlsEnabled && !m.busy ? m.toggleSpeaker : null,
              ),
          ],
        ),
        const SizedBox(height: 30),
        _CallButton(
          icon: HeroAppIcons.phoneSlash.data,
          label: AppStrings.t(AppStringKeys.callHangUp),
          background: AppTheme.dangerFill,
          size: 66,
          onTap: m.end,
        ),
      ],
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.label,
    required this.background,
    this.size = 68,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color background;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: size,
          child: Tooltip(
            message: label,
            child: NavoGlassButton(
              onPressed: onTap,
              prominent: true,
              height: size,
              tint: background,
              foregroundColor: Colors.white,
              borderRadius: size / 2,
              child: Icon(icon, size: size * 0.42),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: Colors.white.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
  }
}

/// custom frosted translucent toggle (white when active). `hidden` keeps the
/// row balanced by reserving the slot without drawing the control.
class _CallToggle extends StatelessWidget {
  const _CallToggle({
    required this.icon,
    required this.label,
    required this.isOn,
    required this.onTap,
    this.busy = false,
  });
  final IconData icon;
  final String label;
  final bool isOn;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => CallActionControl(
    icon: icon,
    label: label,
    active: isOn,
    busy: busy,
    onPressed: onTap,
    onDarkMedia: true,
    size: 60,
  );
}
