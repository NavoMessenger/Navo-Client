import '../plus/plus_entitlement_store.dart';
//
//  channel_native_ad_loader.dart
//
//  Preloads NativeAd slots for channel chat transcripts (every N messages).
//  Keeps a warm cache across channel visits so re-entry is near-instant.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../theme/app_theme.dart';
import 'ad_config.dart';
import 'ads_bootstrap.dart';

/// Holds preloaded [NativeAd] instances keyed by transcript ad slot,
/// scoped to ONE chat. 每个聊天一个实例，避免两个聊天同时把同一个
/// NativeAd 挂到多个 AdWidget 上（“This AdWidget is already in the tree”）。
class ChannelNativeAdLoader extends ChangeNotifier {
  ChannelNativeAdLoader(this.chatId) {
    PlusEntitlementStore.shared.addListener(_plusChanged);
  }
  bool _closed = false;
  void _plusChanged() { if (!AdConfig.adsEnabled) disposeAds(); }
  @override
  void dispose() {
    PlusEntitlementStore.shared.removeListener(_plusChanged);
    disposeAds();
    _closed=true;
    super.dispose();
  }

  /// 归属聊天（仅用于区分实例；不参与 AdMob 请求）。
  final int chatId;

  /// Soft cap so a long channel history does not spawn unbounded ad objects.
  static const int maxConcurrentAds = 8;

  /// Automatic retries are only a short recovery window. A later channel
  /// entry/reopen can start a fresh load cycle; no ad loader should keep a
  /// process-wide timer/request chain alive forever.
  static const int maxAutomaticRetries = 3;

  /// Dedicated slot for the ad pinned right below the newest channel message.
  /// Slot 0 is always in the warm-up set, so it is ready the moment a channel
  /// opens; interval ads within the history use slots 1+.
  static const int latestMessageSlot = 0;

  /// Bump when template/layout changes so warm-cache ads are discarded.
  static const int layoutVersion = 2;

  /// Medium template needs a tall enough host or AdMob reports assets
  /// outside the native ad view (small template is especially buggy on iOS).
  static const double adContentHeight = 320;

  /// Outer card estimate including padding + sponsored label.
  static const double estimatedRowHeight = 352;

  int _loadedLayoutVersion = 0;

  final Map<int, NativeAd> _ads = {};
  // A NativeAd may only be attached to one AdWidget at a time. During list
  // reconciliation Flutter can briefly keep the old row mounted while the
  // new row is being built, so explicitly reserve each loaded slot.
  final Map<int, Object> _widgetOwners = {};
  final Map<int, NativeAd> _pending = {};
  final Set<int> _loading = {};
  final Set<int> _failed = {};
  final Set<int> _queued = {};
  final Map<int, int> _retryCount = {};
  final Map<int, Timer> _retryTimers = {};
  bool _waitingInit = false;

  NativeAd? adForSlot(int slot) => _ads[slot];

  bool claimWidget(int slot, Object owner) {
    final current = _widgetOwners[slot];
    if (current != null && !identical(current, owner)) return false;
    _widgetOwners[slot] = owner;
    return true;
  }

  void releaseWidget(int slot, Object owner) {
    if (identical(_widgetOwners[slot], owner)) {
      _widgetOwners.remove(slot);
      // A replacement row may have been waiting for the slot.
      notifyListeners();
    }
  }

  bool isLoaded(int slot) => _ads.containsKey(slot);

  bool isFailed(int slot) => _failed.contains(slot);

  bool isLoading(int slot) =>
      _loading.contains(slot) ||
      _pending.containsKey(slot) ||
      _queued.contains(slot);

  /// Warm the first slots as soon as the SDK is ready (app start / after consent).
  Future<void> warmUp({int count = 3}) {
    return loadIfNeeded(slots: [for (var i = 0; i < count; i++) i]);
  }

  /// Ensure ads are loading/loaded for the given slots.
  /// Does not block on SDK init — queues work and flushes when ready.
  Future<void> loadIfNeeded({List<int> slots = const []}) async {
    if (!AdConfig.adsEnabled) return;
    if (_loadedLayoutVersion != layoutVersion) {
      disposeAds();
      _loadedLayoutVersion = layoutVersion;
    }
    final targets = slots.isEmpty ? <int>[0, 1, 2] : slots;
    for (final slot in targets) {
      if (slot < 0 || slot >= maxConcurrentAds) continue;
      if (_ads.containsKey(slot) ||
          _loading.contains(slot) ||
          _pending.containsKey(slot)) {
        continue;
      }
      // Allow one automatic retry after a failure.
      if (_failed.contains(slot) && (_retryCount[slot] ?? 0) >= 1) continue;
      _queued.add(slot);
    }
    if (!adsReady) {
      _ensureInitThenFlush();
      return;
    }
    _flushQueue();
  }

  void _ensureInitThenFlush() {
    if (_waitingInit) return;
    _waitingInit = true;
    unawaited(
      initAds().whenComplete(() {
        _waitingInit = false;
        if (adsReady) _flushQueue();
      }),
    );
  }

