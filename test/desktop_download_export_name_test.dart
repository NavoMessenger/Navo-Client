import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/export_local_file.dart';

void main() {
  testWidgets(
    'desktop export preserves original name, extension, collisions and bytes',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp(
          'navo-desktop-export-',
        );
        const provider = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(provider, (call) async => root.path);
        try {
          final source = await File(
            '${root.path}/tdlib-hash',
          ).writeAsBytes([1, 3, 5, 7]);
          final first = await exportLocalFile(
            context,
            path: source.path,
            fileName: '项目 报价📄',
            mimeType: 'application/pdf',
          );
          final duplicates = await Future.wait(
            List.generate(
              2,
              (_) => exportLocalFile(
                context,
                path: source.path,
                fileName: '项目 报价📄',
                mimeType: 'application/pdf',
              ),
            ),
          );
          expect(first.status, ExportLocalFileStatus.exported);
          expect(first.fileName, '项目 报价📄.pdf');
          expect(duplicates.map((result) => result.fileName).toSet(), {
            '项目 报价📄 (1).pdf',
            '项目 报价📄 (2).pdf',
          });
          final numeric = await exportLocalFile(
            context,
            path: source.path,
            fileName: '20261101_105512_123456.pdf',
            mimeType: 'application/pdf',
          );
          expect(numeric.fileName, '20261101_105512_123456.pdf');
          for (final result in [first, ...duplicates, numeric]) {
            expect(await File(result.location!).readAsBytes(), [1, 3, 5, 7]);
          }
          expect(await source.readAsBytes(), [1, 3, 5, 7]);
        } finally {
          messenger.setMockMethodCallHandler(provider, null);
          await root.delete(recursive: true);
        }
      });
    },
    skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux),
  );
}
