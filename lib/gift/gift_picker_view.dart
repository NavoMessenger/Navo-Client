//
//  gift_picker_view.dart
//
//  Catalog of available Star Gifts + confirm/send flow via sendGift.
//  Stars top-up is intentionally out of scope — insufficient balance
//  points the user at the official Telegram app.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/search_field.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/viewport_visibility.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'gift_models.dart';
import 'gift_sticker_view.dart';
import 'stars_balance.dart';
import 'package:navo/app/navo_router.dart';

class GiftPickerView extends StatefulWidget {
  const GiftPickerView({
    super.key,
    this.userId = 0,
    this.userName = '',
    this.chatId,
    this.chatTitle,
    this.embedded = false,
  });

  /// User recipient (private chats). Ignored when [chatId] is set.
  final int userId;
  final String userName;

  /// Channel / group recipient. When set, gifts are sent via
  /// `messageSenderChat` — the same API official Telegram uses for
  /// group/channel gifts.
  final int? chatId;
  final String? chatTitle;

  /// When true the picker renders inside a glass bottom sheet (compact header
  /// + drag handle) instead of a full-screen page.
  final bool embedded;

  /// Presents the gift picker as a liquid-glass modal bottom sheet.
  static Future<void> show(
    BuildContext context, {
    int userId = 0,
    String userName = '',
    int? chatId,
    String? chatTitle,
  }) {
    return showFixedGlassSheet<void>(
      context: context,
      heightFraction: AppMetric.sheetMaxHeightFraction,
      useSafeArea: true,
      builder: (_) => GiftPickerView(
        userId: userId,
        userName: userName,
        chatId: chatId,
        chatTitle: chatTitle,
        embedded: true,
      ),
    );
  }

  @override
  State<GiftPickerView> createState() => _GiftPickerViewState();
}

class _GiftPickerViewState extends State<GiftPickerView> {
  bool _loading = true;
  String? _error;
  List<AvailableGiftItem> _gifts = const [];
  int _tab = 0;
  final _searchController = TextEditingController();
  String _query = '';

  List<AvailableGiftItem> get _visibleGifts {
    final tabFiltered = _tab == 1
        ? [
            for (final gift in _gifts)
              if (gift.isCollectible) gift,
          ]
        : _gifts;
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return tabFiltered;
    return [
      for (final gift in tabFiltered)
        if (gift.title.toLowerCase().contains(query)) gift,
    ];
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(StarsBalance.shared.ensureStarted());
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await TdClient.shared.query({'@type': 'getAvailableGifts'});
      final list = raw.objects('gifts') ?? const <Map<String, dynamic>>[];
      final parsed = <AvailableGiftItem>[];
      for (final item in list) {
        final gift = GiftParse.availableGift(item);
        if (gift != null) parsed.add(gift);
      }
      if (!mounted) return;
      setState(() {
        _gifts = parsed;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _openConfirm(AvailableGiftItem gift) async {
    final sent = await NavoRouter.pushPage<bool>(
      context,
      _GiftConfirmView(
        userId: widget.userId,
        userName: widget.userName,
        chatId: widget.chatId,
        chatTitle: widget.chatTitle,
        gift: gift,
      ),
    );
    if (sent == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final balance = context.watch<StarsBalance>();
    if (widget.embedded) {
      return _buildEmbedded(context, c, balance);
    }
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.giftSendTitle),
              trailing: _balanceChip(context, c, balance),
            ),
            _searchField(),
            _segmented(context),
            Expanded(child: _catalog(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildEmbedded(
    BuildContext context,
    AppColors c,
    StarsBalance balance,
  ) {
    return Column(
      children: [
        const SizedBox(height: 10),
        const _GiftSheetHandle(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.giftSendTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.title(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
              ?_balanceChip(context, c, balance),
              const SizedBox(width: 4),
              DesktopClickable(
                onTap: () => Navigator.of(context).maybePop(),
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: AppIcon(
                    HeroAppIcons.xmark,
                    size: 18,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          thickness: 0.5,
          color: c.divider.withValues(alpha: 0.6),
        ),
        _searchField(),
        _segmented(context),
        Expanded(child: _catalog(context)),
      ],
    );
  }

  Widget? _balanceChip(
    BuildContext context,
    AppColors c,
    StarsBalance balance,
  ) {
    if (!balance.isKnown) return null;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            HeroAppIcons.solidStar,
            size: 14,
            color: context.colors.action,
          ),
          const SizedBox(width: 4),
          Text(
            GiftFormat.starCount(balance.starCount),
            style: AppTextStyle.callout(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: NavoSearchField(
        controller: _searchController,
        onChanged: (value) => setState(() => _query = value),
        placeholder: AppStrings.t(AppStringKeys.giftSearchHint),
      ),
    );
  }

  Widget _segmented(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: _GiftSegmented(
        index: _tab,
        onChanged: (value) => setState(() => _tab = value),
      ),
    );
  }

  Widget _catalog(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: AppTextStyle.body(context.colors.textSecondary),
          ),
        ),
      );
    }
    if (_visibleGifts.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(
            _tab == 1
                ? AppStringKeys.giftCollectiblesEmpty
                : AppStringKeys.giftCatalogEmpty,
          ),
          style: AppTextStyle.body(context.colors.textSecondary),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 164,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.78,
      ),
      itemCount: _visibleGifts.length,
      itemBuilder: (context, index) {
        final gift = _visibleGifts[index];
        return _GiftTile(
          gift: gift,
          onTap: () => unawaited(_openConfirm(gift)),
        );
      },
    );
  }
}

class _GiftSheetHandle extends StatelessWidget {
  const _GiftSheetHandle();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: c.textTertiary.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Official-style two-segment pill with a sliding indicator.
class _GiftSegmented extends StatelessWidget {
  const _GiftSegmented({required this.index, required this.onChanged});

  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.divider.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            alignment: index == 0
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              child: glassSurface(
                semantic: GlassSemantic.control,
                enableBlur: true,
                borderRadius: BorderRadius.circular(AppRadius.pill - 3),
                showShadow: true,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Row(
            children: [
              _seg(context, AppStringKeys.giftTabAll, 0),
              _seg(context, AppStringKeys.giftTabCollectibles, 1),
            ],
          ),
        ],
      ),
    );
  }