  void _flushQueue() {
    if (!adsReady) return;
    final ordered = _queued.toList()..sort();
    for (final slot in ordered) {
      if (_ads.containsKey(slot) ||
          _loading.contains(slot) ||
          _pending.containsKey(slot)) {
        _queued.remove(slot);
        continue;
      }
      if (_ads.length + _loading.length >= maxConcurrentAds) break;
      _queued.remove(slot);
      _failed.remove(slot);
      _loading.add(slot);
      _loadSlot(slot);
    }
  }

  void _loadSlot(int slot) {
    final unitId = AdConfig.nativeUnitId;
    if (unitId.isEmpty) {
      _loading.remove(slot);
      _failed.add(slot);
      notifyListeners();
      return;
    }

    final dark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    // Opaque blend of theme bubbleIncoming over solid chat chrome so the
    // Google template matches channel posts without transparency artifacts.
    final bg = dark
        ? Color.alphaBlend(const Color(0xC73A3A3C), const Color(0xFF000000))
        : Color.alphaBlend(const Color(0xB8FFFFFF), const Color(0xFFF2F2F7));
    final primary = dark ? Colors.white : const Color(0xFF000000);
    final secondary = dark ? const Color(0xFFAEAEB2) : const Color(0xFF8E8E93);
    final ctaBg = AppTheme.brand;

    final ad = NativeAd(
      adUnitId: unitId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (Ad loaded) {
          if (_closed || !AdConfig.adsEnabled) { loaded.dispose(); return; }
          _loading.remove(slot);
          _pending.remove(slot);
          _retryCount.remove(slot);
          _ads[slot] = loaded as NativeAd;
          notifyListeners();
          _flushQueue();
        },
        onAdFailedToLoad: (Ad failed, LoadAdError error) {
          if (_closed) { failed.dispose(); return; }
          debugPrint('native ad slot $slot failed: $error');
          _loading.remove(slot);
          _pending.remove(slot);
          failed.dispose();
          final attempts = (_retryCount[slot] ?? 0) + 1;
          _retryCount[slot] = attempts;
          // AdMob code 1 means "no ad to show" (a valid response with no
          // fill), not a recoverable transport failure. Retrying this slot
          // forever can create a native request/resource storm on iOS; under
          // pressure that is enough to trigger Low Memory and watchdog
          // termination. Wait for a later channel/view lifecycle to request
          // it again instead of scheduling an unbounded retry.
          final noFill =
              error.code == 1 ||
              error.message.toLowerCase().contains('no ad to show');
          if (noFill) {
            _failed.add(slot);
          } else if (slot == latestMessageSlot &&
              attempts < maxAutomaticRetries) {
            // Briefly retry the below-latest-message slot in the background
            // (no on-screen placeholder while empty). Exponential backoff is
            // capped both by delay and by [maxAutomaticRetries].
            final backoffMs = (1200 * (1 << (attempts - 1).clamp(0, 5))).clamp(
              1200,
              30000,
            );
            _scheduleRetry(slot, Duration(milliseconds: backoffMs));
          } else if (attempts < 2) {
            // Interval slots: one soft retry after a short backoff.
            _scheduleRetry(slot, const Duration(milliseconds: 1200));
          } else {
            _failed.add(slot);
          }
          notifyListeners();
          _flushQueue();
        },
      ),
      nativeTemplateStyle: NativeTemplateStyle(
        // Medium keeps all advertiser assets inside NativeAdView.
        // TemplateType.small commonly trips AdMob validator on Flutter/iOS.
        templateType: TemplateType.medium,
        mainBackgroundColor: bg,
        cornerRadius: AppRadius.bubble,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: AppTheme.brandForeground,
          backgroundColor: ctaBg,
          style: NativeTemplateFontStyle.bold,
          size: 14,
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          textColor: primary,
          style: NativeTemplateFontStyle.bold,
          size: 15,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          textColor: secondary,
          style: NativeTemplateFontStyle.normal,
          size: 13,
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          textColor: secondary,
          style: NativeTemplateFontStyle.normal,
          size: 12,
        ),
      ),
    );
    _pending[slot] = ad;
    ad.load();
  }

  void _scheduleRetry(int slot, Duration delay) {
    _retryTimers[slot]?.cancel();
    _retryTimers[slot] = Timer(delay, () {
      _retryTimers.remove(slot);
      if (!_ads.containsKey(slot)) {
        _queued.add(slot);
        if (adsReady) {
          _flushQueue();
        } else {
          _ensureInitThenFlush();
        }
      }
    });
  }

  void _cancelRetryTimers() {
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
  }

  /// Soft release when leaving a channel: keep warm ads for fast re-entry.
  /// Only drops failed/queued bookkeeping; loaded ads stay until [disposeAds].
  void onChannelClosed() {
    _queued.clear();
    _cancelRetryTimers();
  }

  /// Hard dispose all loaded ads (e.g. logout / ads disabled).
  void disposeAds() {
    _cancelRetryTimers();
    for (final ad in _ads.values) {
      ad.dispose();
    }
    for (final ad in _pending.values) {
      ad.dispose();
    }
    _ads.clear();
    _pending.clear();
    _widgetOwners.clear();
    _loading.clear();
    _failed.clear();
    _queued.clear();
    _retryCount.clear();
    notifyListeners();
  }
}
