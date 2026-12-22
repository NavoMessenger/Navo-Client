//
//  upgraded_gift_detail_view.dart
//
//  Official-style collectible gift detail as a modal bottom sheet (same
//  presentation pattern as emoji status detail): patterned header, attribute
//  table, value with correct currency formatting, owner actions via ⋯ menu.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:navo/components/app_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/telegram_rich_text.dart';
import '../chat/custom_emoji.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/glass_popup_menu.dart';
import '../components/photo_avatar.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../contacts/contact_picker_view.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'gift_backdrop.dart';
import 'gift_models.dart';
import 'gift_picker_view.dart';
import 'gift_purchase_offer_sheet.dart';
import 'gift_sticker_view.dart';
import 'gift_wear.dart';
import 'stars_balance.dart';
import 'package:navo/app/navo_router.dart';

/// Opens collectible detail by unique gift slug (`upgradedGift.name`).
typedef GiftDetailChangeSet = PresentationChangeSet<ReceivedGiftItem>;

Future<GiftDetailChangeSet> openUpgradedGiftDetail(
  BuildContext context, {
  required String giftName,
  ReceivedGiftItem? received,
  bool isOwner = false,
  PresentationChangeTracker<ReceivedGiftItem>? changeTracker,
}) async {
  final tracker =
      changeTracker ?? PresentationChangeTracker<ReceivedGiftItem>();
  if (giftName.trim().isEmpty && received == null) return tracker.snapshot;
  await showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => UpgradedGiftDetailSheet(
      giftName: giftName.trim().isEmpty
          ? (received?.upgradedGiftName ?? '')
          : giftName.trim(),
      received: received,
      isOwner: isOwner,
      changeTracker: tracker,
    ),
  );
  return tracker.snapshot;
}

/// Opens the best detail surface for a received gift.
Future<GiftDetailChangeSet> openReceivedGiftDetail(
  BuildContext context, {
  required ReceivedGiftItem gift,
  required bool isOwner,
  Future<void> Function(ReceivedGiftItem gift)? onChanged,
}) async {
  final tracker = PresentationChangeTracker<ReceivedGiftItem>();
  if (gift.isUpgraded && gift.upgradedGiftName.isNotEmpty) {
    await openUpgradedGiftDetail(
      context,
      giftName: gift.upgradedGiftName,
      received: gift,
      isOwner: isOwner,
      changeTracker: tracker,
    );
    return tracker.snapshot;
  }
  return showRegularGiftDetailSheet(
    context,
    gift: gift,
    isOwner: isOwner,
    onChanged: onChanged,
    changeTracker: tracker,
  );
}

Future<GiftDetailChangeSet> showRegularGiftDetailSheet(
  BuildContext context, {
  required ReceivedGiftItem gift,
  required bool isOwner,
  Future<void> Function(ReceivedGiftItem gift)? onChanged,
  PresentationChangeTracker<ReceivedGiftItem>? changeTracker,
}) async {
  final tracker =
      changeTracker ?? PresentationChangeTracker<ReceivedGiftItem>();
  await showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (ctx) => _RegularGiftSheet(
      gift: gift,
      isOwner: isOwner,
      onChanged: onChanged,
      changeTracker: tracker,
    ),
  );
  return tracker.snapshot;
}

/// Format gift value. Prefer USD cents from `upgradedGift.value_usd_amount`.
String? formatUpgradedGiftValue({
  Map<String, dynamic>? gift,
  Map<String, dynamic>? valueInfo,
}) {
  final usdCents =
      gift?.int64('value_usd_amount') ?? gift?.integer('value_usd_amount') ?? 0;
  if (usdCents > 0) {
    final dollars = usdCents / 100.0;
    return NumberFormat.currency(locale: 'en_US', symbol: '\$').format(dollars);
  }

  final currency =
      (valueInfo?.str('currency') ?? gift?.str('value_currency') ?? '')
          .trim()
          .toUpperCase();
  final amount =
      valueInfo?.int64('value') ??
      valueInfo?.integer('value') ??
      gift?.int64('value_amount') ??
      gift?.integer('value_amount') ??
      0;
  if (amount <= 0 || currency.isEmpty) return null;

  // TDLib amounts are in the smallest currency unit (cents for USD/EUR…).
  final major = amount / 100.0;
  try {
    return NumberFormat.simpleCurrency(name: currency).format(major);
  } catch (_) {
    return '$currency ${major.toStringAsFixed(2)}';
  }
}

String formatRarity(Map<String, dynamic>? rarity) {
  if (rarity == null) return '';
  switch (rarity.type) {
    case 'upgradedGiftAttributeRarityPerMille':
      final pm = rarity.integer('per_mille') ?? 0;
      if (pm <= 0) return '';
      final pct = pm / 10.0;
      return pct == pct.roundToDouble()
          ? '${pct.toInt()}%'
          : '${pct.toStringAsFixed(1)}%';
    case 'upgradedGiftAttributeRarityUncommon':
      return AppStrings.t(AppStringKeys.giftRarityUncommon);
    case 'upgradedGiftAttributeRarityRare':
      return AppStrings.t(AppStringKeys.giftRarityRare);
    case 'upgradedGiftAttributeRarityEpic':
      return AppStrings.t(AppStringKeys.giftRarityEpic);
    case 'upgradedGiftAttributeRarityLegendary':
      return AppStrings.t(AppStringKeys.giftRarityLegendary);
    default:
      return '';
  }
}

