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

import '../call/call_session_coordinator.dart';
import '../media/media_session_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_reports.dart';

bool get _useDesktopVoiceBackend =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows);

AudioSessionConfiguration voicePlaybackAudioSessionConfiguration(Codec codec) =>
    codec == Codec.opusOGG
    ? const AudioSessionConfiguration.speech()
    : const AudioSessionConfiguration.music();

class VoicePlayer extends ChangeNotifier {
  int _revision = 0;
  bool _current(int revision) => !_disposed && _revision == revision;

  void _finished(int revision) {
    if (!_current(revision)) return;
    final finishedFileId = _key?.fileId;
    ++_revision;
    isPlaying = false;
    position = Duration.zero;
    // Detach the old player before an auto-advance callback starts a new one.
    unawaited(_releasePlayer());
    notifyListeners();
    if (finishedFileId != null) onFinished?.call(finishedFileId);
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Completer<void>? _cancelInitialization;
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
    final revision = _revision;
    if (CallSessionCoordinator.shared.occupied) return;
    final session = await AudioSession.instance;
    if (!_current(revision) || CallSessionCoordinator.shared.occupied) return;
    // Reapply playback routing for every play/resume. Recording and VoIP can
    // leave iOS in playAndRecord/voiceChat and Android in communication mode;
    // the playback category + media usage returns voice notes to loudspeaker.
    await session.configure(voicePlaybackAudioSessionConfiguration(_codec));
    if (!_current(revision) || CallSessionCoordinator.shared.occupied) return;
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
    if (_disposed || player != _soundPlayer) return;
    await player.setSubscriptionDuration(const Duration(milliseconds: 60));
    if (_disposed || player != _soundPlayer) return;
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
    final beforePrompt = _revision;
    if (!await CallSessionCoordinator.shared.requestStop() ||
        !_current(beforePrompt)) {
      return;
    }
    if (_path == path && isPlaying) {
      await pauseForCall();
      return;
    }
    final revision = ++_revision;
    await _releasePlayer();
    if (!_current(revision)) return;
    isLoading = false;
    isPlaying = false;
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
    final revision = ++_revision;
    await _releasePlayer();
    if (!_current(revision)) return;
    _key = null;
    _path = null;
    isPlaying = false;
    isLoading = false;
    position = Duration.zero;
    total = Duration.zero;
    notifyListeners();
  }

  Future<void> _toggle(
    TdFileRef? file, {
    required Codec codec,
    required int accountSlot,
  }) async {
    final beforePrompt = _revision;
    if (file == null ||
        !await CallSessionCoordinator.shared.requestStop() ||
        !_current(beforePrompt)) {
      return;
    }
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
      final activeRevision = _revision;
      if (player.isPlaying) {
        await player.pausePlayer();
        if (!_current(activeRevision)) return;
        isPlaying = false;
      } else {
        await _activatePlaybackAudioSession();
        if (!_current(activeRevision)) return;
        if (CallSessionCoordinator.shared.occupied) return;
        await player.resumePlayer();
        if (!_current(activeRevision)) return;
        isPlaying = true;
      }
      notifyListeners();
      return;
    }

