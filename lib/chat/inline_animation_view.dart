import 'package:flutter/material.dart';

import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../media/shared_animation.dart';
import '../media/shared_video_animation_repository.dart';
import '../tdlib/td_models.dart';
import 'shared_video_animation_view.dart';

class InlineAnimationView extends StatelessWidget {
  const InlineAnimationView({
    super.key,
    required this.file,
    this.thumb,
    this.fallbackWidget,
    this.cornerRadius = 12,
    this.fit = BoxFit.cover,
    this.onReady,
    this.active = true,
    this.playbackMode,
    this.owner = MediaSessionOwner.inlineChat,
    this.textureBudget,
    this.allowUploadingLocalPath = false,
    this.allowChannelUploadSource = false,
    this.preferCompletedPath = false,
  });

  final TdFileRef file;
  final TdFileRef? thumb;
  final Widget? fallbackWidget;
  final double cornerRadius;
  final BoxFit fit;
  final VoidCallback? onReady;
  final bool active;
  final MediaSessionOwner owner;
  final Size? textureBudget;
  final bool allowUploadingLocalPath;
  final bool allowChannelUploadSource;
  final bool preferCompletedPath;
  final AnimationPlaybackMode? playbackMode;

  @override
  Widget build(BuildContext context) => SharedVideoAnimationView(
    file: file,
    fallback: thumb,
    fallbackWidget: fallbackWidget,
    allowUploadingLocalPath: allowUploadingLocalPath,
    allowChannelUploadSource: allowChannelUploadSource,
    preferCompletedPath: preferCompletedPath,
    // TDLib's `animation` objects (including the UI category Telegram calls
    // GIF) are silent MPEG4 videos. The same bounded native pool also detects
    // actual GIF89a files; no separate Flutter animated-image cache is needed.
    format: SharedAnimationFormat.mpeg4,
    owner: owner,
    active: active,
    mode: playbackMode ?? AnimationPlaybackMode.loop,
    fit: fit,
    cornerRadius: cornerRadius,
    textureBudget: textureBudget,
    onReady: onReady,
  );
}

int get activeInlineAnimationDecoderCount =>
    SharedVideoAnimationRepository.shared.debugSnapshot['decoderContexts'] ?? 0;
int get queuedInlineAnimationDecoderCount =>
    SharedVideoAnimationRepository.shared.debugSnapshot['queuedSources'] ?? 0;
int inlineAnimationStaticFallbackCount = 0;
int inlineAnimationStaleCallbackCount = 0;
