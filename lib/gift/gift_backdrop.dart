//
//  gift_backdrop.dart
//
//  Official collectible profile backdrop (Telegram Android ProfileActivity /
//  StarGiftPatterns.drawProfileAnimatedPattern):
//    • RadialGradient center_color → edge_color (glow under avatar / top)
//    • Symbol glyphs tinted with symbol_color (pattern_color), NOT SoftLight
//    • Placed in rings around the avatar with distance-based alpha
//

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chat/custom_emoji.dart';
import '../theme/app_theme.dart';

Color giftTdRgb(int? raw, {Color fallback = const Color(0xFF3A7BD5)}) {
  if (raw == null) return fallback;
  return Color(0xFF000000 | (raw & 0xFFFFFF));
}

/// Full-bleed gift theme background (profile cover / detail header).
class GiftBackdrop extends StatelessWidget {
  const GiftBackdrop({
    super.key,
    this.centerColor,
    this.edgeColor,
    this.symbolColor,
    this.symbolCustomEmojiId = 0,
    this.borderRadius,

    /// Logical avatar size used to anchor the pattern ring (profile = 84).
    this.avatarSize = 84,

    /// Measured avatar rect (backdrop-local). Official anchors the pattern
    /// ring to the real avatar position instead of a layout estimate.
    this.avatarRect,

    /// Absolute Y of the radial-gradient center in backdrop-local
    /// coordinates. Official: statusBar + actionBar(48) − 21 + radius/2(96).
    this.gradientCenterY,
    this.solidColor,
    this.child,
  });

  final int? centerColor;
  final int? edgeColor;

  /// TDLib `backdrop_colors.symbol_color` / API `pattern_color`.
  final int? symbolColor;
  final int symbolCustomEmojiId;
  final BorderRadius? borderRadius;
  final double avatarSize;
  final Rect? avatarRect;
  final double? gradientCenterY;

  /// When set, replaces the radial gradient with a flat solid color while
  /// still drawing the symbol pattern on top (background + gift decoration).
  final Color? solidColor;
  final Widget? child;

  bool get hasTheme =>
      centerColor != null || edgeColor != null || symbolCustomEmojiId != 0;

  @override
  Widget build(BuildContext context) {
    final center = giftTdRgb(centerColor);
    final edge = giftTdRgb(edgeColor, fallback: center);
    final symbol = giftTdRgb(symbolColor, fallback: Colors.white);
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        // Official: radius = dp(96)*2, gradient origin near action-bar / avatar.
        final gradRadius = 192.0;
        final gradCy =
            gradientCenterY ?? (math.min(h * 0.28, 72.0) + gradRadius / 2);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (solidColor != null)
              Positioned.fill(child: ColoredBox(color: solidColor!))
            else
              Positioned.fill(
                child: CustomPaint(
                  painter: _RadialBackdropPainter(
                    center: center,
                    edge: edge,
                    focal: Offset(w / 2, gradCy),
                    radius: gradRadius,
                  ),
                ),
              ),
            if (symbolCustomEmojiId != 0 && w.isFinite && h.isFinite)
              Positioned.fill(
                child: IgnorePointer(
                  child: _ProfileSymbolPattern(
                    emojiId: symbolCustomEmojiId,
                    tint: symbol,
                    width: w,
                    height: h,
                    avatarSize: avatarSize,
                    avatarRect: avatarRect,
                  ),
                ),
              ),
            if (child != null) child!,
          ],
        );
      },
    );
    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: content);
    }
    return content;
  }
}

class _RadialBackdropPainter extends CustomPainter {
  _RadialBackdropPainter({
    required this.center,
    required this.edge,
    required this.focal,
    required this.radius,
  });

  final Color center;
  final Color edge;
  final Offset focal;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = RadialGradient(
        center: Alignment(
          (focal.dx / size.width) * 2 - 1,
          (focal.dy / size.height) * 2 - 1,
        ),
        radius: radius / math.min(size.width, size.height),
        colors: [center, edge],
        stops: const [0.0, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _RadialBackdropPainter old) =>
      old.center != center ||
      old.edge != edge ||
      old.focal != focal ||
      old.radius != radius;
}

/// Port of Telegram `StarGiftPatterns.drawProfileAnimatedPattern` at full expand.
class _ProfileSymbolPattern extends StatelessWidget {
  const _ProfileSymbolPattern({
    required this.emojiId,
    required this.tint,
    required this.width,
    required this.height,
    required this.avatarSize,
    this.avatarRect,
  });