    final revision = ++_revision;
    await _releasePlayer();
    if (!_current(revision)) return;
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
    if (!_current(revision)) return;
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
      final activeRevision = _revision;
      if (existing.value.isPlaying) {
        await existing.pause();
        if (!_current(activeRevision)) return;
        isPlaying = false;
      } else {
        if (CallSessionCoordinator.shared.occupied) return;
        await existing.play();
        if (!_current(activeRevision)) return;
        isPlaying = true;
      }
      notifyListeners();
      return;
    }

    final revision = ++_revision;
    await _releasePlayer();
    if (!_current(revision)) return;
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
    if (!_current(revision)) return;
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
    final revision = _revision;
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final pending = _openingPlayback;
    if (pending != null) await pending;
    if (CallSessionCoordinator.shared.occupied || !_current(revision)) return;
    CallSessionCoordinator.shared.registerInterruption(this, pauseForCall);
    final work = _startSoundImpl(fromMs, revision);
    _openingPlayback = work;
    try {
      await work;
    } finally {
      if (identical(_openingPlayback, work)) _openingPlayback = null;
    }
  }

  Future<void> _startSoundImpl(int fromMs, int revision) async {
    try {
      await _ensureOpen();
      if (!_current(revision) || CallSessionCoordinator.shared.occupied) return;
      await _activatePlaybackAudioSession();
      if (CallSessionCoordinator.shared.occupied || !_current(revision)) return;
      final player = _sound;
      unawaited(_progress?.cancel());
      _progress = player.onProgress?.listen((e) {
        if (!_current(revision)) return;
        position = e.position;
        if (e.duration.inMilliseconds > 0) total = e.duration;
        notifyListeners();
      });
      isPlaying = true;
      position = Duration(milliseconds: fromMs);
      notifyListeners();
      if (!_current(revision)) return;
      await player.startPlayer(
        fromURI: _path,
        codec: _codec,
        whenFinished: () => _finished(revision),
      );
      if (_current(revision) && fromMs > 0) {
        await player.seekToPlayer(Duration(milliseconds: fromMs));
      }
    } catch (_) {
      if (!_current(revision)) return;
      unawaited(_releasePlayer());
      isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> _startDesktop(int fromMs) async {
    final revision = _revision;
    if (CallSessionCoordinator.shared.occupied || _disposed) return;
    final pending = _openingPlayback;
    if (pending != null) await pending;
    if (CallSessionCoordinator.shared.occupied || !_current(revision)) return;
    CallSessionCoordinator.shared.registerInterruption(this, pauseForCall);
    final work = _startDesktopImpl(fromMs, revision);
    _openingPlayback = work;
    try {
      await work;
    } finally {
      if (identical(_openingPlayback, work)) _openingPlayback = null;
    }
  }

  Future<void> _startDesktopImpl(int fromMs, int revision) async {
    final path = _path;
    if (path == null) return;
    try {
      await _ensureOpen();
      if (!_current(revision) || CallSessionCoordinator.shared.occupied) return;
      final controller = MediaSessionCoordinator.shared.createFileController(
        path,
      );
      _videoPlayer = controller;
      // Disposing a video controller may cancel its initialized event.
      final cancellation = _cancelInitialization = Completer<void>();
      await Future.any<void>([controller.initialize(), cancellation.future]);
      if (identical(_cancelInitialization, cancellation)) {
        _cancelInitialization = null;
      }
      if (!_current(revision) || _videoPlayer != controller) return;
      total = controller.value.duration;
      position = Duration(milliseconds: fromMs);
      _videoListener = () {
        if (!_current(revision) || _videoPlayer != controller) return;
        final v = controller.value;
        position = v.position;
        if (v.duration.inMilliseconds > 0) total = v.duration;
        final wasPlaying = isPlaying;
        isPlaying = v.isPlaying;
        if (v.isCompleted ||
            (wasPlaying &&
                !v.isPlaying &&
                v.position >= v.duration &&
                v.duration > Duration.zero)) {
          _finished(revision);
          return;
        }
        notifyListeners();
      };
      controller.addListener(_videoListener!);
      if (fromMs > 0) {
        await controller.seekTo(Duration(milliseconds: fromMs));
      }
      if (!_current(revision) || CallSessionCoordinator.shared.occupied) return;
      await controller.play();
      if (!_current(revision)) return;
      isPlaying = true;
      notifyListeners();
    } catch (error) {
      if (!_current(revision)) return;
      debugPrint('desktop voice playback failed: $error');
      unawaited(_releasePlayer());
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

  Future<void> _releasePlayer() async {
    _cancelInitialization?.complete();
    _cancelInitialization = null;
    _openingPlayback = null;
    CallSessionCoordinator.shared.unregisterInterruption(this);
    unawaited(_progress?.cancel());
    _progress = null;
    _detachVideoListener();
    final c = _videoPlayer;
    _videoPlayer = null;
    final player = _soundPlayer;
    _soundPlayer = null;
    _opened = false;
    if (c != null) await MediaSessionCoordinator.shared.disposeController(c);
    // closePlayer serializes with openPlayer, including disposal during open.
    if (player != null) {
      try {
        await player.closePlayer();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    onFinished = null;
    unawaited(_releasePlayer());
    super.dispose();
  }
}
