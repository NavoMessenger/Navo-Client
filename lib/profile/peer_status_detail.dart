//
//  peer_status_detail.dart
//
//  Routes a tap on a peer's name-line status to the correct detail surface.
//

import 'package:flutter/material.dart';

import '../gift/upgraded_gift_detail_view.dart';
import 'emoji_status_detail_sheet.dart';

Future<void> showPeerStatusDetail(
  BuildContext context, {
  required String ownerName,
  required int emojiStatusId,
  String giftName = '',
  bool isCollectible = false,
  bool isOwner = false,
}) async {
  if (isCollectible && giftName.trim().isNotEmpty) {
    await openUpgradedGiftDetail(
      context,
      giftName: giftName.trim(),
      isOwner: isOwner,
    );
    return;
  }
  await showEmojiStatusDetailSheet(
    context,
    ownerName: ownerName,
    emojiStatusId: emojiStatusId,
  );
}
