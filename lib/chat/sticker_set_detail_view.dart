//
//  sticker_set_detail_view.dart
//
//  Sticker / custom-emoji pack sheet aligned with official Telegram: close,
//  title + @name, Add Emoji, pack grid, and a bottom install CTA. Loaded via
//  getStickerSet; install toggled with changeStickerSet.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'custom_emoji.dart';
import 'sticker_item.dart';
import 'sticker_preview.dart';

/// Returns true when the originating chat accepted the send.
typedef StickerPreviewSender = bool Function(StickerItem sticker);

/// Opens the pack sheet as an adaptive media route (desktop dialog / mobile
/// full-bleed), matching how Telegram presents sticker & emoji packs.
Future<void> openStickerSetDetail(
  BuildContext context,
  int setId, {
  StickerPreviewSender? onSendSticker,
}) async {
  if (setId == 0) return;
  final slot = TdClient.shared.activeSlot;
  final clientId = TdClient.shared.clientId(slot);
  bool sendToOriginatingChat(StickerItem sticker) =>
      context.mounted &&
      clientId != null &&
      TdClient.shared.isClientActiveForSlot(slot, clientId) &&
      onSendSticker!(sticker);
  await showAdaptiveMediaRoute<void>(
    context: context,
    compactDialog: true,
    maxWidth: 360,
    maxHeightFraction: 0.58,
    minWidth: 300,
    builder: (_) => StickerSetDetailView(
      setId: setId,
      onSendSticker: onSendSticker == null ? null : sendToOriginatingChat,
    ),
  );
}

class StickerSetDetailView extends StatefulWidget {
  const StickerSetDetailView({
    super.key,
    required this.setId,
    this.onSendSticker,
    this.setLoader,
  });
  final int setId;
  final StickerPreviewSender? onSendSticker;
  final Future<Map<String, dynamic>> Function(int setId)? setLoader;

  @override
  State<StickerSetDetailView> createState() => _StickerSetDetailViewState();
}

