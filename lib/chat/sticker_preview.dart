//
//  sticker_preview.dart
//
//  Renders a StickerItem at preview size, animated by format: .tgs → Lottie,
//  .webm → VideoStickerView where supported or TDLib's thumbnail fallback,
//  .webp/other → its static thumbnail. Shared by the sticker picker grid, the
//  set-icon tabs, and the 表情详情 set-detail page.
//

import 'package:flutter/material.dart';

import '../components/photo_avatar.dart'; // TDImage
import '../media/media_session_coordinator.dart';
import '../tdlib/td_models.dart';
import 'animated_sticker_view.dart';
import 'sticker_item.dart';
import 'video_sticker_view.dart';

class StickerPreview extends StatelessWidget {
  const StickerPreview({
    super.key,
    required this.item,
    this.cornerRadius = 6,
    this.staticOnly = false,
    this.active = true,
    this.owner = MediaSessionOwner.chatPreview,
  });
  final StickerItem item;
  final double cornerRadius;

  /// When true, never download/decode full .tgs/.webm — thumb or emoji only.
  /// Used by the composer sticker picker for snappy open.
  final bool staticOnly;
  final bool active;
  final MediaSessionOwner owner;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    // The enclosing picker cell owns selection. A thumbnail's retry control
    // must not win the gesture arena and swallow a tap intended to send.
    child: _buildPreview(context),
  );

  Widget _buildPreview(BuildContext context) {
    if (staticOnly) {
      if (item.thumb != null) {
        return TDImage(
          photo: item.thumb,
          cornerRadius: cornerRadius,
          fit: BoxFit.contain,
        );
      }
      return Center(
        child: Text(
          item.emoji.isEmpty ? '🎴' : item.emoji,
          style: const TextStyle(fontSize: 30),
        ),
      );
    }
    final file = item.file ?? TdFileRef(id: item.id);
    if (item.isAnimated) {
      return AnimatedStickerView(
        file: file,
        fallback: item.thumb?.id == item.id ? null : item.thumb,
        active: active,
        lazyLoad: true,
        physicalSize: 128,
      );
    }
    if (item.isVideo) {
      final fallback = item.thumb?.id == item.id ? null : item.thumb;
      if (fallback != null) {
        return VideoStickerView(
          file: file,
          fallback: fallback,
          active: active,
          owner: owner,
        );
      }
      return Center(
        child: Text(
          item.emoji.isEmpty ? '🎴' : item.emoji,
          style: const TextStyle(fontSize: 30),
        ),
      );
    }
    if (item.thumb != null) {
      return TDImage(
        photo: item.thumb,
        cornerRadius: cornerRadius,
        fit: BoxFit.contain,
      );
    }
    return Center(
      child: Text(
        item.emoji.isEmpty ? '🎴' : item.emoji,
        style: const TextStyle(fontSize: 30),
      ),
    );
  }
}
