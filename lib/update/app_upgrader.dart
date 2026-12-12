//
//  app_upgrader.dart
//
//  Shared Upgrader configured for Appcast on every platform. Point
//  [appcastURL] at a publicly hosted Sparkle-style RSS feed (see
//  docs/appcast.example.xml). Until the production feed is live, the
//  check fails quietly and no prompt is shown.
//
//  Store builds should prefer the platform store's update flow; Appcast
//  is primarily for sideload / desktop distribution.
//

import 'package:upgrader/upgrader.dart';

import '../legal/legal_urls.dart';

class AppUpgrader {
  AppUpgrader._();

  /// Keep update checks disabled until the production Appcast endpoint serves
  /// XML. The current URL returns a 404 HTML page, which the upstream parser
  /// logs as an XML exception on every launch.
  static const enabled = false;

  /// Hosted Appcast XML (production).
  static const appcastURL = LegalUrls.appcast;

  static UpgraderAppcastStore _store() =>
      UpgraderAppcastStore(appcastURL: appcastURL);

  static final Upgrader instance = Upgrader(
    storeController: UpgraderStoreController(
      onAndroid: _store,
      oniOS: _store,
      onMacOS: _store,
      onWindows: _store,
      onLinux: _store,
      onWeb: _store,
    ),
  );
}
