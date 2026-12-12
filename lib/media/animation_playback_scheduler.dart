/// Shared admission control for animations rendered inside scrolling content.
///
/// Telegram clients share file/frame caches and animation work queues, but a
/// playing GIF/WebM still owns its own decoder state. This scheduler keeps
/// that distinction explicit: leases are cheap, short lived, and never queue
/// indefinitely. Every visible looping surface is admitted through generous
/// soft budgets; emergency hard limits prevent a recycled transcript from
/// creating a native decoder storm. Visibility/lifecycle callbacks retry an
/// item if that final circuit breaker is ever reached.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

enum AnimationPlaybackKind { gif, videoSticker, tgs, customEmojiTgs }

/// How an animation is allowed to advance while it is attached to a visible
/// surface.  Keeping this in the media layer prevents gifts, stickers and
/// message animations from accidentally choosing different defaults.
enum AnimationPlaybackMode { loop, oncePerVisibility, static }

extension AnimationPlaybackModeX on AnimationPlaybackMode {
  bool get isLoop => this == AnimationPlaybackMode.loop;
  bool get isOneShot => this == AnimationPlaybackMode.oncePerVisibility;
  bool get isStatic => this == AnimationPlaybackMode.static;
}

enum AnimationPlaybackPriority { visibleCenter, visibleEdge, passive }

enum AnimationPlaybackQuality { full, throttled, paused }

class AnimationPlaybackLease {
  AnimationPlaybackLease._(this._scheduler, this.kind, this.priority);

  final AnimationPlaybackScheduler _scheduler;
  final AnimationPlaybackKind kind;
  AnimationPlaybackPriority priority;
  AnimationPlaybackQuality _quality = AnimationPlaybackQuality.full;
  bool _released = false;

  bool get isReleased => _released;
  AnimationPlaybackQuality get quality => _quality;

  void updatePriority(AnimationPlaybackPriority value) {
    if (_released || priority == value) return;
    priority = value;
    _scheduler._recomputeQualities();
  }

  void release() {
    if (_released) return;
    _released = true;
    _scheduler._release(this);
  }
}

class AnimationPlaybackScheduler extends ChangeNotifier {
  AnimationPlaybackScheduler._();
  static final shared = AnimationPlaybackScheduler._();

  final Map<AnimationPlaybackKind, int> _active = {
    AnimationPlaybackKind.gif: 0,
    AnimationPlaybackKind.videoSticker: 0,
    AnimationPlaybackKind.tgs: 0,
    AnimationPlaybackKind.customEmojiTgs: 0,
  };
  final Set<AnimationPlaybackLease> _leases = <AnimationPlaybackLease>{};
  int _activeTotal = 0;
  bool _notifyScheduled = false;
  final Map<AnimationPlaybackKind, int> _rejected = {
    AnimationPlaybackKind.gif: 0,
    AnimationPlaybackKind.videoSticker: 0,
    AnimationPlaybackKind.tgs: 0,
    AnimationPlaybackKind.customEmojiTgs: 0,
  };

  int get _gifSoftLimit => _isMobile ? 2 : 4;
  int get _gifHardLimit => _isMobile ? 12 : 24;

  // Video stickers own native textures and TGS owns a Lottie controller. Soft
  // limits describe the full-quality envelope; hard limits only guard against
  // pathological layout or lifecycle failures.
  int get _videoStickerSoftLimit => _isMobile ? 6 : 10;
  int get _videoStickerHardLimit => _isMobile ? 16 : 32;
  int get _tgsSoftLimit => _isMobile ? 8 : 16;
  int get _tgsHardLimit => _isMobile ? 64 : 128;

  // A shared pool is important: separate per-kind limits can still create a
  // decoder storm when a row contains GIFs and WebM stickers together.
  int get _globalSoftLimit => _isMobile ? 6 : 10;
  int get _globalHardLimit => _isMobile ? 16 : 32;

  bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  int softLimitFor(AnimationPlaybackKind kind) => switch (kind) {
    AnimationPlaybackKind.gif => _gifSoftLimit,
    AnimationPlaybackKind.videoSticker => _videoStickerSoftLimit,
    AnimationPlaybackKind.tgs => _tgsSoftLimit,
    AnimationPlaybackKind.customEmojiTgs => _tgsSoftLimit * 4,
  };

  int limitFor(AnimationPlaybackKind kind) => switch (kind) {
    AnimationPlaybackKind.gif => _gifHardLimit,
    AnimationPlaybackKind.videoSticker => _videoStickerHardLimit,
    AnimationPlaybackKind.tgs => _tgsHardLimit,
    AnimationPlaybackKind.customEmojiTgs => _tgsHardLimit * 4,
  };

