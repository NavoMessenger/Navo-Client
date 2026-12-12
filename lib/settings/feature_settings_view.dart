//
//  feature_settings_view.dart
//
//  Differentiation hub: bottom tabs and other feature toggles.
//

import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'auto_reaction_view.dart';
import 'bottom_shortcuts_editor.dart';
import 'keyword_blocker_view.dart';
import 'repeat_controller.dart';

class FeatureSettingsView extends StatelessWidget {
  const FeatureSettingsView({super.key});

  void _open(BuildContext context, Widget page) {
    NavoRouter.pushPage<void>(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final repeat = context.watch<RepeatController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.featureTitle)),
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
                    _sectionHeader(
                      context,
                      AppStrings.t(AppStringKeys.featureHighlights),
                    ),
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.featureHideArchived,
                          ),
                          value: theme.hideArchivedChats,
                          onChanged: (value) => theme.hideArchivedChats = value,
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.featureHideDeletedAccounts,
                          ),
                          value: theme.hideDeletedAccounts,
                          onChanged: (value) =>
                              theme.hideDeletedAccounts = value,
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsSwitchRow(
                          title: AppStrings.t(AppStringKeys.featureRepeatTitle),
                          value: repeat.enabled,
                          onChanged: repeat.setEnabled,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              AppStrings.t(AppStringKeys.featureRepeatHint),
                              style: AppTextStyle.caption(
                                c.textTertiary,
                              ).copyWith(height: 1.35),
                            ),
                          ),
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsRow(
                          title: AppStrings.t(AppStringKeys.autoReactionTitle),
                          onTap: () => _open(context, const AutoReactionView()),
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsRow(
                          title: AppStrings.t(AppStringKeys.spamFilterTitle),
                          leading: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: AppIcon(
                              HeroAppIcons.ban,
                              size: 20,
                              color: context.colors.textPrimary,
                            ),
                          ),
                          onTap: () =>
                              _open(context, const KeywordBlockerView()),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 20),
                      child: Text(
                        AppStrings.t(AppStringKeys.featureHighlightsHint),
                        style: AppTextStyle.caption(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    _sectionHeader(
                      context,
                      AppStrings.t(AppStringKeys.featureBottomTabs),
                    ),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStrings.t(
                            AppStringKeys.bottomShortcutsTitle,
                          ),
                          value: AppStrings.t(
                            AppStringKeys.bottomShortcutsSubtitle,
                          ),
                          onTap: () =>
                              _open(context, const BottomShortcutsEditor()),
                        ),
                      ],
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

  Widget _sectionHeader(BuildContext context, String title) => NavoSectionLabel(
    title: Text(title),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );
}
