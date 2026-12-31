import 'package:flutter/material.dart';
import 'package:navo/components/navo_glass_components.dart';

import '../components/display_image.dart';
import '../l10n/app_localizations.dart';
import 'badge_media_view.dart';
import 'badge_ton.dart';
import 'community_badge_card.dart';
import 'community_badge_models.dart';

/// Profile images use bounded thumbnails, never full artwork decode sizes.
class ProfileBadgeImage extends StatelessWidget {
  const ProfileBadgeImage({super.key, required this.url, this.size = 56});
  final String url;
  final double size;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = Icon(
      Icons.workspace_premium_rounded,
      size: size * .46,
      color: colors.primary,
    );
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * .045),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.onSurface.withValues(alpha: .24),
            colors.onSurface.withValues(alpha: .06),
          ],
        ),
        border: Border.all(color: colors.onSurface.withValues(alpha: .16)),
      ),
      child: ClipOval(
        child: ColoredBox(
          color: colors.surfaceContainerHighest,
          child: url.isEmpty
              ? Center(child: fallback)
              : BadgeMediaView(
                  url,
                  compact: true,
                  fallback: DisplayImage.network(
                    url,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    frameBuilder: (_, child, frame, synchronous) =>
                        synchronous || frame != null
                        ? child
                        : Center(child: fallback),
                    errorBuilder: (_, _, _) => Center(child: fallback),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Collection cards keep the serial visible even when community names are long.
class ProfileBadgeCollectionTile extends StatelessWidget {
  const ProfileBadgeCollectionTile({
    super.key,
    required this.claim,
    required this.worn,
    required this.onOpen,
    this.saleLabel,
    this.onSale,
    this.onManage,
    this.showManage = false,
    this.contextual = false,
  });
  final CommunityBadgeClaim claim;
  final bool worn;
  final VoidCallback onOpen;
  final VoidCallback? onSale;
  final String? saleLabel;
  final VoidCallback? onManage;
  final bool showManage;
  final bool contextual;

  @override
  Widget build(BuildContext context) => CommunityBadgeCollectionCard(
    campaign: claim.campaign,
    topLabel: '#${claim.serialNumber.toString().padLeft(4, '0')}',
    subtitle:
        !claim.campaign.isBound &&
            claim.campaign.edition == 1 &&
            !claim.received
        ? (worn
              ? AppStrings.t(AppStringKeys.communityPassportFeaturedStatus)
              : MaterialLocalizations.of(
                  context,
                ).formatCompactDate(claim.claimedAt.toLocal()))
        : null,
    subtitleSemantics:
        !claim.campaign.isBound &&
            claim.campaign.edition == 1 &&
            !claim.received &&
            !worn
        ? AppStrings.t('badgeGuideEarned', {
            'value1': MaterialLocalizations.of(
              context,
            ).formatShortDate(claim.claimedAt.toLocal()),
          })
        : null,
    nft: claim.supportsNft ? claim : null,
    checked: worn,
    contextual: contextual,
    onOpen: onOpen,
    saleLabel: saleLabel,
    onSale: onSale,
    onManage: onManage,
    showManage: showManage,
  );
}

/// One visual card for personal claims and group/channel campaigns. Campaigns
/// supply counts/status instead of inventing a personal claim or serial number.
class CommunityBadgeCollectionCard extends StatelessWidget {
  const CommunityBadgeCollectionCard({
    super.key,
    required this.campaign,
    required this.topLabel,
    required this.onOpen,
    this.subtitle,
    this.subtitleSemantics,
    this.indicatorLabel,
    this.nft,
    this.checked = false,
    this.contextual = false,
    this.saleLabel,
    this.onSale,
    this.onManage,
    this.showManage = false,
  });
  final CommunityBadgeCampaign campaign;
  final String topLabel;
  final CommunityBadgeClaim? nft;
  final String? subtitle, subtitleSemantics, indicatorLabel;
  final bool checked, contextual, showManage;
  final VoidCallback onOpen;
  final VoidCallback? onSale;
  final String? saleLabel;
  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CommunityBadgeThemeBackground(theme: campaign.theme),
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: ProfileBadgeImage(
                            url: campaign.artworkThumbUrl.isEmpty
                                ? campaign.artworkUrl
                                : campaign.artworkThumbUrl,
                            size: 112,
                          ),
                        ),
                      ),
                    ),
                    if (saleLabel == null && nft != null)
                      ValueListenableBuilder<BadgeNftState?>(
                        valueListenable: BadgeNftSync.watch(nft!),
                        builder: (context, live, _) {
                          final state = live ?? nft!.nftState;
                          if (state == null) return const SizedBox.shrink();
                          return Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0x80000000),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    nft!.received &&
                                            nft!.held &&
                                            state == BadgeNftState.minted
                                        ? badgeTonText('持有 NFT', 'Owned NFT')
                                        : badgeNftLabel(state),
                                    maxLines: 1,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    SizedBox(height: nft == null ? 6 : 3),
                    Text(
                      campaign.badgeTitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    if (saleLabel != null)
                      SizedBox(
                        height: 44,
                        child: TextButton(
                          key: ValueKey('sell-${nft?.id}'),
                          onPressed: onSale,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: const Color(0x59000000),
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: const StadiumBorder(),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              saleLabel!,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle ??
                            (campaign.edition > 1
                                ? '${campaign.chatTitle} · ${AppStrings.t('badgeSeriesEdition', {'value1': campaign.edition})}'
                                : campaign.chatTitle),
                        semanticsLabel: subtitleSemantics,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xE6FFFFFF),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 6,
            left: 7,
            right: showManage ? 41 : 7,
            child: GestureDetector(
              onTap: onOpen,
              behavior: HitTestBehavior.translucent,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      topLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (checked || contextual)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Tooltip(
                        message:
                            indicatorLabel ??
                            AppStrings.t(
                              checked
                                  ? AppStringKeys
                                        .communityPassportFeaturedStatus
                                  : AppStringKeys
                                        .communityPassportContextualStatus,
                            ),
                        child: Icon(
                          checked
                              ? Icons.check_circle_rounded
                              : Icons.forum_rounded,
                          color: Colors.white,
                          size: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (showManage)
            Positioned(
              top: 0,
              right: 0,
              child: SizedBox(
                width: 44,
                height: 44,
                child: NavoGlassIconButton(
                  visualSize: 30,
                  padding: EdgeInsets.zero,
                  tooltip: AppStrings.t(
                    AppStringKeys.communityPassportWearManageTitle,
                  ),
                  onPressed: onManage,
                  iconSize: 18,
                  color: Colors.white,
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
