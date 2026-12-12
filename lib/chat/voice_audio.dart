//
//  voice_audio.dart
//
//  Voice-note playback for the bubble's play/pause + draggable scrubber.
//  Telegram voice notes are Opus-in-OGG. Mobile uses flutter_sound (libopus);
//  macOS/Windows use video_player + fvp (MDK/FFmpeg), because flutter_sound's
//  desktop plugin is a broken stub.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:logger/logger.dart' show Level;
import 'package:video_player/video_player.dart';

import '../media/media_session_coordinator.dart';
import '../call/call_session_coordinator.dart';

import '../tdlib/td_image_loader.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_models.dart';
import '../settings/download_manager_controller.dart';

bool get _useDesktopVoiceBackend =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows);

AudioSessionConfiguration voicePlaybackAudioSessionConfiguration(Codec codec) =>
    codec == Codec.opusOGG
    ? const AudioSessionConfiguration.speech()
    : const AudioSessionConfiguration.music();

class VoicePlayer extends ChangeNotifier {
  VoicePlayer() {
    CallSessionCoordinator.shared.registerInterruption(this, pauseForCall);
  }
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void>? _openingPlayback;
  Future<void> pauseForCall() async {
    await _openingPlayback?.timeout(const Duration(seconds: 10));
    final video = _videoPlayer;
    if (video != null && video.value.isInitialized) await video.pause();
    final sound = _soundPlayer;
    if (sound != null && sound.isPlaying) await sound.pausePlayer();
    isPlaying = false;
    if (!_disposed) notifyListeners();
  }

  FlutterSoundPlayer? _soundPlayer;
  VideoPlayerController? _videoPlayer;
  bool isPlaying = false;
  bool isLoading = false;
  Duration position = Duration.zero;
  Duration total = Duration.zero;
  void Function(int fileId)? onFinished;

  DownloadKey? _key;
  String? _path;
  bool _opened = false;
  bool _disposed = false;
  StreamSubscription<PlaybackDisposition>? _progress;
  VoidCallback? _videoListener;
  Codec _codec = Codec.opusOGG;

  FlutterSoundPlayer get _sound =>
      _soundPlayer ??= FlutterSoundPlayer(logLevel: Level.warning);

  Future<void> _activatePlaybackAudioSession() async {
    if (CallSessionCoordinator.shared.occupied) return;
    final session = await AudioSession.instance;
    if (CallSessionCoordinator.shared.occupied) return;
    // Reapply playback routing for every play/resume. Recording and VoIP can
    // leave iOS in playAndRecord/voiceChat and Android in communication mode;
    // the playback category + media usage returns voice notes to loudspeaker.
    await session.configure(voicePlaybackAudioSessionConfiguration(_codec));
    if (CallSessionCoordinator.shared.occupied) return;
    await session.setActive(true);
  }

  /// True when this player is the one bound to [file] (playing or paused).
  bool isActive(TdFileRef? file, {required int accountSlot}) =>
      file != null && _key == DownloadKey(accountSlot, file.id);

  Future<void> _ensureOpen() async {
    if (_opened) return;
    if (_useDesktopVoiceBackend) {
      _opened = true;
      return;
    }
    final player = _sound;
    await player.openPlayer();
    await player.setSubscriptionDuration(const Duration(milliseconds: 60));
    _opened = true;
  }

  Future<void> toggleVoice(
    TdFileRef? file, {
    required int accountSlot,
    int? chatId,
    int? messageId,
  }) => _toggleAndReport(file, Codec.opusOGG, accountSlot, chatId, messageId);

  Future<void> toggleAudio(
    TdFileRef? file, {
    required int accountSlot,
    int? chatId,
    int? messageId,
  }) => _toggleAndReport(
    file,
    Codec.defaultCodec,
    accountSlot,
    chatId,
    messageId,
  );

  Future<void> _toggleAndReport(
    TdFileRef? file,
    Codec codec,
    int slot,
    int? chatId,
    int? messageId,
  ) async {
    final owner = TdMediaReports(accountSlot: slot);
    await _toggle(file, codec: codec, accountSlot: slot);
    if (!_disposed &&
        isPlaying &&
        file != null &&
        _key == DownloadKey(slot, file.id) &&
        chatId != null &&
        messageId != null) {
      await owner.opened(chatId, messageId);
    }
  }

