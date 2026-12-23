//
//  sticker_item.dart
//
//  A pickable sticker or custom emoji (from the user's sets / favorites), passed
//  to ChatViewModel.sendSticker or inserted inline into the composer. Port of
//  the Swift `StickerItem`, extended with `customEmojiId` for premium emoji.
//

import '../tdlib/td_models.dart';

class StickerItem {
  const StickerItem({
    required this.id,
    this.remoteId,
    this.file,
    required this.width,
    required this.height,
    required this.emoji,
    this.isAnimated = false,
    this.isVideo = false,
    this.thumb,
    this.customEmojiId = 0,
  });

  /// TDLib may return an empty remote ID even when the file ID is usable.
  Map<String, dynamic> get inputFile => remoteId != null && remoteId!.isNotEmpty
      ? {'@type': 'inputFileRemote', 'id': remoteId}
      : {'@type': 'inputFileId', 'id': id};

  /// TDLib's pinned schema wraps the file and dimensions in inputSticker.
  Map<String, dynamic> get inputMessageContent => {
    '@type': 'inputMessageSticker',
    'sticker': {
      '@type': 'inputSticker',
      'sticker': inputFile,
      'width': width,
      'height': height,
    },
    'emoji': emoji,
  };

  final int id;
  final String? remoteId;
  final TdFileRef? file;
  final int width;
  final int height;
  final String emoji; // associated standard emoji (custom-emoji fallback)
  final bool isAnimated; // .tgs (Lottie)
  final bool isVideo; // .webm (VP9 video sticker)
  final TdFileRef? thumb; // for display in the picker
  final int customEmojiId; // custom_emoji_id (premium emoji), or 0 if regular
}
