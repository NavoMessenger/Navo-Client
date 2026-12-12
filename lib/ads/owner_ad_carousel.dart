//
//  owner_ad_carousel.dart
//
//  通用自动轮播（banner / 信息流共用）：4s 自动切换 + 手动滑动（触摸后
//  暂停 3s 恢复）+ 圆点指示；系统关闭动画时不自动播；单条静态展示。
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../components/viewport_visibility.dart';
import '../theme/app_theme.dart';

/// 轮播下一索引（纯函数，可单测）：越界回绕。
int ownerCarouselNextIndex(int current, int count) {
  if (count <= 0) return 0;
  return (current + 1) % count;
}

/// 是否启用自动轮播（纯函数）：≥2 条且系统动画未关闭。
bool ownerCarouselAutoplay({
  required int count,
  required bool disableAnimations,
}) =>
    count > 1 && !disableAnimations;

enum OwnerAdDotsPosition { bottomRight, bottomCenter }

class OwnerAdCarousel extends StatefulWidget {
  const OwnerAdCarousel({
    super.key,
    required this.count,
    required this.itemBuilder,
    this.height,
    this.dotsPosition = OwnerAdDotsPosition.bottomRight,
    this.showDots = true,
  });

  final int count;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final double? height;
  final OwnerAdDotsPosition dotsPosition;
  final bool showDots;

  @override
  State<OwnerAdCarousel> createState() => _OwnerAdCarouselState();
}

class _OwnerAdCarouselState extends State<OwnerAdCarousel> {
  static const _autoPlayInterval = Duration(seconds: 4);
  static const _resumeDelay = Duration(seconds: 3);

  final PageController _controller = PageController();
  Timer? _timer;
  bool _visualActive = false;
  int _index = 0;
  bool _autoplayStarted = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery 只能在 initState 完成后访问。
    if (!_autoplayStarted) {
      _autoplayStarted = true;
      _startAutoplay();
    }
  }

  @override
  void didUpdateWidget(OwnerAdCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count) _startAutoplay();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startAutoplay() {
    _timer?.cancel();
    if (!_visualActive) return;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!ownerCarouselAutoplay(
      count: widget.count,
      disableAnimations: reduceMotion,
    )) {
      return;
    }
    _timer = Timer.periodic(_autoPlayInterval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = ownerCarouselNextIndex(_index, widget.count);
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _timer?.cancel();
      _timer = Timer(_resumeDelay, _startAutoplay);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => ViewportVisibility(
    useGlobalBounds: true,
    onVisibilityChanged: (active) {
      _visualActive = active;
      _startAutoplay();
    },
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: widget.height,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: Stack(
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: widget.count,
              onPageChanged: (index) => setState(() => _index = index),
              itemBuilder: widget.itemBuilder,
            ),
            if (widget.count > 1 && widget.showDots)
              Positioned(
                right: widget.dotsPosition == OwnerAdDotsPosition.bottomRight
                    ? 10
                    : null,
                left: widget.dotsPosition == OwnerAdDotsPosition.bottomCenter
                    ? 0
                    : null,
                bottom: 6,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.count; i++)
                      Container(
                        width: i == _index ? 14 : 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: i == _index
                              ? AppTheme.brand
                              : c.textTertiary.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(3),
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
