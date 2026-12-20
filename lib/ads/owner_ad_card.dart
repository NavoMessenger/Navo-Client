//
//  owner_ad_card.dart
//
//  Owner 自定义广告渲染：官方赞助位风格。信息流/插屏大图卡 + 顶部横幅
//  紧凑卡 + 顶部横幅自动轮播 + 进入聊天插屏。
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../chat/link_handler.dart';
import '../components/display_image.dart';
import '../components/app_icons.dart';
import '../components/glass_popup_menu.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'owner_ad_api.dart';
import 'owner_ad_carousel.dart';
import 'owner_ad_controller.dart';
import 'owner_ad_creative.dart';

/// 信息流 / 预览 / 插屏正文卡（赞助位风格）。
class OwnerAdCard extends StatelessWidget {
  const OwnerAdCard({
    super.key,
    required this.creative,
    this.onReport,
    this.onClose,
    this.fill = false,
  });

  final OwnerAdCreative creative;

  /// 举报回调；null 时隐藏举报入口（编辑器预览场景）。
  final Future<void> Function()? onReport;

  /// Explicit user dismissal. Preview cards omit it; live feed cards close
  /// their whole placement and hand the event to the Plus prompt coordinator.
  final VoidCallback? onClose;

  /// true 时（轮播内）图片用 Expanded 填充固定高度。
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return glassCard(
      semantic: GlassSemantic.list,
      margin: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.ownerAdsLabel),
                    style: AppTextStyle.tiny(
                      c.textTertiary,
                      weight: AppTextWeight.semibold,
                    ).copyWith(fontSize: 10.5),
                  ),
                ),
                if (onReport != null)
                  GlassPopupMenu<String>(
                    trigger: AppIcon(
                      HeroAppIcons.ellipsis,
                      size: 16,
                      color: c.textTertiary,
                    ),
                    items: [
                      glass.GlassMenuItem(
                        title: AppStrings.t(AppStringKeys.chatInfoShareLink),
                        onTap: () => unawaited(
                          shareTextLink(
                            context,
                            creative.ctaUrl.isNotEmpty
                                ? '${creative.title}\n${creative.ctaUrl}'
                                : creative.title,
                          ),
                        ),
                      ),
                      glass.GlassMenuItem(
                        title: AppStrings.t(AppStringKeys.ownerAdsReport),
                        isDestructive: true,
                        onTap: () => unawaited(onReport!()),
                      ),
                    ],
                  ),
                if (onClose != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onClose,
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(NavoGlyph.xmark, size: 16),
                    ),
                  ),
              ],
            ),
            if (creative.hasMedia) ...[
              const SizedBox(height: 6),
              if (fill)
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: DisplayImage.network(
                      creative.mediaUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                )
              else
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: DisplayImage.network(
                      creative.mediaUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
            ],
            if (creative.title.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                creative.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.body(
                  c.textPrimary,
                  weight: AppTextWeight.bold,
                ),
              ),
            ],
            if (creative.text.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                creative.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption(c.textSecondary),
              ),
            ],
            if (creative.ctaUrl.isNotEmpty && creative.ctaLabel.isNotEmpty) ...[
              const SizedBox(height: 9),
              Align(
                alignment: Alignment.centerLeft,
                child: NavoGlassButton(
                  height: 36,
                  prominent: true,
                  onPressed: () =>
                      unawaited(openLink(context, creative.ctaUrl)),
                  child: Text(creative.ctaLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 底部按钮广告栏：均分单行，按钮等宽铺满与消息输入行相同的宽度，
/// 标签超长省略号截断。
class OwnerAdBottomBar extends StatelessWidget {
  const OwnerAdBottomBar({
    super.key,
    required this.buttons,
    required this.onTap,
  });

  static const double _gap = 8;

  final List<OwnerAdCreative> buttons;
  final ValueChanged<OwnerAdCreative> onTap;

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();
    // 水平内边距与消息输入行保持一致（紧凑 6 / 常规 8），保证与输入框同宽。
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < AppMetric.composerCompactWidth;
        final inset = compact ? 6.0 : 8.0;
        return Padding(
          padding: EdgeInsets.fromLTRB(inset, 6, inset, 4),
          child: Row(
            children: [
              for (var i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: _gap),
                Expanded(
                  child: _OwnerAdBottomPill(creative: buttons[i], onTap: onTap),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _OwnerAdBottomPill extends StatelessWidget {
  const _OwnerAdBottomPill({required this.creative, required this.onTap});

  final OwnerAdCreative creative;
  final ValueChanged<OwnerAdCreative> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = creative.title.trim().isNotEmpty
        ? creative.title
        : creative.ctaLabel;
    return NavoGlassButton(
      onPressed: () => onTap(creative),
      borderRadius: AppRadius.pill,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.footnote(
          c.textPrimary,
          weight: AppTextWeight.semibold,
        ),
      ),
    );
  }
}

/// 顶部横幅极简单行卡：与置顶消息条同款样式（底色/圆角/描边/阴影），
/// 缩略图 + 单行文案 + ✕（不展示标题）；点击卡片任意位置打开链接，
/// 文案超长省略，尽量少占用聊天框。
class OwnerAdBannerCard extends StatelessWidget {
  const OwnerAdBannerCard({
    super.key,
    required this.creative,
    this.onClose,
    this.onReport,
  });

  final OwnerAdCreative creative;
  final VoidCallback? onClose;
  final Future<void> Function()? onReport;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: creative.ctaUrl.trim().isEmpty
          ? null
          : () => unawaited(openLink(context, creative.ctaUrl)),
      child: glassSurface(
        semantic: GlassSemantic.card,
        showShadow: true,
        borderRadius: BorderRadius.circular(AppRadius.control),
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 第一行：广告标识 + 更多/关闭（与置顶条标题行同构）。
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.ownerAdsLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.tiny(
                      c.textTertiary,
                    ).copyWith(fontSize: 9.5),
                  ),
                ),
                if (onReport != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(onReport!()),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(NavoGlyph.ellipsis, size: 13),
                    ),
                  ),
                if (onClose != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onClose,
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(NavoGlyph.xmark, size: 13),
                    ),
                  ),
              ],
            ),
            // 第二行：缩略图 + 文案（整卡点击打开链接，超长省略）。
            Expanded(
              child: Row(
                children: [
                  if (creative.hasMedia) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.small),
                      child: DisplayImage.network(
                        creative.mediaUrl,
                        width: 28,
                        height: 28,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        creative.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.tiny(
                          c.textSecondary,
                        ).copyWith(fontSize: 10.5),
                      ),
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

/// 顶部横幅自动轮播（≥2 条启用创意时轮播，单条静态；✕ 关闭整条横幅）。
class OwnerAdBannerCarousel extends StatefulWidget {
  const OwnerAdBannerCarousel({
    super.key,
    required this.controller,
    this.height = 52,
    this.onDismissed,
  });

  final OwnerAdController controller;
  final double height;
  final VoidCallback? onDismissed;

  @override
  State<OwnerAdBannerCarousel> createState() => _OwnerAdBannerCarouselState();
}

class _OwnerAdBannerCarouselState extends State<OwnerAdBannerCarousel> {
  bool _dismissed = false;

  Future<void> _report(OwnerAdCreative creative) async {
    final ok = await OwnerAdApi.reportCreative(creative.id);
    if (!mounted) return;
    showToast(
      context,
      ok
          ? AppStringKeys.ownerAdsReported
          : AppStringKeys.groupManagementSetFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    final banners = widget.controller.enabledFor(OwnerAdSlot.banner);
    if (banners.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: widget.height,
      child: banners.length == 1
          ? SizedBox.expand(
              child: OwnerAdBannerCard(
                creative: banners.first,
                onClose: () {
                  setState(() => _dismissed = true);
                  widget.onDismissed?.call();
                },
                onReport: () => _report(banners.first),
              ),
            )
          : OwnerAdCarousel(
              count: banners.length,
              showDots: false,
              itemBuilder: (context, index) => OwnerAdBannerCard(
                creative: banners[index],
                onClose: () {
                  setState(() => _dismissed = true);
                  widget.onDismissed?.call();
                },
                onReport: () => _report(banners[index]),
              ),
            ),
    );
  }
}

/// 常驻聊天底部的广告入口。保持静止以免干扰阅读；按压反馈使用共享控件。
class OwnerAdBreathingLight extends StatelessWidget {
  const OwnerAdBreathingLight({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return NavoGlassButton(
      label: AppStrings.t(AppStringKeys.ownerAdsLabel),
      onPressed: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 8, color: c.linkBlue),
          const SizedBox(width: 6),
          Text(
            AppStrings.t(AppStringKeys.channelAdSponsored),
            style: AppTextStyle.caption(
              c.textSecondary,
              weight: AppTextWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

enum OwnerAdInterstitialAction { dismissed, clicked }

/// 进入聊天插屏：大图玻璃卡（可关闭、可 CTA）。
class OwnerAdInterstitialDialog extends StatelessWidget {
  const OwnerAdInterstitialDialog({super.key, required this.creative});

  final OwnerAdCreative creative;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.ownerAdsLabel),
                  style: AppTextStyle.tiny(
                    c.textTertiary,
                    weight: AppTextWeight.semibold,
                  ).copyWith(fontSize: 10.5),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(
                  context,
                ).pop(OwnerAdInterstitialAction.dismissed),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(NavoGlyph.xmark, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (creative.hasMedia)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: DisplayImage.network(
                  creative.mediaUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          if (creative.title.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              creative.title,
              style: AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.bold,
              ).copyWith(fontSize: AppTextSize.title),
            ),
          ],
          if (creative.text.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              creative.text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.callout(c.textSecondary),
            ),
          ],
          if (creative.ctaUrl.isNotEmpty && creative.ctaLabel.isNotEmpty) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: NavoGlassButton(
                width: double.infinity,
                prominent: true,
                onPressed: () {
                  Navigator.of(context).pop(OwnerAdInterstitialAction.clicked);
                  unawaited(openLink(context, creative.ctaUrl));
                },
                child: Text(creative.ctaLabel),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
