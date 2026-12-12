import 'dart:convert';
//
//  open_local_file_test.dart
//
//  Unit tests for MIME inference and missing-file open mapping.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/open_local_file.dart';

void main() {
  test(
    'Windows open treats shell characters and smart quotes as filename data',
    () {
      const path = r"C:\Downloads\合同 ‘草稿’ 'final' $(whoami) `name` &.pdf";
      final command = windowsOpenLocalFileCommand(path);
      final encoded = RegExp(
        "FromBase64String\\('([A-Za-z0-9+/=]+)'\\)",
      ).firstMatch(command)!.group(1)!;
      expect(utf8.decode(base64Decode(encoded)), path);
      expect(command, startsWith('Invoke-Item -LiteralPath '));
      expect(command, isNot(contains(r'$(whoami)')));
      expect(command, isNot(contains('`name`')));
    },
  );

  group('inferMimeType', () {
    test('prefers explicit mimeType', () {
      expect(
        inferMimeType(
          mimeType: 'application/pdf',
          fileName: 'notes.docx',
          path: '/tmp/notes.docx',
        ),
        'application/pdf',
      );
    });

    test('infers from fileName extension', () {
      expect(inferMimeType(fileName: 'report.PDF'), 'application/pdf');
      expect(
        inferMimeType(fileName: 'sheet.xlsx'),
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      expect(inferMimeType(fileName: 'archive.zip'), 'application/zip');
      expect(inferMimeType(fileName: 'photo.jpeg'), 'image/jpeg');
    });

    test('falls back to path extension', () {
      expect(
        inferMimeType(path: r'C:\cache\abc123.docx'),
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
    });

    test('returns null without extension', () {
      expect(inferMimeType(fileName: 'README'), isNull);
      expect(inferMimeType(path: '/tdlib/documents/hash'), isNull);
    });
  });

  group('ensureFileNameExtension', () {
    test('appends extension from mime when missing', () {
      expect(
        ensureFileNameExtension('report', 'application/pdf'),
        'report.pdf',
      );
      expect(
        ensureFileNameExtension(
          'sheet',
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ),
        'sheet.xlsx',
      );
    });

    test('keeps existing extension', () {
      expect(
        ensureFileNameExtension('report.pdf', 'application/pdf'),
        'report.pdf',
      );
    });

    test('returns name unchanged when mime unknown', () {
      expect(
        ensureFileNameExtension('blob', 'application/octet-stream'),
        'blob',
      );
    });

    test('supports preparing TDLib hash paths for open via preferred name', () {
      // Mobile open copies hash paths to this preferred display name first.
      expect(
        ensureFileNameExtension('invoice', 'application/pdf'),
        'invoice.pdf',
      );
      expect(ensureFileNameExtension('photo', 'image/jpeg'), 'photo.jpg');
    });
  });

  group('inferUti', () {
    test('maps common mime to UTI', () {
      expect(inferUti(mimeType: 'application/pdf'), 'com.adobe.pdf');
      expect(inferUti(fileName: 'clip.mp4'), 'public.mpeg-4');
    });
  });

  group('openLocalFile', () {
    test('returns missing when path does not exist', () async {
      final result = await openLocalFile(
        path: '/tmp/navo_open_local_file_definitely_missing_12345.bin',
        fileName: 'missing.bin',
        mimeType: 'application/octet-stream',
        allowShareFallback: false,
      );
      expect(result.status, OpenLocalFileStatus.missing);
      expect(result.isSuccess, isFalse);
    });
  });
}
