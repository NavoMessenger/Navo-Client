//
//  about_view.dart
//
//  关于 — app identity (Navo wordmark, version) plus tappable links
//  that resolve through the shared link handler.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_review_prompt.dart';
import '../app/app_version.dart';
import '../app/navo_router.dart';
import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/modern_ui.dart';
import '../components/ui_components.dart';
import '../legal/legal_urls.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../update/update_service.dart';
import '../update/update_view.dart';

class AboutView extends StatefulWidget {
  const AboutView({super.key});

  @override
  State<AboutView> createState() => _AboutViewState();
}

class _AboutViewState extends State<AboutView> {
  late final Future<AppVersion> _versionFuture = AppVersion.load();

  Future<void> _openMailto() async {
    final uri = Uri.parse(LegalUrls.supportEmail);
    await launchUrl(uri);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.aboutTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    32,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: [
                    Center(
                      child: Column(
                        children: [
                          const NavoLogo(),
                          const SizedBox(height: AppSpacing.xl),
                          NavoWordmark(
                            color: c.textPrimary,
                            fontSize: AppTextSize.display,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          FutureBuilder<AppVersion>(
                            future: _versionFuture,
                            builder: (context, snapshot) {
                              final version = snapshot.data?.version ?? '...';
                              return Text(
                                AppStrings.t(AppStringKeys.aboutVersion, {
                                  'value1': version,
                                }),
                                style: AppTextStyle.footnote(c.textSecondary),
                              );
                            },
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              AppStrings.t(
                                AppStringKeys.aboutUnofficialDisclaimer,
                              ),
                              textAlign: TextAlign.center,
                              style: AppTextStyle.footnote(c.textTertiary),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),
                    _AboutCard(
                      children: [
                        ValueListenableBuilder<String?>(
                          valueListenable: UpdateService.shared.badge,
                          builder: (context, version, _) => _AboutLinkRow(
                            icon: Icons.system_update_alt_rounded,
                            title: AppStrings.t(AppStringKeys.updateSoftware),
                            value: version ?? '',
                            badge: version != null,
                            onTap: () => NavoRouter.pushPage<void>(
                              context,
                              const UpdateView(),
                            ),
                          ),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.globe.data,
                          title: AppStrings.t(AppStringKeys.aboutWebsite),
                          value: 'www.navo.im',
                          onTap: () => openLink(context, LegalUrls.website),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.solidPaperPlane.data,
                          title: AppStrings.t(
                            AppStringKeys.aboutTelegramChannel,
                          ),
                          value: 'navo.social/NavoMessenger',
                          onTap: () =>
                              openLink(context, LegalUrls.telegramChannel),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.code.data,
                          title: 'GitHub',
                          value: LegalUrls.github.replaceFirst('https://', ''),
                          onTap: () => openLink(context, LegalUrls.github),
                          showDivider: false,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _AboutCard(
                      children: [
                        _AboutLinkRow(
                          icon: HeroAppIcons.solidStar.data,
                          title: AppStrings.t(AppStringKeys.rateAppTitle),
                          value: '',
                          onTap: AppReviewPrompt.instance.openFromAbout,
                          // Debug: long-press to preview the soft-ask dialog.
                          onLongPress: kDebugMode
                              ? () => AppReviewPrompt.instance.debugForcePrompt(
                                  context,
                                )
                              : null,
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.shieldHalved.data,
                          title: AppStrings.t(AppStringKeys.aboutPrivacyPolicy),
                          value: 'navo.im/privacy.html',
                          onTap: () =>
                              openLink(context, LegalUrls.privacyPolicy),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.font.data,
                          title: AppStrings.t(
                            AppStringKeys.aboutTermsOfService,
                          ),
                          value: 'navo.im/terms.html',
                          onTap: () =>
                              openLink(context, LegalUrls.termsOfService),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.code.data,
                          title: MaterialLocalizations.of(
                            context,
                          ).licensesPageTitle,
                          value: '',
                          onTap: () => showLicensePage(
                            context: context,
                            applicationName: 'Navo',
                          ),
                        ),
                        _AboutLinkRow(
                          icon: HeroAppIcons.at.data,
                          title: AppStrings.t(AppStringKeys.aboutContact),
                          value: 'support@navo.im',
                          onTap: _openMailto,
                          showDivider: false,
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
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SettingsCard.rows(children: children);
  }
}

class _AboutLinkRow extends StatelessWidget {
  const _AboutLinkRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.onLongPress,
    this.showDivider = true,
    this.badge = false,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool showDivider;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavigationRow(
          onTap: onTap,
          onLongPress: onLongPress,
          minHeight: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          leading: Badge(
            isLabelVisible: badge,
            child: Icon(icon, size: 20, color: context.colors.action),
          ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.bodyLarge(c.textPrimary),
          ),
          trailing: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: AppTextStyle.callout(c.textSecondary),
          ),
        ),
        if (showDivider)
          Padding(
            padding: const EdgeInsets.only(left: 48),
            child: Divider(height: 1, color: c.divider),
          ),
      ],
    );
  }
}
