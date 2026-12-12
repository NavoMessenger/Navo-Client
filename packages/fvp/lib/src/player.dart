// Copyright 2022-2026 Wang Bin. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fvp_platform_interface.dart';
import 'generated_bindings.dart';
import 'global.dart';
import 'media_info.dart';
import 'lib.dart';
import 'extensions.dart';
import 'operation_serial.dart';
import 'options.dart';

const _textureDisposeTimeout = Duration(seconds: 8);
const _nativeDeleteTimeout = Duration(seconds: 8);

/// Fixed-schema cumulative native work. Intended for existing diagnostics;
/// callers must not interpret these counts as energy or temperature.
Map<String, int> frameCopyDiagnostics() {
  final counts = calloc<Int64>(6);
  try {
    Libfvp.getFrameCopyStats(counts);
    Libfvp.getFrameReadbackStats(counts + 4);
    return {
      'observed': counts[0],
      'skipped': counts[1],
      'converted': counts[2],
      'reads': counts[3],
      'posted': counts[4],
      'unchanged': counts[5],
    };
  } finally {
    calloc.free(counts);
  }
}

/// A BGRA frame copied from the decoder with its real output shape.
/// Dimensions may be smaller than requested bounds to preserve aspect ratio.
final class CopiedVideoFrame {
  const CopiedVideoFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sequence,
    this.unchanged = false,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int sequence;

  /// The requested sequence is still current; no pixel data was transferred.
  final bool unchanged;
}

/// MDK destruction is allowed to wait for decoder threads. Run it outside the
/// Flutter UI isolate after every texture owner has acknowledged release.
void _deleteNativePlayer(int pointerToPointerAddress) {
  final pp = Pointer<Pointer<mdkPlayerAPI>>.fromAddress(
    pointerToPointerAddress,
  );
  Libmdk.instance.mdkPlayerAPI_delete(pp);
  calloc.free(pp);
}

/// An engine-scoped, serial deletion worker for native MDK players.
///
/// `Isolate.run` used to create an isolate for *every* disposed player. A
/// transcript containing animated media can therefore turn a normal scroll or
/// a route switch into hundreds of short-lived VM threads while native
/// textures are still draining. Deletion is deliberately serial (MDK teardown
/// can take internal decoder locks). The owner must call [shutdown] before its
/// Flutter engine is destroyed so this isolate cannot retain the isolate group.
class NativePlayerDeleteWorker {
  NativePlayerDeleteWorker._();

  static Future<_NativeDeleteWorkerHandle>? _workerFuture;
  static Future<void>? _shutdownFuture;
  static int _pending = 0;

  static bool get isRunning => _workerFuture != null;
  static int get pendingCount => _pending;

  @visibleForTesting
  static Future<void> startForTesting() async {
    await (_workerFuture ??= _start());
  }

  static Future<void> delete(int pointerToPointerAddress) async {
    final closing = _shutdownFuture;
    if (closing != null) await closing;
    _pending++;
    try {
      final worker = await (_workerFuture ??= _start());
      final reply = ReceivePort();
      try {
        worker.port.send(('delete', pointerToPointerAddress, reply.sendPort));
        final result = await reply.first;
        if (result is String) throw StateError(result);
      } finally {
        reply.close();
      }
    } finally {
      _pending--;
    }
  }

  /// Waits for queued native destructors and terminates the worker isolate.
  ///
  /// Calls are idempotent. A later [delete] lazily creates a fresh worker,
  /// which lets a long-lived engine suspend and resume media safely.
  static Future<void> shutdown() => _shutdownFuture ??= _shutdown();

  static Future<void> _shutdown() async {
    var terminated = false;
    try {
      while (_pending != 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final workerFuture = _workerFuture;
      if (workerFuture == null) {
        terminated = true;
        return;
      }
      final worker = await workerFuture;
      final reply = ReceivePort();
      try {
        worker.port.send(('stop', 0, reply.sendPort));
        await reply.first.timeout(_nativeDeleteTimeout);
        await worker.exited;
        terminated = true;
      } finally {
        reply.close();
      }
    } finally {
      if (terminated) _workerFuture = null;
      _shutdownFuture = null;
    }
  }

  static Future<_NativeDeleteWorkerHandle> _start() async {
    final ready = ReceivePort();
    final exited = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _main,
        ready.sendPort,
        debugName: 'fvp-native-player-delete',
        onExit: exited.sendPort,
      );
      final port = await ready.first;
      if (port is! SendPort) {
        throw StateError('Native player delete worker failed to start');
      }
      return _NativeDeleteWorkerHandle(
        port: port,
        exited: exited.first.whenComplete(exited.close),
      );
    } catch (_) {
      // A failed spawn must not poison subsequent deletion attempts.
      isolate?.kill(priority: Isolate.immediate);
      exited.close();
      _workerFuture = null;
      rethrow;
    } finally {
      ready.close();
    }
  }

  @pragma('vm:entry-point')
  static void _main(SendPort ready) {
    final requests = ReceivePort();
    ready.send(requests.sendPort);
    requests.listen((message) {
      if (message is! (String, int, SendPort)) return;
      final (command, address, reply) = message;
      if (command == 'stop') {
        reply.send(true);
        requests.close();
        return;
      }
      if (command != 'delete') return;
      try {
        _deleteNativePlayer(address);
        reply.send(true);
      } catch (error) {
        reply.send(error.toString());
      }
    });
  }
}

class _NativeDeleteWorkerHandle {
  const _NativeDeleteWorkerHandle({required this.port, required this.exited});

  final SendPort port;
  final Future<dynamic> exited;
}

class Player {
  int get nativeHandle => _player.address;

  /// for builder
  final ValueNotifier<int?> textureId = ValueNotifier<int?>(null);

