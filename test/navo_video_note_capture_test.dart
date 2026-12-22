import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/video_note_capture.dart';

void main() {
  late Directory temp;
  const desktop = 'camera_desktop_video_9123485666497.mp4';
  const ios =
      'image_picker_26F4CC0B-2A32-4AEE-93BC-744DC84B8211-20116-000001DD1EF6D12Ftrim.AA4F.MOV';
  const android = 'ec36e100-f11d-4cb4-88b8-91f3a713fe167400335.mp4';
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('navo-note-capture-');
  });
  tearDown(() => temp.delete(recursive: true));
  test(
    'camera inputs are removed after success, cancel, switch or encoding error',
    () async {
      for (final (platform, name) in [
        ('macos', desktop),
        ('windows', desktop),
        ('ios', ios),
        ('android', android),
      ]) {
        for (final result in ['send', 'cancel', 'switch', 'error']) {
          final raw = await File('${temp.path}/$name').writeAsBytes([1]);
          final export = withVideoNoteCapture(
            raw.path,
            () async {
              expect(await raw.exists(), true);
              if (result == 'error') throw const FormatException();
              return result == 'send' ? 'masked' : null;
            },
            operatingSystem: platform,
            temporaryDirectory: temp,
          );
          if (result == 'error') {
            await expectLater(export, throwsFormatException);
          } else {
            expect(await export, result == 'send' ? 'masked' : null);
          }
          expect(await raw.exists(), false);
        }
      }
    },
  );
  test(
    'no deletion outside the camera root or through links, even for matching names',
    () async {
      final album = await Directory('${temp.path}/album').create();
      final original = await File('${album.path}/$desktop').writeAsBytes([1]);
      final link = await Link('${temp.path}/$desktop').create(original.path);
      final dirLink = await Link('${temp.path}/link').create(album.path);
      final other = await File('${temp.path}/personal.mp4').writeAsBytes([2]);
      final differentPlugin = await File(
        '${temp.path}/$android',
      ).writeAsBytes([3]);
      for (final path in [
        original.path,
        link.path,
        '${dirLink.path}/$desktop',
        other.path,
        differentPlugin.path,
      ]) {
        await withVideoNoteCapture(
          path,
          () async {},
          operatingSystem: 'macos',
          temporaryDirectory: temp,
        );
      }
      expect(await original.readAsBytes(), [1]);
      expect(await link.exists(), true);
      expect(await other.readAsBytes(), [2]);
      expect(await differentPlugin.readAsBytes(), [3]);
    },
    skip: Platform.isWindows,
  );
}
