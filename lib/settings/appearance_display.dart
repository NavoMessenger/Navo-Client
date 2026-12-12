part of 'appearance_view.dart';

class DisplaySettingsView extends StatelessWidget {
  const DisplaySettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.appearanceDisplay)),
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
                    _card(context, [
                      _toggleRow(
                        context,
                        HeroAppIcons.users.data,
                        AppStrings.t(AppStringKeys.appearanceRoundGroupAvatars),
                        theme.circularGroupAvatars,
                        (v) => theme.circularGroupAvatars = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.eyeSlash.data,
                        AppStrings.t(
                          AppStringKeys.appearanceHidePhoneInSidebar,
                        ),
                        theme.hideSidebarPhone,
                        (v) => theme.hideSidebarPhone = v,
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _card(context, [
                      _toggleRow(
                        context,
                        HeroAppIcons.idBadge.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowGroupMemberTitles,
                        ),
                        theme.showMemberTags,
                        (v) => theme.showMemberTags = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.images.data,
                        AppStrings.t(
                          AppStringKeys.appearanceMergeConsecutiveImages,
                        ),
                        theme.groupImageMessages,
                        (v) => theme.groupImageMessages = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.palette.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowPremiumNameColor,
                        ),
                        theme.showChatPremiumNameColors,
                        (v) => theme.showChatPremiumNameColors = v,
                        subdued: true,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.solidFaceSmile.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowPremiumStatusEmoji,
                        ),
                        theme.showChatPremiumEmojiStatus,
                        (v) => theme.showChatPremiumEmojiStatus = v,
                        subdued: true,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.penToSquare.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowEditAndReadMarks,
                        ),
                        theme.showMessageMetaIndicators,
                        (v) => theme.showMessageMetaIndicators = v,
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t(AppStringKeys.appearanceChatList),
                    ),
                    _card(context, [
                      _toggleRow(
                        context,
                        HeroAppIcons.filter.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowChatFiltersOnTop,
                        ),
                        theme.showChatFolderFilter,
                        (v) => theme.showChatFolderFilter = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.magnifyingGlass.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowChatListSearch,
                        ),
                        theme.showChatListSearch,
                        (v) => theme.showChatListSearch = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.palette.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowPremiumNameColor,
                        ),
                        theme.showPremiumNameColors,
                        (v) => theme.showPremiumNameColors = v,
                        subdued: true,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.solidFaceSmile.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowPremiumStatusEmoji,
                        ),
                        theme.showPremiumEmojiStatus,
                        (v) => theme.showPremiumEmojiStatus = v,
                        subdued: true,
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t(AppStringKeys.appearanceUnreadBadge),
                    ),
                    _card(context, [
                      _toggleRow(
                        context,
                        HeroAppIcons.message.data,
                        AppStrings.t(
                          AppStringKeys.appearanceShowUnreadChatCount,
                        ),
                        theme.unreadBadgeShowsChatCount,
                        (v) => theme.unreadBadgeShowsChatCount = v,
                      ),
                      _toggleRow(
                        context,
                        HeroAppIcons.solidBell.data,
                        AppStrings.t(
                          AppStringKeys.appearanceCapUnreadCountAt99,
                        ),
                        theme.capUnreadBadgeAt99,
                        (v) => theme.capUnreadBadgeAt99 = v,
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String t) =>
      const AppearanceView()._label(context, t);

  Widget _card(BuildContext context, List<Widget> rows) =>
      const AppearanceView()._card(context, rows);

  Widget _toggleRow(
    BuildContext context,
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    bool subdued = false,
  }) => const AppearanceView()._toggleRow(
    context,
    icon,
    label,
    value,
    onChanged,
    subdued: subdued,
  );
}

extension _DisplayAppearanceHelpers on AppearanceView {
  static const _colorSwatchSize = (AppMetric.hitTarget - AppSpacing.xxs) * 0.9;
  static const _colorSwatchGap = AppSpacing.xxl * 0.9;

  static const _palette = [
    Color(0xFF007AFF), // iOS system blue (default)
    Color(0xFF2DC100), // 绿
    Color(0xFF00C4B3), // 青
    Color(0xFF4A6CF7), // 靛蓝
    Color(0xFF8E7BFF), // 紫
    Color(0xFFFF5E7D), // 粉
    Color(0xFFFA5151), // 红
    Color(0xFFFF9500), // 橙
    Color(0xFFFFCC00), // 黄
    Color(0xFF9ACD32), // 青柠
    Color(0xFF00A884), // 翠绿
    Color(0xFF32ADE6), // 天蓝
    Color(0xFF5E5CE6), // 蓝紫
    Color(0xFFAF52DE), // 洋紫
    Color(0xFFFF2D55), // 玫红
    Color(0xFF8E8E93), // 灰
  ];