  Player() {
    _pp.value = _player;
    _receivePort.listen((message) async {
      final type = message[0] as int;
      final rep = calloc<_CallbackReply>();
      switch (type) {
        case 0:
          {
            // event
            final error = message[1] as int;
            final category = message[2] as String;
            final detail = message[3] as String;
            final ev = MediaEvent(error, category, detail);
            if (_eventCb.hasListener) {
              _eventCb.add(ev);
            }
          }
        case 1:
          {
            // state
            final oldValue = message[1] as int;
            final newValue = message[2] as int;
            if (_stateCb.hasListener) {
              _stateCb.add((
                oldValue: PlaybackState.from(oldValue),
                newValue: PlaybackState.from(newValue)
              ));
            }
            Libfvp.replyType(nativeHandle, type, nullptr);
          }
        case 2:
          {
            // media status
            final oldValue = message[1] as int;
            final newValue = message[2] as int;
            bool ret = true;
            if (!MediaStatus(oldValue).test(MediaStatus.loaded) &&
                MediaStatus(newValue).test(MediaStatus.loaded)) {
              // The status message is handled on the Dart isolate after MDK's
              // FrameReader callback returns. Metadata conversion is unsafe
              // from inside that native callback, but is stable here.
              try {
                _loadedMediaInfo = mediaInfo;
                updateLiveStatus(_loadedMediaInfo!);
              } catch (_) {
                _loadedMediaInfo = null;
              }
            }
            if (_statusCb.hasListener) {
              _statusCb.add((
                oldValue: MediaStatus(oldValue),
                newValue: MediaStatus(newValue)
              ));
            }
            rep.ref.mediaStatus.ret = ret;
            Libfvp.replyType(nativeHandle, type, rep.cast());
          }
        case 3:
          {
            // prepared
            final pos = message[1] as int;
            _live = message[2] as bool;
            if (!_prepared.isCompleted) {
              _prepared.complete(pos);
            }
            rep.ref.prepared.ret = true;
            rep.ref.prepared.boost = _prepareBoost;
            /*
            // callback can be late if prepare from pos > 0
            if (_videoSize.isCompleted)
              _videoSize = Completer<ui.Size?>();
            if (!_videoSize.isCompleted) {
              if (pos < 0) {
                _videoSize.complete(null);
              } else {
                _setVideoSize();
              }
            }*/
            if (_prepareCb != null) {
              rep.ref.prepared.ret = await _prepareCb!();
              _prepareCb = null;
            }
            Libfvp.replyType(nativeHandle, type, rep.cast());
          }
        case 6:
          {
            // seek
            final pos = message[1] as int;
            if (!(_seeked?.isCompleted ?? true)) {
              _seeked?.complete(pos);
            }
            _seeked = null;
          }
        case 7:
          {
            final data = message[1] as Uint8List; //null?
            if (message.length >= 5) {
              final frame = data.isEmpty
                  ? null
                  : CopiedVideoFrame(
                      bytes: data,
                      sequence: message[2] as int,
                      width: message[3] as int,
                      height: message[4] as int,
                    );
              if (frame != null) _lastCopiedFrameSequence = frame.sequence;
              if (!(_copiedFrame?.isCompleted ?? true)) {
                _copiedFrame?.complete(frame);
              }
              _copiedFrame = null;
            } else {
              if (!(_snapshot?.isCompleted ?? true)) {
                _snapshot?.complete(data.isEmpty ? null : data);
              }
              _snapshot = null;
            }
          }
        case 8:
          {
            final start = message[1] as double;
            final end = message[2] as double;
            final texts = (message[3] as List).cast<String>();
            _subtitleCb?.call(start, end, texts);
          }
      }
      calloc.free(rep);
    });
    Libfvp.registerPort(nativeHandle, NativeApi.postCObject.cast(),
        _receivePort.sendPort.nativePort);

    onStateChanged.listen((event) {
      _state = event.newValue;
    });
    Libfvp.registerType(nativeHandle, 1, false);
    onMediaStatus.listen((event) {
      final oldValue = event.oldValue;
      final newValue = event.newValue;
      if (!oldValue.test(MediaStatus.loaded) &&
          newValue.test(MediaStatus.loaded)) {
        _setVideoSize(_loadedMediaInfo);
      }
      if (!oldValue.test(MediaStatus.loading) &&
          newValue.test(MediaStatus.loading)) {
        _loadedMediaInfo = null;
        if (_videoSize.isCompleted) {
          // updateTexture() may be awaiting and won't wake up if reset to a new object here
          _videoSize = Completer<ui.Size?>();
        }
      }
      if (oldValue.test(MediaStatus.loading) &&
          newValue.test(MediaStatus.invalid | MediaStatus.stalled)) {
        if (!_videoSize.isCompleted) _videoSize.complete(null);
      }
      if (oldValue.test(MediaStatus.loaded) &&
          !newValue.test(MediaStatus.loaded)) {
// invalid mediaInfo when loaded(small probe size, bad format etc.), then failed to decode
        if (!_videoSize.isCompleted) {
          _videoSize.complete(null);
        }
      }
    });
    Libfvp.registerType(nativeHandle, 2, false);
    onEvent.listen((e) {
      if (_videoSize.isCompleted) {
        return;
      }
      if (e.category == 'decoder.video') {
        _setVideoSize();
      }
    });
    Libfvp.registerType(nativeHandle, 0, false);
  }

  /// Release resources and complete only after the native player and texture
  /// are gone.  Repeated callers share the same disposal operation.
  Future<void> dispose() => _disposeFuture ??= _dispose();

