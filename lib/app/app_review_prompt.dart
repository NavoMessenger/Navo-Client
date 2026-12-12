//
//  app_review_prompt.dart
//
//  Soft-asks for an in-app review at a natural moment (returning to the chat
//  list, popping a screen, or resuming from background) after enough successful
//  outgoing messages, and opens the store listing from About. Uses in_app_review.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/confirm_dialog.dart';
import '../config/telemetry_config.dart';
import '../l10n/app_localizations.dart';
import '../legal/legal_urls.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'app_navigator.dart';

/// Pure eligibility rules for the rating soft-ask, kept separate from the
/// prompt plumbing so thresholds / cooldowns are unit-testable.
class AppReviewPolicy {
  AppReviewPolicy._();

  /// Outgoing messages required before the first prompt is considered.
  static const int messageThreshold = 20;

  /// Minimum time since the app was first launched.
  static const Duration minInstallAge = Duration(days: 3);

  /// Re-ask cooldown after the user taps "Not now".
  static const Duration declineCooldown = Duration(days: 90);

  /// Maximum "Not now" answers before auto-prompts stop permanently.
  static const int maxDeclines = 2;

  static bool isEligible({
    required int sentCount,
    required bool alreadyRequested,
    required int declineCount,
    required Duration sinceFirstLaunch,
    Duration? sinceLastDecline,
  }) {
    if (alreadyRequested) return false;
    if (sentCount < messageThreshold) return false;
    if (sinceFirstLaunch < minInstallAge) return false;
    if (declineCount >= maxDeclines) return false;
    final last = sinceLastDecline;
    if (last != null && last < declineCooldown) return false;
    return true;
  }
}

/// Reports route pops so a pending soft-ask can be flushed at a natural moment
/// (e.g. leaving a chat opened through a deep link / notification).
class AppReviewNavigatorObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppReviewPrompt.instance.notifyNavigatorPop();
  }
}

/// Prompts for store ratings after positive engagement.
class AppReviewPrompt with WidgetsBindingObserver {
  AppReviewPrompt._();
  static final AppReviewPrompt instance = AppReviewPrompt._();

  /// App Store Connect Apple ID. Fill in when Navo is on the App Store so
  /// [openFromSettings] can open the listing on iOS/macOS.
  static const String appStoreId = '6809187469';

  static const _sentCountKey = 'appReview.sentCount';
  static const _firstLaunchMsKey = 'appReview.firstLaunchMs';
  static const _lastDeclinedMsKey = 'appReview.lastDeclinedMs';
  static const _declineCountKey = 'appReview.declineCount';
  static const _requestedKey = 'appReview.requested';

  /// Short settle delay after the natural moment so the transition animation
  /// finishes before the dialog appears.
  static const _promptDelay = Duration(seconds: 1);

  final InAppReview _review = InAppReview.instance;

  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _started = false;
  bool _prompting = false;
  bool _flushing = false;
  bool _pendingPrompt = false;
  bool _wasBackgrounded = false;

