//
//  settings_view.dart
//
//  设置 — presented full-screen from the 我 drawer. Pushes the functional
//  sub-screens (edit profile, notifications, privacy & security, general).
//  On wide layouts, the app router shell hosts this as the left list and
//  routes destinations into the right branch outlet via [onOpenDetail].
//  Port of the Swift `SettingsView`.
//

import 'dart:async';
import '../call/call_history_page.dart';

import 'package:flutter/material.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../app/app_version.dart';
import '../update/update_service.dart';
import '../app/branch_motion.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../community_passport/community_passport_views.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../plus/plus_view.dart';
import '../premium/premium_features_view.dart';
import '../summary/summary_settings_view.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'about_view.dart';
import 'appearance_view.dart';
import 'chat_folders_view.dart';
import 'edit_profile_view.dart';
import 'feature_settings_view.dart';
import 'general_settings_view.dart';
import 'language_settings_view.dart';
import 'notification_settings_view.dart';
import 'privacy_security_view.dart';
import 'proxy_view.dart';
import 'translation_settings_view.dart';

typedef SettingsOpenDetail = void Function(String id, Widget page);

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    this.onOpenDetail,
    this.selectedDetailId,
    this.showBackButton = false,
    this.onBack,
  });

  /// When set (desktop split), open destinations in the right pane instead of push.
  final SettingsOpenDetail? onOpenDetail;
  final String? selectedDetailId;

  /// Tools-tab chrome: show back that returns to Messages (or pops when
  /// [onBack] is null).
  ///
  /// Mobile settings can also be pushed as the parent of a deep settings
  /// destination (for example Chat list -> Chat folders). In that case the
  /// nearest Navigator remains the source of truth for whether this root can
  /// pop; callers do not need to predict the route depth with this flag.
  final bool showBackButton;
  final VoidCallback? onBack;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final Future<AppVersion> _versionFuture = AppVersion.load();
  bool _loggingOut = false;

  bool get _split => widget.onOpenDetail != null;

  void _open(String id, Widget Function() destination) {
    final page = destination();
    final open = widget.onOpenDetail;
    if (open != null) {
      open(id, page);
      return;
    }
    NavoRouter.pushPage<void>(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final page = NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: NavoFixedChrome(
        header: NavHeader(
          rootTitle: true,
          title: AppStrings.t(AppStringKeys.profileSettings),
          onBack: widget.showBackButton ? widget.onBack : null,
          // A phone settings root may either be a StatefulShellRoute root or
          // a page pushed below an initial detail. Navigator.canPop()
          // distinguishes those cases after the detail is dismissed. Split
          // panes are embedded branch roots and must not inherit a back
          // action from an ancestor navigator.
          automaticallyImplyBack: !_split || widget.showBackButton,
        ),
        body: NavoPageContent(
          child: ScrollConfiguration(
            behavior: const DesktopScrollBehavior(),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.xxl,
                _split ? AppSpacing.lg : AppSpacing.xl,
                AppSpacing.xxl,
                AppSpacing.section + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                BranchRow(
                  index: 0,
                  child: _card([
                    _navRow(
                      context,
                      'edit_profile',
                      HeroAppIcons.circleUser.data,
                      AppStrings.t(AppStringKeys.editProfileTitle),
                      () => EditProfileView(showBackButton: !_split),
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                BranchRow(
                  index: 1,
                  child: _card([
                    _navRow(
                      context,
                      'community_passport',
                      Icons.workspace_premium_rounded,
                      AppStrings.t(AppStringKeys.communityPassportMine),
                      () => const CommunityPassportView(),
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                BranchRow(
                  index: 2,
                  child: _card([
                    _navRow(
                      context,
                      'notifications',
                      HeroAppIcons.bell.data,
                      AppStrings.t(AppStringKeys.notificationTitle),
                      () => const NotificationSettingsView(),
                    ),
                    _divider(context),
                    _navRow(
                      context,
                      'privacy',
                      HeroAppIcons.shieldHalved.data,
                      AppStrings.t(AppStringKeys.privacySecurityTitle),
                      () => const PrivacySecurityView(),
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                _card([
                  _navRow(
                    context,
                    'general',
                    HeroAppIcons.gear.data,
                    AppStrings.t(AppStringKeys.generalTitle),
                    () => const GeneralSettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'call_history',
                    HeroAppIcons.phone.data,
                    AppStrings.t(AppStringKeys.navoCallHistory),
                    () => const CallHistoryPage(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'chat_folders',
                    HeroAppIcons.folder.data,
                    AppStrings.t(AppStringKeys.chatFoldersManageTitle),
                    () => ChatFoldersView(showBackButton: !_split),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'language',
                    HeroAppIcons.language.data,
                    AppStrings.t(AppStringKeys.languageTitle),
                    () => const LanguageSettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'feature',
                    HeroAppIcons.grip.data,
                    AppStrings.t(AppStringKeys.featureTitle),
                    () => const FeatureSettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'appearance',
                    HeroAppIcons.wandMagicSparkles.data,
                    AppStrings.t(AppStringKeys.appearanceTitle),
                    () => const AppearanceView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'display',
                    HeroAppIcons.eye.data,
                    AppStrings.t(AppStringKeys.appearanceDisplay),
                    () => const DisplaySettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'translation',
                    HeroAppIcons.language.data,
                    telegramText(AppStringKeys.messageActionTranslate),
                    () => const TranslationSettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'summary',
                    HeroAppIcons.wandMagicSparkles.data,
                    AppStrings.t(AppStringKeys.summarySettingsTitle),
                    () => const SummarySettingsView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'proxy',
                    HeroAppIcons.globe.data,
                    AppStrings.t(AppStringKeys.proxyTitle),
                    () => ProxyView(showBackButton: !_split),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'premium',
                    HeroAppIcons.star.data,
                    AppStrings.t(AppStringKeys.premiumTitle),
                    () => const PremiumFeaturesView(),
                  ),
                  _divider(context),
                  _navRow(
                    context,
                    'navoPlus',
                    HeroAppIcons.star.data,
                    'Navo Plus',
                    () => const PlusView(),
                  ),
                  _divider(context),
                  _aboutRow(context),
                ]),
                const SizedBox(height: 14),
                _logoutCard(context),
              ],
            ),
          ),
        ),
      ),
    );

    if (_split) return page;
    return ChatWallpaperLayer(child: page);
  }

  Widget _card(List<Widget> children) =>
      Builder(builder: (context) => SettingsCard.rows(children: children));

  Widget _divider(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 56, right: AppSpacing.md),
      child: SizedBox(
        height: AppMetric.divider,
        child: ColoredBox(
          color: surfaceBorder(context).withValues(alpha: 0.55),
        ),
      ),
    );
  }

  Widget _rowLabel(
    BuildContext context,
    IconData icon,
    String title, {
    String? trailing,
    bool badge = false,
    bool selected = false,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    final radius = BorderRadius.circular(AppRadius.control);
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppDuration.fast),
      decoration: selected
          ? BoxDecoration(color: c.selectionFill, borderRadius: radius)
          : null,
      child: NavigationRow(
        onTap: onTap,
        hoverColor: selected ? Colors.transparent : null,
        minHeight: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        leading: SizedBox.square(
          dimension: 28,
          child: Badge(
            isLabelVisible: badge,
            child: Icon(
              icon,
              size: 21,
              color: selected ? c.action : c.textSecondary,
            ),
          ),
        ),
        title: Text(
          title.l10n(context),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.bodyLarge(
            c.textPrimary,
            weight: selected ? AppTextWeight.semibold : AppTextWeight.regular,
          ),
        ),
        trailing: trailing == null
            ? null
            : SizedBox(
                width: 110,
                child: Text(
                  trailing,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppTextStyle.footnote(c.textTertiary),
                ),
              ),
        // Selection goes to the adjacent pane in split mode.
        showChevron: !_split,
      ),
    );
  }

  Widget _navRow(
    BuildContext context,
    String id,
    IconData icon,
    String title,
    Widget Function() destination,
  ) {
    final selected = widget.selectedDetailId == id;
    return _rowLabel(
      context,
      icon,
      title,
      selected: selected,
      onTap: () => _open(id, destination),
    );
  }

  Widget _aboutRow(BuildContext context) {
    const id = 'about';
    final selected = widget.selectedDetailId == id;
    return FutureBuilder<AppVersion>(
      future: _versionFuture,
      builder: (context, snapshot) => ValueListenableBuilder<String?>(
        valueListenable: UpdateService.shared.badge,
        builder: (context, version, _) => _rowLabel(
          context,
          HeroAppIcons.circleInfo.data,
          AppStrings.t(AppStringKeys.settingsAboutNavo),
          trailing: 'v${snapshot.data?.version ?? '...'}',
          selected: selected,
          onTap: () => _open(id, () => const AboutView()),
          badge: version != null,
        ),
      ),
    );
  }

  Widget _logoutCard(BuildContext context) {
    return DesktopClickable(
      enabled: !_loggingOut,
      onTap: () => unawaited(_logOut()),
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: glassSurface(
        semantic: GlassSemantic.control,
        borderRadius: BorderRadius.circular(AppRadius.control),
        height: 52,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loggingOut) ...[
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
              ],
              Text(
                AppStrings.t(
                  _loggingOut
                      ? AppStringKeys.settingsLoggingOut
                      : AppStringKeys.settingsLogOut,
                ),
                style: AppTextStyle.bodyLarge(context.colors.danger),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _logOut() async {
    if (_loggingOut) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.settingsLogOut,
      message: AppStringKeys.settingsLogOutConfirm,
      confirmText: AppStringKeys.settingsLogOut,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _loggingOut = true);
    final accounts = context.read<AccountStore>();
    final auth = context.read<AuthManager>();
    try {
      await accounts.logOutActivePreservingBackups(auth);
    } catch (error) {
      if (!mounted) return;
      setState(() => _loggingOut = false);
      showToast(
        context,
        AppStrings.t(AppStringKeys.settingsLogOutFailed, {
          'value1': error.toString(),
        }),
      );
      return;
    }
    if (mounted) {
      Navigator.of(context).maybePop();
    }
  }
}
