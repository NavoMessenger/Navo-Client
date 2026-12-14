// Optional integration test. Supply two local H.264 clips and make the built
// FVP and MDK libraries available to flutter_tester in NAVO_PROBE_FRAMEWORKS.
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'an expired video releases its decoder while a sibling keeps playing',
    () async {
      final first = Platform.environment['NAVO_PROBE_PATH'];
      final second = Platform.environment['NAVO_PROBE_SECOND_PATH'];
      if (!Platform.isMacOS || first == null || second == null) {
        markTestSkipped('Requires macOS and two local media fixtures');
        return;
      }
      expect(first, isNot(second));
      final frameworks = Platform.environment['NAVO_PROBE_FRAMEWORKS'];
      if (frameworks != null) {
        final original = Directory.current;
        Directory.current = frameworks;
        addTearDown(() => Directory.current = original);
      }
      DynamicLibrary.open('mdk.framework/mdk');
      DynamicLibrary.open('fvp.framework/fvp');
      final repo = SharedVideoAnimationRepository.shared;
      Future<SharedVideoAnimationLease> open(int id, String path) async {
        final lease = (await repo.acquire(
          key: SharedAnimationSourceKey(
            accountSlot: 0,
            fileId: id,
            format: SharedAnimationFormat.mpeg4,
            physicalSizeBucket: 720,
            mode: SharedAnimationMode.loop,
          ),
          path: path,
          owner: MediaSessionOwner.decorative,
        ))!;
        lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
        addTearDown(lease.release);
        return lease;
      }

      addTearDown(() async {
        repo.clearAll();
        await repo.releaseIdleDecoders();
      });
      final a = await open(1, first);
      final b = await open(2, second);
      Future<void> waitFor(bool Function() condition) async {
        final clock = Stopwatch()..start();
        while (!condition() && clock.elapsed < const Duration(seconds: 6)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(condition(), isTrue, reason: repo.debugSnapshot.toString());
      }

      await waitFor(() => a.firstFrameReady && b.firstFrameReady);
      expect(repo.debugSnapshot['decoderContexts'], 2);
      await Future<void>.delayed(const Duration(seconds: 1));
      final bytes = repo.debugSnapshot['nativeReadbackBytes']!;
      final advances = repo.debugSnapshot['frameAdvances']!;
      b.release();
      await Future<void>.delayed(SharedVideoAnimationRepository.inactiveGrace);
      await waitFor(
        () =>
            repo.debugSnapshot['sources'] == 1 &&
            repo.debugSnapshot['unloadingWorkers'] == 0,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final remaining = repo.debugSnapshot;
      // ignore: avoid_print
      print(
        'DECODER_PROBE contexts=2->${remaining['decoderContexts']} '
        'bytes=$bytes->${remaining['nativeReadbackBytes']}',
      );
      expect(remaining['decoderContexts'], 1);
      expect(repo.debugSnapshot['nativeReadbackBytes'], lessThan(bytes));
      expect(a.firstFrameReady, isTrue);
      expect(repo.debugSnapshot['frameAdvances'], greaterThan(advances));
      final resumed = await open(2, second);
      await waitFor(() => resumed.firstFrameReady);
      expect(repo.debugSnapshot['decoderContexts'], 2);
      expect(repo.debugSnapshot['failures'], 0);
    },
  );
}