  Future<void> _dispose() async {
    if (_disposed) return;
    _disposed = true;

    if (!_prepared.isCompleted) _prepared.complete(-1);
    if (!_videoSize.isCompleted) _videoSize.complete(null);
    if (!(_snapshot?.isCompleted ?? true)) _snapshot?.complete(null);
    if (!(_copiedFrame?.isCompleted ?? true)) _copiedFrame?.complete(null);
    if (!(_seeked?.isCompleted ?? true)) _seeked?.complete(-1);
    _prepareCb = null;
    _subtitleCb = null;

    if (_pp == nullptr) {
      _disposeTextureNotifier();
      return;
    }

    final handle = nativeHandle;
    try {
      // Stop decode callbacks before waiting for the Flutter texture registry.
      state = PlaybackState.stopped;
    } catch (_) {}

    // No Dart callback is needed for texture detachment. Closing this bridge
    // before a potentially slow platform release prevents late native events
    // from retaining the disposed controller.
    _closeCallbackBridge(handle);

    final textureBarrier = updateTexture(width: -1);
    try {
      // This timeout is a diagnostic/quarantine boundary, not cancellation.
      // If CreateRT/ReleaseRT is still running, the native handle remains
      // alive and strongly owned until the real platform future completes.
      await textureBarrier.timeout(_textureDisposeTimeout);
    } catch (_) {
      _quarantineUntilTextureRelease(handle, textureBarrier);
      _disposeTextureNotifier();
      return;
    }

    await _deleteAfterTextureRelease(handle);
  }

  void _closeCallbackBridge(int handle) {
    if (_callbackBridgeClosed) return;
    _callbackBridgeClosed = true;
    try {
      Libfvp.unregisterType(handle, 0);
      Libfvp.unregisterType(handle, 1);
      Libfvp.unregisterType(handle, 2);
      Libfvp.unregisterType(handle, 3);
      Libfvp.unregisterType(handle, 8);
      Libfvp.unregisterPort(handle);
    } catch (_) {}
    unawaited(_eventCb.close());
    unawaited(_stateCb.close());
    unawaited(_statusCb.close());
    _receivePort.close();
  }

  void _quarantineUntilTextureRelease(
    int handle,
    Future<int> textureBarrier,
  ) {
    _quarantinedPlayers[handle] = this;
    unawaited(
      textureBarrier
          .then((_) => _deleteAfterTextureRelease(handle))
          .catchError((_) {
        // A failed ReleaseRT has no ownership acknowledgement. Keeping the
        // handle quarantined is safer than freeing memory a native texture may
        // still access.
      }),
    );
  }

  Future<void> _deleteAfterTextureRelease(int handle) async {
    if (_pp == nullptr) {
      _removeFromQuarantine(handle);
      _disposeTextureNotifier();
      return;
    }
    final pointerToPointerAddress = _pp.address;
    final operation = _nativeDeleteFuture ??=
        NativePlayerDeleteWorker.delete(pointerToPointerAddress);
    try {
      await operation.timeout(_nativeDeleteTimeout);
      _pp = nullptr;
      _removeFromQuarantine(handle);
      _disposeTextureNotifier();
    } on TimeoutException {
      _quarantinedPlayers[handle] = this;
      // Future.timeout does not cancel the worker. Keep this Player alive and
      // mark it released only when the real delete returns.
      unawaited(
        operation.then((_) {
          _pp = nullptr;
          _removeFromQuarantine(handle);
          _disposeTextureNotifier();
        }).catchError((_) {
          // Preserve quarantine on a worker/load failure.
        }),
      );
      _disposeTextureNotifier();
    } catch (_) {
      _quarantinedPlayers[handle] = this;
      _disposeTextureNotifier();
    }
  }

  void _removeFromQuarantine(int handle) {
    if (identical(_quarantinedPlayers[handle], this)) {
      _quarantinedPlayers.remove(handle);
    }
  }

  void _disposeTextureNotifier() {
    if (_textureNotifierDisposed) return;
    _textureNotifierDisposed = true;
    textureId.dispose();
  }

  /// Release current texture then create a new one for current [media], and update [textureId].
  ///
  /// Texture will be created when media is loaded and mediaInfo.video is not empty.
  /// If both [width] and [height] are null, texture size is video frame size, otherwise is requested size.
  Future<int> updateTexture({
    int? width,
    int? height,
    bool? tunnel,
    bool? fit,
  }) {
    return _textureOperations.run(
      () => _updateTextureOnce(
        width: width,
        height: height,
        tunnel: tunnel,
        fit: fit,
      ),
    );
  }

  Future<int> _updateTextureOnce({
    int? width,
    int? height,
    bool? tunnel,
    bool? fit,
  }) async {
    if (_disposed && ((width ?? 0) > 0 || (height ?? 0) > 0)) return -1;
    final operation = ++_textureGeneration;
    if ((textureId.value ?? -1) >= 0) {
      final oldTexture = textureId.value!;
      textureId.value = null;
      await FvpPlatform.instance.releaseTexture(nativeHandle, oldTexture);
    }
    if ((width ?? 1) <= 0 || (height ?? 1) <= 0) return -1;
    final size = await _videoSize.future;
    if (size == null || operation != _textureGeneration) return -1;
    final sourceWidth = size.width.toInt();
    final sourceHeight = size.height.toInt();
    if (sourceWidth <= 0 || sourceHeight <= 0) return -1;
    final target = fit == false && width != null && height != null
        ? (width: width, height: height)
        : fvpFitTextureSize(
            width: sourceWidth,
            height: sourceHeight,
            maxWidth: width,
            maxHeight: height,
          );
    final created = await FvpPlatform.instance.createTexture(
      nativeHandle,
      target.width,
      target.height,
      tunnel ?? false,
    );
    return _acceptTexture(operation, created);
  }

  Future<int> _acceptTexture(int operation, int created) async {
    if (created < 0) return -1;
    if (operation != _textureGeneration || _disposed) {
      try {
        await FvpPlatform.instance.releaseTexture(nativeHandle, created);
      } catch (_) {}
      return -1;
    }
    textureId.value = created;
    return created;
  }

