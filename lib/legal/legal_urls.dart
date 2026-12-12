//
//  legal_urls.dart
//
//  Canonical Navo legal / support URLs used by About, first-launch consent,
//  and store listing materials. Host the matching pages at these paths.
//

/// Public legal and support endpoints for Navo.
abstract final class LegalUrls {
  /// Product website.
  static const website = 'https://www.navo.im';

  /// Hosted privacy policy (also mirrored in [privacyAsset] for offline reading).
  static const privacyPolicy = 'https://www.navo.im/privacy.html';

  /// Hosted terms of service (also mirrored in [termsAsset]).
  static const termsOfService = 'https://www.navo.im/terms.html';

  /// Telegram channel for product updates.
  /// Keep in sync with the public channel once it is created under the Navo name.
  static const telegramChannel = 'https://t.me/NavoMessenger';

  /// Source repository (rename remote to match when publishing).
  static const github = 'https://github.com/NavoMessenger/Navo';

  /// Support / privacy contact.
  static const supportEmail = 'mailto:support@navo.im';

  /// Production Appcast feed for sideload / desktop upgrader builds.
  static const appcast = 'https://www.navo.im/appcast.xml';

  /// Google Play store listing (Android package `im.navo.app`).
  static const playStorePackageId = 'im.navo.app';

  /// Google Play store listing URL (Android package [playStorePackageId]).
  static const playStore =
      'https://play.google.com/store/apps/details?id=im.navo.app';

  /// Bundled markdown mirrors (shipped as Flutter assets).
  static const privacyAsset = 'assets/legal/privacy_policy.md';
  static const termsAsset = 'assets/legal/terms_of_service.md';
  static const licensesAsset = 'assets/legal/open_source_licenses.md';
}