  int activeFor(AnimationPlaybackKind kind) => _active[kind] ?? 0;
  int get activeTotal => _activeTotal;
  int get globalLimit => _globalHardLimit;
  int get globalSoftLimit => _globalSoftLimit;
  int rejectedFor(AnimationPlaybackKind kind) => _rejected[kind] ?? 0;

  AnimationPlaybackLease? tryAcquire(
    AnimationPlaybackKind kind, {
    AnimationPlaybackPriority priority = AnimationPlaybackPriority.visibleEdge,
  }) {
    final active = activeFor(kind);
    // Ordinary visible requests are admitted past the soft budget. The hard
    // ceiling is an emergency circuit breaker for native decoder pressure.
    final countsTowardGlobal =
        kind == AnimationPlaybackKind.gif ||
        kind == AnimationPlaybackKind.videoSticker;
    final limit = limitFor(kind);
    if ((limit > 0 && active >= limit) ||
        (countsTowardGlobal && _activeTotal >= _globalHardLimit)) {
      _rejected[kind] = rejectedFor(kind) + 1;
      return null;
    }
    _active[kind] = active + 1;
    if (countsTowardGlobal) _activeTotal += 1;
    final lease = AnimationPlaybackLease._(this, kind, priority);
    _leases.add(lease);
    _recomputeQualities();
    return lease;
  }

  AnimationPlaybackQuality _qualityFor(
    AnimationPlaybackKind kind,
    AnimationPlaybackPriority priority,
  ) {
    final overSoft =
        activeFor(kind) > softLimitFor(kind) ||
        ((kind == AnimationPlaybackKind.gif ||
                kind == AnimationPlaybackKind.videoSticker) &&
            _activeTotal > _globalSoftLimit);
    if (!overSoft || priority == AnimationPlaybackPriority.visibleCenter) {
      return AnimationPlaybackQuality.full;
    }
    return priority == AnimationPlaybackPriority.passive
        ? AnimationPlaybackQuality.paused
        : AnimationPlaybackQuality.throttled;
  }

  void _release(AnimationPlaybackLease lease) {
    _leases.remove(lease);
    final current = activeFor(lease.kind);
    _active[lease.kind] = current > 0 ? current - 1 : 0;
    if (lease.kind == AnimationPlaybackKind.gif ||
        lease.kind == AnimationPlaybackKind.videoSticker) {
      if (_activeTotal > 0) _activeTotal -= 1;
    }
    _recomputeQualities();
    _scheduleNotify();
  }

  void _recomputeQualities() {
    var changed = false;
    for (final lease in _leases) {
      final next = _qualityFor(lease.kind, lease.priority);
      if (lease._quality == next) continue;
      lease._quality = next;
      changed = true;
    }
    if (changed) _scheduleNotify();
  }

  void releaseAll() {
    for (final lease in _leases) {
      lease._released = true;
    }
    _leases.clear();
    for (final kind in AnimationPlaybackKind.values) {
      _active[kind] = 0;
    }
    _activeTotal = 0;
    // Recovery/background teardown explicitly restores visible widgets later.
    // Notifying here would make still-mounted listeners immediately reacquire
    // the resources that the lifecycle coordinator is trying to release.
  }

  /// A lease is commonly released from a widget's dispose method while the
  /// framework has locked the element tree. Notifying synchronously there can
  /// make another animation listener call setState during unmount. Coalesce
  /// budget changes and publish them after the current synchronous lifecycle
  /// turn instead.
  void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      notifyListeners();
    });
  }

  Map<String, int> get debugSnapshot => {
    'activeTotal': _activeTotal,
    'globalLimit': _globalHardLimit,
    'globalSoftLimit': _globalSoftLimit,
    for (final quality in AnimationPlaybackQuality.values)
      '${quality.name}Active': _leases
          .where((lease) => lease.quality == quality)
          .length,
    for (final kind in AnimationPlaybackKind.values)
      '${kind.name}Active': activeFor(kind),
    for (final kind in AnimationPlaybackKind.values)
      '${kind.name}SoftLimit': softLimitFor(kind),
    for (final kind in AnimationPlaybackKind.values)
      '${kind.name}Limit': limitFor(kind),
    for (final kind in AnimationPlaybackKind.values)
      '${kind.name}Rejected': rejectedFor(kind),
  };
}

int get activeGifPlaybackCount =>
    AnimationPlaybackScheduler.shared.activeFor(AnimationPlaybackKind.gif);
int get activeVideoStickerPlaybackCount => AnimationPlaybackScheduler.shared
    .activeFor(AnimationPlaybackKind.videoSticker);
int get activeTgsPlaybackCount =>
    AnimationPlaybackScheduler.shared.activeFor(AnimationPlaybackKind.tgs);
int get activeCustomEmojiTgsPlaybackCount => AnimationPlaybackScheduler.shared
    .activeFor(AnimationPlaybackKind.customEmojiTgs);
