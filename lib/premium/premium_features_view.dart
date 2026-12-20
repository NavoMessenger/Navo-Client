//
//  premium_features_view.dart
//
//  Read-only Telegram Premium feature showcase. No in-app purchase —
//  non-subscribers are pointed at the official Telegram app.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'premium_status.dart';

class PremiumFeaturesView extends StatefulWidget {
  const PremiumFeaturesView({super.key});

  @override
  State<PremiumFeaturesView> createState() => _PremiumFeaturesViewState();
}

class _PremiumFeaturesViewState extends State<PremiumFeaturesView> {
  bool _loading = true;
  String? _error;
  List<_PremiumFeatureItem> _features = const [];
  String? _subscriptionLabel;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final features = <_PremiumFeatureItem>[];
      String? subscriptionLabel;

      try {
        final state = await TdClient.shared.query({'@type': 'getPremiumState'});
        final stateType = state.obj('state')?.type;
        if (stateType == 'premiumStatePurchaseAvailable') {
          subscriptionLabel = null;
        } else if (stateType != null) {
          subscriptionLabel = AppStrings.t(AppStringKeys.premiumStatusActive);
        }
        final sections =
            state.objects('animations') ??
            state.objects('features') ??
            const <Map<String, dynamic>>[];
        for (final section in sections) {
          final title = section.str('title')?.trim();
          final description =
              section.str('description')?.trim() ??
              section.obj('description')?.str('text')?.trim();
          final type = section.obj('feature')?.type ?? section.type;
          if (title != null && title.isNotEmpty) {
            features.add(
              _PremiumFeatureItem(
                title: title,
                description: description ?? '',
                type: type ?? '',
              ),
            );
          } else if (type != null && type.startsWith('premiumFeature')) {
            features.add(
              _PremiumFeatureItem(
                title: _featureTitle(type),
                description: description ?? '',
                type: type,
              ),
            );
          }
        }
      } catch (_) {}

      if (features.isEmpty) {
        try {
          final raw = await TdClient.shared.query({
            '@type': 'getPremiumFeatures',
            'source': {'@type': 'premiumSourceSettings'},
          });
          final list =
              raw.objects('features') ?? const <Map<String, dynamic>>[];
          for (final item in list) {
            final type = item.type ?? '';
            if (type.isEmpty) continue;
            features.add(
              _PremiumFeatureItem(
                title: _featureTitle(type),
                description: '',
                type: type,
              ),
            );
          }
        } catch (_) {}
      }

      if (features.isEmpty) {
        features.addAll(_fallbackFeatures());
      }

