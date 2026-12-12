import '../plus/plus_entitlement_store.dart';
//
//  ad_config.dart
//
//  AdMob IDs and platform gates for channel native ads.
//

import 'package:flutter/foundation.dart';

import '../config/telemetry_config.dart';

/// AdMob configuration for Navo channel native ads (Android + iOS only).
abstract final class AdConfig {
  /// Production AdMob App IDs (override via --dart-define if needed).
  static const androidAppId = String.fromEnvironment(
    'ADMOB_ANDROID_APP_ID',
    defaultValue: 'ca-app-pub-8846782544598831~8365148125',
  );
  static const iosAppId = String.fromEnvironment(
    'ADMOB_IOS_APP_ID',
    defaultValue: 'ca-app-pub-8846782544598831~4861017389',
  );

  /// Production native ad unit IDs.
  static const _androidNativeUnitIdProd = String.fromEnvironment(
    'ADMOB_ANDROID_NATIVE_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/2809569114',
  );
  static const _iosNativeUnitIdProd = String.fromEnvironment(
    'ADMOB_IOS_NATIVE_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/1674627015',
  );

  /// Google sample native ad units (used in debug builds).
  static const _androidNativeUnitIdTest =
      'ca-app-pub-3940256099942544/2247696110';
  static const _iosNativeUnitIdTest = 'ca-app-pub-3940256099942544/3986624511';

  /// Production bot chat-top banner ad unit IDs (release only).
  static const _androidBotBannerUnitIdProd = String.fromEnvironment(
    'ADMOB_ANDROID_BOT_BANNER_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/4430354070',
  );
  static const _iosBotBannerUnitIdProd = String.fromEnvironment(
    'ADMOB_IOS_BOT_BANNER_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/3117272400',
  );

  /// Production video interstitial ad unit IDs (release only; empty = 位点关闭).
  static const _androidVideoInterstitialUnitIdProd = String.fromEnvironment(
    'ADMOB_ANDROID_VIDEO_INTERSTITIAL_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/1620357904',
  );
  static const _iosVideoInterstitialUnitIdProd = String.fromEnvironment(
    'ADMOB_IOS_VIDEO_INTERSTITIAL_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/8213736746',
  );

  /// Production media-album interstitial ad unit IDs (release only; empty =
  /// 位点关闭 until a real unit is configured via --dart-define).
  static const _androidMediaInterstitialUnitIdProd = String.fromEnvironment(
    'ADMOB_ANDROID_MEDIA_INTERSTITIAL_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/9335246722',
  );
  static const _iosMediaInterstitialUnitIdProd = String.fromEnvironment(
    'ADMOB_IOS_MEDIA_INTERSTITIAL_UNIT_ID',
    defaultValue: 'ca-app-pub-8846782544598831/2741867881',
  );

  /// Google test interstitial units (debug builds).
  static const _androidInterstitialUnitIdTest =
      'ca-app-pub-3940256099942544/1033173712';
  static const _iosInterstitialUnitIdTest =
      'ca-app-pub-3940256099942544/4411468910';

  static bool get adsEnabled {
    if (!PlusEntitlementStore.shared.allowNavoAds) return false;
    if (!TelemetryConfig.adsEnabledByChannel) return false;
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Owner 自定义广告（非 AdMob）：尊重渠道配置，但不受平台限制
  /// ——桌面端（macOS/Windows）同样展示 owner 广告。
  static bool get ownerAdsEnabled {
    if (!PlusEntitlementStore.shared.allowNavoAds) return false;
    if (!TelemetryConfig.adsEnabledByChannel) return false;
    if (kIsWeb) return false;
    return true;
  }

  static String get appId {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return androidAppId;
      case TargetPlatform.iOS:
        return iosAppId;
      default:
        return '';
    }
  }

  static String get nativeUnitId {
    // Debug always uses Google test units to avoid invalid traffic.
    const useTest = kDebugMode;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return useTest ? _androidNativeUnitIdTest : _androidNativeUnitIdProd;
      case TargetPlatform.iOS:
        return useTest ? _iosNativeUnitIdTest : _iosNativeUnitIdProd;
      default:
        return '';
    }
  }

  /// Bot chat-top banner ad unit id; '' disables the slot (see above).
  static String get botChatTopBannerUnitId {
    const useTest = kDebugMode;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return useTest
            ? 'ca-app-pub-3940256099942544/6300978111'
            : _androidBotBannerUnitIdProd;
      case TargetPlatform.iOS:
        return useTest
            ? 'ca-app-pub-3940256099942544/2934735716'
            : _iosBotBannerUnitIdProd;
      default:
        return '';
    }
  }

  /// Video interstitial ad unit id; '' disables pre/post-roll ads.
  static String get videoInterstitialUnitId {
    const useTest = kDebugMode;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return useTest
            ? _androidInterstitialUnitIdTest
            : _androidVideoInterstitialUnitIdProd;
      case TargetPlatform.iOS:
        return useTest
            ? _iosInterstitialUnitIdTest
            : _iosVideoInterstitialUnitIdProd;
      default:
        return '';
    }
  }

  /// Media-album interstitial ad unit id; '' disables the album slot.
  static String get mediaInterstitialUnitId {
    const useTest = kDebugMode;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return useTest
            ? _androidInterstitialUnitIdTest
            : _androidMediaInterstitialUnitIdProd;
      case TargetPlatform.iOS:
        return useTest
            ? _iosInterstitialUnitIdTest
            : _iosMediaInterstitialUnitIdProd;
      default:
        return '';
    }
  }
}
