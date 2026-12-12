// Isolated physical-device regression entry point; never used by main.dart.
// Build with --profile --target tool/native_frame_copy_probe.dart, copy a
// generated 0.7-second H264 test video to Library/Caches/navo-frame-copy-probe.mp4 in the
// app container, also copy a 20-second fixture as navo-frame-copy-probe-long.mp4,
// launch, then collect navo-frame-copy-result.json from there.
// This entry point does not initialize TDLib, accounts, or application services.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:fvp/mdk.dart' as mdk;
import 'package:fvp/src/video_player_mdk.dart' show MdkVideoPlayer;
import 'package:navo/app/thermal_work_metrics.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';
import 'package:path_provider/path_provider.dart';

final _texture = ValueNotifier<int?>(null);
final _status = ValueNotifier<String>('Waiting for synthetic fixture');
void check(bool value, String code) {
  if (!value) throw StateError(code);
}

Future<void> delay(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> prepare(mdk.Player player, String path) async {
  final loaded = Completer<bool>();
  final subscription = player.onMediaStatus.listen((event) {
    if (loaded.isCompleted) return;
    if (event.newValue.test(mdk.MediaStatus.loaded)) loaded.complete(true);
    if (event.newValue.test(mdk.MediaStatus.invalid)) loaded.complete(false);
  });
  try {
    player.videoDecoders = const ['FFmpeg:threads=1', 'dav1d:threads=1'];
    player.activeAudioTracks = const [];
    player.setFrameRate(30);
    player.setProperty('video.decoder', 'shader_resource=0');
    player.setProperty('video.decoder', 'threads=1:async=0');
    player.loop = -1;
    player.media = path;
    final position = await player.prepare().timeout(const Duration(seconds: 5));
    check(position >= 0, 'prepare_position');
    check(
      await loaded.future.timeout(const Duration(seconds: 5)),
      'prepare_loaded',
    );
  } finally {
    await subscription.cancel();
  }
}

Future<mdk.CopiedVideoFrame> frame(
  mdk.Player player, {
  int afterSequence = -1,
}) async {
  for (var i = 0; i < 100; i++) {
    final result = await player.copyCurrentFrame(width: 64, height: 32);
    if (result != null && result.sequence > afterSequence) return result;
    await delay(20);
  }
  throw StateError('readback_missing');
}

Map<String, int> difference(Map<String, int> before) {
  final now = mdk.frameCopyDiagnostics();
  return {for (final key in now.keys) key: now[key]! - before[key]!};
}

Future<List<int>> imageBytes(ui.Image image) async {
  final copy = image.clone();
  try {
    return (await copy.toByteData())!.buffer.asUint8List().toList();
  } finally {
    copy.dispose();
  }
}

Future<void> probe() async {
  final directory = await getTemporaryDirectory();
  final fixture = File('${directory.path}/navo-frame-copy-probe.mp4');
  final output = File('${directory.path}/navo-frame-copy-result.json');
  final report = <String, Object>{'schema': 1, 'passed': false};
  mdk.Player? direct;
  MdkVideoPlayer? texture;
  SharedVideoAnimationRepository? failureRepository;
  final extraFixtures = <File>[];
  final repository = SharedVideoAnimationRepository.shared;
  try {
    for (var i = 0; !await fixture.exists() && i < 150; i++) {
      await delay(100);
    }
    check(await fixture.exists(), 'fixture_missing');
    _status.value = 'Direct readback compatibility';
    direct = mdk.Player();
    await prepare(direct, fixture.path);
    direct.state = mdk.PlaybackState.playing;
    final first = await frame(direct);
    final second = await frame(direct, afterSequence: first.sequence);
    check(first.width == 64 && first.height == 32, 'readback_shape');
    report['legacySequences'] = [first.sequence, second.sequence];
    report['legacyState'] = direct.state.toString();
    report['legacyNativeWork'] = mdk.frameCopyDiagnostics();
    // Continue the independent texture/shared tests even if this stage fails.
    report['legacyReadback'] = second.sequence > first.sequence;
    direct.state = mdk.PlaybackState.paused;
    await delay(150);
    final originalPixels = await frame(direct);
    final legacyLarge = await direct.copyCurrentFrame(width: 128, height: 64);
    check(
      legacyLarge?.width == 128 && legacyLarge?.height == 64,
      'legacy_upscale_compatibility',
    );
    direct.setFrameCopyUpscalingEnabled(false);
    final nativePixels = await direct.copyCurrentFrame(width: 128, height: 64);
    check(
      nativePixels?.width == 64 && nativePixels?.height == 32,
      'native_source_dimensions',
    );
    check(
      nativePixels?.sequence == originalPixels.sequence &&
          jsonEncode(nativePixels?.bytes) == jsonEncode(originalPixels.bytes),
      'native_source_pixels_changed',
    );
    direct.setFrameCopyUpscalingEnabled(true);
    final restored = await direct.copyCurrentFrame(width: 128, height: 64);
    check(
      restored?.width == 128 && restored?.height == 64,
      'legacy_upscale_restore',
    );
    report['sourcePixelPreservation'] = true;
    report['legacyRequestedShape'] = [legacyLarge!.width, legacyLarge.height];
    report['nativeSourceShape'] = [nativePixels!.width, nativePixels.height];
    await direct.dispose();
    direct = null;

    _status.value = 'Texture playback without CPU readback';
    texture = MdkVideoPlayer();
    await prepare(texture, fixture.path);
    _texture.value = await texture.updateTexture();
    texture.state = mdk.PlaybackState.playing;
    await delay(500);
    final start = mdk.frameCopyDiagnostics();
    final before = await texture
        .snapshot(width: 64, height: 32)
        .timeout(const Duration(seconds: 3));
    await delay(600);
    final after = await texture
        .snapshot(width: 64, height: 32)
        .timeout(const Duration(seconds: 3));
    final work = difference(start);
    check(
      work['observed']! > 0 && work['skipped']! > 0,
      'texture_frames_not_advancing',
    );
    check(work['converted'] == 0, 'texture_extra_conversion');
    check(
      before != null && after != null && before.isNotEmpty && after.isNotEmpty,
      'texture_snapshot_missing',
    );
    check(
      jsonEncode(before) != jsonEncode(after),
      'texture_pixels_not_advancing',
    );
    report['textureWork'] = work;
    report['texturePixelsAdvance'] = true;

    _status.value = 'Readback enable / disable / resume';
    texture.setFrameCopyEnabled(true);
    final enabled = await frame(texture);
    texture.setFrameCopyEnabled(false);
    check(
      await texture.copyCurrentFrame(width: 64, height: 32) == null,
      'disabled_buffer_not_cleared',
    );
    await delay(200);
    texture.setFrameCopyEnabled(true);
    final resumed = await frame(texture);
    check(resumed.sequence > enabled.sequence, 'readback_resume_sequence');
    report['toggleReadback'] = true;
    _texture.value = null;
    await WidgetsBinding.instance.endOfFrame;
    await texture.dispose();
    texture = null;

    _status.value = 'Shared decoder first frame and continuous playback';
    final lease = (await repository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 100001,
        format: SharedAnimationFormat.mpeg4,
        physicalSizeBucket: 64,
        mode: SharedAnimationMode.loop,
      ),
      path: fixture.path,
      owner: MediaSessionOwner.decorative,
    ))!;
    var notifications = 0;
    lease.addListener(() {
      notifications++;
    });
    lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    for (var i = 0; lease.image == null && i < 100; i++) {
      await delay(50);
    }
    check(lease.image != null, 'shared_first_frame');
    final firstPixels = await imageBytes(lease.image!);
    await delay(400);
    final nextPixels = await imageBytes(lease.image!);
    check(notifications >= 2, 'shared_notifications');
    check(
      jsonEncode(firstPixels) != jsonEncode(nextPixels),
      'shared_pixels_not_advancing',
    );
    report['sharedNotifications'] = notifications;
    report['sharedFailures'] = repository.debugSnapshot['failures']!;
    check(repository.debugSnapshot['failures'] == 0, 'shared_decode_failure');
    report['work'] = ThermalWorkMetrics.shared.drain();
    lease.release();
    _status.value = 'Three sources sharing the fixed decoder pool';
    final extraLeases = <SharedVideoAnimationLease>[];
    final delivered = <int, int>{};
    for (var i = 0; i < 3; i++) {
      final source = await fixture.copy(
        '${directory.path}/navo-frame-copy-probe-$i.mp4',
      );
      extraFixtures.add(source);
      final target = (await repository.acquire(
        key: SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: 200001 + i,
          format: SharedAnimationFormat.mpeg4,
          physicalSizeBucket: 64,
          mode: SharedAnimationMode.loop,
        ),
        path: source.path,
        owner: MediaSessionOwner.decorative,
      ))!;
      target.addListener(() {
        delivered[i] = (delivered[i] ?? 0) + 1;
      });
      target.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      extraLeases.add(target);
    }
    await delay(2500);
    report['multiplexDeliveries'] = [
      for (var i = 0; i < 3; i++) delivered[i] ?? 0,
    ];
    report['multiplexFailures'] = repository.debugSnapshot['failures']!;
    report['multiplexWorkers'] = repository.debugSnapshot['workers']!;
    check(
      extraLeases.every((target) => target.image != null),
      'multiplex_first_frame',
    );
    check(
      delivered.length == 3 && delivered.values.every((value) => value > 1),
      'multiplex_frame_updates',
    );
    // Defer aggregate failure checks until independent lifecycle checks run.
    for (final target in extraLeases) {
      target.release();
    }
    _status.value = 'One-shot terminal frame and idle scheduler';
    final once = (await repository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 300001,
        format: SharedAnimationFormat.mpeg4,
        physicalSizeBucket: 64,
        mode: SharedAnimationMode.oncePerVisibility,
        playbackCycle: 1,
      ),
      path: fixture.path,
      owner: MediaSessionOwner.decorative,
    ))!;
    once.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    // The short fixture finishes here; for a long fixture this is not an
    // acceptance test of terminal behavior, only continued playback.
    await delay(1400);
    if ((repository.debugSnapshot['failures'] ?? 0) == 0 && once.completed) {
      report['oneShotCompleted'] = true;
      final terminal = once.image;
      check(terminal != null, 'once_terminal_image');
      await delay(200);
      check(identical(terminal, once.image), 'once_keeps_terminal_frame');
      check(
        repository.debugSnapshot['schedulerThreads'] == 0,
        'once_scheduler_idle',
      );
    } else {
      report['oneShotCompleted'] = once.completed;
      check(once.completed, 'once_completion');
    }
    report['finalFailures'] = repository.debugSnapshot['failures']!;

    once.release();
    _status.value = 'Failed upload stops native production';
    // This is an isolated physical-device test, not a product override.
    // ignore: invalid_use_of_visible_for_testing_member
    await repository.disposeForTesting();
    final longFixture = File(
      '${directory.path}/navo-frame-copy-probe-long.mp4',
    );
    check(await longFixture.exists(), 'long_fixture_missing');
    extraFixtures.add(longFixture);
    // ignore: invalid_use_of_visible_for_testing_member
    failureRepository = SharedVideoAnimationRepository.forTesting(
      now: DateTime.now,
      createImage: (_) async => null,
    );
    final rejected = (await failureRepository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 400001,
        format: SharedAnimationFormat.mpeg4,
        physicalSizeBucket: 64,
        mode: SharedAnimationMode.loop,
      ),
      path: longFixture.path,
      owner: MediaSessionOwner.decorative,
    ))!;
    rejected.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    for (
      var i = 0;
      (failureRepository.debugSnapshot['failures'] ?? 0) < 3 && i < 100;
      i++
    ) {
      await delay(20);
    }
    check(
      failureRepository.debugSnapshot['blockedSources'] == 1,
      'failed_source_not_blocked',
    );
    await delay(250);
    final quietStart = mdk.frameCopyDiagnostics();
    await delay(300);
    final quiet = difference(quietStart);
    report['failedProducerWork'] = quiet;
    report['failedProducerPlayingWorkers'] =
        failureRepository.debugSnapshot['playingWorkers']!;
    check(
      failureRepository.debugSnapshot['playingWorkers'] == 0,
      'failed_source_still_playing',
    );
    check(quiet['observed'] == 0, 'failed_source_still_producing');
    check(
      failureRepository.debugSnapshot['schedulerThreads'] == 0,
      'failed_source_scheduler_live',
    );
    rejected.release();
    check(
      report['multiplexFailures'] == 0 && report['finalFailures'] == 0,
      'unexpected_decode_failures',
    );
    check(report['legacyReadback'] == true, 'readback_sequence');
    report['passed'] = true;
    _status.value = 'PASS — synthetic native regression';
  } catch (error) {
    report['failureType'] = error.runtimeType.toString();
    // Probe exceptions are fixed codes only; do not persist native messages.
    if (error is StateError &&
        RegExp(r'^[a-z_]+$').hasMatch(error.message.toString())) {
      report['failureCode'] = error.message.toString();
    }
    _status.value = 'FAIL — see local structured report';
  } finally {
    _texture.value = null;
    await direct?.dispose();
    await texture?.dispose();
    // This isolated executable is a physical-device test harness.
    // ignore: invalid_use_of_visible_for_testing_member
    await repository.disposeForTesting();
    // ignore: invalid_use_of_visible_for_testing_member
    await failureRepository?.disposeForTesting();
    for (final source in extraFixtures) {
      if (await source.exists()) await source.delete();
    }
    if (await fixture.exists()) await fixture.delete();
    report['finalWork'] = ThermalWorkMetrics.shared.drain();
    await output.writeAsString(jsonEncode(report), flush: true);
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  fvp.registerWith();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: _status,
                builder: (_, value, child) => Text(value),
              ),
              SizedBox(
                width: 320,
                height: 160,
                child: ValueListenableBuilder<int?>(
                  valueListenable: _texture,
                  builder: (_, id, child) => id == null
                      ? const SizedBox.shrink()
                      : Texture(textureId: id),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(probe());
  });
}
