//
//  onboarding_page.dart
//
//  Single onboarding slide: large hero badge + compact title/body.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../theme/app_theme.dart';

class OnboardingSlide {
  const OnboardingSlide({
    required this.icon,
    required this.titleKey,
    required this.bodyKey,
    required this.accent,
  });

  final AppIconData icon;
  final String titleKey;
  final String bodyKey;

  /// Soft glow tint for this slide (still brand-family).
  final Color accent;
}

List<OnboardingSlide> onboardingSlides() => [
  OnboardingSlide(
    icon: HeroAppIcons.globe,
    titleKey: AppStringKeys.onboardingProxyTitle,
    bodyKey: AppStringKeys.onboardingProxyBody,
    accent: AppTheme.brand,
  ),
  OnboardingSlide(
    icon: HeroAppIcons.wandMagicSparkles,
    titleKey: AppStringKeys.onboardingAiTitle,
    bodyKey: AppStringKeys.onboardingAiBody,
    accent: AppTheme.brandDeep,
  ),
  OnboardingSlide(
    icon: HeroAppIcons.shieldHalved,
    titleKey: AppStringKeys.onboardingPrivacyTitle,
    bodyKey: AppStringKeys.onboardingPrivacyBody,
    accent: AppTheme.brand,
  ),
];

/// One feature page: hero fills upper area, copy sits tight below.
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, required this.slide, this.wide = false});

  final OnboardingSlide slide;

  /// Slightly larger type on desktop / tablet content column.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final badge = wide ? 168.0 : 148.0;
    final iconSize = wide ? 64.0 : 56.0;
    final titleSize = wide ? 32.0 : 28.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: [
          // Hero ~ half of available height via Expanded flex.
          Expanded(
            flex: 11,
            child: Center(
              child: SizedBox(
                width: badge + 48,
                height: badge + 48,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Soft brand glow behind the glass badge.
                    Container(
                      width: badge + 40,
                      height: badge + 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            slide.accent.withValues(
                              alpha: isDark ? 0.45 : 0.28,
                            ),
                            slide.accent.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    glassSurface(
                      semantic: GlassSemantic.card,
                      blur: GlassBlur.thick,
                      material: GlassMaterial.elevated,
                      fill: Color.alphaBlend(
                        surfaceFill(context, thick: true),
                        c.card.withValues(alpha: isDark ? 0.92 : 0.88),
                      ),
                      tint: slide.accent.withValues(
                        alpha: isDark ? 0.12 : 0.08,
                      ),
                      showShadow: true,
                      borderRadius: BorderRadius.circular(badge / 2),
                      width: badge,
                      height: badge,
                      child: Center(
                        child: AppIcon(
                          slide.icon,
                          size: iconSize,
                          color: slide.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Compact copy — no dead middle band.
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                children: [
                  Text(
                    AppStrings.t(slide.titleKey),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ).copyWith(fontSize: titleSize, height: 1.2),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppStrings.t(slide.bodyKey),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(
                      c.textSecondary,
                    ).copyWith(fontSize: wide ? 16.5 : 15.5, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}