  final int emojiId;
  final Color tint;
  final double width;
  final double height;
  final double avatarSize;
  final Rect? avatarRect;

  /// Estimate avatar rect to match [PeerProfileShell] header layout.
  Rect _avatarRect() {
    // Column end-aligned: avatar + gap + name(~24) + subtitle(~15) + bottom pad.
    const bottomStack = 10.0 + 15.0 + 2.0 + 24.0 + 8.0;
    final ay = math.max(48.0, height - bottomStack - avatarSize);
    final ax = (width - avatarSize) / 2;
    return Rect.fromLTWH(ax, ay, avatarSize, avatarSize);
  }

  @override
  Widget build(BuildContext context) {
    final spots = _patternSpots(avatarRect ?? _avatarRect(), width, height);
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (final spot in spots)
          Positioned(
            left: spot.x - spot.size / 2,
            top: spot.y - spot.size / 2,
            width: spot.size,
            height: spot.size,
            child: Opacity(
              opacity: spot.opacity,
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
                child: CustomEmojiView(
                  id: emojiId,
                  size: spot.size,
                  // Pattern glyphs are 17–24dp, below the 28dp animation
                  // threshold — force the TGS playback (official animates
                  // the backdrop symbols as well).
                  forceAnimate: true,
                  static: AppMotion.reduced(context),
                  gift: true,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Port of Telegram `StarGiftPatterns.drawProfileAnimatedPattern` at full expand.
  static List<_Spot> _patternSpots(Rect avatar, double width, double height) {
    // Official anchors to max(avatar, 96dp box centered in expand area).
    const sz = 96.0;
    final aw = math.max(avatar.width, sz);
    final ah = math.max(avatar.height, sz);
    final ax = math.min(avatar.left, (width - sz) / 2);
    final ay = math.max(avatar.top, (height - sz) / 2);
    final acx = ax + aw / 2;
    final acy = ay + ah / 2;

    const p24 = 24.0;
    const p16 = 16.0;
    const p12 = 12.0;
    const p8 = 8.0;
    const p4 = 4.0;
    const p48 = 48.0;
    const p96 = 96.0;
    final r48Cos120 = (p48 + aw / 2) * math.cos(120 * math.pi / 180);
    final r16Cos160 = (p16 + ah / 2) * math.cos(160 * math.pi / 180);

    // triples: x, y, diameter — StarGiftPatterns items[]
    final items = <double>[
      acx,
      ay - p24,
      20,
      acx,
      ay + ah + p24,
      20,
      ax - p16,
      acy - ah / 4 - p8,
      23,
      ax + aw + p16,
      acy - ah / 4 - p8,
      18,
      ax - p16,
      acy + ah / 4 + p8,
      24,
      ax + aw + p16 - p4,
      acy + ah / 4 + p8,
      24,
      ax - p48,
      acy,
      19,
      ax + aw + p48,
      acy,
      19,
      acx + r48Cos120,
      ay - p48 + p12,
      17,
      acx - r48Cos120,
      ay - p48 + p12,
      17,
      acx + r48Cos120,
      ay + ah + p48 - p12,
      20,
      acx - r48Cos120,
      ay + ah + p48 - p12,
      20,
      ax - p48 - p8,
      acy + r16Cos160,
      20,
      ax + aw + p48 + p8,
      acy + r16Cos160,
      19,
      ax - p48 - p8,
      acy - r16Cos160,
      21,
      ax + aw + p48 + p8,
      acy - r16Cos160,
      18,
      ax - p96,
      acy,
      19,
      ax + aw + p96,
      acy,
      19,
    ];

    final spots = <_Spot>[];
    for (var i = 0; i < items.length; i += 3) {
      final x = items[i];
      final y = items[i + 1];
      final size = items[i + 2];
      final bottomAlpha = y > ay + ah + 8
          ? (1.0 - ((y - ay - ah - 8) / 56).clamp(0.0, 1.0))
          : 1.0;
      final dist = 1.0 - (Offset(acx, acy) - Offset(x, y)).distance / (aw * 2);
      final opacity = (dist.clamp(0.0, 1.0) * 0.5 * bottomAlpha).clamp(
        0.0,
        1.0,
      );
      if (opacity < 0.04) continue;
      spots.add(_Spot(x: x, y: y, size: size, opacity: opacity));
    }
    return spots;
  }
}

class _Spot {
  const _Spot({
    required this.x,
    required this.y,
    required this.size,
    required this.opacity,
  });
  final double x;
  final double y;
  final double size;
  final double opacity;
}