class _StickerSetDetailViewState extends State<StickerSetDetailView> {
  String _title = '';
  String _name = '';
  List<StickerItem> _stickers = const [];
  bool _installed = false;
  bool _loading = true;
  bool _working = false;
  bool _isCustomEmoji = false;
  bool _selectionCommitted = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final set =
          await (widget.setLoader?.call(widget.setId) ??
              TdClient.shared.query({
                '@type': 'getStickerSet',
                'set_id': widget.setId,
              }));
      if (!mounted) return;
      final type = set.obj('sticker_type')?.type ?? '';
      setState(() {
        _title = set.str('title')?.trim() ?? '';
        _name = set.str('name')?.trim() ?? '';
        _stickers = parseStickers(set.objects('stickers'));
        _installed = set.boolean('is_installed') ?? false;
        _isCustomEmoji = type == 'stickerTypeCustomEmoji';
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle() async {
    if (_working) return;
    final previous = _installed;
    final target = !_installed;
    setState(() {
      _working = true;
      _installed = target;
    });
    try {
      await TdClient.shared.query({
        '@type': 'changeStickerSet',
        'set_id': widget.setId,
        'is_installed': target,
        'is_archived': false,
      });
      if (!mounted) return;
      showToast(
        context,
        target
            ? AppStrings.t(AppStringKeys.stickerSetDetailAddSuccess)
            : AppStrings.t(AppStringKeys.stickerSetDetailRemoved),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _installed = previous);
        showToast(
          context,
          AppStrings.t(AppStringKeys.stickerSetDetailActionFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _sendSticker(StickerItem sticker) {
    final send = widget.onSendSticker;
    if (_selectionCommitted ||
        send == null ||
        _isCustomEmoji ||
        sticker.customEmojiId != 0)
      return;
    _selectionCommitted = true;
    if (send(sticker)) {
      Navigator.of(context).pop();
    } else {
      _selectionCommitted = false;
    }
  }

  String get _displayTitle {
    if (_title.isNotEmpty && _name.isNotEmpty) return '$_title @$_name';
    if (_title.isNotEmpty) return _title;
    if (_name.isNotEmpty) return '@$_name';
    return AppStrings.t(AppStringKeys.stickerSetDetailTitle);
  }

  String get _displaySubtitle {
    final label = _title.isNotEmpty ? _title : _name;
    if (label.isEmpty) return '';
    if (_name.isEmpty) return label.toUpperCase();
    return '${label.toUpperCase()} @${_name.toUpperCase()}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return EscDismissible(
      onEscape: () => Navigator.of(context).maybePop(),
      child: Material(
        color: c.background,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          child: Column(
            children: [
              _header(c),
              if (_loading)
                const Expanded(
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    ),
                  ),
                )
              else ...[
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                        sliver: SliverToBoxAdapter(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _addEmojiPill(c),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        sliver: _grid(c),
                      ),
                    ],
                  ),
                ),
                if (!_installed) _bottomCta(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(AppColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _roundIconButton(
            c,
            icon: HeroAppIcons.xmark,
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              children: [
                Text(
                  _displayTitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
                if (_displaySubtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AppIcon(
                        HeroAppIcons.lock,
                        size: 11,
                        color: c.textTertiary,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          _displaySubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.tiny(
                            c.textTertiary,
                            weight: AppTextWeight.semibold,
                          ).copyWith(letterSpacing: 0.2),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          _roundIconButton(
            c,
            icon: HeroAppIcons.ellipsis,
            onTap: _installed ? () => unawaited(_toggle()) : null,
          ),
        ],
      ),
    );
  }

  Widget _roundIconButton(
    AppColors c, {
    required AppIconData icon,
    VoidCallback? onTap,
  }) {
    return NavoGlassIconButton(
      size: 32,
      icon: AppIcon(icon, size: 16, color: c.textPrimary),
      onPressed: onTap,
    );
  }

  Widget _addEmojiPill(AppColors c) {
    final label = _installed
        ? AppStrings.t(AppStringKeys.chatInfoRemove)
        : AppStrings.t(
            _isCustomEmoji
                ? AppStringKeys.stickerSetDetailAddEmoji
                : AppStringKeys.imageEditAdd,
          );
    return GestureDetector(
      onTap: _working ? null : () => unawaited(_toggle()),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _installed ? c.searchFill : AppTheme.brand,
          borderRadius: BorderRadius.circular(14),
        ),
        child: _working
            ? SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(
                    _installed ? c.textSecondary : AppTheme.brandForeground,
                  ),
                ),
              )
            : Text(
                label,
                style: AppTextStyle.caption(
                  _installed ? c.textSecondary : AppTheme.brandForeground,
                  weight: AppTextWeight.semibold,
                ),
              ),
      ),
    );
  }

  Widget _bottomCta() {
    final count = _stickers.isEmpty ? 1 : _stickers.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: GestureDetector(
          onTap: _working ? null : () => unawaited(_toggle()),
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTheme.brand,
              borderRadius: BorderRadius.circular(22),
            ),
            child: _working
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(
                        AppTheme.brandForeground,
                      ),
                    ),
                  )
                : Text(
                    AppStrings.t(AppStringKeys.stickerSetDetailAddPack, {
                      'value1': count,
                    }),
                    style: AppTextStyle.body(
                      AppTheme.brandForeground,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _grid(AppColors c) {
    if (_stickers.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(
              AppStrings.t(AppStringKeys.sharedMediaEmpty),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ),
      );
    }
    return SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 80,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: _stickers.length,
      itemBuilder: (context, i) {
        final sticker = _stickers[i];
        final canSend =
            widget.onSendSticker != null &&
            !_isCustomEmoji &&
            sticker.customEmojiId == 0;
        return DesktopClickable(
          key: ValueKey('sticker-preview-${sticker.id}'),
          borderRadius: BorderRadius.circular(AppRadius.control),
          onTap: canSend ? () => _sendSticker(sticker) : null,
          child: StickerPreview(item: sticker),
        );
      },
    );
  }
}