/// Shared bottom-sheet frame for gift detail sheets: a height cap that sizes
/// the sheet to its content (≤ [maxHeight]). No status-bar inset is needed —
/// the content-sized modal sheet is bottom-anchored and floats above the
/// previous screen, so an empty glass strip must not be added at the top.
class _GiftSheetFrame extends StatelessWidget {
  const _GiftSheetFrame({required this.child, this.maxHeight});

  final Widget child;
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    final material = SafeArea(top: false, child: child);
    final body = maxHeight != null
        ? ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight!),
            child: material,
          )
        : material;
    return body;
  }
}

class UpgradedGiftDetailSheet extends StatefulWidget {
  const UpgradedGiftDetailSheet({
    super.key,
    required this.giftName,
    this.received,
    this.isOwner = false,
    required this.changeTracker,
  });

  final String giftName;
  final ReceivedGiftItem? received;
  final bool isOwner;
  final PresentationChangeTracker<ReceivedGiftItem> changeTracker;

  @override
  State<UpgradedGiftDetailSheet> createState() =>
      _UpgradedGiftDetailSheetState();
}

class _UpgradedGiftDetailSheetState extends State<UpgradedGiftDetailSheet> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _gift;
  Map<String, dynamic>? _value;
  ReceivedGiftItem? _received;
  String _ownerName = '';
  TdFileRef? _ownerPhoto;

  @override
  void initState() {
    super.initState();
    _received = widget.received;
    unawaited(StarsBalance.shared.ensureStarted());
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final name = widget.giftName.isNotEmpty
          ? widget.giftName
          : (_received?.upgradedGiftName ?? '');
      if (name.isEmpty) {
        if (_received != null && _received!.canBeUpgraded) {
          if (!mounted) return;
          setState(() => _loading = false);
          return;
        }
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = AppStrings.t(AppStringKeys.giftDetailLoadFailed);
        });
        return;
      }
      final gift = await TdClient.shared.query({
        '@type': 'getUpgradedGift',
        'name': name,
      });
      Map<String, dynamic>? value;
      try {
        value = await TdClient.shared.query({
          '@type': 'getUpgradedGiftValueInfo',
          'name': name,
        });
      } catch (_) {}

      var ownerName = gift.str('owner_name')?.trim() ?? '';
      TdFileRef? ownerPhoto;
      final owner = gift.obj('owner_id') ?? gift.obj('host_id');
      if (owner?.type == 'messageSenderUser') {
        final ownerUserId = owner?.int64('user_id') ?? 0;
        if (ownerUserId != 0) {
          try {
            final user = await TdClient.shared.query({
              '@type': 'getUser',
              'user_id': ownerUserId,
            });
            ownerName = TDParse.userName(user);
            ownerPhoto = TDParse.smallPhoto(user.obj('profile_photo'));
          } catch (_) {}
        }
      } else if (owner?.type == 'messageSenderChat') {
        // 藏品可被频道/群持有：按 chat 解析所有者名称与头像。
        final ownerChatId = owner?.int64('chat_id') ?? 0;
        if (ownerChatId != 0) {
          try {
            final chat = await TdClient.shared.query({
              '@type': 'getChat',
              'chat_id': ownerChatId,
            });
            final title = chat.str('title')?.trim() ?? '';
            if (title.isNotEmpty) ownerName = title;
            ownerPhoto = TDParse.smallPhoto(chat.obj('photo'));
          } catch (_) {}
        }
      }

      if (!mounted) return;
      setState(() {
        _gift = gift;
        _value = value;
        _ownerName = ownerName;
        _ownerPhoto = ownerPhoto;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String get _title {
    final t = _gift?.str('title')?.trim() ?? _received?.upgradedGiftTitle ?? '';
    final n = _gift?.integer('number') ?? _received?.upgradedGiftNumber ?? 0;
    if (t.isEmpty) return AppStrings.t(AppStringKeys.giftBubbleUpgraded);
    return n > 0 ? '$t #$n' : t;
  }

  String get _subtitle {
    final model = _gift?.obj('model')?.str('name')?.trim() ?? '';
    if (model.isNotEmpty) return model;
    return _gift?.str('title')?.trim() ?? '';
  }

  GiftStickerMedia? get _sticker =>
      GiftParse.uniqueGiftSticker(_gift) ?? _received?.sticker;

  Future<void> _wear() async {
    final gift = _gift;
    if (gift == null) return;
    await applyUpgradedGiftWithChoice(
      context,
      gift,
      target: GiftStyleTarget.both,
    );
  }

  Future<void> _toggleSaved() async {
    final r = _received;
    if (r == null || !widget.isOwner) return;
    try {
      await TdClient.shared.query({
        '@type': 'toggleGiftIsSaved',
        'received_gift_id': r.receivedGiftId,
        'is_saved': !r.isSaved,
      });
      if (!mounted) return;
      final updated = r.copyWith(isSaved: !r.isSaved);
      setState(() => _received = updated);
      widget.changeTracker.record(
        PresentationMutationKind.updated,
        updated.receivedGiftId,
        value: updated,
      );
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _togglePin() async {
    final r = _received;
    if (r == null || !widget.isOwner) return;
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final myId = me.int64('id') ?? 0;
      final pinned = <String>[];
      try {
        final wall = await TdClient.shared.query({
          '@type': 'getReceivedGifts',
          'business_connection_id': '',
          'owner_id': {'@type': 'messageSenderUser', 'user_id': myId},
          'collection_id': 0,
          'exclude_unsaved': false,
          'exclude_saved': false,
          'exclude_unlimited': false,
          'exclude_upgradable': false,
          'exclude_non_upgradable': false,
          'exclude_upgraded': false,
          'exclude_without_colors': false,
          'exclude_hosted': false,
          'sort_by_price': false,
          'offset': '',
          'limit': 50,
        });
        for (final item in wall.objects('gifts') ?? const []) {
          final g = GiftParse.receivedGift(item);
          if (g == null) continue;
          if (g.isPinned && g.receivedGiftId != r.receivedGiftId) {
            pinned.add(g.receivedGiftId);
          }
        }
      } catch (_) {}
      if (!r.isPinned) pinned.insert(0, r.receivedGiftId);
      await TdClient.shared.query({
        '@type': 'setPinnedGifts',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': myId},
        'received_gift_ids': pinned,
      });
      if (!mounted) return;
      final updated = r.copyWith(isPinned: !r.isPinned);
      setState(() => _received = updated);
      widget.changeTracker.record(
        PresentationMutationKind.updated,
        updated.receivedGiftId,
        value: updated,
      );
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _upgrade() async {
    final r = _received;
    if (r == null || !r.canBeUpgraded) return;
    final stars = r.prepaidUpgradeStarCount > 0
        ? r.prepaidUpgradeStarCount
        : 25;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.giftUpgradeTitle,
      message: AppStrings.t(
        AppStringKeys.giftUpgradeConfirm,
      ).replaceAll('{count}', '$stars'),
      confirmText: AppStringKeys.giftUpgradeAction,
    );
    if (ok != true || !mounted) return;
    try {
      final result = await TdClient.shared.query({
        '@type': 'upgradeGift',
        'business_connection_id': '',
        'received_gift_id': r.receivedGiftId,
        'keep_original_details': true,
        'star_count': stars,
      });
      unawaited(StarsBalance.shared.refresh(userInitiated: true));
      final newGift = result.obj('gift');
      final name = newGift?.str('name')?.trim() ?? '';
      if (!mounted) return;
      if (name.isNotEmpty) {
        final newReceivedId =
            result.str('received_gift_id') ?? r.receivedGiftId;
        late final ReceivedGiftItem updated;
        setState(() {
          updated = ReceivedGiftItem(
            receivedGiftId: newReceivedId,
            date: r.date,
            isSaved: result.boolean('is_saved') ?? r.isSaved,
            isPinned: r.isPinned,
            canBeTransferred: result.boolean('can_be_transferred') ?? true,
            isUpgraded: true,
            upgradedGiftName: name,
            upgradedGiftTitle: newGift?.str('title')?.trim() ?? '',
            upgradedGiftNumber: newGift?.integer('number') ?? 0,
            upgradedGiftId: newGift?.int64('id') ?? 0,
            sticker: GiftParse.uniqueGiftSticker(newGift),
            canToggleSaved: true,
          );
          _received = updated;
        });
        widget.changeTracker.record(
          PresentationMutationKind.updated,
          r.receivedGiftId,
          value: updated,
        );
        // Reload sheet content for the new unique gift.
        await _loadNamed(name);
      } else {
        showToast(context, AppStrings.t(AppStringKeys.giftUpgradeSuccess));
        await _load();
      }
    } catch (e) {
      if (!mounted) return;
      _showStarError(e);
    }
  }

  Future<void> _loadNamed(String name) async {
    try {
      final gift = await TdClient.shared.query({
        '@type': 'getUpgradedGift',
        'name': name,
      });
      Map<String, dynamic>? value;
      try {
        value = await TdClient.shared.query({
          '@type': 'getUpgradedGiftValueInfo',
          'name': name,
        });
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _gift = gift;
        _value = value;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _transfer() async {
    final r = _received;
    if (r == null || !r.canBeTransferred) return;
    final userId = await NavoRouter.pushPage<int>(
      context,
      ContactPickerView(
        title: AppStrings.t(AppStringKeys.giftTransferTitle),
        minSelection: 1,
        onDone: (list) async {
          if (list.isNotEmpty) Navigator.of(context).pop(list.first.id);
        },
      ),
    );
    if (userId == null || userId == 0 || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'transferGift',
        'business_connection_id': '',
        'received_gift_id': r.receivedGiftId,
        'new_owner_id': {'@type': 'messageSenderUser', 'user_id': userId},
        'star_count': r.transferStarCount,
      });
      unawaited(StarsBalance.shared.refresh(userInitiated: true));
      if (!mounted) return;
      widget.changeTracker.record(
        PresentationMutationKind.removed,
        r.receivedGiftId,
      );
      showToast(context, AppStrings.t(AppStringKeys.giftTransferSuccess));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      _showStarError(e);
    }
  }

  Future<void> _sell() async {
    final r = _received;
    if (r == null || r.sellStarCount <= 0) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.giftSellTitle,
      message: AppStrings.t(
        AppStringKeys.giftSellConfirm,
      ).replaceAll('{count}', '${r.sellStarCount}'),
      confirmText: AppStringKeys.giftSellAction,
    );
    if (ok != true || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'sellGift',
        'business_connection_id': '',
        'received_gift_id': r.receivedGiftId,
      });
      unawaited(StarsBalance.shared.refresh(userInitiated: true));
      if (!mounted) return;
      widget.changeTracker.record(
        PresentationMutationKind.removed,
        r.receivedGiftId,
      );
      showToast(context, AppStrings.t(AppStringKeys.giftSellSuccess));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _setResale() async {
    final r = _received;
    if (r == null || !widget.isOwner) return;
    final controller = TextEditingController();
    final price = await showGlassDialog<int>(
      context: context,
      title: AppStringKeys.giftResaleTitle,
      content: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: AppStrings.t(AppStringKeys.giftResalePriceHint),
        ),
      ),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(ctx).pop(),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.addMembersDone),
          emphasized: true,
          onTap: () {
            Navigator.of(ctx).pop(int.tryParse(controller.text.trim()) ?? 0);
          },
        ),
      ],
    );
    if (price == null || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'setGiftResalePrice',
        'received_gift_id': r.receivedGiftId,
        'price': price <= 0
            ? null
            : {'@type': 'giftResalePriceStar', 'star_count': price},
      });
      if (!mounted) return;
      widget.changeTracker.markAffected(r.receivedGiftId);
      showToast(
        context,
        price <= 0
            ? AppStrings.t(AppStringKeys.giftResaleCleared)
            : AppStrings.t(AppStringKeys.giftResaleSet),
      );
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _exportFragment() async {
    final r = _received;
    if (r == null || !widget.isOwner) return;
    try {
      final res = await TdClient.shared.query({
        '@type': 'getUpgradedGiftWithdrawalUrl',
        'received_gift_id': r.receivedGiftId,
      });
      final url = res.str('url');
      if (url == null || url.isEmpty) {
        if (!mounted) return;
        showToast(context, AppStrings.t(AppStringKeys.giftExportNeedPassword));
        return;
      }
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().toUpperCase();
      showToast(
        context,
        msg.contains('PASSWORD')
            ? AppStrings.t(AppStringKeys.giftExportNeedPassword)
            : e.toString(),
      );
    }
  }

  Future<void> _openValueInfo() async {
    final url = _value?.str('fragment_url')?.trim() ?? '';
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    // Fallback: show a brief value-info dialog.
    if (!mounted) return;
    final label = formatUpgradedGiftValue(gift: _gift, valueInfo: _value);
    await showGlassDialog<void>(
      context: context,
      title: AppStringKeys.giftValue,
      content: Text(label ?? '—'),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.giftConfirmOk),
          emphasized: true,
          onTap: () => Navigator.of(ctx).pop(),
        ),
      ],
    );
  }

  void _showStarError(Object e) {
    final msg = e.toString();
    if (msg.contains('BALANCE_TOO_LOW') ||
        msg.contains('STARS_AMOUNT_INVALID') ||
        msg.toUpperCase().contains('STAR')) {
      showToast(context, AppStrings.t(AppStringKeys.giftInsufficientStars));
    } else {
      showToast(context, msg);
    }
  }

  void _showMoreMenu() {
    final items = <Widget>[];
    if (widget.isOwner) {
      if (_gift != null) {
        items.add(
          NavoMenuItem<String>(
            title: AppStrings.t(AppStringKeys.giftWearAsStatus),
            value: 'wear',
          ),
        );
      }
      if (_received != null) {
        items.add(
          NavoMenuItem<String>(
            title: (_received?.isSaved ?? false)
                ? AppStrings.t(AppStringKeys.giftHideFromProfile)
                : AppStrings.t(AppStringKeys.giftShowOnProfile),
            value: 'saved',
          ),
        );
        items.add(
          NavoMenuItem<String>(
            title: (_received?.isPinned ?? false)
                ? AppStrings.t(AppStringKeys.giftUnpin)
                : AppStrings.t(AppStringKeys.giftPin),
            value: 'pin',
          ),
        );
        if (_received?.canBeUpgraded == true) {
          items.add(
            NavoMenuItem<String>(
              title: AppStrings.t(AppStringKeys.giftUpgradeAction),
              value: 'upgrade',
            ),
          );
        }
        if (_received?.canBeTransferred == true) {
          items.add(
            NavoMenuItem<String>(
              title: AppStrings.t(AppStringKeys.giftTransferAction),
              value: 'transfer',
            ),
          );
        }
        if ((_received?.sellStarCount ?? 0) > 0) {
          items.add(
            NavoMenuItem<String>(
              title: AppStrings.t(AppStringKeys.giftSellAction),
              value: 'sell',
            ),
          );
        }
        items.add(
          NavoMenuItem<String>(
            title: AppStrings.t(AppStringKeys.giftResaleAction),
            value: 'resale',
          ),
        );
        items.add(
          NavoMenuItem<String>(
            title: AppStrings.t(AppStringKeys.giftExportFragment),
            value: 'export',
          ),
        );
      }
    }
    if (items.isEmpty) return;

    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final position = box != null && overlay != null
        ? RelativeRect.fromRect(
            Rect.fromPoints(
              box.localToGlobal(
                Offset(box.size.width - 48, 48),
                ancestor: overlay,
              ),
              box.localToGlobal(Offset(box.size.width, 96), ancestor: overlay),
            ),
            Offset.zero & overlay.size,
          )
        : const RelativeRect.fromLTRB(100, 100, 16, 16);

    unawaited(
      showGlassPopupMenu<String>(
        context: context,
        position: position,
        items: items,
      ).then((value) {
        if (value == null) return;
        switch (value) {
          case 'wear':
            unawaited(_wear());
          case 'saved':
            unawaited(_toggleSaved());
          case 'pin':
            unawaited(_togglePin());
          case 'upgrade':
            unawaited(_upgrade());
          case 'transfer':
            unawaited(_transfer());
          case 'sell':
            unawaited(_sell());
          case 'resale':
            unawaited(_setResale());
          case 'export':
            unawaited(_exportFragment());
        }
      }),
    );
  }

  Widget _pctBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.colors.action,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        text,
        style: AppTextStyle.caption(
          context.colors.onAction,
          weight: AppTextWeight.semibold,
        ),
      ),
    );
  }

  Widget _tableRow({
    required String label,
    required Widget value,
    bool showDivider = true,
  }) {
    final c = context.colors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 72,
                child: Text(label, style: AppTextStyle.body(c.textSecondary)),
              ),
              Expanded(child: value),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            thickness: 0.5,
            color: c.divider,
            indent: 16,
            endIndent: 16,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    final maxH = media.size.height * AppMetric.sheetMaxHeightFraction;
    final colors = _gift?.obj('backdrop')?.obj('colors');
    final centerColor = colors?.integer('center_color');
    final edgeColor = colors?.integer('edge_color');
    final symbolColor = colors?.integer('symbol_color');
    final symbolEmojiId =
        _gift
            ?.obj('symbol')
            ?.obj('sticker')
            ?.obj('full_type')
            ?.int64('custom_emoji_id') ??
        0;
    final model = _gift?.obj('model');
    final symbol = _gift?.obj('symbol');
    final backdrop = _gift?.obj('backdrop');
    final total = _gift?.integer('total_upgraded_count') ?? 0;
    final max = _gift?.integer('max_upgraded_count') ?? 0;
    final valueLabel = formatUpgradedGiftValue(gift: _gift, valueInfo: _value);
    final nf = NumberFormat.decimalPattern();

    return _GiftSheetFrame(
      maxHeight: maxH,
      child: _loading
          ? const SizedBox(
              height: 280,
              child: Center(child: NavoBusyIndicator()),
            )
          : _error != null
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  NavoGlassButton(
                    prominent: true,
                    onPressed: () => Navigator.pop(context),
                    child: Text(AppStrings.t(AppStringKeys.giftConfirmOk)),
                  ),
                ],
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Header(
                          centerColor: centerColor,
                          edgeColor: edgeColor,
                          symbolColor: symbolColor,
                          symbolEmojiId: symbolEmojiId,
                          sticker: _sticker,
                          title: _title,
                          subtitle: _subtitle,
                          onClose: () => Navigator.pop(context),
                          onMore: widget.isOwner ? _showMoreMenu : null,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
                          child: Column(
                            children: [
                              _tableRow(
                                label: AppStrings.t(AppStringKeys.giftOwner),
                                value: Row(
                                  children: [
                                    PhotoAvatar(
                                      title: _ownerName.isEmpty
                                          ? '?'
                                          : _ownerName,
                                      photo: _ownerPhoto,
                                      size: 28,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        _ownerName.isEmpty ? '—' : _ownerName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.body(
                                          c.textPrimary,
                                          weight: AppTextWeight.semibold,
                                        ),
                                      ),
                                    ),
                                    if (symbolEmojiId != 0) ...[
                                      const SizedBox(width: 6),
                                      CustomEmojiView(
                                        id: symbolEmojiId,
                                        size: 18,
                                        forceAnimate: true,
                                        gift: true,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (model != null)
                                _tableRow(
                                  label: AppStrings.t(
                                    AppStringKeys.giftAttrModel,
                                  ),
                                  value: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          model.str('name') ?? '—',
                                          style: AppTextStyle.body(
                                            c.textPrimary,
                                            weight: AppTextWeight.semibold,
                                          ),
                                        ),
                                      ),
                                      if (formatRarity(
                                        model.obj('rarity'),
                                      ).isNotEmpty)
                                        _pctBadge(
                                          formatRarity(model.obj('rarity')),
                                        ),
                                    ],
                                  ),
                                ),
                              if (symbol != null)
                                _tableRow(
                                  label: AppStrings.t(
                                    AppStringKeys.giftAttrSymbol,
                                  ),
                                  value: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          symbol.str('name') ?? '—',
                                          style: AppTextStyle.body(
                                            c.textPrimary,
                                            weight: AppTextWeight.semibold,
                                          ),
                                        ),
                                      ),
                                      if (formatRarity(
                                        symbol.obj('rarity'),
                                      ).isNotEmpty)
                                        _pctBadge(
                                          formatRarity(symbol.obj('rarity')),
                                        ),
                                    ],
                                  ),
                                ),
                              if (backdrop != null)
                                _tableRow(
                                  label: AppStrings.t(
                                    AppStringKeys.giftAttrBackdrop,
                                  ),
                                  value: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          backdrop.str('name') ?? '—',
                                          style: AppTextStyle.body(
                                            c.textPrimary,
                                            weight: AppTextWeight.semibold,
                                          ),
                                        ),
                                      ),
                                      if (formatRarity(
                                        backdrop.obj('rarity'),
                                      ).isNotEmpty)
                                        _pctBadge(
                                          formatRarity(backdrop.obj('rarity')),
                                        ),
                                    ],
                                  ),
                                ),
                              if (total > 0 || max > 0)
                                _tableRow(
                                  label: AppStrings.t(AppStringKeys.giftIssued),
                                  value: Text(
                                    AppStrings.t(
                                          AppStringKeys.giftIssuedProgress,
                                        )
                                        .replaceAll(
                                          '{current}',
                                          nf.format(total),
                                        )
                                        .replaceAll(
                                          '{total}',
                                          nf.format(max > 0 ? max : total),
                                        ),
                                    style: AppTextStyle.body(
                                      c.textPrimary,
                                      weight: AppTextWeight.semibold,
                                    ),
                                  ),
                                ),
                              if (valueLabel != null)
                                _tableRow(
                                  label: AppStrings.t(AppStringKeys.giftValue),
                                  showDivider: false,
                                  value: Row(
                                    children: [
                                      Text(
                                        valueLabel,
                                        style: AppTextStyle.body(
                                          c.textPrimary,
                                          weight: AppTextWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      GestureDetector(
                                        onTap: () =>
                                            unawaited(_openValueInfo()),
                                        child: _pctBadge(
                                          AppStrings.t(
                                            AppStringKeys.giftLearnMore,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!widget.isOwner &&
                    _gift?.boolean('can_send_purchase_offer') == true)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: NavoGlassButton(
                      prominent: true,
                      label: context.l10n.t('giftOfferTitle'),
                      onPressed: () => openGiftPurchaseOffer(
                        context,
                        gift: _gift!,
                        ownerName: _ownerName,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: NavoGlassButton(
                      prominent: true,
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                        AppStrings.t(AppStringKeys.giftConfirmOk),
                        style: const TextStyle(
                          fontSize: AppTextSize.title,
                          fontWeight: AppTextWeight.semibold,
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

class _Header extends StatelessWidget {
  const _Header({
    required this.centerColor,
    required this.edgeColor,
    this.symbolColor,
    required this.symbolEmojiId,
    required this.sticker,
    required this.title,
    required this.subtitle,
    required this.onClose,
    this.onMore,
  });

  final int? centerColor;
  final int? edgeColor;
  final int? symbolColor;
  final int symbolEmojiId;
  final GiftStickerMedia? sticker;
  final String title;
  final String subtitle;
  final VoidCallback onClose;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final darkArt = giftTdRgb(centerColor).computeLuminance() < 0.5;
    final fg = darkArt ? Colors.white : const Color(0xFF1C1C1E);
    final fgSoft = darkArt
        ? Colors.white.withValues(alpha: 0.85)
        : const Color(0xFF3C3C43);
    return SizedBox(
      height: 286,
      width: double.infinity,
      child: GiftBackdrop(
        centerColor: centerColor,
        edgeColor: edgeColor,
        symbolColor: symbolColor,
        symbolCustomEmojiId: symbolEmojiId,
        avatarSize: 132,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      context.colors.card.withValues(alpha: 0.15),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 22),
              child: Column(
                children: [
                  NavoActionRow(
                    onMedia: darkArt,
                    children: [
                      NavoGlassIconButton(
                        size: 36,
                        icon: Icon(NavoGlyph.xmark, size: 20, color: fg),
                        semanticLabel: MaterialLocalizations.of(
                          context,
                        ).closeButtonTooltip,
                        onPressed: onClose,
                      ),
                      const Spacer(),
                      if (onMore != null)
                        NavoGlassIconButton(
                          size: 36,
                          icon: Icon(NavoGlyph.ellipsis, size: 22, color: fg),
                          onPressed: onMore,
                        ),
                    ],
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        GiftStickerView(media: sticker, size: 132),
                        const SizedBox(height: 8),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: AppTextStyle.display(
                            fg,
                            weight: AppTextWeight.bold,
                          ).copyWith(height: 1.15),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.body(
                              fgSoft,
                            ).copyWith(height: 1.15),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Regular (non-upgraded) gift sheet — Telegram-style info table.
// ---------------------------------------------------------------------------

class _RegularGiftSheet extends StatefulWidget {
  const _RegularGiftSheet({
    required this.gift,
    required this.isOwner,
    this.onChanged,
    required this.changeTracker,
  });

  final ReceivedGiftItem gift;
  final bool isOwner;
  final Future<void> Function(ReceivedGiftItem gift)? onChanged;
  final PresentationChangeTracker<ReceivedGiftItem> changeTracker;

  @override
  State<_RegularGiftSheet> createState() => _RegularGiftSheetState();
}

class _RegularGiftSheetState extends State<_RegularGiftSheet> {
  late ReceivedGiftItem _gift;
  String _senderName = '';
  TdFileRef? _senderPhoto;
  int _senderUserId = 0;
  bool _loadingSender = false;

  static const _labelWidth = 56.0;

  @override
  void initState() {
    super.initState();
    _gift = widget.gift;
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    if (_gift.receivedGiftId.isNotEmpty &&
        (_gift.date <= 0 || _gift.senderUserId == null)) {
      try {
        final raw = await TdClient.shared.query({
          '@type': 'getReceivedGift',
          'received_gift_id': _gift.receivedGiftId,
        });
        final parsed = GiftParse.receivedGift(raw);
        if (parsed != null && mounted) {
          setState(() => _gift = parsed);
        }
      } catch (_) {}
    }
    await _loadSender();
  }

  Future<void> _loadSender() async {
    if (_gift.isPrivate && !widget.isOwner) {
      if (!mounted) return;
      setState(() {
        _senderUserId = 0;
        _senderName = AppStrings.t(AppStringKeys.giftAnonymousSender);
        _senderPhoto = null;
      });
      return;
    }
    final userId = _gift.senderUserId ?? 0;
    if (userId == 0) {
      if (!mounted) return;
      setState(() {
        _senderUserId = 0;
        _senderName = AppStrings.t(AppStringKeys.giftAnonymousSender);
        _senderPhoto = null;
      });
      return;
    }
    setState(() => _loadingSender = true);
    try {
      final user = await TdClient.shared.query({
        '@type': 'getUser',
        'user_id': userId,
      });
      if (!mounted) return;
      setState(() {
        _senderUserId = userId;
        _senderName = TDParse.userName(user);
        _senderPhoto = TDParse.smallPhoto(user.obj('profile_photo'));
        _loadingSender = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _senderUserId = 0;
        _senderName = AppStrings.t(AppStringKeys.giftAnonymousSender);
        _loadingSender = false;
      });
    }
  }

  Future<void> _openSenderProfile() async {
    final userId = _senderUserId;
    if (userId == 0) return;
    final name = _senderName;
    await NavoRouter.openUserProfile(context, userId: userId, name: name);
  }

  String _formatDate(int unix) {
    if (unix <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(unix * 1000).toLocal();
    final tag = Localizations.localeOf(context).toLanguageTag();
    if (tag.toLowerCase().startsWith('zh')) {
      return DateFormat('yyyy年M月d日 HH:mm').format(dt);
    }
    return DateFormat.yMMMd(tag).add_Hm().format(dt);
  }

  Future<void> _toggleSaved() async {
    if (_gift.receivedGiftId.isEmpty) return;
    try {
      await TdClient.shared.query({
        '@type': 'toggleGiftIsSaved',
        'received_gift_id': _gift.receivedGiftId,
        'is_saved': !_gift.isSaved,
      });
      if (!mounted) return;
      setState(() => _gift = _gift.copyWith(isSaved: !_gift.isSaved));
      widget.changeTracker.record(
        PresentationMutationKind.updated,
        _gift.receivedGiftId,
        value: _gift,
      );
      await widget.onChanged?.call(_gift);
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _upgrade() async {
    if (!widget.isOwner ||
        !_gift.canBeUpgraded ||
        _gift.receivedGiftId.isEmpty) {
      return;
    }
    final stars = _gift.prepaidUpgradeStarCount > 0
        ? _gift.prepaidUpgradeStarCount
        : 25;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.giftUpgradeTitle,
      message: AppStrings.t(
        AppStringKeys.giftUpgradeConfirm,
      ).replaceAll('{count}', '$stars'),
      confirmText: AppStringKeys.giftUpgradeAction,
    );
    if (ok != true || !mounted) return;
    try {
      final result = await TdClient.shared.query({
        '@type': 'upgradeGift',
        'business_connection_id': '',
        'received_gift_id': _gift.receivedGiftId,
        'keep_original_details': true,
        'star_count': stars,
      });
      unawaited(StarsBalance.shared.refresh(userInitiated: true));
      final unique = result.obj('gift');
      final name = unique?.str('name')?.trim() ?? '';
      if (name.isEmpty) {
        if (mounted) {
          showToast(context, AppStrings.t(AppStringKeys.giftUpgradeSuccess));
        }
        return;
      }
      final received = ReceivedGiftItem(
        receivedGiftId: result.str('received_gift_id') ?? _gift.receivedGiftId,
        date: _gift.date,
        text: _gift.text,
        textEntities: _gift.textEntities,
        isSaved: result.boolean('is_saved') ?? _gift.isSaved,
        isPinned: _gift.isPinned,
        isUpgraded: true,
        upgradedGiftName: name,
        upgradedGiftTitle: unique?.str('title')?.trim() ?? '',
        upgradedGiftNumber: unique?.integer('number') ?? 0,
        upgradedGiftId: unique?.int64('id') ?? 0,
        sticker: GiftParse.uniqueGiftSticker(unique),
        canBeTransferred: result.boolean('can_be_transferred') ?? true,
        canToggleSaved: true,
      );
      if (!mounted) return;
      widget.changeTracker.record(
        PresentationMutationKind.updated,
        _gift.receivedGiftId,
        value: received,
      );
      await widget.onChanged?.call(received);
      await openUpgradedGiftDetail(
        context,
        giftName: name,
        received: received,
        isOwner: true,
        changeTracker: widget.changeTracker,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _sendGiftBack() async {
    final userId = _senderUserId;
    if (userId == 0) return;
    final nav = Navigator.of(context);
    final name = _senderName;
    nav.pop();
    await GiftPickerView.show(nav.context, userId: userId, userName: name);
  }

  Future<void> _openStarsTerms() async {
    final uri = Uri.parse('https://telegram.org/tos');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _infoRow({
    required String label,
    required Widget value,
    bool showDivider = true,
  }) {
    final c = context.colors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: _labelWidth,
                child: Text(label, style: AppTextStyle.body(c.textSecondary)),
              ),
              Expanded(child: value),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            thickness: 0.5,
            color: c.divider,
            indent: 14,
            endIndent: 14,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final canSendBack =
        (_gift.senderUserId ?? 0) != 0 && (!_gift.isPrivate || widget.isOwner);

    return _GiftSheetFrame(
      maxHeight:
          MediaQuery.sizeOf(context).height * AppMetric.sheetMaxHeightFraction,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 220,
                    width: double.infinity,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Colors.black.withValues(alpha: 0.38)),
                        // Soft golden sparkles behind the sticker.
                        IgnorePointer(
                          child: CustomPaint(
                            painter: _GiftSparklePainter(
                              color: const Color(
                                0xFFFFD54F,
                              ).withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        Center(
                          child: GiftStickerView(
                            media: _gift.sticker,
                            size: 140,
                          ),
                        ),
                        Positioned(
                          top: 10,
                          left: 10,
                          child: NavoGlassIconButton(
                            onPressed: () => Navigator.pop(context),
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.black.withValues(
                                alpha: 0.35,
                              ),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(NavoGlyph.xmark, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Text(
                      AppStrings.t(AppStringKeys.giftBubbleRegular),
                      textAlign: TextAlign.center,
                      style: AppTextStyle.display(
                        c.textPrimary,
                        weight: AppTextWeight.bold,
                      ),
                    ),
                  ),
                  if (_gift.text.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: TelegramRichText(
                        text: _gift.text,
                        entities: _gift.textEntities,
                        style: AppTextStyle.body(c.textSecondary),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
                    child: Column(
                      children: [
                        _infoRow(
                          label: AppStrings.t(AppStringKeys.giftFrom),
                          value: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _senderUserId == 0
                                      ? null
                                      : () => unawaited(_openSenderProfile()),
                                  child: Row(
                                    children: [
                                      if (_loadingSender)
                                        const SizedBox(
                                          width: 28,
                                          height: 28,
                                          child: Padding(
                                            padding: EdgeInsets.all(4),
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                        )
                                      else
                                        PhotoAvatar(
                                          title: _senderName.isEmpty
                                              ? '?'
                                              : _senderName,
                                          photo: _senderPhoto,
                                          size: 28,
                                        ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _senderName.isEmpty
                                              ? '—'
                                              : _senderName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.body(
                                            _senderUserId == 0
                                                ? c.textPrimary
                                                : context.colors.action,
                                            weight: AppTextWeight.semibold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (canSendBack) ...[
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () => unawaited(_sendGiftBack()),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: context.colors.action,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      AppStrings.t(
                                        AppStringKeys.giftSendGiftChip,
                                      ),
                                      style: AppTextStyle.caption(
                                        context.colors.onAction,
                                        weight: AppTextWeight.semibold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        _infoRow(
                          label: AppStrings.t(AppStringKeys.giftDate),
                          value: Text(
                            _formatDate(_gift.date),
                            style: AppTextStyle.body(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                        _infoRow(
                          label: AppStrings.t(AppStringKeys.giftValue),
                          showDivider: false,
                          value: Row(
                            children: [
                              const Icon(
                                Icons.star_rounded,
                                size: 18,
                                color: Color(0xFFFFC107),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _gift.starCount > 0
                                    ? '${_gift.starCount}'
                                    : '—',
                                style: AppTextStyle.body(
                                  c.textPrimary,
                                  weight: AppTextWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                    child: Text.rich(
                      TextSpan(
                        style: AppTextStyle.footnote(c.textTertiary),
                        children: [
                          TextSpan(
                            text: AppStrings.t(
                              AppStringKeys.giftStarsTermsBefore,
                            ),
                          ),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: GestureDetector(
                              onTap: () => unawaited(_openStarsTerms()),
                              child: Text(
                                AppStrings.t(AppStringKeys.giftStarsTermsLink),
                                style:
                                    AppTextStyle.footnote(
                                      context.colors.action,
                                    ).copyWith(
                                      decoration: TextDecoration.underline,
                                      decorationColor: context.colors.action,
                                    ),
                              ),
                            ),
                          ),
                          TextSpan(
                            text: AppStrings.t(
                              AppStringKeys.giftStarsTermsAfter,
                            ),
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (widget.isOwner && _gift.receivedGiftId.isNotEmpty) ...[
                    if (_gift.canBeUpgraded)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: SizedBox(
                          width: double.infinity,
                          child: NavoGlassButton(
                            prominent: true,
                            onPressed: () => unawaited(_upgrade()),
                            child: Text(
                              AppStrings.t(AppStringKeys.giftUpgradeAction),
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: SizedBox(
                        width: double.infinity,
                        child: NavoGlassButton(
                          onPressed: () => unawaited(_toggleSaved()),
                          child: Text(
                            _gift.isSaved
                                ? AppStrings.t(
                                    AppStringKeys.giftHideFromProfile,
                                  )
                                : AppStrings.t(AppStringKeys.giftShowOnProfile),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: NavoGlassButton(
                prominent: true,
                onPressed: () => Navigator.pop(context),
                child: Text(
                  AppStrings.t(AppStringKeys.giftDone),
                  style: const TextStyle(
                    fontSize: AppTextSize.title,
                    fontWeight: AppTextWeight.semibold,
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

class _GiftSparklePainter extends CustomPainter {
  _GiftSparklePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const points = <Offset>[
      Offset(0.18, 0.22),
      Offset(0.78, 0.18),
      Offset(0.12, 0.58),
      Offset(0.88, 0.52),
      Offset(0.28, 0.78),
      Offset(0.72, 0.72),
      Offset(0.48, 0.12),
      Offset(0.55, 0.86),
    ];
    for (var i = 0; i < points.length; i++) {
      final p = Offset(points[i].dx * size.width, points[i].dy * size.height);
      final r = i.isEven ? 2.2 : 1.4;
      _drawSparkle(canvas, paint, p, r);
    }
  }

  void _drawSparkle(Canvas canvas, Paint paint, Offset c, double r) {
    canvas.drawCircle(c, r, paint);
    canvas.drawRect(
      Rect.fromCenter(center: c, width: r * 0.5, height: r * 4),
      paint,
    );
    canvas.drawRect(
      Rect.fromCenter(center: c, width: r * 4, height: r * 0.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _GiftSparklePainter oldDelegate) =>
      oldDelegate.color != color;
}
