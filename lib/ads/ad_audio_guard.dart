//
//  ad_audio_guard.dart
//
//  Shared registry of every live video player (fullscreen, PiP overlay and
//  media-viewer inline pages). Before any interstitial shows, all players
//  pause so the ad never plays over background audio; after the ad closes,
//  the ones that were playing resume automatically.
//

import 'dart:async';

class AdAudioGuard {
  AdAudioGuard._();

  static final AdAudioGuard instance = AdAudioGuard._();

  final List<Future<void> Function()> _pausers = [];
  final List<Future<void> Function()> _resumers = [];

  /// Registers a live player's pause/resume callbacks. Each callback is
  /// responsible for remembering whether IT was playing (ad-paused state).
  void register({
    required Future<void> Function() pause,
    required Future<void> Function() resume,
  }) {
    _pausers.add(pause);
    _resumers.add(resume);
  }

  void unregister({
    required Future<void> Function() pause,
    required Future<void> Function() resume,
  }) {
    _pausers.remove(pause);
    _resumers.remove(resume);
  }

  Future<void> pauseAll() async {
    for (final pause in List.of(_pausers)) {
      try {
        await pause();
      } catch (_) {
        // 单个播放器暂停失败不阻塞广告流程。
      }
    }
  }

  Future<void> resumeAll() async {
    for (final resume in List.of(_resumers)) {
      try {
        await resume();
      } catch (_) {
        // 恢复失败静默（页面可能已销毁）。
      }
    }
  }
}
