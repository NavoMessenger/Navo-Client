import 'badge_media_view.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../components/display_image.dart';
import '../l10n/app_localizations.dart';
import 'community_badge_models.dart';

/// Shared static theme surface; no blurred layers or animation controllers per tile.
class CommunityBadgeThemeBackground extends StatelessWidget {
  const CommunityBadgeThemeBackground({super.key, required this.theme});
  final CommunityBadgeTheme theme;
  @override
  Widget build(BuildContext context) {
    final colors = theme.colors.map(_hexColor).toList();
    final angle = theme.angle * math.pi / 180;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-math.cos(angle), -math.sin(angle)),
          end: Alignment(math.cos(angle), math.sin(angle)),
          colors: colors,
          stops: const [0, .58, 1],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _BadgePatternPainter(
              pattern: theme.pattern,
              color: _hexColor(theme.foreground),
              intensity: theme.intensity,
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x08000000), Color(0x99000000)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CommunityBadgeCard extends StatelessWidget {
  const CommunityBadgeCard({
    super.key,
    required this.campaign,
    this.serialNumber,
    this.personalUrl,
    this.export = false,
    this.draftMedia,
    this.previewArtwork,
  });

  final CommunityBadgeCampaign campaign;
  final int? serialNumber;
  final String? personalUrl;
  final bool export;
  final String? draftMedia;
  final String? previewArtwork;

  @override
  Widget build(BuildContext context) {
    final art = previewArtwork ?? campaign.artworkUrl;
    final theme = campaign.theme;
    final palette = theme.colors.map(_hexColor).toList(growable: false);
    final foreground = _hexColor(theme.foreground);
    final radians = theme.angle * math.pi / 180;
    final direction = Alignment(math.cos(radians), math.sin(radians));
    final width = export ? 900.0 : 520.0;
    final scale = export ? 1.65 : 1.0;
    return Container(
      width: width,
      constraints: BoxConstraints(minHeight: export ? 1125 : 630),
      padding: EdgeInsets.all(28 * scale),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32 * scale),
        gradient: LinearGradient(
          begin: Alignment(-direction.x, -direction.y),
          end: direction,
          colors: palette,
          stops: const [0, .58, 1],
        ),
        boxShadow: [
          BoxShadow(
            color: palette.last.withValues(alpha: .28),
            blurRadius: 32,
            offset: const Offset(0, 16),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _BadgePatternPainter(
                  pattern: theme.pattern,
                  color: foreground,
                  intensity: theme.intensity,
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 44 * scale,
                    height: 44 * scale,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: foreground.withValues(alpha: .18),
                      borderRadius: BorderRadius.circular(13 * scale),
                      border: Border.all(
                        color: foreground.withValues(alpha: .24),
                      ),
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      color: foreground,
                      size: 24 * scale,
                    ),
                  ),
                  SizedBox(width: 12 * scale),
                  Expanded(
                    child: Text(
                      campaign.chatTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground.withValues(alpha: .88),
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1 * scale,
                        fontSize: 12 * scale,
                      ),
                    ),
                  ),
                  if (serialNumber != null)
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '#${serialNumber.toString().padLeft(4, '0')}',
                          style: TextStyle(
                            color: foreground,
                            fontWeight: FontWeight.w800,
                            fontSize: 20 * scale,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: (art.isEmpty ? 54 : 30) * scale),
              if (art.isNotEmpty) ...[
                Align(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.rotate(
                        angle:
                            ((serialNumber ?? campaign.id.hashCode) % 360) *
                            math.pi /
                            180,
                        child: Container(
                          width: 204 * scale,
                          height: 204 * scale,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: SweepGradient(
                              colors: [
                                foreground.withValues(alpha: .15),
                                palette.last.withValues(alpha: .95),
                                foreground.withValues(alpha: .7),
                                palette[1].withValues(alpha: .4),
                                foreground.withValues(alpha: .15),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 188 * scale,
                        height: 188 * scale,
                        padding: EdgeInsets.all(5 * scale),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: foreground.withValues(alpha: .14),
                          border: Border.all(
                            color: foreground.withValues(alpha: .62),
                            width: 2 * scale,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .22),
                              blurRadius: 24 * scale,
                              offset: Offset(0, 10 * scale),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: BadgeMediaView(
                            art,
                            loop: campaign.id == 'preview',
                            enabled: !export,
                            draft: draftMedia,
                            fallback: Image.network(
                              art,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => ColoredBox(
                                color: foreground.withValues(alpha: .12),
                                child: Icon(
                                  Icons.auto_awesome_rounded,
                                  color: foreground,
                                  size: 64 * scale,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 28 * scale),
              ],
              Text(
                campaign.badgeTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontWeight: FontWeight.w900,
                  height: 1.04,
                  letterSpacing: -1.1 * scale,
                  fontSize: 42 * scale,
                ),
              ),
              SizedBox(height: 14 * scale),
              Text(
                campaign.chatTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground.withValues(alpha: .84),
                  fontSize: 20 * scale,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (campaign.edition > 1) ...[
                SizedBox(height: 8 * scale),
                Text(
                  AppStrings.t('badgeSeriesEdition', {
                    'value1': campaign.edition,
                  }),
                  style: TextStyle(
                    color: foreground.withValues(alpha: .72),
                    fontSize: 13 * scale,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (campaign.tagline.isNotEmpty) ...[
                SizedBox(height: 18 * scale),
                Text(
                  campaign.tagline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground.withValues(alpha: .74),
                    fontSize: 15 * scale,
                    height: 1.4,
                  ),
                ),
              ],
              SizedBox(height: 52 * scale),
              Container(
                padding: EdgeInsets.all(18 * scale),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(22 * scale),
                ),
                child: Row(
                  children: [
                    QrImageView(
                      data: (personalUrl?.isNotEmpty ?? false)
                          ? personalUrl!
                          : campaign.claimUrl,
                      size: 112 * scale,
                      padding: EdgeInsets.zero,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: Color(0xFF111936),
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: Color(0xFF111936),
                      ),
                    ),
                    SizedBox(width: 18 * scale),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            serialNumber == null && campaign.isTargeted
                                ? AppStrings.t('badgeDistribution_targeted')
                                : serialNumber == null
                                ? AppStrings.t(
                                    AppStringKeys
                                        .communityPassportCardClaimHint,
                                  )
                                : AppStrings.t(
                                    AppStringKeys
                                        .communityPassportCardSerialHint,
                                  ),
                            style: TextStyle(
                              color: const Color(0xFF111936),
                              fontSize: 17 * scale,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 7 * scale),
                          Text(
                            serialNumber == null
                                ? AppStrings.t(
                                    AppStringKeys.communityPassportCardLimited,
                                    {'value1': campaign.supply},
                                  )
                                : AppStrings.t(
                                    AppStringKeys.communityPassportCardSaved,
                                  ),
                            style: TextStyle(
                              color: const Color(0xFF5E6882),
                              fontSize: 13 * scale,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 20 * scale),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.communityPassportCardClaimed, {
                        'value1': campaign.claimedCount,
                        'value2': campaign.supply,
                      }),
                      style: TextStyle(
                        color: foreground.withValues(alpha: .72),
                        fontSize: 13 * scale,
                      ),
                    ),
                  ),
                  SizedBox(width: 12 * scale),
                  Expanded(
                    child: Text(
                      'Navo · ${AppStrings.t(AppStringKeys.communityPassportCardOpen)}',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 13 * scale,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact in-app representation of a numbered claim. The full share card is
/// reserved for export; action sheets use this smaller card so the next
/// actions remain visible without scrolling past a poster-sized preview.
class CommunityBadgeClaimCompactCard extends StatelessWidget {
  const CommunityBadgeClaimCompactCard({super.key, required this.claim});

  final CommunityBadgeClaim claim;

  @override
  Widget build(BuildContext context) {
    final campaign = claim.campaign;
    final theme = campaign.theme;
    final palette = theme.colors.map(_hexColor).toList(growable: false);
    final foreground = _hexColor(theme.foreground);
    return LayoutBuilder(
      builder: (context, box) {
        final narrow =
            box.maxWidth < 330 ||
            MediaQuery.textScalerOf(context).scale(14) > 18;
        final icon = Container(
          width: narrow ? 54 : 82,
          height: narrow ? 54 : 82,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: foreground.withValues(alpha: .16),
            border: Border.all(
              color: foreground.withValues(alpha: .62),
              width: 2,
            ),
          ),
          child: ClipOval(
            child: campaign.artworkUrl.isEmpty
                ? ColoredBox(
                    color: foreground.withValues(alpha: .1),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      size: 34,
                      color: foreground,
                    ),
                  )
                : BadgeMediaView(
                    campaign.artworkUrl,
                    fallback: DisplayImage.network(
                      campaign.artworkUrl,
                      width: 74,
                      height: 74,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: foreground.withValues(alpha: .1),
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          size: 34,
                          color: foreground,
                        ),
                      ),
                    ),
                  ),
          ),
        );
        final title = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              campaign.badgeTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: 20,
                height: 1.08,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              campaign.chatTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground.withValues(alpha: .78),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        );
        final serial = FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: foreground.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: foreground.withValues(alpha: .22)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '#${claim.serialNumber.toString().padLeft(4, '0')}',
                  style: TextStyle(
                    color: foreground,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '/ ${campaign.supply}',
                  style: TextStyle(
                    color: foreground.withValues(alpha: .7),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        );
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: palette,
            ),
          ),
          child: narrow
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        icon,
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: serial,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    title,
                  ],
                )
              : Row(
                  children: [
                    icon,
                    const SizedBox(width: 13),
                    Expanded(flex: 2, child: title),
                    const SizedBox(width: 10),
                    Flexible(child: serial),
                  ],
                ),
        );
      },
    );
  }
}

/// Fixed 9:16 personal card used by Telegram Stories. It intentionally keeps
/// the QR on an opaque light plate so arbitrary campaign themes remain
/// scannable after Telegram recompression.
class CommunityBadgeStoryCard extends StatelessWidget {
  const CommunityBadgeStoryCard({super.key, required this.claim})
    : issue = null;
  const CommunityBadgeStoryCard.issue({super.key, required this.issue})
    : claim = null;
  final CommunityBadgeCampaign? issue;

  final CommunityBadgeClaim? claim;

  @override
  Widget build(BuildContext context) {
    final campaign = claim?.campaign ?? issue!;
    final theme = campaign.theme;
    final colors = theme.colors.map(_hexColor).toList(growable: false);
    final foreground = _hexColor(theme.foreground);
    return MediaQuery.withNoTextScaling(
      child: AspectRatio(
        aspectRatio: 9 / 16,
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 28, 26, 26),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _BadgePatternPainter(
                    pattern: theme.pattern,
                    color: foreground,
                    intensity: theme.intensity,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NAVO · COMMUNITY BADGES',
                    style: TextStyle(
                      color: foreground.withValues(alpha: .85),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const Spacer(),
                  Align(
                    child: Container(
                      width: 218,
                      height: 218,
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: foreground.withValues(alpha: .18),
                        border: Border.all(color: foreground, width: 3),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .25),
                            blurRadius: 28,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: campaign.artworkUrl.isEmpty
                            ? ColoredBox(
                                color: foreground.withValues(alpha: .12),
                                child: Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 78,
                                  color: foreground,
                                ),
                              )
                            : BadgeMediaView(
                                campaign.artworkUrl,
                                enabled: false,
                                fallback: Image.network(
                                  campaign.artworkUrl,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: foreground.withValues(alpha: .12),
                                    child: Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 78,
                                      color: foreground,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    campaign.badgeTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 38,
                      height: 1.04,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    claim == null
                        ? campaign.badgeTitle
                        : '#${claim!.serialNumber.toString().padLeft(4, '0')} / '
                              '${campaign.supply}',
                    style: TextStyle(
                      color: foreground,
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    AppStrings.t(AppStringKeys.communityPassportCardFrom, {
                      'value1': campaign.chatTitle,
                    }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground.withValues(alpha: .8),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .96),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        QrImageView(
                          data: claim?.proofUrl ?? campaign.claimUrl,
                          size: 84,
                          padding: EdgeInsets.zero,
                          eyeStyle: const QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: Color(0xFF111936),
                          ),
                          dataModuleStyle: const QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: Color(0xFF111936),
                          ),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.t(
                                  claim == null
                                      ? 'badgeShareClaimInvite'
                                      : AppStringKeys
                                            .communityPassportCardVerify,
                                ),
                                style: const TextStyle(
                                  color: Color(0xFF111936),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (!campaign.isTargeted) ...[
                                const SizedBox(height: 5),
                                Text(
                                  AppStrings.t(
                                    AppStringKeys
                                        .communityPassportCardClaimYours,
                                  ),
                                  style: const TextStyle(
                                    color: Color(0xFF5E6882),
                                    fontSize: 12,
                                  ),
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
            ],
          ),
        ),
      ),
    );
  }
}

Color _hexColor(String value) {
  final normalized = value.replaceFirst('#', '');
  return Color(int.tryParse('FF$normalized', radix: 16) ?? 0xFFFFFFFF);
}

class _BadgePatternPainter extends CustomPainter {
  const _BadgePatternPainter({
    required this.pattern,
    required this.color,
    required this.intensity,
  });

  final CommunityBadgePattern pattern;
  final Color color;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (pattern == CommunityBadgePattern.none || intensity <= 0) return;
    final paint = Paint()
      ..color = color.withValues(alpha: intensity.clamp(0, .35))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    switch (pattern) {
      case CommunityBadgePattern.none:
        return;
      case CommunityBadgePattern.glow:
        canvas.drawCircle(
          Offset(size.width * .82, size.height * .18),
          size.shortestSide * .28,
          Paint()
            ..shader = RadialGradient(
              colors: [
                color.withValues(alpha: intensity),
                color.withValues(alpha: 0),
              ],
            ).createShader(Offset.zero & size),
        );
      case CommunityBadgePattern.stars:
        for (var i = 0; i < 34; i++) {
          final x = ((i * 79) % 101) / 101 * size.width;
          final y = ((i * 47) % 97) / 97 * size.height;
          canvas.drawCircle(Offset(x, y), i % 5 == 0 ? 2 : 1, paint);
        }
      case CommunityBadgePattern.rings:
        for (var i = 1; i <= 4; i++) {
          canvas.drawCircle(
            Offset(size.width * .78, size.height * .26),
            size.shortestSide * i * .11,
            paint,
          );
        }
      case CommunityBadgePattern.grid:
        const gap = 34.0;
        for (var x = -size.height; x < size.width; x += gap) {
          canvas.drawLine(
            Offset(x, 0),
            Offset(x + size.height, size.height),
            paint,
          );
        }
      case CommunityBadgePattern.grain:
        paint.style = PaintingStyle.fill;
        for (var i = 0; i < 90; i++) {
          final x = ((i * 67) % 103) / 103 * size.width;
          final y = ((i * 43) % 107) / 107 * size.height;
          canvas.drawCircle(Offset(x, y), .7, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _BadgePatternPainter oldDelegate) =>
      oldDelegate.pattern != pattern ||
      oldDelegate.color != color ||
      oldDelegate.intensity != intensity;
}

Future<Uint8List?> captureCommunityBadgePng(
  GlobalKey key, {
  double pixelRatio = 2.4,
}) async {
  final boundary = key.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return null;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}
