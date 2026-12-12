import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/download_coordinator.dart';
import 'package:navo/settings/download_manager_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'an earlier failed background write stays dirty and can be repaired on flush',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-snapshot-repair-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final obstruction = File('${directory.path}/parent');
      await obstruction.writeAsString('synthetic obstruction');
      final ledger = File('${obstruction.path}/downloads.json');
      const key = DownloadKey(1, 8);
      final coordinator = DownloadCoordinator.forTesting(
        ledger: ledger,
        records: [
          const DownloadRecord(key: key, kind: DownloadMediaKind.document),
        ],
      );
      await coordinator.markExportCompleted(
        key,
        exportedPath: '/synthetic/recovered',
      );
      await expectLater(
        coordinator.flushPendingWrites(),
        throwsA(isA<FileSystemException>()),
      );
      expect(coordinator.persistenceSnapshot['dirty'], 1);
      await obstruction.delete();
      await coordinator.flushPendingWrites();
      expect(coordinator.persistenceSnapshot['dirty'], 0);
      expect(
        (jsonDecode(await ledger.readAsString()) as List)
            .single['exported_path'],
        '/synthetic/recovered',
      );
      coordinator.dispose();
    },
  );
  test(
    'a burst of download state changes writes the latest atomic ledger',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-snapshot-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ledger = File('${directory.path}/downloads.json');
      const key = DownloadKey(1, 7);
      final coordinator = DownloadCoordinator.forTesting(
        ledger: ledger,
        records: [
          const DownloadRecord(key: key, kind: DownloadMediaKind.document),
        ],
      );
      final updates = [
        for (var i = 0; i < 100; i++)
          coordinator.markExportCompleted(
            key,
            exportedPath: '/synthetic/export-$i',
          ),
      ];
      await Future.wait(updates);
      await coordinator.flushPendingWrites();
      final decoded = jsonDecode(await ledger.readAsString()) as List;
      expect(decoded.single['exported_path'], '/synthetic/export-99');
      expect(coordinator.persistenceSnapshot['runs'], 1);
      expect(coordinator.persistenceSnapshot['coalesced'], 99);
      expect(await File('${ledger.path}.tmp').exists(), isFalse);
      expect(await File('${ledger.path}.bak').exists(), isFalse);
      coordinator.dispose();
    },
  );
}
