//
//  gif_thumb_view.dart
//
//  Visibility-gated GIF preview used by the composer grid and inline results.
//

import 'package:flutter/material.dart';

import '../components/photo_avatar.dart';
import '../media/media_session_coordinator.dart';
import '../theme/app_theme.dart';
import 'gif_store.dart';
import 'inline_animation_view.dart';

class GifThumbView extends StatelessWidget {
  const GifThumbView({
    super.key,
    required this.item,
    this.cornerRadius = 8,
    this.active = false,
  });

  final GifItem item;
  final double cornerRadius;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(cornerRadius);
    final still = item.stillThumb;
    final poster = still != null
        ? TDImage(photo: still, cornerRadius: cornerRadius, showProgress: true)
        : ColoredBox(
            color: context.colors.searchFill,
            child: Center(
              child: Text(
                'GIF',
                style: AppTextStyle.caption(context.colors.textSecondary),
              ),
            ),
          );
    final previewFile = item.videoThumb ?? item.file;
    final textureBudget = mediaPreviewTextureBudget(
      logicalWidth: 180,
      logicalHeight: 160,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final content = active && previewFile != null
        ? InlineAnimationView(
            file: previewFile,
            thumb: still,
            cornerRadius: cornerRadius,
            owner: MediaSessionOwner.chatPreview,
            textureBudget: textureBudget,
          )
        : poster;

    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          content,
          Positioned(
            right: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  'GIF',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