  Widget _seg(BuildContext context, String label, int value) {
    final c = context.colors;
    final selected = index == value;
    return Expanded(
      child: DesktopClickable(
        onTap: () => onChanged(value),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Center(
          child: Text(
            AppStrings.t(label),
            style: AppTextStyle.callout(
              selected ? context.colors.action : c.textSecondary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
      ),
    );
  }
}

class _GiftTile extends StatelessWidget {
  const _GiftTile({required this.gift, required this.onTap});

  final AvailableGiftItem gift;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final collectible = gift.isCollectible;
    return ViewportVisibility(
      useGlobalBounds: true,
      builder: (context, visible) => DesktopClickable(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: collectible
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppTheme.brand.withValues(alpha: 0.18),
                      AppTheme.brand.withValues(alpha: 0.05),
                    ],
                  )
                : null,
            color: collectible ? null : surfaceFill(context),
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: collectible
                ? Border.all(
                    color: context.colors.action.withValues(alpha: 0.25),
                  )
                : null,
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: GiftStickerView(
                            media: gift.sticker,
                            size: 68,
                            active: visible,
                            playbackMode: GiftPlaybackMode.oncePerVisibility,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AppIcon(
                            HeroAppIcons.solidStar,
                            size: 12,
                            color: context.colors.action,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              GiftFormat.starCount(gift.starCount),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (gift.isLimited)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.colors.action,
                      borderRadius: BorderRadius.circular(AppRadius.small),
                    ),
                    child: Text(
                      AppStrings.t(AppStringKeys.giftLimited),
                      style: AppTextStyle.tiny(
                        context.colors.onAction,
                        weight: AppTextWeight.bold,
                      ).copyWith(fontSize: 9),
                    ),
                  ),
                ),
              if (gift.isBirthday)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFD54F),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        '🎂',
                        style: AppTextStyle.caption(c.textPrimary),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GiftConfirmView extends StatefulWidget {
  const _GiftConfirmView({
    required this.userId,
    required this.userName,
    this.chatId,
    this.chatTitle,
    required this.gift,
  });

  final int userId;
  final String userName;
  final int? chatId;
  final String? chatTitle;
  final AvailableGiftItem gift;

  @override
  State<_GiftConfirmView> createState() => _GiftConfirmViewState();
}

class _GiftConfirmViewState extends State<_GiftConfirmView> {
  final _textController = TextEditingController();
  bool _isPrivate = false;
  bool _sending = false;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final balance = StarsBalance.shared;
    if (balance.isKnown && balance.starCount < widget.gift.starCount) {
      showToast(context, AppStrings.t(AppStringKeys.giftInsufficientStars));
      return;
    }
    setState(() => _sending = true);
    try {
      final text = _textController.text.trim();
      await TdClient.shared.query({
        '@type': 'sendGift',
        'gift_id': widget.gift.id,
        'owner_id': {
          if (widget.chatId != null) ...{
            '@type': 'messageSenderChat',
            'chat_id': widget.chatId,
          } else ...{
            '@type': 'messageSenderUser',
            'user_id': widget.userId,
          },
        },
        'text': {
          '@type': 'formattedText',
          'text': text,
          'entities': <Map<String, dynamic>>[],
        },
        'is_private': _isPrivate,
        'pay_for_upgrade': false,
      });
      unawaited(StarsBalance.shared.refresh(userInitiated: true));
      if (!mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.giftSendSuccess));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (msg.contains('BALANCE_TOO_LOW') ||
          msg.contains('STARS_AMOUNT_INVALID') ||
          msg.toUpperCase().contains('STAR')) {
        showToast(context, AppStrings.t(AppStringKeys.giftInsufficientStars));
      } else if (msg.contains('STARGIFT_USAGE_LIMITED')) {
        showToast(context, AppStrings.t(AppStringKeys.giftSoldOut));
      } else {
        showToast(context, msg);
      }
      setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rawName = (widget.chatTitle ?? widget.userName).trim();
    final name = rawName.isEmpty
        ? AppStrings.t(AppStringKeys.giftSendTitle)
        : rawName;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.giftConfirmTitle)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  glassCard(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Container(
                            width: 148,
                            height: 148,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  AppTheme.brand.withValues(alpha: 0.22),
                                  AppTheme.brand.withValues(alpha: 0.06),
                                ],
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: GiftStickerView(
                                media: widget.gift.sticker,
                                size: 110,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (widget.gift.title.isNotEmpty) ...[
                            Text(
                              widget.gift.title,
                              textAlign: TextAlign.center,
                              style: AppTextStyle.body(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                            const SizedBox(height: 3),
                          ],
                          Text(
                            AppStrings.t(
                              AppStringKeys.giftSendTo,
                            ).replaceAll('{name}', name),
                            textAlign: TextAlign.center,
                            style: AppTextStyle.bodyLarge(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AppIcon(
                                HeroAppIcons.solidStar,
                                size: 16,
                                color: context.colors.action,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                GiftFormat.starCount(widget.gift.starCount),
                                style: AppTextStyle.bodyLarge(
                                  c.textPrimary,
                                  weight: AppTextWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  glassCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: TextField(
                        controller: _textController,
                        maxLines: 3,
                        minLines: 1,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: AppStrings.t(AppStringKeys.giftMessageHint),
                          hintStyle: TextStyle(color: c.textTertiary),
                        ),
                        style: AppTextStyle.bodyLarge(c.textPrimary),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  glassCard(
                    child: NavoGlassSwitchTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      title: Text(
                        AppStrings.t(AppStringKeys.giftHideName),
                        style: AppTextStyle.bodyLarge(c.textPrimary),
                      ),
                      value: _isPrivate,
                      onChanged: _sending
                          ? null
                          : (v) => setState(() => _isPrivate = v),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: NavoGlassButton(
                      prominent: true,
                      onPressed: _sending ? null : () => unawaited(_send()),
                      child: _sending
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              AppStrings.t(
                                AppStringKeys.giftSendAction,
                              ).replaceAll(
                                '{count}',
                                GiftFormat.starCount(widget.gift.starCount),
                              ),
                              style: const TextStyle(
                                fontSize: AppTextSize.bodyLarge,
                                fontWeight: AppTextWeight.semibold,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppStrings.t(AppStringKeys.giftStarsTopUpHint),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote(
                      c.textTertiary,
                    ).copyWith(height: 1.35),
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
