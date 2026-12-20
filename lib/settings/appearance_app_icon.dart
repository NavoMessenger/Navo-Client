part of 'appearance_view.dart';

class AppIconSettingsView extends StatelessWidget {
  const AppIconSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppIconController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.appIconTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    AppSpacing.xl,
                    AppSpacing.xxl,
                    AppSpacing.section,
                  ),
                  children: [
                    if (!controller.supported) ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppSpacing.xxl,
                        ),
                        child: UnsupportedBanner(
                          message: AppStringKeys.appIconUnsupported,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    SettingsCard(
                      children: [
                        for (
                          var i = 0;
                          i < AppIconVariant.values.length;
                          i++
                        ) ...[
                          _AppIconVariantRow(
                            variant: AppIconVariant.values[i],
                            selected:
                                controller.variant == AppIconVariant.values[i],
                            loading: controller.loading,
                            enabled: controller.supported,
                          ),
                          if (i < AppIconVariant.values.length - 1)
                            const InsetDivider(leadingInset: 78),
                        ],
                      ],
                    ),
                    if (controller.supported &&
                        !kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.macOS)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          AppSpacing.md,
                          AppSpacing.xxl,
                          0,
                        ),
                        child: Text(
                          AppStrings.t(AppStringKeys.appIconMacOSHint),
                          style: AppTextStyle.footnote(
                            context.colors.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIconVariantRow extends StatelessWidget {
  const _AppIconVariantRow({
    required this.variant,
    required this.selected,
    required this.loading,
    required this.enabled,
  });

  final AppIconVariant variant;
  final bool selected;
  final bool loading;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final controller = context.read<AppIconController>();
    final canTap = enabled && !loading;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canTap
            ? () async {
                final ok = await controller.setVariant(variant);
                if (!ok && !controller.changeCancelled && context.mounted) {
                  showToast(context, AppStringKeys.appIconChangeFailed);
                }
              }
            : null,
        child: SizedBox(
          height: AppMetric.menuRowHeight + AppSpacing.xl,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  child: DisplayImage.asset(
                    variant.asset,
                    width: AppMetric.headerAvatarSize,
                    height: AppMetric.headerAvatarSize,
                  ),
                ),
                const SizedBox(width: AppSpacing.xl),
                Expanded(
                  child: Text(
                    AppStrings.t(variant.labelKey),
                    style: AppTextStyle.bodyLarge(
                      c.textPrimary,
                      weight: selected
                          ? AppTextWeight.bold
                          : AppTextWeight.medium,
                    ),
                  ),
                ),
                if (selected)
                  AppIcon(
                    HeroAppIcons.check,
                    size: AppIconSize.lg,
                    color: context.colors.action,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
