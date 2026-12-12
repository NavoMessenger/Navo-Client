//
//  gift_wear.dart
//
//  Shared helpers: wear upgraded gift as emoji status (server-wide) or apply
//  local-only style. Dual-choice sheet remains for gift detail entry.
//

import 'package:flutter/widgets.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'local_gift_style_store.dart';

enum GiftStyleApplyMode { localOnly, wearNetwork }

enum GiftStyleTarget { profile, name, both }

/// Wear collectible as [emojiStatusTypeUpgradedGift] (visible to everyone).
Future<void> wearUpgradedGiftStatus(Map<String, dynamic> gift) async {
  final id = gift.int64('id') ?? 0;
  final modelId =
      gift
          .obj('model')
          ?.obj('sticker')
          ?.obj('full_type')
          ?.int64('custom_emoji_id') ??
      gift.obj('model')?.int64('custom_emoji_id') ??
      0;
  final symbolId =
      gift
          .obj('symbol')
          ?.obj('sticker')
          ?.obj('full_type')
          ?.int64('custom_emoji_id') ??
      0;
  final backdrop = gift.obj('backdrop')?.obj('colors');
  await TdClient.shared.query({
    '@type': 'setEmojiStatus',
    'emoji_status': {
      '@type': 'emojiStatus',
      'type': {
        '@type': 'emojiStatusTypeUpgradedGift',
        'upgraded_gift_id': id,
        'gift_title': gift.str('title') ?? '',
        'gift_name': gift.str('name') ?? '',
        'model_custom_emoji_id': modelId,
        'symbol_custom_emoji_id': symbolId,
        if (backdrop != null) 'backdrop_colors': backdrop,
      },
      'expiration_date': 0,
    },
  });
}

Future<Map<String, dynamic>?> fetchUpgradedGiftByName(String slug) async {
  final name = slug.trim();
  if (name.isEmpty) return null;
  final res = await TdClient.shared.query({
    '@type': 'getUpgradedGift',
    'name': name,
  });
  if (res.type == 'error') return null;
  return res;
}

Future<void> applyLocalGiftStyle(
  BuildContext context,
  Map<String, dynamic> gift, {
  required GiftStyleTarget target,
}) async {
  try {
    await LocalGiftStyleStore.shared.applyFromUpgradedGift(
      gift,
      forProfile:
          target == GiftStyleTarget.profile || target == GiftStyleTarget.both,
      forName: target == GiftStyleTarget.name || target == GiftStyleTarget.both,
    );
    if (!context.mounted) return;
    showToast(context, AppStrings.t(AppStringKeys.peerColorGiftLocalApplied));
  } catch (e) {
    if (!context.mounted) return;
    showToast(context, e.toString());
  }
}

/// Sheet: local-only vs wear as status (gift detail / mixed entry points).
Future<GiftStyleApplyMode?> showGiftStyleApplySheet(
  BuildContext context, {
  required GiftStyleTarget target,
  bool allowNetwork = true,
  bool autoLocalIfNoNetwork = true,
}) {
  if (!allowNetwork && autoLocalIfNoNetwork) {
    return Future.value(GiftStyleApplyMode.localOnly);
  }
  return showNavoGlassActionSheet<GiftStyleApplyMode>(
    context: context,
    title: AppStringKeys.peerColorGiftApplyTitle,
    message: allowNetwork
        ? AppStringKeys.peerColorGiftApplyMessage
        : AppStringKeys.peerColorGiftCatalogPreviewHint,
    cancelText: AppStringKeys.peerColorCancel,
    actions: [
      const NavoGlassAction(
        label: AppStringKeys.peerColorGiftApplyLocal,
        value: GiftStyleApplyMode.localOnly,
      ),
      if (allowNetwork)
        const NavoGlassAction(
          label: AppStringKeys.peerColorGiftApplyNetwork,
          value: GiftStyleApplyMode.wearNetwork,
        ),
    ],
  );
}

Future<void> applyUpgradedGiftWithChoice(
  BuildContext context,
  Map<String, dynamic> gift, {
  required GiftStyleTarget target,
  bool allowNetwork = true,
}) async {
  final mode = await showGiftStyleApplySheet(
    context,
    target: target,
    allowNetwork: allowNetwork,
  );
  if (mode == null || !context.mounted) return;
  try {
    if (mode == GiftStyleApplyMode.localOnly) {
      await LocalGiftStyleStore.shared.applyFromUpgradedGift(
        gift,
        forProfile:
            target == GiftStyleTarget.profile || target == GiftStyleTarget.both,
        forName:
            target == GiftStyleTarget.name || target == GiftStyleTarget.both,
      );
      if (!context.mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.peerColorGiftLocalApplied));
    } else {
      await wearUpgradedGiftStatus(gift);
      if (!context.mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.giftWearSuccess));
    }
  } catch (e) {
    if (!context.mounted) return;
    showToast(context, e.toString());
  }
}
