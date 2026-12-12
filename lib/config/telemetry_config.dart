//
//  telemetry_config.dart
//
//  Compile-time gates for ads / analytics by store channel.
//
//  Examples:
//    flutter build apk --dart-define=STORE_CHANNEL=china
//    flutter build appbundle --dart-define=STORE_CHANNEL=global
//    flutter build apk --dart-define=ENABLE_ADS=false --dart-define=ENABLE_ANALYTICS=false
//

/// Store / distribution channel for compliance toggles.
abstract final class TelemetryConfig {
  /// `global` (default), `china`, `play`, `appstore`, or custom labels.
  static const storeChannel = String.fromEnvironment(
    'STORE_CHANNEL',
    defaultValue: 'global',
  );

  static const _enableAdsDefine = bool.fromEnvironment(
    'ENABLE_ADS',
    defaultValue: true,
  );
  static const _enableAnalyticsDefine = bool.fromEnvironment(
    'ENABLE_ANALYTICS',
    defaultValue: true,
  );

  /// China mainland store builds: no Google Ads / Firebase Analytics by default.
  static bool get isChinaChannel =>
      storeChannel == 'china' || storeChannel == 'cn';

  static bool get adsEnabledByChannel {
    if (!_enableAdsDefine) return false;
    if (isChinaChannel) return false;
    return true;
  }

  static bool get analyticsEnabled {
    if (!_enableAnalyticsDefine) return false;
    if (isChinaChannel) return false;
    return true;
  }
}
