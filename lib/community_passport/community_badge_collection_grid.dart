import 'package:flutter/material.dart';

import '../profile/peer_profile/profile_collectible_grid.dart';

/// Profile, group and channel badges share column density, card proportions,
/// gutters and scroll padding. Optional notices never consume a grid cell.
class CommunityBadgeCollectionGrid extends StatelessWidget {
  const CommunityBadgeCollectionGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.scrollKey,
    this.header,
    this.footer,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Key? scrollKey;
  final Widget? header, footer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => CustomScrollView(
      key: scrollKey,
      primary: true,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (header != null) SliverToBoxAdapter(child: header),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          sliver: SliverGrid(
            gridDelegate: profileCollectibleGrid(
              constraints.maxWidth - 8,
              labelScale: MediaQuery.textScalerOf(context).scale(14) / 14,
            ),
            delegate: SliverChildBuilderDelegate(
              itemBuilder,
              childCount: itemCount,
            ),
          ),
        ),
        if (footer != null) SliverToBoxAdapter(child: footer),
        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ],
    ),
  );
}
