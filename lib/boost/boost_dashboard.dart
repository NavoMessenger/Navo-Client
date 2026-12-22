part of 'chat_boost_view.dart';

/// The counter follows the end of the fill, including at the two extremes.
class _CounterPosition extends SingleChildLayoutDelegate {
  const _CounterPosition(this.progress);
  final double progress;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (size.width * progress - childSize.width / 2).clamp(
      0.0,
      size.width - childSize.width,
    ),
    0,
  );

  @override
  bool shouldRelayout(_CounterPosition oldDelegate) =>
      oldDelegate.progress != progress;
}

class _FilledTrack extends CustomClipper<Rect> {
  const _FilledTrack(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_FilledTrack oldClipper) => oldClipper.fraction != fraction;
}

class _BoostMeter extends StatelessWidget {
  const _BoostMeter({required this.status});
  final BoostStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = HSLColor.fromColor(c.action);
    final gradient = LinearGradient(
      colors: [c.action, accent.withHue((accent.hue + 38) % 360).toColor()],
    );
    final fraction = status.progress;
    String level(int value) =>
        AppStrings.t(AppStringKeys.boostLevelBadge, {'value1': value});
    final next = status.isMaxLevel
        ? AppStrings.t(AppStringKeys.boostMaxLevel)
        : level(status.level + 1);
    Widget labels(Color color) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: DefaultTextStyle.merge(
        style: AppTextStyle.footnote(color, weight: AppTextWeight.semibold),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: Row(
          children: [
            Expanded(child: Text(level(status.level))),
            const SizedBox(width: 8),
            Expanded(child: Text(next, textAlign: TextAlign.end)),
          ],
        ),
      ),
    );
    final scale = MediaQuery.textScalerOf(context);
    return Semantics(
      label: level(status.level),
      value: status.isMaxLevel
          ? '${status.boostCount} · $next'
          : AppStrings.t(AppStringKeys.boostProgressOf, {
              'value1': status.boostCount,
              'value2': status.nextLevelBoostCount,
            }),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 31 + scale.scale(22),
            child: CustomSingleChildLayout(
              delegate: _CounterPosition(fraction),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: gradient,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            HeroAppIcons.flash,
                            size: 19,
                            color: c.onAction,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${status.boostCount}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.title(
                                c.onAction,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: const Offset(0, -5),
                    child: Transform.rotate(
                      angle: 0.785398,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: Color.lerp(
                            gradient.colors.first,
                            gradient.colors.last,
                            .5,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: ColoredBox(
              color: c.searchFill,
              child: Stack(
                children: [
                  labels(c.textPrimary),
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: fraction,
                        child: DecoratedBox(
                          key: const ValueKey('boost-fill'),
                          decoration: BoxDecoration(gradient: gradient),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ClipRect(
                      clipper: _FilledTrack(fraction),
                      child: labels(c.onAction),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BoostOverview extends StatelessWidget {
  const _BoostOverview(this.status);
  final BoostStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget tile(String key, String value, [String? detail]) => NavoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppStrings.t(key), style: AppTextStyle.caption(c.textSecondary)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(value, style: AppTextStyle.pageTitle(context)),
              if (detail != null)
                Text(detail, style: AppTextStyle.footnote(c.textSecondary)),
            ],
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, size) {
        final wide =
            size.maxWidth >= MediaQuery.textScalerOf(context).scale(270);
        final width = wide ? (size.maxWidth - 8) / 2 : size.maxWidth;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in [
              tile(AppStringKeys.boostLevel, '${status.level}'),
              tile(
                AppStringKeys.boostPremiumMembers,
                '~${status.premiumMemberCount}',
                status.premiumPercent,
              ),
              tile(AppStringKeys.boostActive, '${status.boostCount}'),
              if (!status.isMaxLevel)
                tile(AppStringKeys.boostLevelTarget, '${status.levelCost}'),
            ])
              SizedBox(width: width, child: item),
          ],
        );
      },
    );
  }
}

class _BoostAction extends StatelessWidget {
  const _BoostAction(this.icon, this.label, this.onTap);
  final AppIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: NavoGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 23, color: context.colors.action),
            const SizedBox(height: 6),
            Text(
              AppStrings.t(label),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(
                context.colors.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _BoosterRow extends StatelessWidget {
  const _BoosterRow({
    required this.boost,
    required this.user,
    required this.open,
  });
  final ChatBoostEntry boost;
  final Future<TdObject?>? user;
  final VoidCallback? open;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return FutureBuilder<TdObject?>(
      future: user,
      builder: (context, snapshot) {
        final peer = snapshot.data;
        final source = boost.isGiveaway
            ? AppStringKeys.boostSourceGiveaway
            : boost.isGiftCode
            ? AppStringKeys.boostSourceGiftCode
            : AppStringKeys.boostSourcePremium;
        final name = peer != null
            ? TDParse.userName(peer)
            : boost.starCount > 0
            ? AppStrings.t(AppStringKeys.giveawayStars, {
                'value1': boost.starCount,
              })
            : boost.isUnclaimed
            ? AppStrings.t(AppStringKeys.boostUnclaimed)
            : snapshot.connectionState == ConnectionState.waiting
            ? '…'
            : AppStrings.t(AppStringKeys.momentsUnknown);
        final details = [
          if (!boost.isPremium) AppStrings.t(source),
          if (boost.userId == 0 &&
              boost.starCount == 0 &&
              boost.durationMonths > 0)
            AppStrings.t(AppStringKeys.navoMonths, {
              'value1': boost.durationMonths,
            }),
          if (boost.expirationDate > 0)
            AppStrings.t(AppStringKeys.boostExpiresOn, {
              'value1': DateText.fullDateTime(boost.expirationDate),
            }),
        ];
        return InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                if (peer != null)
                  PhotoAvatar(
                    title: name,
                    size: 38,
                    photo: TDParse.smallPhoto(peer.obj('profile_photo')),
                  )
                else
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: c.selectionFill,
                    child: AppIcon(
                      boost.starCount > 0
                          ? HeroAppIcons.solidStar
                          : boost.isPremium
                          ? HeroAppIcons.circleUser
                          : HeroAppIcons.gift,
                      color: c.action,
                      size: 20,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.body(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: c.selectionFill,
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AppIcon(
                                    HeroAppIcons.flash,
                                    size: 13,
                                    color: c.action,
                                  ),
                                  Text(
                                    '${boost.count}',
                                    style: AppTextStyle.caption(
                                      c.action,
                                      weight: AppTextWeight.semibold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (details.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          details.join(' · '),
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
                if (open != null)
                  AppIcon(
                    HeroAppIcons.next(context),
                    size: 16,
                    color: c.textTertiary,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
