// Copyright 2022-2026 Wang Bin. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/widgets.dart'; //
import 'package:flutter/services.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:ffi/ffi.dart';
import 'fvp_platform_interface.dart';
import 'extensions.dart';
import 'lib.dart';
import 'media_info.dart';
import 'media_probe.dart';
import 'options.dart';
import 'player.dart' as player_lifecycle;

import '../mdk.dart' as mdk;

final _log = Logger('fvp');

Future<void> shutdownNativeDeleteWorkerImpl() =>
    player_lifecycle.NativePlayerDeleteWorker.shutdown();
int get nativeDeleteWorkerCountImpl =>
    player_lifecycle.NativePlayerDeleteWorker.isRunning ? 1 : 0;
int get pendingNativeDeleteCountImpl =>
    player_lifecycle.NativePlayerDeleteWorker.pendingCount;

/// Reads media geometry without registering a texture. macOS metadata-only
/// requests prefer container headers, with decode available for containers
/// that cannot provide complete geometry without opening a stream.
Future<FvpMediaProbeResult?> probeMediaMetadataImpl(
  String path, {
  Duration timeout = const Duration(seconds: 2),
  bool includePreview = false,
  int previewMaxEdge = 320,
  bool skipDarkPreroll = false,
  bool sdrPreviewOnly = false,
}) async {
  final clock = Stopwatch()..start();
  if (Platform.isMacOS && !includePreview) {
    final header = await _probeMedia(
      path,
      timeout: timeout ~/ 2,
      headersOnly: true,
    );
    if (header != null &&
        header.width > 0 &&
        header.height > 0 &&
        header.durationMilliseconds > 0) {
      return header;
    }
  }
  final remaining = timeout - clock.elapsed;
  if (remaining <= Duration.zero) return null;
  return _probeMedia(
    path,
    timeout: remaining,
    includePreview: includePreview,
    previewMaxEdge: previewMaxEdge,
    skipDarkPreroll: skipDarkPreroll,
    sdrPreviewOnly: sdrPreviewOnly,
  );
}

