//
//  ads_bootstrap.dart
//
//  ATT (Apple platforms) + UMP consent + MobileAds initialization.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:permission_handler/permission_handler.dart';

import '../config/telemetry_config.dart';
import '../plus/plus_entitlement_store.dart';
import 'ad_config.dart';

bool _adsInitialized = false;
bool _adsInitFailed = false;
Future<void>? _adsInitialization;
Future<void>? _attSequence;
final Completer<void> _appleNotificationPermissionHandled = Completer<void>();
const MethodChannel _macosTrackingChannel = MethodChannel(
  'navo/tracking_authorization',
);

/// Whether MobileAds has finished initializing and ads may be requested.
bool get adsReady => _adsInitialized;

/// Holds tracking-capable startup work until the Apple platform has finished
/// the notification permission -> ATT sequence. Other platforms continue
/// immediately.
Future<void> waitForAppleTrackingAuthorization() async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.iOS &&
          defaultTargetPlatform != TargetPlatform.macOS)) {
    return;
  }
  await _appleNotificationPermissionHandled.future;
}

/// Wait for the notification → ATT sequence, then gather UMP consent and
/// initialize the Mobile Ads SDK when this account is eligible for ads.
/// Safe to call on non-mobile platforms (no-op). Never throws to callers.
Future<void> initAds() {
  if (!AdConfig.adsEnabled) {
    debugPrint(
      'ads: startup skipped '
      '(platform=$defaultTargetPlatform, '
      'channelEnabled=${TelemetryConfig.adsEnabledByChannel}, '
      'accountAllowsAds=${PlusEntitlementStore.shared.allowNavoAds}, '
      'plusStatus=${PlusEntitlementStore.shared.status.name}, '
      'plusActive=${PlusEntitlementStore.shared.active})',
    );
    return Future.value();
  }
  if (_adsInitialized || _adsInitFailed) return Future.value();
  return _adsInitialization ??= _initializeAds().whenComplete(
    () => _adsInitialization = null,
  );
}

Future<void> _initializeAds() async {
  try {
    // On iOS, notifications and ATT are serialized before any consent form or
    // ad initialization can appear. Ad callers share this pending Future.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await _appleNotificationPermissionHandled.future;
    }

    if (!AdConfig.adsEnabled) return;
    final umpAvailable = await _isUmpAvailable();
    if (umpAvailable) {
      await _gatherConsent();
      final canRequest = await _canRequestAdsSafely();
      if (!canRequest) {
        debugPrint('ads: cannot request ads yet (consent)');
        return;
      }
    } else {
      debugPrint('ads: UMP unavailable; continuing with MobileAds init');
    }

    if (!AdConfig.adsEnabled) return;
    await MobileAds.instance.initialize();
    _adsInitialized = true;
    debugPrint('ads: MobileAds initialized');
  } on MissingPluginException catch (error) {
    _adsInitFailed = true;
    debugPrint('ads init failed (plugin not registered): $error');
  } catch (error) {
    _adsInitFailed = true;
    debugPrint('ads init failed: $error');
  }
}

/// Called after the notification permission request has finished. This is
/// independent of AdMob eligibility, so Navo Plus cannot hide the ATT prompt.
Future<void> requestTrackingAuthorizationAfterNotifications() {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.iOS &&
          defaultTargetPlatform != TargetPlatform.macOS)) {
    return Future.value();
  }
  if (_appleNotificationPermissionHandled.isCompleted) return Future.value();
  return _attSequence ??= _requestTrackingAuthorizationAfterNotifications();
}

Future<void> _requestTrackingAuthorizationAfterNotifications() async {
  try {
    // iOS requires the app to be active and won't show two permission alerts
    // simultaneously. Give the notification alert time to dismiss.
    await _waitForActiveApp();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await _waitForActiveApp();
    final status = defaultTargetPlatform == TargetPlatform.macOS
        ? await _macosTrackingChannel.invokeMethod<String>('status')
        : (await Permission.appTrackingTransparency.status).name;
    debugPrint('ads: ATT status before request: $status');
    if (status == 'notDetermined' || status == 'denied') {
      final result = defaultTargetPlatform == TargetPlatform.macOS
          ? await _macosTrackingChannel.invokeMethod<String>('request')
          : (await Permission.appTrackingTransparency.request()).name;
      debugPrint('ads: ATT status after request: $result');
    }
  } catch (error) {
    debugPrint('ads: ATT request failed: $error');
  } finally {
    if (!_appleNotificationPermissionHandled.isCompleted) {
      _appleNotificationPermissionHandled.complete();
    }
  }
}

Future<void> _waitForActiveApp() async {
  await WidgetsBinding.instance.endOfFrame;
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    return;
  }

  final resumed = Completer<void>();
  final observer = _ResumeObserver(() {
    if (!resumed.isCompleted) resumed.complete();
  });
  WidgetsBinding.instance.addObserver(observer);
  try {
    // Recheck after registering to avoid missing a foreground transition.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await resumed.future;
    }
  } finally {
    WidgetsBinding.instance.removeObserver(observer);
  }
}

class _ResumeObserver extends WidgetsBindingObserver {
  _ResumeObserver(this.onResume);

  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}

/// Probes the UMP method channel without leaving unhandled async errors.
Future<bool> _isUmpAvailable() async {
  try {
    await ConsentInformation.instance.canRequestAds();
    return true;
  } on MissingPluginException {
    return false;
  } catch (_) {
    // Channel exists but call failed for another reason — still try consent.
    return true;
  }
}

Future<bool> _canRequestAdsSafely() async {
  try {
    return await ConsentInformation.instance.canRequestAds();
  } catch (error) {
    debugPrint('ads: canRequestAds failed ($error); assuming can request');
    return true;
  }
}

Future<void> _gatherConsent() async {
  final completer = Completer<void>();
  final params = ConsentRequestParameters();
  ConsentInformation.instance.requestConsentInfoUpdate(
    params,
    () {
      ConsentForm.loadAndShowConsentFormIfRequired((FormError? error) {
        if (error != null) {
          debugPrint('ads consent form: ${error.message}');
        }
        if (!completer.isCompleted) completer.complete();
      });
    },
    (FormError error) {
      debugPrint('ads consent update: ${error.message}');
      if (!completer.isCompleted) completer.complete();
    },
  );

  try {
    await completer.future.timeout(const Duration(seconds: 8));
  } on TimeoutException {
    debugPrint('ads consent timed out');
  }
}
