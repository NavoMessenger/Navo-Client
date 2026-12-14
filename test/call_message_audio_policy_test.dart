import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/chat/voice_audio.dart';
import 'package:navo/media/media_session_coordinator.dart';

class PlayerPlatform extends VideoPlayerPlatform {
  final streams = <int, StreamController<VideoEvent>>{};
  final volume = <double>[];
  int next = 0;
  bool deferInitialization = false;
  final subscribed = Completer<void>();
  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource dataSource) async => ++next;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final stream = StreamController<VideoEvent>();
    streams[playerId] = stream;
    if (!subscribed.isCompleted) subscribed.complete();
    if (deferInitialization) return stream.stream;
    scheduleMicrotask(
      () => stream.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(minutes: 1),
          size: const Size(320, 240),
        ),
      ),
    );
    return stream.stream;
  }

  @override
  Future<void> dispose(int playerId) async {
    await streams.remove(playerId)?.close();
  }

  @override
  Future<void> setVolume(int playerId, double value) async {
    volume.add(value);
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'stop cancels a pending desktop voice initialization and allows replay',
    () async {
      final original = VideoPlayerPlatform.instance;
      final platform = PlayerPlatform()..deferInitialization = true;
      VideoPlayerPlatform.instance = platform;
      final voice = VoicePlayer();
      try {
        final starting = voice.toggleLocal('/tmp/first.ogg');
        await platform.subscribed.future.timeout(const Duration(seconds: 3));
        await voice.stop();
        await starting.timeout(const Duration(seconds: 3));
        expect(platform.streams, isEmpty);
        expect(voice.isPlaying, isFalse);
        platform.deferInitialization = false;
        await voice.toggleLocal('/tmp/second.ogg');
        expect(voice.isPlaying, isTrue);
        await CallSessionCoordinator.shared.prepareMedia();
        expect(voice.isPlaying, isFalse);
        await voice.stop();
        expect(platform.streams, isEmpty);
        await voice.toggleLocal('/tmp/third.ogg');
        platform.streams.values.single.add(
          VideoEvent(eventType: VideoEventType.completed),
        );
        await Future<void>.delayed(Duration.zero);
        expect(voice.isPlaying, isFalse);
        expect(platform.streams, isEmpty);
      } finally {
        voice.dispose();
        VideoPlayerPlatform.instance = original;
      }
    },
    skip: !(Platform.isMacOS || Platform.isWindows),
  );
  test(
    'call pauses audible media and late unmute cannot reclaim audio',
    () async {
      final original = VideoPlayerPlatform.instance;
      final platform = PlayerPlatform();
      VideoPlayerPlatform.instance = platform;
      final coordinator = CallSessionCoordinator.shared, owner = Object();
      final player = MediaSessionCoordinator.shared.createFileController(
        '/tmp/message.mp4',
      );
      try {
        await player.initialize();
        await player.setVolume(1);
        await player.play();
        coordinator.claim(owner, () async {});
        await coordinator.prepareMedia();
        expect(player.value.isPlaying, false);
        expect(player.value.volume, 0);
        platform.volume.clear();
        await player.setVolume(1);
        expect(player.value.volume, 0);
        expect(platform.volume, everyElement(0));
        coordinator.release(owner);
        expect(player.value.isPlaying, false);
        expect(player.value.volume, 0);
        await player.setVolume(1);
        expect(player.value.volume, 1);
      } finally {
        coordinator.release(owner);
        await MediaSessionCoordinator.shared.disposeController(player);
        VideoPlayerPlatform.instance = original;
      }
    },
  );
  test('new video opened during a call initializes muted', () async {
    final original = VideoPlayerPlatform.instance;
    final platform = PlayerPlatform();
    VideoPlayerPlatform.instance = platform;
    final coordinator = CallSessionCoordinator.shared, owner = Object();
    coordinator.claim(owner, () async {});
    final player = MediaSessionCoordinator.shared.createFileController(
      File('/tmp/preview.mp4').path,
    );
    try {
      await player.initialize();
      expect(player.value.volume, 0);
      expect(platform.volume, everyElement(0));
    } finally {
      coordinator.release(owner);
      await MediaSessionCoordinator.shared.disposeController(player);
      VideoPlayerPlatform.instance = original;
    }
  });
}
