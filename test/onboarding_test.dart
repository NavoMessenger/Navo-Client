import 'package:flutter_test/flutter_test.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/onboarding/onboarding_gate.dart';
import 'package:navo/onboarding/onboarding_page.dart';

void main() {
  test('onboarding exposes three feature slides', () {
    final slides = onboardingSlides();
    expect(slides, hasLength(3));
    expect(slides[0].titleKey, AppStringKeys.onboardingProxyTitle);
    expect(slides[1].titleKey, AppStringKeys.onboardingAiTitle);
    expect(slides[2].titleKey, AppStringKeys.onboardingPrivacyTitle);
  });

  test('onboarding prefs key is versioned', () {
    expect(OnboardingGate.seenKey, 'navo.onboarding.seen.v1');
  });
}
