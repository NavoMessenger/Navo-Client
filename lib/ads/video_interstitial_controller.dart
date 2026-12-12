//
//  video_interstitial_controller.dart
//
//  Preloads and shows interstitials (video pre/post-roll + media albums).
//  Frequency is configured entirely in the AdMob backend; the client only
//  shows an ad when already loaded (playback never waits for an ad) and
//  never shows two ads at once.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../plus/plus_entitlement_store.dart';
import 'ad_audio_guard.dart';
import 'ad_config.dart';
import 'ads_bootstrap.dart';
import 'interstitial_lifecycle.dart';

export 'interstitial_lifecycle.dart';

/// Long-video threshold for pre-roll ads (>= 3 minutes). Unknown durations
/// are never treated as long so playback is never blocked on a guess.
bool isLongVideo(
  Duration? duration, {
  Duration threshold = const Duration(minutes: 3),
}) => duration != null && duration >= threshold;

class VideoInterstitialController {
  VideoInterstitialController._(this._unitId) {
    PlusEntitlementStore.shared.addListener(() {
      if (!AdConfig.adsEnabled) {
        _ad?.dispose();
        _ad = null;
      }
    });
  }

  /// Video pre/post-roll interstitial (long-video playback).
  static final VideoInterstitialController shared =
      VideoInterstitialController._(() => AdConfig.videoInterstitialUnitId);

  /// Media-album interstitial (chat media group previews).
  static final VideoInterstitialController media =
      VideoInterstitialController._(() => AdConfig.mediaInterstitialUnitId);

  final String Function() _unitId;

  InterstitialAd? _ad;
  bool _loading = false;
  static bool _showInFlight = false;
  static bool get presenting => _showInFlight;
  static final _dismissals = StreamController<AdDismissal>.broadcast(
    sync: true,
  );
  static Stream<AdDismissal> get dismissals => _dismissals.stream;
  Completer<bool>? _pendingLoad;

  // —— 会话级去重：同一视频在分屏/画中画/全屏之间切换（或同一会话内被新的
  // 播放面重新打开）会创建新的播放器实例并再次触发 pre/post-roll。这里按
  // 「视频活跃播放面计数」界定一个观看会话：只要还有播放面存活（或刚关闭
  // 4 秒内），pre/post-roll 每种只展示一次，模式切换不再重复弹广告。
  final VideoAdSessionTracker _sessionTracker = VideoAdSessionTracker();

  /// 视频播放面打开（可能触发 pre-roll）时调用。
  void enterVideoSession(int videoId) {
    _sessionTracker.enter(videoId);
  }

  /// 视频播放面关闭时调用；最后一个面关闭 4 秒后清除会话去重标记
  /// （覆盖模式切换的交接窗口，真正退出后再打开会重新展示）。
  void leaveVideoSession(int videoId) {
    _sessionTracker.leave(videoId);
  }

  /// 会话级 pre-roll：同一视频同一观看会话只展示一次；模式切换/重新打开的
  /// 新播放面直接跳过（频率仍由 AdMob 后台控制）。
  Future<AdResult> maybeShowPreRoll({
    required int videoId,
    required bool exempt,
    AdPlacement? placement,
  }) async {
    if (exempt ||
        !AdConfig.adsEnabled ||
        _sessionTracker.preRollShown(videoId)) {
      return AdResult.skipped();
    }
    return maybeShow(
      slotKey: 'video:$videoId',
      exempt: false,
      placement: placement,
      onShown: () => _sessionTracker.markPreRollShown(videoId),
    );
  }

  Future<AdResult> maybeShowPostRoll({
    required int videoId,
    AdPlacement? placement,
  }) async {
    if (_sessionTracker.postRollShown(videoId)) return AdResult.skipped();
    return maybeShow(
      slotKey: 'video:$videoId',
      exempt: false,
      placement: placement,
      onShown: () => _sessionTracker.markPostRollShown(videoId),
    );
  }

