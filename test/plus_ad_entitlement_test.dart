import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
// Only the test simulates SDK callbacks; production uses the public API.
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
import 'package:navo/ads/ad_config.dart';
import 'package:navo/ads/ads_bootstrap.dart';
import 'package:navo/ads/channel_native_ad_loader.dart';
import 'package:navo/plus/plus_entitlement_store.dart';

void main() {
  testWidgets(
    'verified subscription removes loaded native ad and suppresses requests; expiry restores eligibility',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      instanceManager = AdInstanceManager(
        'plugins.flutter.io/google_mobile_ads',
      );
      final loaded = <int>[];
      var disposals = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(instanceManager.channel, (call) async {
        if (call.method == 'MobileAds#initialize') {
          return InitializationStatus(<String, AdapterStatus>{});
        }
        if (call.method == 'loadNativeAd') {
          loaded.add(call.arguments['adId'] as int);
        }
        if (call.method == 'disposeAd') disposals++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(instanceManager.channel, null),
      );
      final store = PlusEntitlementStore.shared;
      await tester.runAsync(
        () => store.apply({
          'environment': 'production',
          'active': false,
          'lifetime': false,
        }),
      );
      await tester.runAsync(initAds);
      final loader = ChannelNativeAdLoader(123);
      addTearDown(loader.dispose);
      await tester.runAsync(() => loader.loadIfNeeded(slots: [0]));
      expect(loaded.length, 1);
      final ad = instanceManager.adFor(loaded.single) as NativeAd;
      ad.listener.onAdLoaded!(ad);
      expect(loader.adForSlot(0), same(ad));
      await tester.runAsync(
        () => store.apply({
          'environment': 'production',
          'active': true,
          'lifetime': false,
          'expiresAt': DateTime.now()
              .add(const Duration(days: 1))
              .toUtc()
              .toIso8601String(),
        }),
      );
      await tester.pump();
      expect(loader.adForSlot(0), isNull);
      expect(disposals, greaterThan(0));
      expect(AdConfig.adsEnabled, isFalse);
      expect(AdConfig.ownerAdsEnabled, isFalse);
      await tester.runAsync(() => loader.loadIfNeeded(slots: [0]));
      expect(loaded.length, 1);
      await tester.runAsync(
        () => store.apply({
          'environment': 'production',
          'active': true,
          'lifetime': false,
          'expiresAt': DateTime.now()
              .subtract(const Duration(seconds: 1))
              .toUtc()
              .toIso8601String(),
        }),
      );
      expect(store.active, isFalse);
      expect(AdConfig.adsEnabled, isTrue);
      expect(AdConfig.ownerAdsEnabled, isTrue);
      await tester.runAsync(() => loader.loadIfNeeded(slots: [0]));
      expect(loaded.length, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
