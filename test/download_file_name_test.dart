import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/platform/download_file_name.dart';
import 'package:navo/platform/download_name_recovery.dart';
import 'package:navo/platform/export_local_file.dart';
import 'package:navo/platform/open_local_file.dart';
import 'package:navo/settings/download_coordinator.dart';
import 'package:navo/settings/download_manager_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final date = DateTime(2026, 11, 1, 10, 55, 12);

  setUp(() {
    Intl.defaultLocale = 'zh_CN';
  });

  test('original unicode, spaces, emoji and true numeric names survive', () {
    for (final name in [
      '项目 报价单📄.pdf',
      '20261101_105512_123456.pdf',
      '123456.zip',
    ]) {
      final result = resolveDownloadName(originalFileName: name, date: date);
      expect(result.fileName, name);
      expect(result.originalFileName, name);
      expect(result.origin, DownloadNameOrigin.original);
    }
  });

  test('unsafe paths, reserved names and missing extensions are sanitized', () {
    expect(
      resolveDownloadName(
        originalFileName: '合同',
        mimeType: 'application/pdf',
      ).fileName,
      '合同.pdf',
    );
    expect(
      sanitizeExportFileName('a/b\\c:*?"<>|\x00.pdf'),
      'a_b_c________.pdf',
    );
    expect(sanitizeExportFileName('CON.txt'), '_CON.txt');
    expect(sanitizeExportFileName('CON .txt'), '_CON .txt');
    expect(sanitizeExportFileName('..'), 'file');
    expect(
      ensureFileNameExtension('archive.tar.gz', 'application/zip'),
      'archive.tar.gz',
    );
  });

  test('UTF8 limit preserves complete code points and compound extensions', () {
    for (final name in ['${'中文📄' * 150}.pdf', '${'😀' * 150}.tar.gz']) {
      final safe = sanitizeExportFileName(name);
      expect(utf8.encode(safe).length, lessThanOrEqualTo(240));
      expect(utf8.decode(utf8.encode(safe)), safe);
      expect(safe.runes, isNot(contains(0xfffd)));
      expect(safe, endsWith(name.endsWith('.tar.gz') ? '.tar.gz' : '.pdf'));
    }
  });

  test(
    'fallback is localized, readable and stable after ledger restore/retry',
    () {
      final name = resolveDownloadName(kind: 'video', date: date);
      expect(name.fileName, contains('2026-11-01_105512.mp4'));
      expect(name.fileName, startsWith('视频_'));
      final record = DownloadRecord(
        key: const DownloadKey(1, 2),
        kind: DownloadMediaKind.video,
        fileName: name.fileName,
        nameOrigin: name.origin,
        updatedAt: date.millisecondsSinceEpoch,
      );
      final restored = DownloadRecord.fromJson(record.toJson())!;
      expect(
        restored.copyWith(transferState: DownloadTransferState.queued).fileName,
        name.fileName,
      );
      expect(restored.nameOrigin, DownloadNameOrigin.generated);
    },
  );

  test(
    'source metadata wins over music title and retains timestamp originals',
    () {
      final message = <String, dynamic>{
        '@type': 'message',
        'content': {
          '@type': 'messageAudio',
          'audio': {
            'title': 'Display title',
            'file_name': '20261101_105512_123456',
            'mime_type': 'audio/flac',
            'audio': {'id': 42},
          },
        },
      };
      final resolved = DownloadManagerController.nameFromMessage(
        message,
        date: date,
      );
      expect(resolved.fileName, '20261101_105512_123456.flac');
      expect(resolved.origin, DownloadNameOrigin.original);
      expect(
        DownloadManagerController.messageContainsFile(message, 42),
        isTrue,
      );
      expect(
        DownloadManagerController.messageContainsFile(message, 43),
        isFalse,
      );
      expect(
        DownloadManagerController.nameFromMessage({
          'content': {'@type': 'messagePhoto'},
        }, date: date).origin,
        DownloadNameOrigin.generated,
      );
    },
  );

  test(
    'legacy records keep every location/state and have explicit provenance',
    () {
      final record = DownloadRecord.fromJson({
        'version': 2,
        'account_slot': 2,
        'file_id': 9,
        'kind': 'document',
        'file_name': '20261101_105512_123456.pdf',
        'transfer_state': 'completed',
        'offline_state': 'available',
        'export_state': 'exported',
        'tdlib_cached_path': '/cache/hash',
        'offline_path': '/offline/2/9/old.pdf',
        'exported_path': 'content://downloads/9',
        'chat_id': 3,
        'message_id': 4,
      })!;
      expect(record.nameOrigin, DownloadNameOrigin.legacy);
      final updated = record.copyWith(
        fileName: '报告.pdf',
        originalFileName: '报告.pdf',
        nameOrigin: DownloadNameOrigin.original,
        exportedFileName: '旧名称.pdf',
      );
      final restored = DownloadRecord.fromJson(updated.toJson())!;
      expect(restored.tdlibCachedPath, record.tdlibCachedPath);
      expect(restored.offlinePath, record.offlinePath);
      expect(restored.exportedPath, record.exportedPath);
      expect(restored.exportedFileName, '旧名称.pdf');
      expect(restored.offlineState, record.offlineState);
      expect(restored.transferState, record.transferState);
      expect(restored.exportState, record.exportState);
    },
  );

  test(
    'late recovery rejects deleted, hidden, different account/reference or resolved records',
    () {
      const captured = DownloadRecord(
        key: DownloadKey(2, 9),
        kind: DownloadMediaKind.document,
        chatId: 3,
        messageId: 4,
      );
      expect(
        canApplyRecoveredDownloadName(captured, captured.copyWith(total: 999)),
        isTrue,
      );
      for (final current in [
        null,
        captured.copyWith(historyVisible: false),
        captured.copyWith(messageId: 5),
        captured.copyWith(chatId: 5),
        captured.copyWith(nameOrigin: DownloadNameOrigin.original),
        const DownloadRecord(
          key: DownloadKey(3, 9),
          kind: DownloadMediaKind.document,
          chatId: 3,
          messageId: 4,
        ),
      ]) {
        expect(canApplyRecoveredDownloadName(captured, current), isFalse);
      }
    },
  );

  test(
    'recovery bounds concurrency, deduplicates and defers transient failures',
    () async {
      final queue = DownloadNameRecoveryQueue<int>(retryDelay: Duration.zero);
      final gates = List.generate(4, (_) => Completer<void>());
      final calls = <int>[];
      final futures = [
        for (var i = 0; i < 4; i++)
          queue.schedule(i, () async {
            calls.add(i);
            await gates[i].future;
          }),
      ];
      final duplicate = queue.schedule(0, () async {
        fail('duplicate');
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, [0, 1]);
      gates[0].complete();
      await futures[0];
      await duplicate;
      await Future<void>.delayed(Duration.zero);
      expect(calls, [0, 1, 2]);
      gates[1].complete();
      await futures[1];
      await Future<void>.delayed(Duration.zero);
      gates[2].complete();
      gates[3].complete();
      await Future.wait(futures);
      final cooldown = DownloadNameRecoveryQueue<int>();
      var count = 0;
      await cooldown.schedule(1, () async {
        count++;
        throw const SocketException('offline');
      });
      await cooldown.schedule(1, () async {
        count++;
      });
      expect(count, 1);
    },
  );

  test(
    'native response supports old strings, actual names and cancellation',
    () {
      expect(
        decodeExportLocalFileResult('content://downloads/42').status,
        ExportLocalFileStatus.exported,
      );
      final response = decodeExportLocalFileResult({
        'location': 'content://downloads/42',
        'fileName': '报告 (1).pdf',
      });
      expect(response.fileName, '报告 (1).pdf');
      expect(
        decodeExportLocalFileResult(null).status,
        ExportLocalFileStatus.cancelled,
      );
    },
  );

  test(
    'concurrent same-name open/share staging never overwrites across accounts',
    () async {
      final root = await Directory.systemTemp.createTemp('navo-name-test-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => root.path);
      try {
        final first = await File(
          '${root.path}/account1',
        ).writeAsBytes([1, 2, 3]);
        final second = await File(
          '${root.path}/account2',
        ).writeAsBytes([4, 5, 6]);
        final paths = await Future.wait([
          stageNamedLocalFile(first.path, '合同.pdf'),
          stageNamedLocalFile(second.path, '合同.pdf'),
        ]);
        expect(paths[0], isNot(paths[1]));
        expect(paths.every((path) => path!.endsWith('/合同.pdf')), isTrue);
        expect(await File(paths[0]!).readAsBytes(), [1, 2, 3]);
        expect(await File(paths[1]!).readAsBytes(), [4, 5, 6]);
        expect(await first.readAsBytes(), [1, 2, 3]);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      }
    },
  );
  test('legacy export destinations expose only known actual basenames', () {
    expect(
      exportedNameFromLocation(
        'file:///Downloads/%E6%97%A7%E6%8A%A5%E5%91%8A.pdf',
      ),
      '旧报告.pdf',
    );
    expect(exportedNameFromLocation('/Downloads/old name.pdf'), 'old name.pdf');
    expect(exportedNameFromLocation('content://downloads/42'), isNull);
    expect(exportedNameFromLocation('photos://recents'), isNull);
    expect(
      exportedNameFromLocation(r'C:\Users\Test\Downloads\报告.pdf'),
      '报告.pdf',
    );
    expect(exportedNameFromLocation(r'\\server\Downloads\报告.pdf'), '报告.pdf');
  });
  test('generated recovery clears a provisional original name', () {
    const item = DownloadItem(
      fileId: 1,
      fileName: 'old.pdf',
      originalFileName: 'old.pdf',
      downloaded: 0,
      total: 1,
      isActive: false,
      isCompleted: true,
      isPaused: false,
    );
    final renamed = item.copyWith(
      fileName: '文件_2026-11-01_105512.pdf',
      originalFileName: null,
      nameOrigin: DownloadNameOrigin.generated,
    );
    expect(renamed.originalFileName, isNull);
    expect(item.copyWith(downloaded: 1).originalFileName, 'old.pdf');
  });
}
