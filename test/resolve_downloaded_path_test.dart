//
//  resolve_downloaded_path_test.dart
//
//  Unit tests for path resolution order and Windows Explorer select args.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/resolve_downloaded_path.dart';

void main() {
  group('windowsExplorerSelectArgs', () {
    test('splits /select, and path into two argv elements', () {
      expect(
        windowsExplorerSelectArgs(r'C:\Users\me\Docs\report.pdf'),
        ['/select,', r'C:\Users\me\Docs\report.pdf'],
      );
    });

    test('normalizes forward slashes', () {
      expect(
        windowsExplorerSelectArgs('C:/cache/file with spaces.docx'),
        ['/select,', r'C:\cache\file with spaces.docx'],
      );
    });

    test('does not wrap path in quotes inside a single argv', () {
      final args = windowsExplorerSelectArgs(r'D:\a,b\c.txt');
      expect(args.length, 2);
      expect(args.first, '/select,');
      expect(args.last.contains('"'), isFalse);
    });
  });

  group('resolveExistingDownloadedPath', () {
    test('prefers hintPath when it exists', () async {
      final path = await resolveExistingDownloadedPath(
        fileId: 42,
        hintPath: '/tmp/hint.bin',
        pathExists: (p) => p == '/tmp/hint.bin',
      );
      expect(path, '/tmp/hint.bin');
    });

    test('skips missing hintPath and returns null for zero fileId', () async {
      final path = await resolveExistingDownloadedPath(
        fileId: 0,
        hintPath: '/tmp/missing.bin',
        pathExists: (_) => false,
      );
      expect(path, isNull);
    });

    test('returns null for zero fileId even when hint exists', () async {
      final path = await resolveExistingDownloadedPath(
        fileId: 0,
        hintPath: '/tmp/any.bin',
        pathExists: (_) => true,
      );
      expect(path, isNull);
    });
  });
}