  Future<ui.Size?> get textureSize => _videoSize.future;

  /// Mute the audio or not
  set mute(bool value) {
    _mute = value;
    _player.ref.setMute.asFunction<void Function(Pointer<mdkPlayer>, bool)>(
        isLeaf: true)(_player.ref.object, value);
  }

  /// Mute value.
  bool get mute => _mute;

  /// Set audio volume value. 1.0 is source value
  set volume(double value) {
    _volume = value;
    _player.ref.setVolume
            .asFunction<void Function(Pointer<mdkPlayer>, double)>()(
        _player.ref.object, value);
  }

  /// Audio volume value
  double get volume => _volume;

  /// Set the audio renderer. Can be 'AudioTrack', 'OpenSL' on android.
  set audioBackends(List<String> value) {
    final u8p = value.toCZ();
    _player.ref.setAudioBackends.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Pointer<Char>>)>()(
        _player.ref.object, u8p.cast());
    u8p.free();
  }

  /// Set media, can be url, file path, assets://path etc.
  set media(String value) {
    if (_media != value) {
      if (!_videoSize.isCompleted) {
        _videoSize.complete(null);
      }
      _videoSize = Completer<ui.Size?>();
    }
    _media = value;
    final cs = value.toNativeUtf8();
    _player.ref.setMedia
            .asFunction<void Function(Pointer<mdkPlayer>, Pointer<Char>)>()(
        _player.ref.object, cs.cast());
    malloc.free(cs);
  }

  /// Current media.
  String get media => _media;

  /// Set audio decoder priority. Usually not required.
  set audioDecoders(List<String> value) => setDecoders(MediaType.audio, value);

  List<String> get audioDecoders => _adec;

  /// Set video decoder priority. Default is 'auto' decoder, which is usually 'FFmpeg'.
  /// Detail: https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setdecodersmediatype-type-const-stdvectorstdstring-names
  set videoDecoders(List<String> value) => setDecoders(MediaType.video, value);

  /// Decoder list set by user
  List<String> get videoDecoders => _vdec;

  /// Set active audio tracks. Other tracks will be disabled.
  /// The tracks can be from [media], or an external audio source set by [setMedia] with [MediaType.audio].
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setactivetracksmediatype-type-const-stdsetint-tracks
  set activeAudioTracks(List<int> value) =>
      setActiveTracks(MediaType.audio, value);

  /// Active audio tracks set by user
  List<int> get activeAudioTracks => _activeAT;

  /// Set active video tracks. Other tracks will be disabled.
  /// The tracks can be from [media], or an external video source set by [setMedia] with [MediaType.video].
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setactivetracksmediatype-type-const-stdsetint-tracks
  set activeVideoTracks(List<int> value) =>
      setActiveTracks(MediaType.video, value);

  /// Active video tracks set by user
  List<int> get activeVideoTracks => _activeVT;

  /// Set active subtitle tracks. Other tracks will be disabled.
  /// The tracks can be from [media], or an external video source set by [setMedia] with [MediaType.subtitle].
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setactivetracksmediatype-type-const-stdsetint-tracks
  set activeSubtitleTracks(List<int> value) =>
      setActiveTracks(MediaType.subtitle, value);

  /// Active subtitle tracks set by user
  List<int> get activeSubtitleTracks => _activeST;

  /// Set playback state to start, pause and stop the media.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setstateplaybackstate-value
  set state(PlaybackState value) {
    _state = value;
    _player.ref.setState.asFunction<void Function(Pointer<mdkPlayer>, int)>()(
        _player.ref.object, value.rawValue);
  }

  /// Current playback state.
  PlaybackState get state => _state;

  /// Current [MediaStatus] value
  MediaStatus get mediaStatus => MediaStatus(_player.ref.mediaStatus
      .asFunction<int Function(Pointer<mdkPlayer>)>()(_player.ref.object));

  /// Set loop count. -1 is infinite loop. 0 is no loop.
  set loop(int value) {
    _loop = value;
    _player.ref.setLoop.asFunction<void Function(Pointer<mdkPlayer>, int)>()(
        _player.ref.object, value);
  }

  /// Loop count set by user.
  int get loop => _loop;

  /// Preload the next media set by [setNext] immediately or when current playback is finished.
  set preloadImmediately(bool value) {
    _preloadImmediately = value;
    _player.ref.setPreloadImmediately
            .asFunction<void Function(Pointer<mdkPlayer>, bool)>()(
        _player.ref.object, value);
  }

  bool get preloadImmediately => _preloadImmediately;

  /// Get current playback position in milliseconds relative to media's first timestamp.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#int64_t-position-const
  int get position => _player.ref.position
      .asFunction<int Function(Pointer<mdkPlayer>)>()(_player.ref.object);

  /// Playback speed. 1.0 is original speed.
  set playbackRate(double value) {
    _playbackRate = value;
    _player.ref.setPlaybackRate
            .asFunction<void Function(Pointer<mdkPlayer>, double)>()(
        _player.ref.object, value);
  }

  /// Playback speed set by user.
  double get playbackRate => _playbackRate;

  /// It's a live stream or not.
  bool get isLive => _live;

  /// Metadata copied after the most recent [MediaStatus.loaded] transition.
  MediaInfo? get loadedMediaInfo => _loadedMediaInfo;

  /// Refresh live/VOD classification from a metadata snapshot obtained after
  /// [MediaStatus.loaded]. Prepare callbacks must not call [mediaInfo]
  /// re-entrantly on MDK's FrameReader thread.
  void updateLiveStatus(MediaInfo info) {
    _live = info.duration <= 0;
  }

  /// Media information.
  MediaInfo get mediaInfo {
    _mediaInfoC = _player.ref.mediaInfo
            .asFunction<Pointer<mdkMediaInfo> Function(Pointer<mdkPlayer>)>()(
        _player.ref.object);
    return MediaInfo.from(_mediaInfoC);
  }

  /// Load the [media] from [position] in milliseconds and decode the first frame, then [state] will be [PlaybackState.paused].
  /// If error occurs, will be [PlaybackState.stopped].
  /// Return the result position, or a negative value if failed.
  /// [boost] configures the initial load at position zero. Nonzero positions
  /// complete through MDK's seek path and retain its native boost behavior;
  /// that callback's boost pointer is not safe to access in MDK 0.38.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-prepareint64_t-startposition--0-functionboolint64_t-position-bool-boost-cb--nullptr-seekflag-flags--seekflagfromstart
  ///
  /// Return
  /// 0: if mediaInfo.streams == 0, invalid media. otherwise success
  /// -1: preparation/seek failed (not a ready-frame signal)
  /// -4: requested position out of range
  /// -10: internal error
  Future<int> prepare(
      {int position = 0,
      SeekFlag flags = const SeekFlag(SeekFlag.defaultFlags),
      Future<bool> Function()? callback,
      bool reply = false,
      bool boost = true}) async {
    _prepared = Completer<int>();
    _prepareBoost = boost;
    Libfvp.registerType(nativeHandle, 3, reply);
    _prepareCb = callback;
    if (!Libfvp.prepare(nativeHandle, position, flags.rawValue, boost,
        NativeApi.postCObject.cast(), _receivePort.sendPort.nativePort)) {
      _prepared.complete(-10);
    }
    return _prepared.future;
  }

  /// Set decoder priority.
  /// Detail: https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setdecodersmediatype-type-const-stdvectorstdstring-names
  void setDecoders(MediaType type, List<String> value) {
    switch (type) {
      case MediaType.audio:
        _adec = value;
      case MediaType.video:
        _vdec = value;
      default:
    }

    final u8p = value.toCZ();
    _player.ref.setDecoders.asFunction<
            void Function(Pointer<mdkPlayer>, int, Pointer<Pointer<Char>>)>()(
        _player.ref.object, type.rawValue, u8p.cast());
    u8p.free();
  }

  /// Set active tracks of [type]. Other tracks of [type] will be disabled.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setactivetracksmediatype-type-const-stdsetint-tracks
  void setActiveTracks(MediaType type, List<int> value) {
    switch (type) {
      case MediaType.audio:
        _activeAT = value;
      case MediaType.video:
        _activeVT = value;
      case MediaType.subtitle:
        _activeST = value;
      default:
    }
    final ca = calloc<Int>(value.length);
    for (int i = 0; i < value.length; ++i) {
      ca[i] = value[i];
    }
    _player.ref.setActiveTracks.asFunction<
            void Function(Pointer<mdkPlayer>, int, Pointer<Int>, int)>()(
        _player.ref.object, type.rawValue, ca.cast(), value.length);
    calloc.free(ca);
  }

  /// Set media of [type]. Can be used to load external audio track and subtitle file.
  /// An external media can contains other [MediaType] tracks although they will not be used.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setmediaconst-char-url-mediatype-type
  void setMedia(String uri, MediaType type) {
    final cs = uri.toNativeUtf8();
    _player.ref.setMediaForType.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Char>, int)>()(
        _player.ref.object, cs.cast(), type.rawValue);
    malloc.free(cs);
  }

  void setAsset(String asset, {String? package, MediaType? type}) {
    final uri = PlatformEx.assetUri(asset, package: package);
    if (type == null) {
      media = uri;
    } else {
      setMedia(uri, type);
    }
  }

  /// Set the next media to play when current media playback is finished.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setnextmediaconst-char-url-int64_t-startposition--0-seekflag-flags--seekflagfromstart
  void setNext(String uri,
      {int from = 0,
      SeekFlag seekFlag = const SeekFlag(SeekFlag.defaultFlags)}) {
    final cs = uri.toNativeUtf8();
    _player.ref.setNextMedia.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Char>, int, int)>()(
        _player.ref.object, cs.cast(), from, seekFlag.rawValue);
    malloc.free(cs);
  }

  /// Wait for [state] in current thread
  bool waitFor(PlaybackState state, {int timeout = -1}) => _player.ref.waitFor
          .asFunction<bool Function(Pointer<mdkPlayer>, int, int)>()(
      _player.ref.object, state.rawValue, timeout);

  /// Seek to [position] in milliseconds
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#bool-seekint64_t-pos-seekflag-flags-stdfunctionvoidint64_t-ret-cb--nullptr
  Future<int> seek(
      {required int position,
      SeekFlag flags = const SeekFlag(SeekFlag.defaultFlags)}) async {
    if (!(_seeked?.isCompleted ?? true)) {
      _seeked?.complete(-2);
    }
    _seeked = Completer<int>();
    if (!Libfvp.seek(nativeHandle, position, flags.rawValue,
        NativeApi.postCObject.cast(), _receivePort.sendPort.nativePort)) {
      _seeked!.complete(-10);
    }
    return _seeked!.future;
  }

  List<DurationRange> bufferedTimeRanges() {
    const int n = 16;
    final cbytes = calloc<Int64>(2 * n);
    final count = _player.ref.bufferedTimeRanges.asFunction<
            int Function(Pointer<mdkPlayer>, Pointer<Int64>, int)>()(
        _player.ref.object, cbytes, n);
    var ret = <DurationRange>[];
    for (int i = 0; i < min(count, n); ++i) {
      ret.add(DurationRange(Duration(milliseconds: cbytes[2 * i].toInt()),
          Duration(milliseconds: cbytes[2 * i + 1].toInt())));
    }
    calloc.free(cbytes);
    return ret;
  }

  /// Return buffered duration in milliseconds.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#int64_t-bufferedint64_t-bytes--nullptr-const
  int buffered() {
    //var cbytes = calloc<Int64>();
    final ret = _player.ref.buffered
            .asFunction<int Function(Pointer<mdkPlayer>, Pointer<Int64>)>()(
        _player.ref.object, nullptr);
    //cbytes.value
    //calloc.free(cbytes);
    return ret;
  }

  /// Set duration range(milliseconds) of buffered data.
  ///
  /// [min] default 1000. wait for buffered duration >= [min]
  ///   If [min] < 0, then [min], [max] and [drop] will be reset to the default value
  /// [max] default 4000. max buffered duration.
  ///   If [max] < 0, then [max] and drop will be reset to the default value
  ///   If [max] == 0, same as INT64_MAX
  /// [drop] = true: drop old non-key frame packets to reduce buffered duration until < [max].
  /// [drop] = false: wait for buffered duration < max before pushing packets
  ///
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setbufferrangeint64_t-minms-int64_t-maxms-bool-drop--false
  void setBufferRange({int min = -1, int max = -1, bool drop = false}) =>
      _player.ref.setBufferRange
              .asFunction<void Function(Pointer<mdkPlayer>, int, int, bool)>()(
          _player.ref.object, min, max, drop);

  /// Start to record if [to] is not null. Stop recording if [to] is null.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-recordconst-char-url--nullptr-const-char-format--nullptr
  void record({String? to, String? format}) {
    final cto = to?.toNativeUtf8();
    final cfmt = format?.toNativeUtf8();
    _player.ref.record.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Char>, Pointer<Char>)>()(
        _player.ref.object, cto?.cast() ?? nullptr, cfmt?.cast() ?? nullptr);
    if (cto != null) {
      malloc.free(cto);
    }
    if (cfmt != null) {
      malloc.free(cfmt);
    }
  }

  /// Set position range in milliseconds. Can be used by A-B loop.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setrangeint64_t-a-int64_t-b--int64_max
  void setRange({required int from, int to = -1}) => _player.ref.setRange
          .asFunction<void Function(Pointer<mdkPlayer>, int, int)>()(
      _player.ref.object, from, to);

  /// Limit presentation/decode cadence without changing playback time.
  void setFrameRate(double value) => _player.ref.setFrameRate
          .asFunction<void Function(Pointer<mdkPlayer>, double)>()(
        _player.ref.object,
        value,
      );

  /// Set additional properties.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setpropertyconst-stdstring-key-const-stdstring-value
  void setProperty(String name, String value) {
    final ck = name.toNativeUtf8();
    final cv = value.toNativeUtf8();
    _player.ref.setProperty.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Char>, Pointer<Char>)>()(
        _player.ref.object, ck.cast(), cv.cast());
    malloc.free(ck);
    malloc.free(cv);
  }

  /// Get property value for [name]
  String? getProperty(String name) {
    final ck = name.toNativeUtf8();
    final cv = _player.ref.getProperty.asFunction<
            Pointer<Char> Function(Pointer<mdkPlayer>, Pointer<Char>)>()(
        _player.ref.object, ck.cast());
    malloc.free(ck);
    if (cv.address == 0) {
      return null;
    }
    return cv.cast<Utf8>().toDartString();
  }

  // video renderer apis

  /// Set video renderer size or destroy renderer.
  /// Usually NOT used in dart.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setvideosurfacesizeint-width-int-height-void-vo_opaque--nullptr
  void setVideoSurfaceSize(int width, int height) =>
      _player.ref.setVideoSurfaceSize.asFunction<
              void Function(Pointer<mdkPlayer>, int, int, Pointer<Void>)>()(
          _player.ref.object, width, height, _getVid());

  void setVideoViewport(double x, double y, double width, double height) =>
      _player.ref.setVideoViewport.asFunction<
              void Function(Pointer<mdkPlayer>, double, double, double, double,
                  Pointer<Void>)>()(
          _player.ref.object, x, y, width, height, _getVid());

  /// Set video content aspect ratio. No effect if texture width/height == original video frame width/height.
  /// [value] can be [ignoreAspectRatio], [keepAspectRatio], [keepAspectRatioCrop] and other desired ratio = width/height
  ///
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setaspectratiofloat-value-void-vo_opaque--nullptr
  void setAspectRatio(double value) => _player.ref.setAspectRatio.asFunction<
          void Function(Pointer<mdkPlayer>, double, Pointer<Void>)>()(
      _player.ref.object, value, _getVid());

  /// Set region-of-interest mapping for video display
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setpointmapconst-float-videoroi-const-float-viewroi--nullptr-int-count--2-void-vo_opaque--nullptr
  void setPointMap(
      {List<double>? videoRoi, List<double>? viewRoi, int count = 2}) {
    final cv = (videoRoi != null)
        ? () {
            final p = calloc<Float>(count * 2);
            for (int i = 0; i < videoRoi.length; ++i) {
              p[i] = videoRoi[i];
            }
            return p;
          }()
        : nullptr;
    final cw = (viewRoi != null)
        ? () {
            final p = calloc<Float>(count * 2);
            for (int i = 0; i < viewRoi.length; ++i) {
              p[i] = viewRoi[i];
            }
            return p;
          }()
        : nullptr;
    _player.ref.setPointMap.asFunction<
            void Function(Pointer<mdkPlayer>, Pointer<Float>, Pointer<Float>,
                int, Pointer<Void>)>()(
        _player.ref.object, cv.cast(), cw.cast(), count, _getVid());
    if (cv != nullptr) {
      calloc.free(cv);
    }
    if (cw != nullptr) {
      calloc.free(cw);
    }
  }

  /// Map a point between viewport coordinates and video frame coordinates.
  /// Returns the mapped coordinates as a record `({double x, double y})`.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-mappointmapdirection-dir-float-x-float-y-float-z--nullptr-void-vo_opaque--nullptr
  ({double x, double y}) mapPoint(
    MapDirection direction, {
    required double x,
    required double y,
  }) {
    final cx = calloc<Float>();
    final cy = calloc<Float>();
    final cz = calloc<Float>();
    cx.value = x;
    cy.value = y;
    _player.ref.mapPoint.asFunction<
            void Function(Pointer<mdkPlayer>, int, Pointer<Float>,
                Pointer<Float>, Pointer<Float>, Pointer<Void>)>()(
        _player.ref.object, direction.rawValue, cx, cy, cz, _getVid());
    final result = (x: cx.value, y: cy.value);
    calloc.free(cx);
    calloc.free(cy);
    calloc.free(cz);
    return result;
  }

  /// rotate video content around the center. [degree] can be 0, 90, 180, 270 in counterclockwise.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-rotateint-degree-void-vo_opaque--nullptr
  void rotate(int degree) => _player.ref.rotate
          .asFunction<void Function(Pointer<mdkPlayer>, int, Pointer<Void>)>()(
      _player.ref.object, degree, _getVid());

  /// scale video content. 1.0 is no scale.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-scalefloat-x-float-y-void-vo_opaque--nullptr
  void scale(double x, double y) => _player.ref.scale.asFunction<
          void Function(Pointer<mdkPlayer>, double, double, Pointer<Void>)>()(
      _player.ref.object, x, y, _getVid());

  /// Set background color.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#void-setbackgroundcolorfloat-r-float-g-float-b-float-a-void-vo_opaque--nullptr
  void setBackgroundColor(double r, double g, double b, double a) =>
      _player.ref.setBackgroundColor.asFunction<
          void Function(Pointer<mdkPlayer>, double, double, double, double,
              Pointer<Void>)>()(_player.ref.object, r, g, b, a, _getVid());

  /// Set a built-in video effect.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#player-setvideoeffect-effect-const-float-values-void-vo_opaque--nullptr
  void setVideoEffect(VideoEffect effect, List<double> value) {
    final cv = calloc<Float>(value.length);
    for (int i = 0; i < value.length; ++i) {
      cv[i] = value[i];
    }
    _player.ref.setVideoEffect.asFunction<
            void Function(
                Pointer<mdkPlayer>, int, Pointer<Float>, Pointer<Void>)>()(
        _player.ref.object, effect.rawValue, cv.cast(), _getVid());
    calloc.free(cv);
  }

  /// Set target color space.
  /// Usually NOT used by dart because flutter only supports SDR output.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#player-setcolorspace-value-void-vo_opaque--nullptr
  void setColorSpace(ColorSpace value) => _player.ref.setColorSpace
          .asFunction<void Function(Pointer<mdkPlayer>, int, Pointer<Void>)>()(
      _player.ref.object, value.rawValue, _getVid());

  /// Draw the current video frame and return frame timestamp in seconds.
  /// Usually NOT used in dart.
  double renderVideo() => _player.ref.renderVideo
          .asFunction<double Function(Pointer<mdkPlayer>, Pointer<Void>)>()(
      _player.ref.object, _getVid());

  /// Take a snapshot for current rendered frame.
  ///
  /// [width] snapshot width. if not set, result is `mediaInfo.video[current_track].codec.width`
  /// [height] snapshot height. if not set, result is `mediaInfo.video[current_track].codec.height`
  /// Return rgba data of image size [width]x[height], stride is `width*4`
  Future<Uint8List?> snapshot({int? width, int? height}) {
    if (!(_snapshot?.isCompleted ?? true)) {
      _snapshot?.complete(null);
    }
    _snapshot = Completer<Uint8List?>();
    if (!Libfvp.snapshot(
        nativeHandle,
        textureId.value ?? -1,
        width ?? 0,
        height ?? 0,
        NativeApi.postCObject.cast(),
        _receivePort.sendPort.nativePort)) {
      _snapshot!.complete(null);
    }
    return _snapshot!.future;
  }

  /// Copies the most recently decoded frame without requiring a renderer or
  /// Flutter texture. Intended for the fixed animation decoder pool.
  Future<CopiedVideoFrame?> copyCurrentFrame({
    required int width,
    required int height,
    int afterSequence = 0,
  }) {
    if (!(_copiedFrame?.isCompleted ?? true)) {
      _copiedFrame?.complete(null);
    }
    _copiedFrame = Completer<CopiedVideoFrame?>();
    final result = Libfvp.copyCurrentFrameSince(
      nativeHandle,
      width,
      height,
      afterSequence,
      NativeApi.postCObject.cast(),
      _receivePort.sendPort.nativePort,
    );
    if (result == 2) {
      _copiedFrame!.complete(CopiedVideoFrame(
        bytes: Uint8List(0),
        width: 0,
        height: 0,
        sequence: afterSequence,
        unchanged: true,
      ));
    } else if (result != 1) {
      _copiedFrame!.complete(null);
    }
    return _copiedFrame!.future;
  }

  /// Monotonic sequence of the most recent frame copied from the native
  /// decoder callback. A changing value proves that decoding is advancing
  /// without relying on a renderer-driven snapshot callback.
  int get lastCopiedFrameSequence => _lastCopiedFrameSequence;

  void clearCurrentFrame() => Libfvp.clearCurrentFrame(nativeHandle);

  /// Bounds conversion before native BGRA allocation, rather than only the
  /// final Dart readback. Zero preserves the legacy source-size behavior.
  void setFrameCopyBounds(int width, int height) =>
      Libfvp.setFrameCopyBounds(nativeHandle, width, height);

  int get frameCopyAllocatedBytes =>
      Libfvp.frameCopyAllocatedBytes(nativeHandle);

  /// Texture playback needs no extra CPU BGRA buffer. Disable before preparing
  /// texture-only media; direct readback players retain the legacy default.
  void setFrameCopyEnabled(bool enabled) =>
      Libfvp.setFrameCopyEnabled(nativeHandle, enabled);

  /// Preserve native pixels when requested bounds are larger. The legacy
  /// default remains enabled; reducing oversized frames is unchanged.
  void setFrameCopyUpscalingEnabled(bool enabled) =>
      Libfvp.setFrameCopyUpscalingEnabled(nativeHandle, enabled);
  // callbacks

  /// Get a [MediaEvent] stream.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#player-oneventstdfunctionboolconst-mediaevent-cb-callbacktoken-token--nullptr
  Stream<MediaEvent> get onEvent => _eventCb.stream;

  /// Get a [PlaybackState] change stream.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#player-onstatechangedstdfunctionvoidstate-cb
  Stream<({PlaybackState oldValue, PlaybackState newValue})>
      get onStateChanged => _stateCb.stream;

  /// Get a [MediaStatus] change stream.
  /// https://github.com/wang-bin/mdk-sdk/wiki/Player-APIs#player-onmediastatusstdfunctionboolmediastatus-oldvalue-mediastatus-newvalue-cb-callbacktoken-token--nullptr
