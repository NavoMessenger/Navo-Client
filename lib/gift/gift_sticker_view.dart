//
//  gift_sticker_view.dart
//
//  Renders a gift sticker (animated / video / static) at a fixed size.
//

import 'package:flutter/material.dart';

import '../chat/animated_sticker_view.dart';
import '../chat/video_sticker_view.dart';
import '../components/app_icons.dart';
import '../components/photo_avatar.dart';
import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../theme/app_theme.dart';
import 'gift_models.dart';

typedef GiftPlaybackMode = AnimationPlaybackMode;

class GiftStickerView extends StatelessWidget {
  const GiftStickerView({
    super.key,
    required this.media,
    this.size = 96,
    this.active = true,
    this.static = false,
    this.loop = true,
    this.playbackMode,
  });

  final GiftStickerMedia? media;
  final double size;

  /// When false the sticker animation is paused / decoder released (used by
  /// gift-list visibility gating). Static fallbacks are unaffected.
  final bool active;

  /// Explicit static fallback for reduced-motion/export/measurement paths.
  /// Interactive gift lists keep this false and gate playback with [active].
  final bool static;
  final bool loop;
  final GiftPlaybackMode? playbackMode;

  @override
  Widget build(BuildContext context) {
    final m = media;
    if (m == null || !m.hasVisual) {
      return _placeholder(context);
    }
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final mode =
        playbackMode ??
        (static
            ? GiftPlaybackMode.static
            : loop
            ? GiftPlaybackMode.loop
            : GiftPlaybackMode.oncePerVisibility);
    final renderStatic = mode == GiftPlaybackMode.static || reduceMotion;
    final shouldLoop = mode == GiftPlaybackMode.loop;
    if (renderStatic) {
      final img = m.image;
      if (img == null) return _placeholder(context);
      return SizedBox(
        width: size,
        height: size,
        child: TDImage(photo: img, cornerRadius: 0),
      );
    }
    if (m.animated != null) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      return SizedBox(
        width: size,
        height: size,
        child: AnimatedStickerView(
          file: m.animated!,
          fallback: m.image,
          placeholder: _placeholder(context),
          active: active,
          lazyLoad: true,
          physicalSize: (size * dpr).ceil(),
          gift: true,
          loop: shouldLoop,
          playbackMode: mode,
        ),
      );
    }
    if (m.videoSticker != null) {
      return SizedBox(
        width: size,
        height: size,
        child: VideoStickerView(
          file: m.videoSticker!,
          fallback: m.image,
          fallbackWidget: _placeholder(context),
          owner: MediaSessionOwner.decorative,
          active: active,
          loop: shouldLoop,
          playbackMode: mode,
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: TDImage(photo: m.image, cornerRadius: 0),
    );
  }

  Widget _placeholder(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: AppIcon(
          HeroAppIcons.solidStar,
          size: size * 0.45,
          color: context.colors.action,
        ),
      ),
    );
  }
}
