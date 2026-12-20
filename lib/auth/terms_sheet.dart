import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import '../legal/legal_urls.dart';
import '../theme/app_theme.dart';

const telegramTermsUrl = 'https://telegram.org/tos';

Future<void> showTelegramTermsSheet(
  BuildContext context, {
  Future<void> Function()? onAccept,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: true,
    builder: (sheetContext) => _TermsSheet(
      onAccept: () async {
        await onAccept?.call();
        if (sheetContext.mounted) Navigator.of(sheetContext).pop();
      },
    ),
  );
}

class _TermsSheet extends StatelessWidget {
  const _TermsSheet({required this.onAccept});

  final Future<void> Function() onAccept;

  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final height = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(
        left: 10,
        right: 10,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 10,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height * 0.9),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.divider,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: context.colors.action,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      child: Text(
                        'N',
                        style: AppTextStyle.display(
                          context.colors.onAction,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        AppStrings.t(AppStringKeys.loginTermsTitle),
                        style: AppTextStyle.display(
                          c.textPrimary,
                          weight: FontWeight.w800,
                        ),
                      ),
                    ),
                    AppIcon(
                      HeroAppIcons.shieldHalved,
                      size: 24,
                      color: c.textSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          AppStrings.t(AppStringKeys.loginTermsBody),
                          style: AppTextStyle.body(
                            c.textSecondary,
                          ).copyWith(height: 1.48),
                        ),
                        const SizedBox(height: 16),
                        _LegalLinkTile(
                          title: AppStrings.t(AppStringKeys.aboutPrivacyPolicy),
                          subtitle: 'www.navo.im/privacy.html',
                          onTap: () =>
                              openLink(context, LegalUrls.privacyPolicy),
                        ),
                        const SizedBox(height: 8),
                        _LegalLinkTile(
                          title: AppStrings.t(
                            AppStringKeys.aboutTermsOfService,
                          ),
                          subtitle: 'www.navo.im/terms.html',
                          onTap: () =>
                              openLink(context, LegalUrls.termsOfService),
                        ),
                        const SizedBox(height: 8),
                        _LegalLinkTile(
                          title: AppStrings.t(
                            AppStringKeys.loginTermsOpenTelegram,
                          ),
                          subtitle: 'telegram.org/tos',
                          onTap: () => _openExternal(telegramTermsUrl),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                _TermsAcceptButton(onPressed: onAccept),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LegalLinkTile extends StatelessWidget {
  const _LegalLinkTile({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.link, size: 19, color: context.colors.action),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.body(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                  Text(subtitle, style: AppTextStyle.caption(c.textSecondary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TermsAcceptButton extends StatefulWidget {
  const _TermsAcceptButton({required this.onPressed});

  final Future<void> Function() onPressed;

  @override
  State<_TermsAcceptButton> createState() => _TermsAcceptButtonState();
}

class _TermsAcceptButtonState extends State<_TermsAcceptButton> {
  bool _working = false;

  Future<void> _submit() async {
    if (_working) return;
    setState(() => _working = true);
    await widget.onPressed();
    if (mounted) setState(() => _working = false);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: AppTheme.brandGradient,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _working ? null : _submit,
          child: Center(
            child: _working
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation(
                        AppTheme.brandGradientForeground,
                      ),
                    ),
                  )
                : Text(
                    AppStrings.t(AppStringKeys.loginTermsAccept),
                    style: AppTextStyle.bodyLarge(
                      AppTheme.brandGradientForeground,
                      weight: AppTextWeight.bold,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
