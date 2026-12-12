// Copyright 2022-2025 Wang Bin. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'src/video_player_mdk.dart'
    if (dart.library.js_interop) 'src/video_player_dummy.dart'
    if (dart.library.html) 'src/video_player_dummy.dart';

import 'src/media_probe.dart';
import 'src/fvp_platform_interface.dart';

export 'src/controller.dart';
export 'src/media_probe.dart';
export 'src/options.dart'
    show
        fvpTextureMaxHeightHeader,
        fvpTextureMaxWidthHeader,
        fvpTextureSizeOptions;

/// Registers this plugin as the default instance of VideoPlayerPlatform. Then your [VideoPlayer] will support all platforms.
/// If registerWith is not called, the previous(usually official) implementation will be used when available.

/// [options] can be
/// 'platforms': a list of [Platform.operatingSystem], only these platforms will use this plugin implementation. You can still use official implementation for android and ios if they are not in the list.
/// If 'platforms' not set, this implementation will be used for all platforms.
///
/// 'fastSeek': bool. default is false, faster but not accurate, i.e. result position can be a few seconds different from requested position
///
/// "video.decoders": a list of decoder names. supported decoders: https://github.com/wang-bin/mdk-sdk/wiki/Decoders
///
/// "maxWidth", "maxHeight": texture max size. if not set, video frame size is used. a small value can reduce memory cost, but may result in lower image quality.
///
/// 'lowLatency': int. default is 0. reduce network stream latency. 1: for vod. 2: for live stream, may drop frames to ensure the latest content is displayed
///
/// "player": backend player properties of type [Map<String, String>]. See https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setpropertyconst-stdstring-key-const-stdstring-value
///
/// "global": backend global options of type [Map<String, Object>]. See https://github.com/wang-bin/mdk-sdk/wiki/Global-Options
///
/// "tunnel": android only, default is false. AMediacodec/MediaCodec decoder output to the surface directly (a SurfaceTexture, or a SurfaceView via VideoViewType.platformView) without OpenGL: no GL renderer, no EGLConfig, no GPU copy, and the video scans out at its native resolution, so "maxWidth"/"maxHeight" are not applied. This is what lets a 4K video present at full panel resolution on TVs whose UI layer runs at 1080p. Maybe more efficient, but some features are not supported, e.g. HDR tone mapping and frame readback (snapshot), and fewer codecs.
///
/// 'subtitleFontFile': default subtitle font file as the fallback, can be an http url. If not set, 'assets/subfont.ttf' will be used, you can add it in pubspec.yaml if you need it.
/// subfont.ttf can be downloaded from https://github.com/mpv-android/mpv-android/raw/master/app/src/main/assets/subfont.ttf
///
/// Example:
/// ```dart
/// registerWith(options: {
///     'platforms': ['windows', 'linux', 'macos'], # or other Platform.operatingSystem
///     'video.decoders': ['BRAW:scale=1/4', 'auto'],
///     'maxWidth': screenWidth,
///     'maxHeight': screenHeight,
///     'subtitleFontFile': 'assets/subfont.ttf',
///   });
/// ```
///
void registerWith({dynamic options}) {
  MdkVideoPlayerPlatform.registerVideoPlayerPlatformsWith(options: options);
}

/// Reads container/stream geometry without registering a video_player
/// controller or creating a Flutter texture.
Future<FvpMediaProbeResult?> probeMediaMetadata(
  String path, {
  Duration timeout = const Duration(seconds: 2),
  bool includePreview = false,
  int previewMaxEdge = 320,
  bool skipDarkPreroll = false,
  bool sdrPreviewOnly = false,
}) => probeMediaMetadataImpl(
  path,
  timeout: timeout,
  includePreview: includePreview,
  previewMaxEdge: previewMaxEdge,
  skipDarkPreroll: skipDarkPreroll,
  sdrPreviewOnly: sdrPreviewOnly,
);

/// Stops all active MDK-backed [video_player] instances and completes only
/// after their native players and Flutter textures have been released.
Future<void> disposeAllPlayers() => MdkVideoPlayerPlatform.disposeAllPlayers();

/// Drains platform-side texture/player release queues after Dart controllers
/// have been disposed. This is a no-op on platforms without such a queue.
Future<void> drainNativePlayers() => FvpPlatform.instance.drainPlayers();

/// Profile-only process thread count. This is sampled by Navo's animation
/// stress harness to prove that 10 and 100 unique sources use the same fixed
/// decoder pool instead of creating a thread per source.
Future<int?> debugProcessThreadCount() =>
    FvpPlatform.instance.debugProcessThreadCount();

/// Process-exit barrier used by Navo desktop media helpers. It waits for Dart
/// controllers, quarantine entries, the native deletion queue and registered
/// textures instead of merely enqueueing their disposal.
Future<void> shutdownAndDrain({
  Duration timeout = const Duration(seconds: 5),
  bool terminateWorker = false,
}) async {
  await disposeAllPlayers();
  final deadline = DateTime.now().add(timeout);
  var drained = false;
  do {
    await drainNativePlayers();
    if (livePlayerCount == 0 &&
        disposingPlayerCount == 0 &&
        quarantinedPlayerCount == 0) {
      drained = true;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  } while (DateTime.now().isBefore(deadline));
  if (!drained) {
    throw StateError(
      'FVP drain timed out: live=$livePlayerCount '
      'disposing=$disposingPlayerCount quarantine=$quarantinedPlayerCount',
    );
  }
  if (terminateWorker) await shutdownNativeDeleteWorkerImpl();
}

/// Privacy-safe lifecycle count used by the host application's watchdog.
int get activePlayerCount => MdkVideoPlayerPlatform.activePlayerCount;
int get livePlayerCount => MdkVideoPlayerPlatform.livePlayerCount;
int get disposingPlayerCount => MdkVideoPlayerPlatform.disposingPlayerCount;
int get quarantinedPlayerCount => MdkVideoPlayerPlatform.quarantinedPlayerCount;
int get nativeDeleteWorkerCount => nativeDeleteWorkerCountImpl;
int get pendingNativeDeleteCount => pendingNativeDeleteCountImpl;

/// Registers this plugin automatically by dart tooling. requires `dartPluginClass: VideoPlayerRegistrant` in pubspec.yaml
class VideoPlayerRegistrant {
  static void registerWith() {
    MdkVideoPlayerPlatform.registerVideoPlayerPlatformsWith();
  }
}

/*
bool isRegistered() {
  return VideoPlayerPlatform.instance.runtimeType == MdkVideoPlayerPlatform;
}
*/