      if (!mounted) return;
      setState(() {
        _features = features;
        _subscriptionLabel = subscriptionLabel;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _features = _fallbackFeatures();
        _loading = false;
      });
    }
  }

  static List<_PremiumFeatureItem> _fallbackFeatures() {
    return [
      _PremiumFeatureItem(
        title: AppStrings.t(AppStringKeys.premiumFeatureEmojiStatus),
        description: '',
        type: 'premiumFeatureEmojiStatus',
      ),
      _PremiumFeatureItem(
        title: AppStrings.t(AppStringKeys.premiumFeatureCustomEmoji),
        description: '',
        type: 'premiumFeatureCustomEmoji',
      ),
      _PremiumFeatureItem(
        title: AppStrings.t(AppStringKeys.premiumFeatureVoiceToText),
        description: '',
        type: 'premiumFeatureVoiceToText',
      ),
      _PremiumFeatureItem(
        title: AppStrings.t(AppStringKeys.premiumFeatureAdvancedChatManagement),
        description: '',
        type: 'premiumFeatureAdvancedChatManagement',
      ),
      _PremiumFeatureItem(
        title: AppStrings.t(AppStringKeys.premiumFeatureProfileBadge),
        description: '',
        type: 'premiumFeatureProfileBadge',
      ),
    ];
  }

  static String _featureTitle(String type) {
    return switch (type) {
      'premiumFeatureIncreasedLimits' => AppStrings.t(
        AppStringKeys.premiumFeatureIncreasedLimits,
      ),
      'premiumFeatureIncreasedUploadLimit' => AppStrings.t(
        AppStringKeys.premiumFeatureIncreasedUploadLimit,
      ),
      'premiumFeatureImprovedDownloadSpeed' => AppStrings.t(
        AppStringKeys.premiumFeatureImprovedDownloadSpeed,
      ),
      'premiumFeatureVoiceToText' => AppStrings.t(
        AppStringKeys.premiumFeatureVoiceToText,
      ),
      'premiumFeatureDisabledAds' => AppStrings.t(
        AppStringKeys.premiumFeatureDisabledAds,
      ),
      'premiumFeatureUniqueReactions' ||
      'premiumFeatureUniqueStickers' ||
      'premiumFeatureCustomEmoji' => AppStrings.t(
        AppStringKeys.premiumFeatureCustomEmoji,
      ),
      'premiumFeatureAdvancedChatManagement' => AppStrings.t(
        AppStringKeys.premiumFeatureAdvancedChatManagement,
      ),
      'premiumFeatureProfileBadge' => AppStrings.t(
        AppStringKeys.premiumFeatureProfileBadge,
      ),
      'premiumFeatureEmojiStatus' => AppStrings.t(
        AppStringKeys.premiumFeatureEmojiStatus,
      ),
      'premiumFeatureAnimatedProfilePhoto' => AppStrings.t(
        AppStringKeys.premiumFeatureAnimatedProfilePhoto,
      ),
      'premiumFeatureForumTopicIcon' => AppStrings.t(
        AppStringKeys.premiumFeatureForumTopicIcon,
      ),
      'premiumFeatureAppIcons' => AppStrings.t(
        AppStringKeys.premiumFeatureAppIcons,
      ),
      'premiumFeatureRealTimeChatTranslation' => AppStrings.t(
        AppStringKeys.premiumFeatureTranslation,
      ),
      _ =>
        type
            .replaceFirst('premiumFeature', '')
            .replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m.group(1)}')
            .trim(),
    };
  }

  AppIconData _iconFor(String type) {
    if (type.contains('Emoji') || type.contains('Sticker')) {
      return HeroAppIcons.solidFaceSmile;
    }
    if (type.contains('Voice') || type.contains('Translation')) {
      return HeroAppIcons.language;
    }
    if (type.contains('Download') || type.contains('Upload')) {
      return HeroAppIcons.download;
    }
    if (type.contains('Ads')) {
      return HeroAppIcons.shieldHalved;
    }
    return HeroAppIcons.solidStar;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isPremium = context.watch<PremiumStatus>().isPremium;
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.premiumTitle)),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: NavoBusyIndicator())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        children: [
                          glassCard(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Row(
                                children: [
                                  Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: context.colors.action,
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.control,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.star_rounded,
                                      color: context.colors.onAction,
                                      size: 28,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          AppStrings.t(
                                            AppStringKeys.premiumTitle,
                                          ),
                                          style: AppTextStyle.bodyLarge(
                                            c.textPrimary,
                                            weight: AppTextWeight.bold,
                                          ).copyWith(fontSize: 18),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          isPremium
                                              ? (_subscriptionLabel ??
                                                    AppStrings.t(
                                                      AppStringKeys
                                                          .premiumStatusActive,
                                                    ))
                                              : AppStrings.t(
                                                  AppStringKeys
                                                      .premiumStatusInactive,
                                                ),
                                          style: AppTextStyle.callout(
                                            c.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              style: AppTextStyle.footnote(c.textTertiary),
                            ),
                          ],
                          const SizedBox(height: 14),
                          glassCard(
                            child: Column(
                              children: [
                                for (var i = 0; i < _features.length; i++) ...[
                                  if (i > 0)
                                    const InsetDivider(leadingInset: 56),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 14,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        AppIcon(
                                          _iconFor(_features[i].type),
                                          size: 22,
                                          color: context.colors.action,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                _features[i].title,
                                                style: AppTextStyle.bodyLarge(
                                                  c.textPrimary,
                                                  weight:
                                                      AppTextWeight.semibold,
                                                ),
                                              ),
                                              if (_features[i]
                                                  .description
                                                  .isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  _features[i].description,
                                                  style: AppTextStyle.footnote(
                                                    c.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (!isPremium) ...[
                            const SizedBox(height: 16),
                            glassCard(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  AppStrings.t(
                                    AppStringKeys.premiumSubscribeViaOfficial,
                                  ),
                                  style: AppTextStyle.callout(
                                    c.textSecondary,
                                  ).copyWith(height: 1.4),
                                ),
                              ),
                            ),
                          ],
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

class _PremiumFeatureItem {
  const _PremiumFeatureItem({
    required this.title,
    required this.description,
    required this.type,
  });

  final String title;
  final String description;
  final String type;
}
