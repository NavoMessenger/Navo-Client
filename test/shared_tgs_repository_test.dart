import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/shared_tgs_repository.dart';
import 'package:navo/chat/tgs_composition_repository.dart';
import 'package:navo/media/shared_animation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one TGS source fans out to repeated placements', () async {
    final directory = await Directory.systemTemp.createTemp('navo-shared-tgs-');
    addTearDown(() async {
      SharedTgsRepository.shared.clearAll();
      TgsCompositionRepository.shared.clearAll();
      await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/emoji.tgs');
    const json =
        '{"v":"5.5.7","fr":30,"ip":0,"op":30,"w":32,"h":32,"layers":[]}';
    await file.writeAsBytes(GZipEncoder().encode(json.codeUnits)!);
    const key = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 7,
      format: SharedAnimationFormat.tgs,
      physicalSizeBucket: 32,
      mode: SharedAnimationMode.loop,
    );

    final leases = await Future.wait([
      SharedTgsRepository.shared.acquire(key: key, path: file.path),
      SharedTgsRepository.shared.acquire(key: key, path: file.path),
    ]);

    expect(leases, everyElement(isNotNull));
    expect(SharedTgsRepository.shared.debugSnapshot['sources'], 1);
    expect(SharedTgsRepository.shared.debugSnapshot['placements'], 2);
    leases.first!.releaseImmediately();
    expect(SharedTgsRepository.shared.debugSnapshot['sources'], 1);
    expect(SharedTgsRepository.shared.debugSnapshot['placements'], 1);
    leases.last!.releaseImmediately();
    expect(SharedTgsRepository.shared.debugSnapshot['sources'], 0);
  });

  test(
    'repeated effect cycles release timelines without accumulating sources',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-effect-tgs-',
      );
      addTearDown(() async {
        SharedTgsRepository.shared.clearAll();
        TgsCompositionRepository.shared.clearAll();
        await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/effect.tgs');
      const json =
          '{"v":"5.5.7","fr":30,"ip":0,"op":30,"w":32,"h":32,"layers":[]}';
      await file.writeAsBytes(GZipEncoder().encode(json.codeUnits)!);
      for (var cycle = 0; cycle < 20; cycle++) {
        final lease = await SharedTgsRepository.shared.acquire(
          key: SharedAnimationSourceKey(
            accountSlot: 1,
            fileId: 900,
            format: SharedAnimationFormat.tgs,
            physicalSizeBucket: 512,
            mode: SharedAnimationMode.oncePerVisibility,
            playbackCycle: cycle,
          ),
          path: file.path,
        );
        expect(lease, isNotNull);
        expect(SharedTgsRepository.shared.debugSnapshot['sources'], 1);
        lease!.releaseImmediately();
        expect(SharedTgsRepository.shared.debugSnapshot['sources'], 0);
        expect(SharedTgsRepository.shared.debugSnapshot['placements'], 0);
      }
    },
  );

  test('once-per-visibility playback cycles do not share a timeline', () {
    const first = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 7,
      format: SharedAnimationFormat.tgs,
      physicalSizeBucket: 64,
      mode: SharedAnimationMode.oncePerVisibility,
      playbackCycle: 1,
    );
    const second = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 7,
      format: SharedAnimationFormat.tgs,
      physicalSizeBucket: 64,
      mode: SharedAnimationMode.oncePerVisibility,
      playbackCycle: 2,
    );
    expect(first, isNot(second));
  });
}
