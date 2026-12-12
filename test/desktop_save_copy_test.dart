import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/desktop_save_copy.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-save-test-');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test(
    'macOS writes only the selected file and replaces its contents',
    () async {
      final source = File('${directory.path}/source.txt');
      final selected = File('${directory.path}/selected.txt');
      await source.writeAsString('complete download');
      await selected.writeAsString('old file');

      await copyToSelectedDesktopFile(source, selected.path, macOS: true);

      expect(await selected.readAsString(), 'complete download');
      expect(await source.readAsString(), 'complete download');
      expect(
        directory.listSync().map((entry) => entry.path).toList(),
        containsAll([source.path, selected.path]),
      );
      expect(directory.listSync(), hasLength(2));
    },
  );

  test('macOS creates a newly selected file without sibling files', () async {
    final source = File('${directory.path}/source.txt');
    final selected = File('${directory.path}/new.txt');
    await source.writeAsString('new download');

    await copyToSelectedDesktopFile(source, selected.path, macOS: true);

    expect(await selected.readAsString(), 'new download');
    expect(directory.listSync(), hasLength(2));
  });

  test(
    'Windows atomically replaces chosen file without touching old parts',
    () async {
      final source = File('${directory.path}/source.txt');
      final selected = File('${directory.path}/selected.txt');
      final userPart = File('${selected.path}.navo-part');
      await source.writeAsString('complete download');
      await selected.writeAsString('old file');
      await userPart.writeAsString('unrelated');

      await copyToSelectedDesktopFile(source, selected.path, macOS: false);

      expect(await selected.readAsString(), 'complete download');
      expect(await userPart.readAsString(), 'unrelated');
      expect(directory.listSync(), hasLength(3));
    },
  );

  test(
    'Windows creates a new selected file and removes the temporary copy',
    () async {
      final source = File('${directory.path}/source.txt');
      final selected = File('${directory.path}/new.txt');
      await source.writeAsString('new download');

      await copyToSelectedDesktopFile(source, selected.path, macOS: false);

      expect(await selected.readAsString(), 'new download');
      expect(directory.listSync(), hasLength(2));
    },
  );

  test('Windows rename failure retains the existing destination', () async {
    final source = File('${directory.path}/source.txt');
    await source.writeAsString('complete download');
    final destination = Directory('${directory.path}/selected.txt');
    await destination.create();

    await expectLater(
      copyToSelectedDesktopFile(source, destination.path, macOS: false),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destination.exists(), isTrue);
    expect(directory.listSync(), hasLength(2));
  });

  test('system Downloads uses Navo and numbers repeated names', () async {
    final source = File('${directory.path}/source.txt');
    await source.writeAsString('complete download');

    final first = await saveToDesktopDownloads(
      source,
      '报告.txt',
      downloadsDirectory: directory,
    );
    final second = await saveToDesktopDownloads(
      source,
      '报告.txt',
      downloadsDirectory: directory,
    );

    expect(first, endsWith('Navo${Platform.pathSeparator}报告.txt'));
    expect(second, endsWith('Navo${Platform.pathSeparator}报告 (1).txt'));
    expect(await File(first).readAsString(), 'complete download');
    expect(await File(second).readAsString(), 'complete download');
  });

  test('concurrent downloads reserve distinct names', () async {
    final source = File('${directory.path}/source.txt');
    await source.writeAsString('data');

    final paths = await Future.wait([
      saveToDesktopDownloads(source, 'same.txt', downloadsDirectory: directory),
      saveToDesktopDownloads(source, 'same.txt', downloadsDirectory: directory),
    ]);

    expect(paths.toSet(), hasLength(2));
    expect(await File(paths[0]).readAsString(), 'data');
    expect(await File(paths[1]).readAsString(), 'data');
  });
  test('repeated archives keep compound extensions intact', () async {
    final source = await File('${directory.path}/hash').writeAsBytes([7, 8, 9]);
    final first = await saveToDesktopDownloads(
      source,
      '备份.tar.gz',
      downloadsDirectory: directory,
    );
    final second = await saveToDesktopDownloads(
      source,
      '备份.tar.gz',
      downloadsDirectory: directory,
    );
    expect(first, endsWith('备份.tar.gz'));
    expect(second, endsWith('备份 (1).tar.gz'));
    expect(await File(first).readAsBytes(), [7, 8, 9]);
    expect(await File(second).readAsBytes(), [7, 8, 9]);
  });
}
