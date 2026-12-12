import '../plus/plus_entitlement_store.dart';
//
//  bot_chat_banner.dart
//
//  Native ad banner pinned below the header of high-traffic bot chats
//  (monthly active users > 1000). Local-only frequency: once per chat per
//  session and per day; user can dismiss with the ✕.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../theme/app_theme.dart';
import 'ad_config.dart';
import 'ads_bootstrap.dart';
import 'package:navo/components/navo_glass_components.dart';

/// Whether the bot chat-top banner may appear for this chat. Only private bot
/// chats (peerIsBot implies chatTypePrivate) above the MAU threshold, never
/// secret chats or saved messages.
bool shouldShowBotChatBanner({
  required bool isBot,
  required int botActiveUserCount,
  required bool isSecretChat,
  required bool isSavedMessages,
  required bool hasPinnedMessages,
}) =>
    isBot &&
    botActiveUserCount > 1000 &&
    !isSecretChat &&
    !isSavedMessages &&
    !hasPinnedMessages;

/// Loading, no-fill and failed requests must not reserve header space.
bool shouldRenderBotChatBanner({
  required bool dismissed,
  required bool hasLoadedAd,
}) => !dismissed && hasLoadedAd;

class BotChatTopBanner extends StatefulWidget {
  const BotChatTopBanner({super.key, required this.chatId, this.onDismissed});

  final int chatId;
  final VoidCallback? onDismissed;

  @override
  State<BotChatTopBanner> createState() => _BotChatTopBannerState();
}

class _BotChatTopBannerState extends State<BotChatTopBanner> {
  BannerAd? _banner;
  bool _loaded = false;
  bool _loading = false;
  bool _waitingInit = false;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    PlusEntitlementStore.shared.addListener(_plusChanged);
    unawaited(_load());
  }

  void _plusChanged() {
    if (!AdConfig.adsEnabled) {
      final ad = _banner;
      _banner = null;
      _loaded = false;
      if (ad != null) unawaited(ad.dispose());
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    PlusEntitlementStore.shared.removeListener(_plusChanged);
    final banner = _banner;
    _banner = null;
    if (banner != null) unawaited(banner.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    if (!AdConfig.adsEnabled || _banner != null || _loading) return;
    final unitId = AdConfig.botChatTopBannerUnitId;
    if (unitId.isEmpty) return;
    if (!adsReady) {
      if (_waitingInit) return;
      _waitingInit = true;
      try {
        await initAds();
      } catch (error) {
        debugPrint('bot banner init failed: $error');
        return;
      } finally {
        _waitingInit = false;
      }
      if (!mounted || !adsReady) return;
    }
    _loading = true;
    final banner = BannerAd(
      adUnitId: unitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!identical(ad, _banner)) {
            unawaited(ad.dispose());
            return;
          }
          _loading = false;
          _loaded = true;
          if (mounted) setState(() {});
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('bot banner failed ($unitId): $error');
          unawaited(ad.dispose());
          if (identical(ad, _banner)) {
            _loading = false;
            _loaded = false;
            _banner = null;
            if (mounted) setState(() {});
          }
        },
      ),
    );
    _banner = banner;
    _loaded = false;
    try {
      await banner.load();
    } catch (error) {
      debugPrint('bot banner load threw ($unitId): $error');
      if (identical(banner, _banner)) {
        _loading = false;
        _loaded = false;
        _banner = null;
      }
      unawaited(banner.dispose());
    }
  }

  void _dismiss() {
    final banner = _banner;
    setState(() {
      _dismissed = true;
      _loaded = false;
      _banner = null;
    });
    if (banner != null) unawaited(banner.dispose());
    widget.onDismissed?.call();
  }

  @override
  Widget build(BuildContext context) {
    // 未填充/已关闭不占位。
    if (!shouldRenderBotChatBanner(
          dismissed: _dismissed,
          hasLoadedAd: _loaded,
        ) ||
        _banner == null) {
      return const SizedBox.shrink();
    }
    final banner = _banner!;
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.zero,
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: banner.size.width.toDouble(),
                    height: banner.size.height.toDouble(),
                    child: AdWidget(ad: banner),
                  ),
                ),
              ),
              NavoGlassIconButton(
                onPressed: _dismiss,
                icon: AppIcon(
                  HeroAppIcons.xmark,
                  size: 18,
                  color: c.textSecondary,
                ),
                tooltip: AppStrings.t(AppStringKeys.adDismiss),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