  void start() {
    if (_started) return;
    _started = true;
    _sub = TdClient.shared
        .subscribe(types: const {'updateMessageSendSucceeded'})
        .listen(_onUpdate);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_ensureFirstLaunchStamp());
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }

  /// Called by the shell when the chat list becomes visible again (back from a
  /// chat or detail pane).
  void notifyChatListVisible() {
    unawaited(_flushPendingPrompt());
  }

  /// Called by [AppReviewNavigatorObserver] after any route pop.
  void notifyNavigatorPop() {
    unawaited(_flushPendingPrompt());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      unawaited(_flushPendingPrompt());
    }
  }

  Future<void> openFromSettings() async {
    try {
      if (Platform.isAndroid) {
        // Prefer a direct Play URL (same path as other About links). Native
        // openStoreListing is a best-effort extra if the HTTPS launch fails.
        if (await _launchExternal(LegalUrls.playStore)) return;
        if (await _launchExternal(
          'market://details?id=${LegalUrls.playStorePackageId}',
        )) {
          return;
        }
        try {
          await _review.openStoreListing();
        } catch (_) {}
        return;
      }
      if (Platform.isIOS || Platform.isMacOS) {
        final id = appStoreId.trim();
        if (id.isNotEmpty) {
          try {
            await _review.openStoreListing(appStoreId: id);
            return;
          } catch (_) {}
          await _launchExternal('https://apps.apple.com/app/id$id');
          return;
        }
        if (await _review.isAvailable()) {
          await _review.requestReview();
        }
        return;
      }
      try {
        await _review.openStoreListing();
      } catch (_) {
        await _launchExternal(LegalUrls.playStore);
      }
    } catch (_) {}
  }

  /// About page entry: logs the manual entry point, then opens the store.
  Future<void> openFromAbout() async {
    unawaited(_log('app_review_about_opened'));
    await openFromSettings();
  }

  /// Debug-only: show the soft-ask immediately (skips count / cooldown).
  Future<void> debugForcePrompt(BuildContext context) async {
    if (!kDebugMode || _prompting) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!context.mounted) return;
      await _showSoftAsk(context, prefs);
    } catch (_) {}
  }

  Future<bool> _launchExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    for (final mode in const [
      LaunchMode.externalApplication,
      LaunchMode.platformDefault,
    ]) {
      try {
        if (await launchUrl(uri, mode: mode)) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> _ensureFirstLaunchStamp() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getInt(_firstLaunchMsKey) == null) {
        await prefs.setInt(
          _firstLaunchMsKey,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {}
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateMessageSendSucceeded') return;
    unawaited(_onSendSucceeded());
  }

  Future<void> _onSendSucceeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_requestedKey) ?? false) return;
      final count = (prefs.getInt(_sentCountKey) ?? 0) + 1;
      await prefs.setInt(_sentCountKey, count);
      if (AppReviewPolicy.isEligible(
        sentCount: count,
        alreadyRequested: false,
        declineCount: prefs.getInt(_declineCountKey) ?? 0,
        sinceFirstLaunch:
            _elapsedSinceOrNull(prefs, _firstLaunchMsKey) ?? Duration.zero,
        sinceLastDecline: _elapsedSinceOrNull(prefs, _lastDeclinedMsKey),
      )) {
        _pendingPrompt = true;
      }
    } catch (_) {}
  }

  Duration? _elapsedSinceOrNull(SharedPreferences prefs, String key) {
    final ms = prefs.getInt(key);
    if (ms == null) return null;
    final elapsed = DateTime.now().millisecondsSinceEpoch - ms;
    return elapsed > 0 ? Duration(milliseconds: elapsed) : Duration.zero;
  }

  Future<void> _flushPendingPrompt() async {
    if (_flushing || _prompting || !_pendingPrompt) return;
    _flushing = true;
    try {
      await Future<void>.delayed(_promptDelay);
      if (!_pendingPrompt || _prompting) return;
      await _maybeShowIfEligible();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _maybeShowIfEligible() async {
    if (_prompting) return;
    if (kIsWeb) return;
    // Soft-ask only on platforms that can later show a review UI / store.
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_requestedKey) ?? false) {
        _pendingPrompt = false;
        return;
      }
      final eligible = AppReviewPolicy.isEligible(
        sentCount: prefs.getInt(_sentCountKey) ?? 0,
        alreadyRequested: false,
        declineCount: prefs.getInt(_declineCountKey) ?? 0,
        sinceFirstLaunch:
            _elapsedSinceOrNull(prefs, _firstLaunchMsKey) ?? Duration.zero,
        sinceLastDecline: _elapsedSinceOrNull(prefs, _lastDeclinedMsKey),
      );
      if (!eligible) {
        _pendingPrompt = false;
        return;
      }
      var available = false;
      try {
        available = await _review.isAvailable();
      } catch (_) {}
      if (!available) return; // keep pending: retry at the next natural moment
      await _showSoftAsk(appNavigatorKey.currentContext, prefs);
    } catch (_) {}
  }

  Future<void> _showSoftAsk(
    BuildContext? context,
    SharedPreferences prefs,
  ) async {
    if (_prompting) return;
    final ctx = context ?? appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;

    _prompting = true;
    _pendingPrompt = false;
    unawaited(_log('app_review_prompt_shown'));
    try {
      final liked = await confirmDialog(
        ctx,
        title: AppStringKeys.rateAppPromptTitle,
        message: AppStringKeys.rateAppPromptMessage,
        confirmText: AppStringKeys.rateAppYes,
        cancelText: AppStringKeys.rateAppNotNow,
      );

      if (liked) {
        await prefs.setBool(_requestedKey, true);
        unawaited(_log('app_review_prompt_accepted'));
        var shown = false;
        try {
          if (await _review.isAvailable()) {
            // in_app_review 2.0.x 的 requestReview 不返回结果：调用未抛异常
            // 即视为已尝试展示原生评价。
            await _review.requestReview();
            shown = true;
          }
        } catch (_) {}
        if (shown) {
          unawaited(
            _log('app_review_request_result', {
              'shown': true,
              'fallback_store': false,
            }),
          );
        } else {
          await openFromSettings();
          unawaited(
            _log('app_review_request_result', {
              'shown': false,
              'fallback_store': true,
            }),
          );
        }
      } else {
        final declines = (prefs.getInt(_declineCountKey) ?? 0) + 1;
        await prefs.setInt(_declineCountKey, declines);
        if (declines >= AppReviewPolicy.maxDeclines) {
          // Two "Not now" answers: stop auto-prompts for good (About stays).
          await prefs.setBool(_requestedKey, true);
        } else {
          await prefs.setInt(
            _lastDeclinedMsKey,
            DateTime.now().millisecondsSinceEpoch,
          );
        }
        unawaited(_log('app_review_prompt_declined'));
      }
    } finally {
      _prompting = false;
    }
  }

  Future<void> _log(String name, [Map<String, Object>? parameters]) async {
    if (!TelemetryConfig.analyticsEnabled) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: name,
        parameters: parameters,
      );
    } catch (_) {}
  }
}