// reply: true to let native code wait for dart callback result, may result in dead lock because when native waiting main isolate reply, main isolate may execute another task(e.g. frequent seekTo) which also acquire the same lock in native
  Stream<({MediaStatus oldValue, MediaStatus newValue})> get onMediaStatus =>
      _statusCb.stream;

  void onSubtitleText(
      void Function(double start, double end, List<String> text)? callback) {
    _subtitleCb = callback;
    if (callback == null) {
      Libfvp.unregisterType(nativeHandle, 8);
    } else {
      Libfvp.registerType(nativeHandle, 8, false);
    }
  }

  void _setVideoSize([MediaInfo? loadedInfo]) {
    if (_videoSize.isCompleted) {
      // loading=>loaded, then frame decoded
      return;
    }
    final info = loadedInfo ?? mediaInfo;
    var v = info.video?[0];
    // we don't support dynamic texture size change, so use the max video codec width
    if (v != null) {
      for (final i in info.video!) {
        if (i.codec.width > v!.codec.width) {
          v = i;
        }
      }
    }
    // if no video stream, create a dummy texture of size 16x16
    double w = 16;
    double h = 16;
    final vc = v?.codec;
    if (vc != null) {
      if (vc.width <= 0 || vc.height <= 0) {
        // failed to parse video size, e.g. small probesize
        return;
      }
      w = vc.width.toDouble();
      h = (vc.height.toDouble() / vc.par).roundToDouble();
      if (v!.rotation % 180 == 90) {
        (w, h) = (h, w);
      }
    }
    final size = ui.Size(w, h);
    _videoSize.complete(size);
  }

  Pointer<Void> _getVid() {
    // currently only android vo_opaque is not null, and may change
    if (Platform.isAndroid) {
      return Libfvp.getVid(textureId.value ?? -1);
    }
    return Pointer.fromAddress(0);
  }

  final _player = Libmdk.instance.mdkPlayerAPI_new();
  var _pp = calloc<Pointer<mdkPlayerAPI>>();

  bool _disposed = false;
  bool _textureNotifierDisposed = false;
  bool _callbackBridgeClosed = false;
  int _textureGeneration = 0;
  final AsyncOperationSerial _textureOperations = AsyncOperationSerial();
  Future<void>? _disposeFuture;
  Future<void>? _nativeDeleteFuture;
  bool _live = false;
  var _videoSize = Completer<ui.Size?>();
  var _prepared = Completer<int>();
  bool _prepareBoost = true;
  Completer<Uint8List?>? _snapshot;
  Completer<CopiedVideoFrame?>? _copiedFrame;
  int _lastCopiedFrameSequence = 0;
  Completer<int>? _seeked;
  final _receivePort = ReceivePort();

  final _eventCb = StreamController<MediaEvent>.broadcast();
  final _stateCb = StreamController<
      ({PlaybackState oldValue, PlaybackState newValue})>.broadcast();
  final _statusCb = StreamController<
      ({MediaStatus oldValue, MediaStatus newValue})>.broadcast();
  Function(double start, double end, List<String> text)? _subtitleCb;
  Future<bool> Function()? _prepareCb;

  bool _mute = false;
  double _volume = 1.0;
  String _media = "";
  List<String> _adec = ["auto"];
  List<String> _vdec = ["auto"];
  List<int> _activeAT = [0];
  List<int> _activeVT = [0];
  List<int> _activeST = [0];
  PlaybackState _state = PlaybackState.stopped;
  int _loop = 0;
  bool _preloadImmediately = true;
  double _playbackRate = 1.0;
  Pointer<mdkMediaInfo> _mediaInfoC =
      nullptr; // MediaInfo has views on mdkMediaInfo
  MediaInfo? _loadedMediaInfo;

  /// Handles whose platform texture or decoder teardown exceeded the bounded
  /// wait. Strong ownership is intentional: freeing them would be a UAF.
  static final Map<int, Player> _quarantinedPlayers = <int, Player>{};

  static int get quarantinedPlayerCount => _quarantinedPlayers.length;
}

final class _CallbackReply extends Union {
  external _UnnamedStruct5 mediaStatus;
  external _UnnamedStruct6 sync1;
  external _UnnamedStruct7 prepared;
}

final class _UnnamedStruct5 extends Struct {
  @Bool()
  external bool ret;
}

final class _UnnamedStruct6 extends Struct {
  @Double()
  external double ret;
}

final class _UnnamedStruct7 extends Struct {
  @Bool()
  external bool ret;
  @Bool()
  external bool boost;
}