  /// Kicks off loading the next interstitial (no-op when already loaded or
  /// the slot is disabled). Call when a video surface opens.
  Future<void> preload() async {
    if (!AdConfig.adsEnabled || _ad != null || _loading) return;
    if (_pendingLoad != null && !_pendingLoad!.isCompleted) return;
    final unitId = _unitId();
    if (unitId.isEmpty) return;
    if (!adsReady) {
      await initAds();
    }
    if (!adsReady) return;
    _loading = true;
    final completer = Completer<bool>();
    _pendingLoad = completer;
    unawaited(
      InterstitialAd.load(
        adUnitId: unitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            if (!AdConfig.adsEnabled) {
              ad.dispose();
              _loading = false;
              _pendingLoad = null;
              if (!completer.isCompleted) completer.complete(false);
              return;
            }
            _loading = false;
            _ad?.dispose();
            _ad = ad;
            _pendingLoad = null;
            if (!completer.isCompleted) completer.complete(true);
          },
          onAdFailedToLoad: (error) {
            _loading = false;
            _ad = null;
            _pendingLoad = null;
            if (!completer.isCompleted) completer.complete(false);
            if (kDebugMode) {
              debugPrint('[video-ads] interstitial load failed: $error');
            }
          },
        ),
      ),
    );
  }

  /// One native presentation across video and album controllers.
  Future<AdResult> maybeShow({
    required String slotKey,
    required bool exempt,
    AdPlacement? placement,
    VoidCallback? onShown,
  }) async {
    if (exempt || !AdConfig.adsEnabled || _showInFlight) {
      return AdResult.skipped();
    }
    _showInFlight = true;
    final pending = _pendingLoad;
    if (pending != null && !pending.isCompleted) {
      final ready = await pending.future.timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () => false,
      );
      if (!ready) {
        _showInFlight = false;
        return AdResult.skipped();
      }
    }
    final ad = _ad;
    if (!AdConfig.adsEnabled || ad == null) {
      _showInFlight = false;
      return AdResult.skipped();
    }
    _ad = null;
    await AdAudioGuard.instance.pauseAll();
    if (!AdConfig.adsEnabled) {
      try {
        await ad.dispose();
      } catch (_) {
        // Native ownership was never acquired; disposal failure is harmless.
      } finally {
        try {
          await AdAudioGuard.instance.resumeAll();
        } finally {
          _showInFlight = false;
        }
      }
      return AdResult.skipped();
    }
    final lifecycle = InterstitialLifecycle();
    final displayId = Object();
    var marked = false;
    void markShown() {
      lifecycle.impression();
      if (!marked) {
        marked = true;
        onShown?.call();
      }
    }

    Future<void> finish(AdOutcome result) async {
      if (!lifecycle.finish(result)) return;
      try {
        await ad.dispose();
      } catch (_) {
        /* Native ad may already be disposed. */
      }
      try {
        await AdAudioGuard.instance.resumeAll();
      } finally {
        _showInFlight = false;
      }
      if (result == AdOutcome.dismissed &&
          !lifecycle.timedOut &&
          placement != null &&
          AdConfig.adsEnabled) {
        if (kDebugMode) {
          debugPrint(
            '[Navo][plus] ad_close source=admob '
            'placement=${placement.kind.name} emitted=true',
          );
        }
        _dismissals.add(AdDismissal(displayId, placement));
      } else if (kDebugMode && result == AdOutcome.dismissed) {
        debugPrint(
          '[Navo][plus] ad_close source=admob '
          'placement=${placement?.kind.name ?? 'unscoped'} emitted=false '
          'timed_out=${lifecycle.timedOut} ads_enabled=${AdConfig.adsEnabled}',
        );
      }
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => markShown(),
      onAdImpression: (_) => markShown(),
      onAdClicked: (_) {
        if (kDebugMode) {
          debugPrint('[Navo][plus] ad_click source=admob');
        }
      },
      onAdDismissedFullScreenContent: (_) =>
          unawaited(finish(AdOutcome.dismissed)),
      onAdFailedToShowFullScreenContent: (_, _) =>
          unawaited(finish(AdOutcome.failed)),
    );
    unawaited(
      Future<void>.sync(
        ad.show,
      ).catchError((Object _) => finish(AdOutcome.failed)),
    );
    final result = await lifecycle.result;
    if (result.outcome == AdOutcome.unknown && kDebugMode) {
      debugPrint(
        '[video-ads] presentation outcome=unknown; awaiting native dismissal',
      );
    }
    return result;
  }
}

/// 会话级去重的纯逻辑（可单测）：按视频 id 维护活跃播放面计数，最后一个面
/// 关闭后延迟清除 pre/post-roll 的「已展示」标记，覆盖模式切换交接窗口。
@visibleForTesting
class VideoAdSessionTracker {
  VideoAdSessionTracker({
    this.clearDelay = const Duration(seconds: 4),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final Duration clearDelay;
  final DateTime Function() _now;

  final Map<String, int> _surfaceCounts = {};
  final Map<String, DateTime> _clearDeadlines = {};
  final Set<String> _preRollShown = {};
  final Set<String> _postRollShown = {};

  String _key(int videoId) => 'video:$videoId';

  /// 惰性过期：访问该 key 时若截止时间已过则清除去重标记（无挂起 Timer）。
  void _expire(String key) {
    final deadline = _clearDeadlines[key];
    if (deadline == null) return;
    if (_now().isBefore(deadline)) return;
    _clearDeadlines.remove(key);
    _preRollShown.remove(key);
    _postRollShown.remove(key);
  }

  void enter(int videoId) {
    final key = _key(videoId);
    _expire(key);
    _clearDeadlines.remove(key);
    _surfaceCounts[key] = (_surfaceCounts[key] ?? 0) + 1;
  }

  void leave(int videoId) {
    final key = _key(videoId);
    final n = (_surfaceCounts[key] ?? 1) - 1;
    if (n <= 0) {
      _surfaceCounts.remove(key);
      _clearDeadlines[key] = _now().add(clearDelay);
    } else {
      _surfaceCounts[key] = n;
    }
  }

  bool preRollShown(int videoId) {
    final key = _key(videoId);
    _expire(key);
    return _preRollShown.contains(key);
  }

  void markPreRollShown(int videoId) {
    final key = _key(videoId);
    _expire(key);
    _preRollShown.add(key);
  }

  bool postRollShown(int videoId) {
    final key = _key(videoId);
    _expire(key);
    return _postRollShown.contains(key);
  }

  void markPostRollShown(int videoId) {
    final key = _key(videoId);
    _expire(key);
    _postRollShown.add(key);
  }
}
