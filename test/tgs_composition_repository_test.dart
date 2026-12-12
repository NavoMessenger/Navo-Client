import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/tgs_composition_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'pure Dart TGS repository single-flights repeated composition loads',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-tgs-test-');
      addTearDown(() async {
        TgsCompositionRepository.shared.clearAll();
        await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/emoji.tgs');
      final json =
          '{"v":"5.5.7","fr":30,"ip":0,"op":30,"w":32,"h":32,"layers":[]}';
      await file.writeAsBytes(GZipEncoder().encode(json.codeUnits)!);

      TgsCompositionRepository.shared.clearAll();
      final before =
          TgsCompositionRepository.shared.debugSnapshot['loads'] ?? 0;
      final leases = await Future.wait([
        TgsCompositionRepository.shared.acquire(
          key: 'test:emoji',
          path: file.path,
        ),
        TgsCompositionRepository.shared.acquire(
          key: 'test:emoji',
          path: file.path,
        ),
      ]);

      expect(leases, everyElement(isNotNull));
      expect(
        TgsCompositionRepository.shared.debugSnapshot['loads'],
        before + 1,
      );
      expect(TgsCompositionRepository.shared.debugSnapshot['activeLeases'], 2);

      for (final lease in leases) {
        lease?.release();
      }
      TgsCompositionRepository.shared.clearInactive();
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 0);
    },
  );

  test('withdrawn TGS skips decode and leaves shared demand intact', () async {
    final directory = await Directory.systemTemp.createTemp('navo-tgs-demand-');
    final repository = TgsCompositionRepository.shared;
    addTearDown(() async {
      repository.clearAll();
      await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/emoji.tgs');
    const json =
        '{"v":"5.5.7","fr":30,"ip":0,"op":30,"w":32,"h":32,"layers":[]}';
    await file.writeAsBytes(GZipEncoder().encode(json.codeUnits)!);

    final before = repository.debugSnapshot;
    var visible = true;
    final hidden = [
      for (var index = 0; index < 60; index++)
        repository.acquire(
          key: 'hidden:$index',
          path: file.path,
          loadPriority: () => visible ? 1 : null,
        ),
    ];
    final hiddenDuplicate = repository.acquire(
      key: 'shared',
      path: file.path,
      loadPriority: () => visible ? 1 : null,
    );
    final remaining = repository.acquire(
      key: 'shared',
      path: file.path,
      loadPriority: () => 0,
    );
    visible = false;
    expect(await Future.wait(hidden), everyElement(isNull));
    expect(await hiddenDuplicate, isNull);
    final lease = (await remaining)!;
    expect(repository.debugSnapshot['loads'], before['loads']! + 1);
    expect(repository.debugSnapshot['cancelled'], before['cancelled']! + 60);
    expect(repository.debugSnapshot['activeLeases'], 1);
    lease.release();
  });

  test(
    'pure Dart TGS repository rejects corrupt input without caching it',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-tgs-test-');
      addTearDown(() async {
        TgsCompositionRepository.shared.clearAll();
        await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/corrupt.tgs');
      await file.writeAsBytes(const [1, 2, 3, 4]);

      final lease = await TgsCompositionRepository.shared.acquire(
        key: 'test:corrupt',
        path: file.path,
      );

      expect(lease, isNull);
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 0);
    },
  );
  testWidgets(
    'unowned compositions expire but active and returning owners survive',
    (tester) async {
      late Directory directory;
      late File file;
      TgsCompositionRepository.shared.clearAll();
      addTearDown(() async {
        TgsCompositionRepository.shared.clearAll();
        await directory.delete(recursive: true);
      });
      late TgsCompositionLease first;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('navo-tgs-expiry-');
        file = File('${directory.path}/emoji.tgs');
        await file.writeAsBytes(
          GZipEncoder().encode(
            '{"v":"5.5.7","fr":30,"ip":0,"op":30,"w":32,"h":32,"layers":[]}'
                .codeUnits,
          )!,
        );
        first = (await TgsCompositionRepository.shared.acquire(
          key: 'expiry',
          path: file.path,
        ))!;
      });
      final loads = TgsCompositionRepository.shared.debugSnapshot['loads'];
      first.release();
      await tester.pump(const Duration(seconds: 4));
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 1);
      late TgsCompositionLease returning;
      await tester.runAsync(() async {
        returning = (await TgsCompositionRepository.shared.acquire(
          key: 'expiry',
          path: file.path,
        ))!;
      });
      await tester.pump(const Duration(seconds: 6));
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 1);
      expect(TgsCompositionRepository.shared.debugSnapshot['loads'], loads);
      returning.release();
      await tester.pump(TgsCompositionRepository.inactiveGrace);
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 0);
    },
  );
}
