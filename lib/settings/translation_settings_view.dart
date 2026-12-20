//
//  translation_settings_view.dart
//
//  翻译 settings: provider and target language preferences.
//

import 'package:navo/components/page_layout.dart';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/telegram_language_controller.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'translation_api.dart';
import 'translation_controller.dart';

class TranslationSettingsView extends StatefulWidget {
  const TranslationSettingsView({super.key});

  @override
  State<TranslationSettingsView> createState() =>
      _TranslationSettingsViewState();
}

class _TranslationSettingsViewState extends State<TranslationSettingsView> {
  late final Future<Set<TranslationProvider>> _availableProvidersFuture =
      NativeTranslationApi.availableProviders();

  @override
  Widget build(BuildContext context) {
    final translation = context.watch<TranslationController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: telegramText(AppStringKeys.messageActionTranslate),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    14,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: [
                    _card(context, [
                      _switchRow(
                        context,
                        icon: HeroAppIcons.language.data,
                        title: AppStrings.t(
                          AppStringKeys.translationSettingsTitle,
                        ),
                        value: translation.enabled,
                        onChanged: (v) => translation.enabled = v,
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _card(context, [
                      _switchRow(
                        context,
                        icon: HeroAppIcons.language.data,
                        title: AppStrings.t(
                          AppStringKeys.translationAutoTranslate,
                        ),
                        value:
                            translation.enabled &&
                            translation.autoTranslateEnabled,
                        switchEnabled: translation.enabled,
                        onChanged: (v) {
                          translation.autoTranslateEnabled = v;
                          if (v) {
                            showToast(
                              context,
                              AppStringKeys.translationAutoTranslateHint,
                              visibleFor: const Duration(milliseconds: 2200),
                            );
                          }
                        },
                      ),
                      const InsetDivider(leadingInset: 56),
                      _skipLanguagesRow(context, translation),
                    ]),
                    const SizedBox(height: 14),
                    _card(context, [
                      _navRow(
                        context,
                        icon: HeroAppIcons.networkWired.data,
                        title: AppStrings.t(
                          AppStringKeys.translationSettingsService,
                        ),
                        trailing: translation.providerLabel,
                        onTap: () => _showProviderPicker(context),
                      ),
                      const InsetDivider(leadingInset: 56),
                      _navRow(
                        context,
                        icon: HeroAppIcons.globe.data,
                        title: AppStrings.t(
                          AppStringKeys.translationSettingsTargetLanguage,
                        ),
                        trailing: translation.targetLanguageLabel,
                        onTap: () => _showTargetPicker(context),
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

  void _showProviderPicker(BuildContext context) {
    showAdaptiveSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final c = context.colors;
        final translation = context.watch<TranslationController>();
        return SafeArea(
          child: glassCard(
            margin: isDesktopPlatform
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(12, 0, 12, 12),
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: FutureBuilder<Set<TranslationProvider>>(
              future: _availableProvidersFuture,
              builder: (context, snapshot) {
                final nativeProviders =
                    snapshot.data ?? const <TranslationProvider>{};
                final providers = TranslationProvider.selectableProviders
                    .where(
                      (provider) =>
                          !provider.isNative ||
                          nativeProviders.contains(provider),
                    )
                    .toList();
                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: providers.length,
                  separatorBuilder: (_, _) =>
                      const InsetDivider(leadingInset: 56),
                  itemBuilder: (context, i) {
                    final provider = providers[i];
                    final selected = translation.provider == provider;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        translation.provider = provider;
                        Navigator.of(context).pop();
                      },
                      child: SizedBox(
                        height: 52,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              _iconBadge(
                                context,
                                HeroAppIcons.networkWired.data,
                                context.colors.action,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  provider.label.l10n(context),
                                  style: AppTextStyle.bodyLarge(c.textPrimary),
                                ),
                              ),
                              if (selected)
                                AppIcon(
                                  HeroAppIcons.check,
                                  size: 18,
                                  color: context.colors.action,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _showTargetPicker(BuildContext context) {
    showAdaptiveSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final c = context.colors;
        final translation = context.watch<TranslationController>();
        return SafeArea(
          child: glassCard(
            margin: isDesktopPlatform
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(12, 0, 12, 12),
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: TranslationController.targetLanguages.length,
              separatorBuilder: (_, _) => const InsetDivider(leadingInset: 56),
              itemBuilder: (context, i) {
                final language = TranslationController.targetLanguages[i];
                final selected =
                    translation.targetLanguageCode == language.code;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    translation.targetLanguageCode = language.code;
                    Navigator.of(context).pop();
                  },
                  child: SizedBox(
                    height: 52,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          _iconBadge(
                            context,
                            HeroAppIcons.globe.data,
                            context.colors.action,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              language.label.l10n(context),
                              style: AppTextStyle.bodyLarge(c.textPrimary),
                            ),
                          ),
                          if (selected)
                            AppIcon(
                              HeroAppIcons.check,
                              size: 18,
                              color: context.colors.action,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _card(BuildContext context, List<Widget> children) =>
      SettingsCard.rows(children: children);

  Widget _skipLanguagesRow(
    BuildContext context,
    TranslationController translation,
  ) {
    final c = context.colors;
    final skip = translation.skipLanguages;
    final label = skip.isEmpty ? '' : skip.map(_skipLanguageLabel).join('、');
    return NavigationRow(
      onTap: () => _showSkipLanguagesPicker(context),
      minHeight: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _iconBadge(
        context,
        HeroAppIcons.globe.data,
        context.colors.action,
      ),
      title: Text(
        AppStrings.t(AppStringKeys.translationDontTranslate),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.bodyLarge(c.textPrimary),
      ),
      trailing: SizedBox(
        width: math.min(MediaQuery.sizeOf(context).width * 0.42, 190),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: AppTextStyle.footnote(c.textTertiary),
        ),
      ),
    );
  }

  void _showSkipLanguagesPicker(BuildContext context) {
    final translation = context.read<TranslationController>();
    final candidates = <String>[];
    for (final language in TranslationController.targetLanguages) {
      final family = TranslationController.normalizeLanguageCode(language.code);
      if (family != null && !candidates.contains(family)) {
        candidates.add(family);
      }
    }
    showAdaptiveSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final c = context.colors;
        return SafeArea(
          child: glassCard(
            margin: isDesktopPlatform
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(12, 0, 12, 12),
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: StatefulBuilder(
              builder: (context, setSheetState) {
                final skip = translation.skipLanguages;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: candidates.length + 1,
                        separatorBuilder: (_, _) =>
                            const InsetDivider(leadingInset: 56),
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            return SizedBox(
                              height: 52,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Row(
                                  children: [
                                    _iconBadge(
                                      context,
                                      HeroAppIcons.globe.data,
                                      context.colors.action,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        AppStrings.t(
                                          AppStringKeys
                                              .translationDontTranslate,
                                        ),
                                        style: AppTextStyle.bodyLarge(
                                          c.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          final family = candidates[i - 1];
                          final selected = skip.contains(family);
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              final next = Set<String>.of(skip);
                              if (!next.add(family)) next.remove(family);
                              translation.setSkipLanguages(next);
                              setSheetState(() {});
                            },
                            child: SizedBox(
                              height: 52,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _skipLanguageLabel(family),
                                        style: AppTextStyle.bodyLarge(
                                          c.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (selected)
                                      AppIcon(
                                        HeroAppIcons.check,
                                        size: 18,
                                        color: context.colors.action,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        width: double.infinity,
                        child: NavoGlassButton(
                          prominent: true,
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(
                            AppStrings.t(AppStringKeys.addMembersDone),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  String _skipLanguageLabel(String familyCode) {
    for (final language in TranslationController.targetLanguages) {
      final family = TranslationController.normalizeLanguageCode(language.code);
      if (family == familyCode) {
        return AppStrings.t(language.label);
      }
    }
    return familyCode;
  }

  Widget _switchRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool switchEnabled = true,
  }) {
    final c = context.colors;
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _iconBadge(context, icon, context.colors.action),
            const SizedBox(width: 12),
            Text(
              title.l10n(context),
              style: AppTextStyle.bodyLarge(
                switchEnabled ? c.textPrimary : c.textTertiary,
              ),
            ),
            const Spacer(),
            NavoGlassSwitch(
              value: value,
              onChanged: switchEnabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _navRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String trailing,
    required VoidCallback? onTap,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _iconBadge(context, icon, context.colors.action),
      title: Text(
        title.l10n(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.bodyLarge(c.textPrimary),
      ),
      trailing: SizedBox(
        width: math.min(MediaQuery.sizeOf(context).width * 0.42, 190),
        child: Text(
          trailing.l10n(context),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: AppTextStyle.footnote(c.textTertiary),
        ),
      ),
      showChevron: onTap != null,
    );
  }

  Widget _iconBadge(BuildContext context, IconData icon, Color color) =>
      Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        child: Icon(icon, size: 15, color: Colors.white),
      );
}