  Future<void> toggleLocal(String path) async {
    if (!await CallSessionCoordinator.shared.requestStop() || _disposed) return;
    if (_path == path && isPlaying) {
      await pauseForCall();
      return;
    }
    await _stopPlayback();
    _path = path;
    _key = null;
    _codec = _useDesktopVoiceBackend ? Codec.defaultCodec : Codec.opusOGG;
    if (CallSessionCoordinator.shared.occupied) return;
    if (_useDesktopVoiceBackend) {
      await _startDesktop(0);
    } else {
      await _startSound(0);
    }
  }

  Future<void> stop() async {
    await _stopPlayback();
    _key = null;
    _path = null;
    isPlaying = false;
    isLoading = false;
    position = Duration.zero;
    total = Duration.zero;
    notifyListeners();
  }

  Future<void> _stopPlayback() async {
    unawaited(_progress?.cancel());
    _progress = null;
    if (_useDesktopVoiceBackend) {
      final c = _videoPlayer;
      _detachVideoListener();
      _videoPlayer = null;
      if (c != null) {
        await MediaSessionCoordinator.shared.disposeController(c);
      }
      return;
    }
    final player = _soundPlayer;
    if (player != null && (player.isPlaying || player.isPaused)) {
      try {
        await player.stopPlayer();
      } catch (_) {}
    }
  }

  Future<void> _toggle(
    TdFileRef? file, {
    required Codec codec,
    required int accountSlot,
  }) async {
    if (file == null ||
        !await CallSessionCoordinator.shared.requestStop() ||
        _disposed)
      return;
    _codec = codec;
    final key = DownloadKey(accountSlot, file.id);

    if (_useDesktopVoiceBackend) {
      await _toggleDesktop(file, key);
      return;
    }

    // Same note already loaded → pause / resume.
    final player = _soundPlayer;
    if (_key == key &&
        player != null &&
        (player.isPlaying || player.isPaused)) {
      if (player.isPlaying) {
        await player.pausePlayer();
        isPlaying = false;
      } else {
        await _activatePlaybackAudioSession();
        if (CallSessionCoordinator.shared.occupied) return;
        await player.resumePlayer();
        isPlaying = true;
      }
      notifyListeners();
      return;
    }

    if (player != null && (player.isPlaying || player.isPaused)) {
      try {
        await player.stopPlayer();
      } catch (_) {}
    }

    _key = key;
    position = Duration.zero;
    total = Duration.zero;
    isPlaying = false;
    isLoading = true;
    notifyListeners();
    final path = await TdFileCenter.shared.path(
      file.id,
      accountSlot: accountSlot,
    );
    isLoading = false;
    if (path == null || _disposed || CallSessionCoordinator.shared.occupied) {
      if (_key == key) _key = null;
      notifyListeners();
      return;
    }
    _path = path;
    await _startSound(0);
  }

  Future<void> _toggleDesktop(TdFileRef file, DownloadKey key) async {
    final existing = _videoPlayer;
    if (_key == key && existing != null && existing.value.isInitialized) {
      if (existing.value.isPlaying) {
        await existing.pause();
        isPlaying = false;
      } else {
        if (CallSessionCoordinator.shared.occupied) return;
        await existing.play();
        isPlaying = true;
      }
      notifyListeners();
      return;
    }

    await _stopPlayback();

    _key = key;
    position = Duration.zero;
    total = Duration.zero;
    isPlaying = false;
    isLoading = true;
    notifyListeners();
    final path = await TdFileCenter.shared.path(
      file.id,
      accountSlot: key.accountSlot,
    );
    isLoading = false;
    if (path == null || _disposed || CallSessionCoordinator.shared.occupied) {
      if (_key == key) _key = null;
      notifyListeners();
      return;
    }
    _path = path;
    await _startDesktop(0);
  }

  Future<void> _startSound(int fromMs) async {
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final pending = _openingPlayback;
    if (pending != null) await pending;
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final work = _startSoundImpl(fromMs);
    _openingPlayback = work;
    try {
      await work;
    } finally {
      if (identical(_openingPlayback, work)) _openingPlayback = null;
    }
  }

