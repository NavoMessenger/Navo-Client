import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../resource/owner_binding_sheet.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'community_badge_catalog.dart';
import 'community_badge_collection_grid.dart';
import 'community_badge_collection_tile.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';
import 'community_passport_views.dart';

Future<void> bindCommunityBadgeIdentity(
  BuildContext context,
  CommunityBadgeCatalog catalog,
) async {
  final slot = TdClient.shared.activeSlot;
  final client = TdClient.shared.requestClientId;
  final bound = await showTelegramIdentityBindingSheet(
    context,
    title: AppStrings.t('badgeCatalogBind'),
    subtitle: AppStrings.t('badgeCatalogVerifyRecipient'),
  );
  if (!context.mounted || !TdClient.shared.isClientActiveForSlot(slot, client))
    return;
  if (bound == true) await catalog.refresh();
}

class CommunityBadgesTab extends StatelessWidget {
  const CommunityBadgesTab({super.key, required this.catalog});
  final CommunityBadgeCatalog catalog;

  Future<void> _open(
    BuildContext context,
    CommunityBadgeCampaign campaign,
  ) async {
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    if (campaign.claimedByMe) {
      try {
        final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
        final claims = await CommunityPassportApi.passport(me.int64('id') ?? 0);
        if (!context.mounted ||
            !TdClient.shared.isClientActiveForSlot(slot, client))
          return;
        final own = claims
            .where((claim) => claim.campaign.id == campaign.id)
            .firstOrNull;
        if (own != null) {
          await showCommunityBadgeDetailsSheet(
            context,
            campaign: own.campaign,
            claim: own,
            isOwnClaim: true,
          );
        } else {
          await NavoRouter.pushPage<void>(
            context,
            CommunityBadgeClaimView(token: campaign.publicToken),
          );
        }
      } catch (_) {
        if (context.mounted &&
            TdClient.shared.isClientActiveForSlot(slot, client)) {
          showToast(context, AppStrings.t('communityPassportNetworkError'));
        }
      }
    } else {
      await NavoRouter.pushPage<void>(
        context,
        CommunityBadgeClaimView(token: campaign.publicToken),
      );
    }
    if (context.mounted && TdClient.shared.isClientActiveForSlot(slot, client))
      await catalog.refresh();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: catalog,
    builder: (context, _) => RefreshIndicator(
      onRefresh: catalog.refresh,
      child: CommunityBadgeCollectionGrid(
        scrollKey: const PageStorageKey('community-badges'),
        header: catalog.canVerifyIdentity
            ? Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                child: Material(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: const Icon(Icons.redeem_outlined),
                    title: Text(AppStrings.t('badgeCatalogBind')),
                    subtitle: Text(AppStrings.t('badgeCatalogVerifyRecipient')),
                    trailing: Icon(NavoGlyph.next(context)),
                    onTap: () => bindCommunityBadgeIdentity(context, catalog),
                  ),
                ),
              )
            : null,
        footer: catalog.loading
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: NavoBusyIndicator(),
                ),
              )
            : catalog.failed || catalog.nextCursor != null
            ? Center(
                child: TextButton(
                  onPressed: catalog.failed && catalog.nextCursor == null
                      ? catalog.refresh
                      : catalog.loadMore,
                  child: Text(
                    AppStrings.t(
                      catalog.failed ? 'badgeCatalogRetry' : 'badgeCatalogMore',
                    ),
                  ),
                ),
              )
            : null,
        itemCount: catalog.items.length,
        itemBuilder: (context, index) {
          final campaign = catalog.items[index];
          return CommunityBadgeCollectionCard(
            campaign: campaign,
            topLabel: '${campaign.claimedCount}/${campaign.supply}',
            subtitle: AppStrings.t(communityBadgeStatusKey(campaign)),
            checked: campaign.claimedByMe,
            indicatorLabel: AppStrings.t(communityBadgeStatusKey(campaign)),
            onOpen: () => _open(context, campaign),
          );
        },
      ),
    ),
  );
}