  Widget _colorCard(BuildContext context, ThemeController theme) {
    final c = context.colors;
    final selected = theme.brandColor.toARGB32();
    return glassCard(
      enableBlur: false,
      showShadow: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xxl,
          vertical: AppSpacing.xxl,
        ),
        child: Wrap(
          spacing: _colorSwatchGap,
          runSpacing: AppSpacing.xl * 0.9,
          children: [
            for (final color in _palette)
              Semantics(
                button: true,
                selected: color.toARGB32() == selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => theme.brandColor = color,
                  child: Container(
                    width: _colorSwatchSize,
                    height: _colorSwatchSize,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: color.toARGB32() == selected
                          ? Border.all(
                              color: c.textPrimary,
                              width: AppMetric.selectedBorder,
                            )
                          : Border.all(
                              color: surfaceBorder(context),
                              width: AppMetric.divider,
                            ),
                    ),
                    child: color.toARGB32() == selected
                        ? AppIcon(
                            HeroAppIcons.check,
                            size: 18,
                            color: readableForeground(color),
                          )
                        : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _fontSizeCard(BuildContext context, ThemeController theme) {
    final c = context.colors;
    return glassCard(
      enableBlur: false,
      showShadow: false,
      child: Column(
        children: [
          _scaleSlider(
            context,
            icon: HeroAppIcons.font.data,
            title: AppStrings.t(AppStringKeys.appearanceFontSize),
            value: theme.fontScale,
            min: ThemeController.minFontScale,
            max: ThemeController.maxFontScale,
            divisions: 24,
            leading: Text('A', style: AppTextStyle.footnote(c.textSecondary)),
            trailing: Text(
              'A',
              style: AppTextStyle.display(
                c.textPrimary,
              ).copyWith(fontSize: AppTextSize.largeDisplay),
            ),
            onChanged: (value) => theme.fontScale = value,
          ),
          const InsetDivider(leadingInset: 52),
          _scaleSlider(
            context,
            icon: HeroAppIcons.tableCells.data,
            title: AppStrings.t(AppStringKeys.appearanceInterfaceSize),
            value: theme.interfaceScale,
            min: ThemeController.minInterfaceScale,
            max: ThemeController.maxInterfaceScale,
            divisions: 84,
            leading: AppIcon(
              HeroAppIcons.square,
              size: AppTextSize.body,
              color: c.textSecondary,
            ),
            trailing: AppIcon(
              HeroAppIcons.square,
              size: AppIconSize.add,
              color: c.textPrimary,
            ),
            onChanged: (value) => theme.interfaceScale = value,
          ),
          const InsetDivider(leadingInset: 52),
          _scaleSlider(
            context,
            icon: HeroAppIcons.message.data,
            title: AppStrings.t(AppStringKeys.appearanceChatFontSize),
            value: theme.chatFontScale,
            min: ThemeController.minChatFontScale,
            max: ThemeController.maxChatFontScale,
            divisions: 24,
            leading: Text('A', style: AppTextStyle.footnote(c.textSecondary)),
            trailing: Text(
              'A',
              style: AppTextStyle.display(
                c.textPrimary,
              ).copyWith(fontSize: AppTextSize.largeDisplay),
            ),
            onChanged: (value) => theme.chatFontScale = value,
          ),
        ],
      ),
    );
  }

  Widget _scaleSlider(
    BuildContext context, {
    required IconData icon,
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required Widget leading,
    required Widget trailing,
    required ValueChanged<double> onChanged,
  }) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxl,
        AppSpacing.lg,
        AppSpacing.xxl,
        AppSpacing.md,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: AppTheme.brand),
              const SizedBox(width: AppSpacing.xl),
              Text(title, style: AppTextStyle.bodyLarge(c.textPrimary)),
              const Spacer(),
              Text(
                '${(value * 100).round()}%',
                style: AppTextStyle.body(c.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              SizedBox(
                width: AppIconSize.nav,
                child: Center(child: leading),
              ),
              Expanded(
                child: CupertinoSlider(
                  value: value,
                  min: min,
                  max: max,
                  divisions: divisions,
                  activeColor: AppTheme.brand,
                  onChanged: onChanged,
                ),
              ),
              SizedBox(
                width: AppIconSize.toolbar + AppSpacing.xs,
                child: Center(child: trailing),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.only(left: AppSpacing.xxl, bottom: AppSpacing.sm),
    child: Text(t, style: AppTextStyle.footnote(context.colors.textTertiary)),
  );

  Widget _card(
    BuildContext context,
    List<Widget> rows, {
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) {
    return SettingsCard(
      padding: padding,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) const InsetDivider(leadingInset: 52),
        ],
      ],
    );
  }

  Widget _choiceRow(
    BuildContext context,
    IconData icon,
    String label,
    bool selected,
    VoidCallback onTap, {
    bool subdued = false,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.xxs,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Row(
            children: [
              Icon(
                icon,
                size: AppIconSize.xl,
                color: subdued ? c.textSecondary : AppTheme.brand,
              ),
              const SizedBox(width: AppSpacing.xl),
              Text(
                label.l10n(context),
                style: AppTextStyle.bodyLarge(c.textPrimary),
              ),
              const Spacer(),
              if (selected)
                AppIcon(
                  HeroAppIcons.check,
                  size: AppIconSize.lg,
                  color: AppTheme.brand,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toggleRow(
    BuildContext context,
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    bool subdued = false,
  }) {
    final c = context.colors;
    return SizedBox(
      height: AppMetric.menuRowHeight + AppSpacing.xxs,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        child: Row(
          children: [
            Icon(
              icon,
              size: AppIconSize.xl,
              color: subdued ? c.textSecondary : AppTheme.brand,
            ),
            const SizedBox(width: AppSpacing.xl),
            Text(label, style: AppTextStyle.bodyLarge(c.textPrimary)),
            const Spacer(),
            NavoGlassSwitch(
              value: value,
              activeColor: AppTheme.brand,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _navigationRow(
    BuildContext context,
    String label,
    String value,
    VoidCallback onTap, {
    IconData? icon,
    Widget? preview,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: AppMetric.menuRowHeight + AppSpacing.xxs,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
      gap: AppSpacing.xl,
      leading: icon != null
          ? Icon(icon, size: AppIconSize.xl, color: AppTheme.brand)
          : preview == null
          ? null
          : ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: preview,
            ),
      title: Text(label, style: AppTextStyle.bodyLarge(c.textPrimary)),
      trailing: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.end,
        style: AppTextStyle.body(c.textTertiary),
      ),
    );
  }
}