  Future<void> _startSoundImpl(int fromMs) async {
    try {
      await _ensureOpen();
      await _activatePlaybackAudioSession();
      if (CallSessionCoordinator.shared.occupied || _disposed) return;
      final player = _sound;
      unawaited(_progress?.cancel());
      _progress = player.onProgress?.listen((e) {
        position = e.position;
        if (e.duration.inMilliseconds > 0) total = e.duration;
        notifyListeners();
      });
      isPlaying = true;
      position = Duration(milliseconds: fromMs);
      notifyListeners();
      await player.startPlayer(
        fromURI: _path,
        codec: _codec,
        whenFinished: () {
          final finishedFileId = _key?.fileId;
          isPlaying = false;
          position = Duration.zero;
          notifyListeners();
          if (finishedFileId != null) onFinished?.call(finishedFileId);
        },
      );
      if (fromMs > 0) {
        await player.seekToPlayer(Duration(milliseconds: fromMs));
      }
    } catch (_) {
      isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> _startDesktop(int fromMs) async {
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final pending = _openingPlayback;
    if (pending != null) await pending;
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final work = _startDesktopImpl(fromMs);
    _openingPlayback = work;
    try {
      await work;
    } finally {
      if (identical(_openingPlayback, work)) _openingPlayback = null;
    }
  }

  Future<void> _startDesktopImpl(int fromMs) async {
    final path = _path;
    if (path == null) return;
    try {
      await _ensureOpen();
      final controller = MediaSessionCoordinator.shared.createFileController(
        path,
      );
      _videoPlayer = controller;
      await controller.initialize();
      if (_disposed || _videoPlayer != controller) {
        await MediaSessionCoordinator.shared.disposeController(controller);
        return;
      }
      total = controller.value.duration;
      position = Duration(milliseconds: fromMs);
      _videoListener = () {
        if (_disposed || _videoPlayer != controller) return;
        final v = controller.value;
        position = v.position;
        if (v.duration.inMilliseconds > 0) total = v.duration;
        final wasPlaying = isPlaying;
        isPlaying = v.isPlaying;
        if (wasPlaying &&
            !v.isPlaying &&
            v.position >= v.duration &&
            v.duration > Duration.zero) {
          final finishedFileId = _key?.fileId;
          position = Duration.zero;
          if (finishedFileId != null) onFinished?.call(finishedFileId);
        }
        notifyListeners();
      };
      controller.addListener(_videoListener!);
      if (fromMs > 0) {
        await controller.seekTo(Duration(milliseconds: fromMs));
      }
      if (CallSessionCoordinator.shared.occupied) return;
      await controller.play();
      isPlaying = true;
      notifyListeners();
    } catch (error) {
      debugPrint('desktop voice playback failed: $error');
      await _stopPlayback();
      isPlaying = false;
      notifyListeners();
    }
  }

  void _detachVideoListener() {
    final c = _videoPlayer;
    final listener = _videoListener;
    if (c != null && listener != null) {
      c.removeListener(listener);
    }
    _videoListener = null;
  }

  /// Drag-to-seek. [fraction] in 0..1; [fallbackSeconds] is the note's known
  /// duration (used before playback has reported a duration).
  Future<void> seekFraction(double fraction, int fallbackSeconds) async {
    final f = fraction.clamp(0.0, 1.0);
    final dur = total.inMilliseconds > 0
        ? total
        : Duration(seconds: fallbackSeconds);
    final target = Duration(milliseconds: (dur.inMilliseconds * f).round());
    position = target;
    notifyListeners();
    if (_useDesktopVoiceBackend) {
      final c = _videoPlayer;
      if (c != null && c.value.isInitialized) {
        try {
          await c.seekTo(target);
        } catch (_) {}
      }
      return;
    }
    final player = _soundPlayer;
    if (_opened && player != null && (player.isPlaying || player.isPaused)) {
      try {
        await player.seekToPlayer(target);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    CallSessionCoordinator.shared.unregisterInterruption(this);
    _progress?.cancel();
    _detachVideoListener();
    final c = _videoPlayer;
    _videoPlayer = null;
    if (c != null) {
      unawaited(MediaSessionCoordinator.shared.disposeController(c));
    }
    if (_opened && !_useDesktopVoiceBackend) {
      _soundPlayer?.closePlayer();
    }
    super.dispose();
  }
}
