import 'package:flutter/material.dart';

import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_animation.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/td_models.dart';
import 'shared_video_animation_view.dart';

class VideoStickerView extends StatelessWidget {
  const VideoStickerView({
    super.key,
    required this.file,
    this.fallback,
    this.fallbackWidget,
    this.onReady,
    this.onCompleted,
    this.active = true,
    this.loop = true,
    this.playbackMode,
    this.owner = MediaSessionOwner.chatSticker,
  });

  final TdFileRef file;
  final TdFileRef? fallback;
  final Widget? fallbackWidget;
  final VoidCallback? onReady;
  final VoidCallback? onCompleted;
  final bool active;
  final bool loop;
  final AnimationPlaybackMode? playbackMode;
  final MediaSessionOwner owner;

  @override
  Widget build(BuildContext context) => SharedVideoAnimationView(
    file: file,
    fallback: fallback,
    fallbackWidget: fallbackWidget,
    format: SharedAnimationFormat.webm,
    owner: owner,
    active: active,
    mode:
        playbackMode ??
        (loop
            ? AnimationPlaybackMode.loop
            : AnimationPlaybackMode.oncePerVisibility),
    onReady: onReady,
    onCompleted: onCompleted,
  );
}

int get activeVideoStickerDecoderCount =>
    SharedVideoAnimationRepository.shared.debugSnapshot['decoderContexts'] ?? 0;
int get queuedVideoStickerDecoderCount =>
    SharedVideoAnimationRepository.shared.debugSnapshot['queuedSources'] ?? 0;