Future<FvpMediaProbeResult?> _probeMedia(
  String path, {
  required Duration timeout,
  bool headersOnly = false,
  bool includePreview = false,
  int previewMaxEdge = 320,
  bool skipDarkPreroll = false,
  bool sdrPreviewOnly = false,
}) async {
  final edge = previewMaxEdge.clamp(1, 720);
  final player = mdk.Player();
  final loaded = Completer<bool>();
  final statusSubscription = player.onMediaStatus.listen((event) {
    if (event.newValue.test(mdk.MediaStatus.loaded) && !loaded.isCompleted) {
      loaded.complete(true);
    } else if (event.newValue.test(
          mdk.MediaStatus.invalid | mdk.MediaStatus.stalled,
        ) &&
        !loaded.isCompleted) {
      loaded.complete(false);
    }
  });
  try {
    final startedAt = DateTime.now();
    player.setFrameCopyEnabled(includePreview);
    if (includePreview) {
      // Bound conversion before prepare can publish its first source-sized
      // frame. A poster never needs a full 4K BGRA frame and buffer pool.
      player.setFrameCopyBounds(edge, edge);
      player.setFrameCopyUpscalingEnabled(false);
    }
    player.activeAudioTracks = const [];
    if (includePreview)
      player.videoDecoders = const ['FFmpeg:threads=1', 'dav1d:threads=1'];
    player.setProperty('avformat.strict', 'experimental');
    player.setProperty('avformat.safe', '0');
    player.setProperty('video.decoder', 'shader_resource=0');
    player.media = path;
    if (headersOnly) {
      // setMedia resets track selection. Disable all decoders after it, while
      // keeping the demuxer's stream table available for metadata.
      player.activeAudioTracks = const [];
      player.activeVideoTracks = const [];
    }
    final position = await player.prepare(boost: false).timeout(timeout);
    if (position < 0) return null;
    // prepare() completes from MDK's FrameReader callback before the
    // MediaStatus.loaded notification. Reading mediaInfo in that callback (or
    // immediately after it) can race MDK while it publishes stream metadata.
    final elapsed = DateTime.now().difference(startedAt);
    final remaining = timeout - elapsed;
    if (remaining <= Duration.zero) return null;
    if (!await loaded.future.timeout(remaining)) return null;
    final info = player.loadedMediaInfo ?? player.mediaInfo;
    final streams = info.video;
    if (streams == null || streams.isEmpty) return null;
    final stream = streams.firstWhere(
      (candidate) => candidate.codec.width > 0 && candidate.codec.height > 0,
      orElse: () => streams.first,
    );
    final width = stream.codec.width;
    final height = stream.codec.height;
    final hasSize = width > 0 && height > 0;
    final scale = hasSize
        ? (edge / (width > height ? width : height)).clamp(0.0, 1.0)
        : 0.0;
    var previewWidth = hasSize ? (width * scale).round().clamp(1, edge) : 0;
    var previewHeight = hasSize ? (height * scale).round().clamp(1, edge) : 0;
    Uint8List? rgba;
    final canEncodeSdr =
        stream.codec.doviProfile == 0 &&
        (stream.codec.colorSpace == mdk.ColorSpace.bt709 ||
            stream.codec.colorSpace == mdk.ColorSpace.unknown);
    if (includePreview && hasSize && (!sdrPreviewOnly || canEncodeSdr)) {
      try {
        player.volume = 0;
        if (skipDarkPreroll && info.duration > 160) {
          final sought = await player
              .seek(
                position: 80,
                flags: const mdk.SeekFlag(
                  mdk.SeekFlag.fromStart | mdk.SeekFlag.inCache,
                ),
              )
              .timeout(const Duration(milliseconds: 400));
          if (sought < 0) throw StateError('Poster seek failed');
          player.clearCurrentFrame();
        }
        player.state = mdk.PlaybackState.playing;
        for (var attempt = 0; attempt < 8; attempt++) {
          final frame = await player
              .copyCurrentFrame(width: previewWidth, height: previewHeight)
              .timeout(const Duration(milliseconds: 250));
          if (frame != null && !frame.unchanged) {
            rgba = frame.bytes;
            previewWidth = frame.width;
            previewHeight = frame.height;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      } catch (_) {
        /* The poster is optional; metadata remains authoritative. */
      }
    }

    return FvpMediaProbeResult(
      previewRgba: rgba,
      previewWidth: previewWidth,
      previewHeight: previewHeight,
      width: stream.codec.width,
      height: stream.codec.height,
      durationMilliseconds: info.duration,
      pixelAspectRatio: stream.codec.par,
      rotationDegrees: stream.rotation,
    );
  } on TimeoutException {
    return null;
  } catch (_) {
    return null;
  } finally {
    await statusSubscription.cancel();
    // `prepare` resolves as soon as container metadata is available, while
    // MDK's FrameReader may still be finishing its asynchronous load. Deleting
    // the player immediately can race that worker (mdk.read) on iOS. Detach
    // the media and wait briefly for the reader to report unloaded before the
    // native handle enters the deletion queue.
    try {
      player.state = mdk.PlaybackState.stopped;
      player.media = '';
      final deadline = DateTime.now().add(const Duration(seconds: 1));
      while (DateTime.now().isBefore(deadline)) {
        final status = player.mediaStatus;
        if (status.rawValue == mdk.MediaStatus.noMedia ||
            status.test(mdk.MediaStatus.unloaded)) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    } catch (_) {}
    await player.dispose();
  }
}

// Default MDK_KEY bundled with this plugin. Users can override it by passing
// {'global': {'MDK_KEY': '<key>'}} to registerWith().
const _kDefaultMdkKey =
    '4DF316BC71206BCEECD01559CC0FEDAF32DF8ECAE656BD9999CB821B67DB5B33'
    '2B323F24539BA7172746B8F5A64CA67AF342B16BF4B418F76718B821F77BEA07'
    '22F71DBC8EDF9431132FEAA633F0125072DF8DAC90268C62D0E4BA7D6DF9A6C4'
    '976AB1146EC55FFD1945CAB4125B20D5C77976CF1BCB77B14C563868EA00EA07';

class MdkVideoPlayer extends mdk.Player {
  final streamCtl = StreamController<VideoEvent>();
  bool _initialized = false;
  Future<void>? _disposeFuture;

  /// Native callbacks are allowed to arrive while teardown drains.  Do not
  /// turn those late callbacks into "add after close" exceptions.
  void emit(VideoEvent event) {
    if (!streamCtl.isClosed) streamCtl.add(event);
  }

  void emitError(Object error, [StackTrace? stackTrace]) {
    if (!streamCtl.isClosed) streamCtl.addError(error, stackTrace);
  }

  @override
  Future<void> dispose() => _disposeFuture ??= _dispose();

  Future<void> _dispose() async {
    _initialized = false;
    if (!streamCtl.isClosed) unawaited(streamCtl.close());
    await super.dispose();
  }

  MdkVideoPlayer() : super() {
    setFrameCopyEnabled(false);
    onMediaStatus.listen((event) {
      final oldValue = event.oldValue;
      final newValue = event.newValue;
      _log.fine(
          '$hashCode player$nativeHandle onMediaStatus: $oldValue => $newValue');
      if (!oldValue.test(mdk.MediaStatus.loaded) &&
          newValue.test(mdk.MediaStatus.loaded)) {
        // initialized event must be sent only once. keep_open=1 is another solution
        //if ((playerId.value ?? -1) >= 0) {
        //  return true; // prepared callback is invoked before MediaStatus.loaded, so playerId can be a valid value here
        //}
        if (_initialized) {
          _log.fine('$hashCode player$nativeHandle already initialized');
          return;
        }
        _initialized = true;
        // MdkPrepare deliberately does not inspect mediaInfo on MDK's reader
        // thread. Once loaded is delivered to Dart, the metadata snapshot is
        // stable enough to read and determine live/VOD duration here.
        final loadedMediaInfo = this.loadedMediaInfo ?? mediaInfo;
        updateLiveStatus(loadedMediaInfo);
        textureSize.then((size) {
          if (size == null) {
            return;
          }
          emit(VideoEvent(
              eventType: VideoEventType.initialized,
              duration: Duration(
                  microseconds: isLive
// int max for live streams, duration.inMicroseconds == 9223372036854775807
                      ? double.maxFinite.toInt()
                      : loadedMediaInfo.duration * 1000),
              size: size));
        });
      } else if (!oldValue.test(mdk.MediaStatus.buffering) &&
          newValue.test(mdk.MediaStatus.buffering)) {
        emit(VideoEvent(eventType: VideoEventType.bufferingStart));
      } else if (!oldValue.test(mdk.MediaStatus.buffered) &&
          newValue.test(mdk.MediaStatus.buffered)) {
        emit(VideoEvent(eventType: VideoEventType.bufferingEnd));
      }
    });

    onEvent.listen((ev) {
      _log.fine(
          '$hashCode player$nativeHandle onEvent: ${ev.category} - ${ev.detail} - ${ev.error}');
      if (ev.category == "reader.buffering") {
        final pos = position;
        final bufLen = buffered();
        emit(VideoEvent(eventType: VideoEventType.bufferingUpdate, buffered: [
          DurationRange(
              Duration(microseconds: pos), Duration(milliseconds: pos + bufLen))
        ]));
      }
    });

    onStateChanged.listen((event) {
      _log.fine(
          '$hashCode player$nativeHandle onPlaybackStateChanged: ${event.oldValue} => ${event.newValue}');
      if (event.newValue == mdk.PlaybackState.stopped) {
        // FIXME: keep_open no stopped
        emit(VideoEvent(eventType: VideoEventType.completed));
        return;
      }
      emit(VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: event.newValue == mdk.PlaybackState.playing));
    });
  }
}

class MdkVideoPlayerPlatform extends VideoPlayerPlatform {
  static final _players = <int, MdkVideoPlayer>{};
  static final _disposingPlayers = <int, Future<void>>{};
  static final _platformViewParams = <int, Map<String, Object>>{};
  static int _nextFailureId = -1;
  static Map<String, Object>? _globalOpts;
  static Map<String, String>? _playerOpts;
  static int? _maxWidth;
  static int? _maxHeight;
  static bool? _fitMaxSize;
  static bool? _tunnel;
  static String? _subtitleFontFile;
  static int _lowLatency = 0;
  static int _seekFlags = mdk.SeekFlag.fromStart | mdk.SeekFlag.inCache;
  static List<String>? _decoders;
  static Duration _prepareTimeout = const Duration(seconds: 20);
  static Duration _textureTimeout = const Duration(seconds: 8);
  static final _mdkLog = Logger('mdk');
  static DateTime _logWindow = DateTime.fromMillisecondsSinceEpoch(0);
  static int _logsInWindow = 0;
  // _prevImpl: required if registerWith() can be invoked multiple times by user
  static VideoPlayerPlatform? _prevImpl;

/*
  Registers this class as the default instance of [VideoPlayerPlatform].

  [options] can be
  "video.decoders": a list of decoder names. supported decoders: https://github.com/wang-bin/mdk-sdk/wiki/Decoders
  "maxWidth", "maxHeight": texture max size. if not set, video frame size is used. a small value can reduce memory cost, but may result in lower image quality.
 */
  static void registerVideoPlayerPlatformsWith({dynamic options}) {
    _log.fine('registerVideoPlayerPlatformsWith: $options');
    if (options is Map<String, dynamic>) {
      final platforms = options['platforms'];
      if (platforms is List<String>) {
        if (!platforms.contains(Platform.operatingSystem)) {
          if (_prevImpl != null &&
              VideoPlayerPlatform.instance is MdkVideoPlayerPlatform) {
            // null if it's the 1st time to call registerWith() including current platform
            // if current is not MdkVideoPlayerPlatform, another plugin may set instance
            // if current is MdkVideoPlayerPlatform, we have to restore instance,  _prevImpl is correct and no one changed instance
            VideoPlayerPlatform.instance = _prevImpl!;
          }
          return;
        }
      }

      if ((options['fastSeek'] ?? false) as bool) {
        _seekFlags |= mdk.SeekFlag.keyFrame;
      }
      _lowLatency = (options['lowLatency'] ?? 0) as int;
      _maxWidth = options["maxWidth"];
      _maxHeight = options["maxHeight"];
      _fitMaxSize = options["fitMaxSize"];
      _tunnel = options["tunnel"];
      _playerOpts = options['player'];
      _globalOpts = options['global'];
      // TODO: _env => putenv
      _decoders = options['video.decoders'];
      _subtitleFontFile = options['subtitleFontFile'];
      final prepareTimeoutMs = options['prepareTimeoutMs'];
      if (prepareTimeoutMs is int && prepareTimeoutMs > 0) {
        _prepareTimeout = Duration(milliseconds: prepareTimeoutMs);
      }
      final textureTimeoutMs = options['textureTimeoutMs'];
      if (textureTimeoutMs is int && textureTimeoutMs > 0) {
        _textureTimeout = Duration(milliseconds: textureTimeoutMs);
      }
    }

    if (_decoders == null && !PlatformEx.isAndroidEmulator()) {
      // prefer hardware decoders
      const vdRk = ['rockchip', 'rkmpp', 'FFmpeg', 'dav1d'];
      const vdPi = ['V4L2M2M', 'FFmpeg:hwcontext=drm', 'FFmpeg', 'dav1d'];
      final vdLinux = PlatformEx.isRockchip()
          ? vdRk
          : (PlatformEx.isRaspberryPi()
              ? vdPi
              : ['VAAPI', 'CUDA', 'VDPAU', 'hap', 'FFmpeg', 'dav1d']);
      final vd = {
        'windows': [
          'MFT:d3d=11',
          "D3D11",
          "DXVA",
          'CUDA',
          'hap',
          'FFmpeg',
          'dav1d'
        ],
        'macos': ['VT', 'hap', 'FFmpeg', 'dav1d'],
        'ios': ['VT', 'FFmpeg', 'dav1d'],
        'linux': vdLinux,
        'android': ['AMediaCodec', 'FFmpeg', 'dav1d'],
        'ohos': ['OH', 'FFmpeg', 'dav1d'],
      };
      _decoders = vd[Platform.operatingSystem];
    }

// delay: ensure log handler is set in main(), blank window if run with debugger.
// registerWith() can be invoked by dart_plugin_registrant.dart before main. when debugging, won't enter main if posting message from native to dart(new native log message) before main?
    Future.delayed(const Duration(milliseconds: 0), () {
      _setupMdk();
    });

    _prevImpl ??= VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = MdkVideoPlayerPlatform();
  }

  static void _setupMdk() {
    if (kReleaseMode) {
      // Posting every native log through Dart_PostCObject was responsible for
      // a recurring Apple crash family. Release builds keep the bridge off.
      mdk.setLogHandler(null);
      mdk.setGlobalOption('log', 'off');
    } else {
      mdk.setLogHandler((level, msg) {
        if (level != mdk.LogLevel.error && level != mdk.LogLevel.warning) {
          return;
        }
        if (!_allowMdkLog()) return;
        if (msg.endsWith('\n')) {
          msg = msg.substring(0, msg.length - 1);
        }
        if (msg.length > 1024) {
          msg = '${msg.substring(0, 1024)}…';
        }
        switch (level) {
          case mdk.LogLevel.error:
            _mdkLog.severe(msg);
          case mdk.LogLevel.warning:
            _mdkLog.warning(msg);
          case mdk.LogLevel.info:
            _mdkLog.info(msg);
          case mdk.LogLevel.debug:
            _mdkLog.fine(msg);
          case mdk.LogLevel.all:
            _mdkLog.finest(msg);
          default:
            return;
        }
      });
      mdk.setGlobalOption('log', 'warning');
    }
    // mdk.setGlobalOptions('plugins', 'mdk-braw');
    mdk.setGlobalOption('d3d11.sync.cpu', 1);
    if (_subtitleFontFile?.startsWith('http') ?? false) {
      final fileName = _subtitleFontFile!.split('/').last;
      getApplicationCacheDirectory().then((dir) {
        final fontPath = '${dir.path}/$fileName';
        _log.fine('check font path: $fontPath');
        if (File(fontPath).existsSync()) {
          mdk.setGlobalOption('subtitle.fonts.file', fontPath);
          return;
        }
        _log.fine('downloading font file: $_subtitleFontFile');
        http.get(Uri.parse(_subtitleFontFile!)).then((response) {
          if (response.statusCode == 200) {
            _log.fine('save font file: $fontPath');
            File(fontPath).writeAsBytes(response.bodyBytes).then((_) {
              mdk.setGlobalOption('subtitle.fonts.file', fontPath);
            });
          }
        });
      });
    } else {
      mdk.setGlobalOption('subtitle.fonts.file',
          PlatformEx.assetUri(_subtitleFontFile ?? 'assets/subfont.ttf'));
    }
    _globalOpts?.forEach((key, value) {
      if (key == 'MDK_KEY') return; // handled separately below
      mdk.setGlobalOption(key, value);
    });
    final mdkKey = _globalOpts?['MDK_KEY'] as String? ?? _kDefaultMdkKey;
    final k = mdkKey.toNativeUtf8();
    Libfvp.setKey(k.cast());
    malloc.free(k);
  }

  static bool _allowMdkLog() {
    final now = DateTime.now();
    if (now.difference(_logWindow) >= const Duration(seconds: 10)) {
      _logWindow = now;
      _logsInWindow = 0;
    }
    if (_logsInWindow >= 20) return false;
    _logsInWindow++;
    return true;
  }

  @override
  Future<void> init() async {}

  @override
  Future<void> dispose(int playerId) async {
    _platformViewParams.remove(playerId);
    final existing = _disposingPlayers[playerId];
    if (existing != null) return existing;
    final player = _players.remove(playerId);
    if (player == null) return;
    late final Future<void> operation;
    operation = player.dispose().whenComplete(() {
      if (identical(_disposingPlayers[playerId], operation)) {
        _disposingPlayers.remove(playerId);
      }
    });
    _disposingPlayers[playerId] = operation;
    await operation;
  }

  /// Stop every MDK player before Flutter destroys its texture registry.
  static Future<void> disposeAllPlayers() async {
    _platformViewParams.clear();
    final platform = VideoPlayerPlatform.instance;
    if (platform is MdkVideoPlayerPlatform) {
      final ids = _players.keys.toList(growable: false);
      await Future.wait<void>([
        for (final id in ids) platform.dispose(id).catchError((_) {}),
        ..._disposingPlayers.values.map((future) => future.catchError((_) {})),
      ]);
      return;
    }
    // The implementation may have been replaced after players were created.
    // Keep explicit references until each real disposal operation completes.
    final pending = _players.entries.toList(growable: false);
    await Future.wait<void>([
      for (final entry in pending)
        entry.value.dispose().whenComplete(() {
          if (identical(_players[entry.key], entry.value)) {
            _players.remove(entry.key);
          }
        }).catchError((_) {}),
      ..._disposingPlayers.values.map((future) => future.catchError((_) {})),
    ]);
  }

  static int get activePlayerCount =>
      _players.length +
      _disposingPlayers.length +
      mdk.Player.quarantinedPlayerCount;
  static int get livePlayerCount => _players.length;
  static int get disposingPlayerCount => _disposingPlayers.length;
  static int get quarantinedPlayerCount => mdk.Player.quarantinedPlayerCount;

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) {
    // SurfaceView output is Android-only; other platforms keep the texture.
    return _create(options.dataSource,
        Platform.isAndroid ? options.viewType : VideoViewType.textureView);
  }

  @override
  Future<int?> create(DataSource dataSource) =>
      _create(dataSource, VideoViewType.textureView);

  Future<int?> _create(DataSource dataSource, VideoViewType viewType) async {
    final player = MdkVideoPlayer();
    try {
      return await _createWithPlayer(player, dataSource, viewType);
    } catch (error) {
      // video_player 2.13 leaves its private create completer pending when a
      // platform create Future throws. Returning a synthetic player id and
      // reporting the same error on its event stream lets initialize() fail
      // normally and, crucially, lets controller.dispose() reach this plugin.
      return _registerFailedPlayer(player, _creationError(error));
    }
  }

  Future<int> _createWithPlayer(
    MdkVideoPlayer player,
    DataSource dataSource,
    VideoViewType viewType,
  ) async {
    final uri = _toUri(dataSource);
    final sourceMaxWidth = fvpTextureLimit(
      dataSource.httpHeaders,
      fvpTextureMaxWidthHeader,
      _maxWidth,
    );
    final sourceMaxHeight = fvpTextureLimit(
      dataSource.httpHeaders,
      fvpTextureMaxHeightHeader,
      _maxHeight,
    );
    _log.fine('$hashCode player${player.nativeHandle} create($uri)');

    //player.setProperty("keep_open", "1");
    player.setProperty('video.decoder', 'shader_resource=0');
    player.setProperty('avformat.strict', 'experimental');
    player.setProperty('avformat.safe', '0');
    player.setProperty('avio.reconnect', '1');
    player.setProperty('avio.reconnect_delay_max', '7');
    player.setProperty('avformat.rtsp_transport', 'tcp');
    player.setProperty('avformat.extension_picky', '0');
    player.setProperty('avformat.allowed_segment_extensions', 'ALL');
    if (dataSource.sourceType != DataSourceType.network) {
      // for m3u8 local file etc.
      player.setProperty('avio.protocol_whitelist',
          'file,ftp,rtmp,http,https,tls,rtp,tcp,udp,crypto,httpproxy,data,concatf,concat,subfile');
    }
    _playerOpts?.forEach((key, value) {
      player.setProperty(key, value);
    });

    if (_decoders != null) {
      player.videoDecoders = _decoders!;
    }
    if (_lowLatency > 0) {
// +nobuffer: the 1st key-frame packet is dropped. -nobuffer: high latency
      player.setProperty('avformat.fflags', '+nobuffer');
      player.setProperty('avformat.fpsprobesize', '0');
      player.setProperty('avformat.analyzeduration', '100000');
      if (_lowLatency > 1) {
        player.setBufferRange(min: 0, max: 1000, drop: true);
      } else {
        player.setBufferRange(min: 0);
      }
    }

    if (dataSource.httpHeaders.isNotEmpty) {
      String headers = '';
      dataSource.httpHeaders.forEach((key, value) {
        if (isFvpInternalHeader(key)) return;
        headers += '$key: $value\r\n';
      });
      if (headers.isNotEmpty) player.setProperty('avio.headers', headers);
    }
    player.media = uri;
    int ret;
    try {
      ret = await player.prepare().timeout(_prepareTimeout); // required!
    } on TimeoutException {
      return _registerFailedPlayer(
        player,
        PlatformException(
          code: 'media prepare timeout',
          message: 'media preparation exceeded ${_prepareTimeout.inSeconds}s',
        ),
      );
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (ret < 0) {
      // no throw, handle error in controller.addListener
      return _registerFailedPlayer(
        player,
        PlatformException(
          code: 'media open error',
          message: 'invalid or unsupported media',
        ),
      );
    }
    if (viewType == VideoViewType.platformView) {
      // SurfaceView output (Android): no Flutter texture. The surface is
      // created by the FvpVideoView platform view and attached to the player
      // natively; buffers are sized to the video so TVs with an upscaled UI
      // layer (e.g. 1080p UI on a 4K panel) still scan out at full video
      // resolution. playerId is the native handle instead of a texture id.
      final size = await player.textureSize.timeout(
        _textureTimeout,
        onTimeout: () => null,
      );
      if (size == null || size.width <= 0 || size.height <= 0) {
        return _registerFailedPlayer(
          player,
          PlatformException(
            code: 'video size error',
            message: 'invalid or unsupported media with invalid video size',
          ),
        );
      }
      final id = player.nativeHandle;
      // Clamp the GL render target as the texture path does — full 4K RGBA can
      // push SurfaceFlinger into GPU composition on weak GPUs. "tunnel" has no
      // GL renderer, so the decoder's own geometry stands.
      final width = size.width.toInt();
      final height = size.height.toInt();
      final target = (_tunnel ?? false)
          ? (width: width, height: height)
          : fvpFitTextureSize(
              width: width,
              height: height,
              maxWidth: sourceMaxWidth,
              maxHeight: sourceMaxHeight,
            );
      _platformViewParams[id] = <String, Object>{
        'player': player.nativeHandle,
        'width': target.width,
        'height': target.height,
        'tunnel': _tunnel ?? false,
      };
      _log.fine('$hashCode player${player.nativeHandle} platform view, '
          'video ${size.width.toInt()}x${size.height.toInt()}');
      _players[id] = player;
      return id;
    }
// FIXME: pending events will be processed after texture returned, but no events before prepared
// FIXME: set tunnel too late
    final int tex;
    try {
      tex = await player
          .updateTexture(
            width: sourceMaxWidth,
            height: sourceMaxHeight,
            tunnel: _tunnel,
            fit: _fitMaxSize,
          )
          .timeout(_textureTimeout);
    } on TimeoutException {
      return _registerFailedPlayer(
        player,
        PlatformException(
          code: 'texture create timeout',
          message: 'texture creation exceeded ${_textureTimeout.inSeconds}s',
        ),
      );
    }
    if (tex < 0) {
      return _registerFailedPlayer(
        player,
        PlatformException(
          code: 'video size error',
          message: 'invalid or unsupported media with invalid video size',
        ),
      );
    }
    _log.fine('$hashCode player${player.nativeHandle} textureId/playerId=$tex');
    _players[tex] = player;
    return tex;
  }

  static PlatformException _creationError(Object error) {
    if (error is PlatformException) return error;
    return PlatformException(
      code: 'media create error',
      message: error.toString(),
    );
  }

  static int _registerFailedPlayer(
    MdkVideoPlayer player,
    PlatformException error,
  ) {
    final id = _nextFailureId--;
    _players[id] = player;
    // VideoPlayer subscribes after create() returns. Schedule the error for the
    // next event turn so the controller cannot miss it.
    Timer.run(() => player.emitError(error));
    return id;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    final player = _players[playerId];
    if (player == null) return;
    player.loop = looping ? -1 : 0;
  }

  @override
  Future<void> play(int playerId) async {
    _players[playerId]?.state = mdk.PlaybackState.playing;
  }

  @override
  Future<void> pause(int playerId) async {
    _players[playerId]?.state = mdk.PlaybackState.paused;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    _players[playerId]?.volume = volume;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    final player = _players[playerId];
    if (player == null) {
      // A disposed/replaced controller must not report a successful rate
      // change. The video_player controller updates its public value before
      // awaiting this method, so the old silent no-op made the UI display a
      // rate that native MDK never received.
      throw StateError('Cannot change playback speed on disposed player');
    }
    player.playbackRate = speed;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    return _seekToWithFlags(playerId, position, mdk.SeekFlag(_seekFlags));
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    final player = _players[playerId];
    if (player == null) {
      return Duration.zero;
    }
    final pos = player.position;
    final bufLen = player.buffered();
    final ranges = player.bufferedTimeRanges();
    player.emit(VideoEvent(
        eventType: VideoEventType.bufferingUpdate,
        buffered: ranges +
            [
              DurationRange(Duration(milliseconds: pos),
                  Duration(milliseconds: pos + bufLen))
            ]));
    return Duration(milliseconds: pos);
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final player = _players[playerId];
    if (player != null) {
      return player.streamCtl.stream;
    }
    throw Exception('No Stream<VideoEvent> for textureId/playerId: $playerId.');
  }

  @override
  Widget buildView(int playerId) {
    return Texture(textureId: playerId);
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    final playerId = options.playerId;
    final creationParams = _platformViewParams[playerId];
    if (creationParams == null) {
      // Texture player (default).
      return buildView(playerId);
    }
    // SurfaceView requires hybrid composition (initExpensiveAndroidView):
    // under Flutter's default TLHC mode a SurfaceView draws at the wrong
    // location/z-index (see Flutter's Android platform views docs).
    // Builder: Directionality is only readable from a context below this.
    return Builder(builder: (context) {
      final layoutDirection =
          Directionality.maybeOf(context) ?? TextDirection.ltr;
      return PlatformViewLink(
        viewType: 'fvp/video-view',
        surfaceFactory: (context, controller) {
          return AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          );
        },
        onCreatePlatformView: (params) {
          final controller = PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: 'fvp/video-view',
            // The direction Flutter resolved for this view's context — a
            // hard-coded ltr lays the view out wrongly in an RTL app.
            layoutDirection: layoutDirection,
            creationParams: creationParams,
            creationParamsCodec: const StandardMessageCodec(),
          );
          controller
              .addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
          controller.create();
          return controller;
        },
      );
    });
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {
    FvpPlatform.instance.setMixWithOthers(mixWithOthers);
  }

  // more apis for fvp controller
  bool isLive(int playerId) {
    return _players[playerId]?.isLive ?? false;
  }

  MediaInfo? getMediaInfo(int playerId) {
    return _players[playerId]?.mediaInfo;
  }

  void setProperty(int playerId, String name, String value) {
    _players[playerId]?.setProperty(name, value);
  }

  void setFrameRate(int playerId, double value) {
    _players[playerId]?.setFrameRate(value);
  }

  void setAudioDecoders(int playerId, List<String> value) {
    _players[playerId]?.audioDecoders = value;
  }

  void setVideoDecoders(int playerId, List<String> value) {
    _players[playerId]?.videoDecoders = value;
  }

  void record(int playerId, {String? to, String? format}) {
    _players[playerId]?.record(to: to, format: format);
  }

  Future<Uint8List?> snapshot(int playerId, {int? width, int? height}) async {
    return _players[playerId]?.snapshot(width: width, height: height);
  }

  void setRange(int playerId, {required int from, int to = -1}) {
    _players[playerId]?.setRange(from: from, to: to);
  }

  void setBufferRange(int playerId,
      {int min = -1, int max = -1, bool drop = false}) {
    _players[playerId]?.setBufferRange(min: min, max: max, drop: drop);
  }

  Future<void> fastSeekTo(int playerId, Duration position) async {
    return _seekToWithFlags(
        playerId, position, mdk.SeekFlag(_seekFlags | mdk.SeekFlag.keyFrame));
  }

  Future<void> step(int playerId, int frames) async {
    final player = _players[playerId];
    if (player == null) return;
    player.seek(
        position: frames,
        flags: const mdk.SeekFlag(mdk.SeekFlag.frame | mdk.SeekFlag.fromNow));
  }

  void setBrightness(int playerId, double value) {
    _players[playerId]?.setVideoEffect(mdk.VideoEffect.brightness, [value]);
  }

  void setContrast(int playerId, double value) {
    _players[playerId]?.setVideoEffect(mdk.VideoEffect.contrast, [value]);
  }

  void setHue(int playerId, double value) {
    _players[playerId]?.setVideoEffect(mdk.VideoEffect.hue, [value]);
  }

  void setSaturation(int playerId, double value) {
    _players[playerId]?.setVideoEffect(mdk.VideoEffect.saturation, [value]);
  }

  void setProgram(int playerId, int programId) {
    _players[playerId]?.setActiveTracks(mdk.MediaType.unknown, [programId]);
  }

// embedded tracks, can be main data source from create(), or external media source via setExternalAudio
  void setAudioTracks(int playerId, List<int> value) {
    _players[playerId]?.activeAudioTracks = value;
  }

  List<int>? getActiveAudioTracks(int playerId) {
    return _players[playerId]?.activeAudioTracks;
  }

  void setVideoTracks(int playerId, List<int> value) {
    _players[playerId]?.activeVideoTracks = value;
  }

  List<int>? getActiveVideoTracks(int playerId) {
    return _players[playerId]?.activeVideoTracks;
  }

  void setSubtitleTracks(int playerId, List<int> value) {
    _players[playerId]?.activeSubtitleTracks = value;
  }

  List<int>? getActiveSubtitleTracks(int playerId) {
    return _players[playerId]?.activeSubtitleTracks;
  }

// external track. can select external tracks via setAudioTracks()
  void setExternalAudio(int playerId, String uri) {
    _players[playerId]?.setMedia(uri, mdk.MediaType.audio);
  }

  void setExternalVideo(int playerId, String uri) {
    _players[playerId]?.setMedia(uri, mdk.MediaType.video);
  }

  void setExternalSubtitle(int playerId, String uri) {
    _players[playerId]?.setMedia(uri, mdk.MediaType.subtitle);
  }

  void onSubtitleText(int playerId,
      void Function(double start, double end, List<String> text)? callback) {
    _players[playerId]?.onSubtitleText(callback);
  }

  Future<void> _seekToWithFlags(
      int playerId, Duration position, mdk.SeekFlag flags) async {
    final player = _players[playerId];
    if (player == null) return;

    if (player.isLive) {
      final bufMax = player.buffered();
      final pos = player.position;
      if (position.inMilliseconds <= pos ||
          position.inMilliseconds > pos + bufMax) {
        _log.fine(
            '_seekToWithFlags: $position out of live stream buffered range [$pos, ${pos + bufMax}]');
        return;
      }
    }
    player.seek(position: position.inMilliseconds, flags: flags);
  }

  String _toUri(DataSource dataSource) {
    switch (dataSource.sourceType) {
      case DataSourceType.asset:
        return PlatformEx.assetUri(dataSource.asset!,
            package: dataSource.package);
      case DataSourceType.network:
        return dataSource.uri!;
      case DataSourceType.file:
        return Uri.decodeComponent(dataSource.uri!);
      case DataSourceType.contentUri:
        return dataSource.uri!;
    }
  }
}
