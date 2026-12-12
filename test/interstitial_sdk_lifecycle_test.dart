import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
// SDK test transport only: production code uses the public API.
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
import 'package:navo/ads/ad_audio_guard.dart';
import 'package:navo/ads/video_interstitial_controller.dart';
import 'package:navo/plus/plus_entitlement_store.dart';

void main() {
  testWidgets(
    'SDK exposure, timeout, duplicate close and cross-slot exclusion',
    (tester) async {
      PlusEntitlementStore.shared.status = PlusStatus.free;
      instanceManager = AdInstanceManager(
        'plugins.flutter.io/google_mobile_ads',
      );
      final loaded = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(instanceManager.channel, (call) async {
            if (call.method == 'MobileAds#initialize') {
              return InitializationStatus(<String, AdapterStatus>{});
            }
            if (call.method == 'loadInterstitialAd') {
              loaded.add(call.arguments['adId'] as int);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(instanceManager.channel, null),
      );
      var pauses = 0, resumes = 0;
      Future<void> pause() async {
        pauses++;
      }

      Future<void> resume() async {
        resumes++;
      }

      AdAudioGuard.instance.register(pause: pause, resume: resume);
      addTearDown(
        () => AdAudioGuard.instance.unregister(pause: pause, resume: resume),
      );
      final events = <AdDismissal>[];
      final sub = VideoInterstitialController.dismissals.listen(events.add);
      addTearDown(sub.cancel);
      Future<InterstitialAd> load() async {
        await tester.runAsync(VideoInterstitialController.shared.preload);
        await tester.pump();
        final ad = instanceManager.adFor(loaded.last) as InterstitialAd;
        ad.adLoadCallback.onAdLoaded(ad);
        return ad;
      }

      final ad = await load();
      final future = VideoInterstitialController.shared.maybeShow(
        slotKey: 'test',
        exempt: false,
        placement: AdPlacement(Object(), AdPlacementKind.preRoll),
      );
      await tester.pump();
      ad.fullScreenContentCallback!.onAdImpression!(ad);
      await tester.pump();
      expect(pauses, 1);
      expect(resumes, 0);
      expect(events, isEmpty);
      expect(VideoInterstitialController.presenting, true);
      expect(
        (await VideoInterstitialController.media.maybeShow(
          slotKey: 'album',
          exempt: false,
        )).outcome,
        AdOutcome.notShown,
      );
      expect(
        pauses,
        1,
        reason: 'a second controller must not disturb audio ownership',
      );
      await tester.pump(const Duration(seconds: 61));
      expect((await future).outcome, AdOutcome.unknown);
      expect(resumes, 0);
      expect(VideoInterstitialController.presenting, true);
      ad.fullScreenContentCallback!.onAdDismissedFullScreenContent!(ad);
      ad.fullScreenContentCallback!.onAdDismissedFullScreenContent!(ad);
      await tester.pump();
      expect(resumes, 1);
      expect(VideoInterstitialController.presenting, false);
      expect(
        events,
        isEmpty,
        reason: 'late close after timeout is not a promotion opportunity',
      );

      final next = await load();

      final normal = VideoInterstitialController.shared.maybeShow(
        slotKey: 'test',
        exempt: false,
        placement: AdPlacement(Object(), AdPlacementKind.postRoll),
      );
      await tester.pump();
      next.fullScreenContentCallback!.onAdImpression!(next);
      expect(resumes, 1);
      next.fullScreenContentCallback!.onAdDismissedFullScreenContent!(next);
      next.fullScreenContentCallback!.onAdDismissedFullScreenContent!(next);
      await tester.pump();
      expect((await normal).outcome, AdOutcome.dismissed);
      expect(resumes, 2);
      expect(events, hasLength(1));

      final failed = await load();

      final failure = VideoInterstitialController.shared.maybeShow(
        slotKey: 'test',
        exempt: false,
        placement: AdPlacement(Object(), AdPlacementKind.album),
      );
      await tester.pump();
      failed.fullScreenContentCallback!.onAdFailedToShowFullScreenContent!(
        failed,
        AdError(1, 'test', 'failed'),
      );
      await tester.pump();
      expect((await failure).outcome, AdOutcome.failed);

      expect(resumes, 3);
      expect(events, hasLength(1));
      final clicked = await load();
      final clickedResult = VideoInterstitialController.shared.maybeShow(
        slotKey: 'test',
        exempt: false,
        placement: AdPlacement(Object(), AdPlacementKind.album),
      );
      await tester.pump();
      clicked.fullScreenContentCallback!.onAdClicked!(clicked);
      clicked.fullScreenContentCallback!.onAdDismissedFullScreenContent!(
        clicked,
      );
      await tester.pump();
      expect((await clickedResult).outcome, AdOutcome.dismissed);
      expect(resumes, 4);
      expect(
        events,
        hasLength(2),
        reason: 'a real close remains eligible after an ad click-through',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
