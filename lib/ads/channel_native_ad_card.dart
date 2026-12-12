//
//  channel_native_ad_card.dart
//
//  In-transcript native ad row styled like an incoming channel post.
//

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'channel_native_ad_loader.dart';

/// Renders a preloaded native ad for [slot].
/// Returns an empty box until fill arrives — no skeleton placeholder.
class ChannelNativeAdCard extends StatefulWidget {
  const ChannelNativeAdCard({
    super.key,
    required this.slot,
    required this.loader,
  });

  final int slot;
  final ChannelNativeAdLoader loader;

  @override
  State<ChannelNativeAdCard> createState() => _ChannelNativeAdCardState();
}

class _ChannelNativeAdCardState extends State<ChannelNativeAdCard> {
  /// Same fraction as MessageBubble so width tracks chat bubbles.
  static const double _bubbleMaxWidthFraction = 0.75;
  final Object _widgetOwner = Object();
  bool _ownsWidget = false;

  @override
  void initState() {
    super.initState();
    widget.loader.addListener(_onLoader);
    _ownsWidget = widget.loader.claimWidget(widget.slot, _widgetOwner);
    // 只加载本卡片 slot（当前仅使用最新消息下方 slot 0）。
    widget.loader.loadIfNeeded(slots: [widget.slot]);
  }

  @override
  void dispose() {
    widget.loader.removeListener(_onLoader);
    if (_ownsWidget) widget.loader.releaseWidget(widget.slot, _widgetOwner);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ChannelNativeAdCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loader == widget.loader && oldWidget.slot == widget.slot) {
      return;
    }
    oldWidget.loader.removeListener(_onLoader);
    if (_ownsWidget) {
      oldWidget.loader.releaseWidget(oldWidget.slot, _widgetOwner);
    }
    _ownsWidget = false;
    widget.loader.addListener(_onLoader);
    _ownsWidget = widget.loader.claimWidget(widget.slot, _widgetOwner);
  }

  void _onLoader() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ad = widget.loader.adForSlot(widget.slot);
    // Never attach one NativeAd to two AdWidgets. A transient duplicate row
    // is intentionally empty until the currently mounted row is disposed.
    if (!_ownsWidget) {
      _ownsWidget = widget.loader.claimWidget(widget.slot, _widgetOwner);
      if (!_ownsWidget) return const SizedBox.shrink();
    }
    // No fill yet (or permanently failed): occupy no space — do not show a
    // skeleton placeholder when AdMob has no material to display.
    if (ad == null) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final bubbleMax =
        MediaQuery.sizeOf(context).width * _bubbleMaxWidthFraction;

    // Channel posts have no avatar column — keep the same left edge.
    // Do NOT ClipRRect the AdWidget: clipping advertiser assets makes AdMob
    // report "Advertiser assets outside native ad view".
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bubbleMax),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: ChannelNativeAdLoader.adContentHeight,
                width: bubbleMax,
                child: AdWidget(ad: ad),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  AppStringKeys.channelAdSponsored.l10n(context),
                  style: AppTextStyle.tiny(
                    c.textTertiary,
                    weight: AppTextWeight.medium,
                  ).copyWith(height: 1.1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
