import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/community_passport/badge_media_import.dart';
import 'package:navo/community_passport/badge_media_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const root =
      'https://db.example/storage/v1/object/public/community-badge-art/772af082-b421-4648-ba4a-60b5407725a2/artwork';
  test('only published immutable artwork can infer a sibling media URL', () {
    for (final ext in ['gif', 'webp', 'json', 'mp4', 'webm']) {
      expect(badgeMediaUri('$root.$ext.png').toString(), '$root.$ext');
    }
    for (final suffix in [
      '.png',
      '.exe.png',
      '.mp4.png?token=x',
      '.mp4.png#x',
    ]) {
      expect(badgeMediaUri(root + suffix), isNull);
    }
    const cover = 'https://db.example/private/abc/emblem.png?token=A';
    const draft = 'https://db.example/private/abc/motion.webm?token=B';
    expect(badgeMediaUri(cover), isNull);
    expect(badgeMediaUri(cover, draft: draft).toString(), draft);
    expect(
      badgeMediaUri(cover, draft: draft.replaceFirst('abc', 'other')),
      isNull,
    );
    expect(
      badgeMediaUri(cover, draft: draft.replaceFirst('db.example', 'other')),
      isNull,
    );
  });
  const lottie =
      '{"v":"5.5.0","fr":30,"ip":0,"op":30,"w":96,"h":96,"layers":[{"ty":1,"ind":1,"nm":"Blue","sw":96,"sh":96,"sc":"#3080ef","ip":0,"op":30,"st":0,"ks":{"o":{"a":0,"k":100},"p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"a":{"a":0,"k":[0,0]}}}]}';
  test(
    'Telegram gzip and JSON preserve one vector animation with a PNG cover',
    () async {
      final json = utf8.encode(lottie);
      for (final ext in ['tgs', 'json']) {
        final data = ext == 'tgs'
            ? Uint8List.fromList(gzip.encode(json))
            : json;
        final ref = await BadgeMediaImport.read(
          XFile.fromData(data, name: 'sample.$ext'),
        );
        expect(ref.mediaKind, 'json');
        expect(ref.mediaBytes, orderedEquals(json));
        expect(ref.dataUrl, startsWith('data:image/png;base64,'));
      }
    },
  );
  test('SVG gets an HD raster without retaining any executable markup', () async {
    final ref = await BadgeMediaImport.read(
      XFile.fromData(
        utf8.encode(
          '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"><circle cx="20" cy="20" r="14" fill="red"/></svg>',
        ),
        name: 'shape.svg',
      ),
    );
    expect(ref.mediaKind, 'hd');
    expect(ByteData.sublistView(ref.mediaBytes!).getUint32(16), 1200);
    await expectLater(
      BadgeMediaImport.read(
        XFile.fromData(
          utf8.encode('<svg><image href="https://example.org/source"/></svg>'),
          name: 'unsafe.svg',
        ),
      ),
      throwsFormatException,
    );
  });
  test(
    'animated inputs retain the complete source and video encoding strips audio',
    () async {
      final gif = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
      );
      final ref = await BadgeMediaImport.read(
        XFile.fromData(gif, name: 'a.gif'),
      );
      expect(ref.mediaBytes, orderedEquals(gif));
      expect(ref.mediaKind, 'gif');
      final cmd = BadgeMediaImport.videoArgs(
        '/movie.mov',
        'mov',
        'cover.png',
        'out.mp4',
        keepWebm: false,
      );
      expect(
        cmd,
        containsAll([
          '-an',
          '-map_metadata',
          'libx264',
          'cover.png',
          'out.mp4',
        ]),
      );
    },
  );
  final dir = Platform.environment['NAVO_BADGE_TEST_MEDIA'];
  if (dir != null)
    test(
      'real codec fixtures preserve animation and supply video covers',
      () async {
        for (final ext in ['gif', 'webp', 'apng']) {
          final path = '$dir/source.$ext';
          expect(
            BadgeMediaImport.animationKind(await File(path).readAsBytes()),
            ext,
          );
          if (ext != 'apng')
            expect((await BadgeMediaImport.read(XFile(path))).mediaKind, ext);
        }
        for (final ext in ['mov', 'mp4', 'webm', 'apng']) {
          final path = '$dir/source.$ext';
          final args = BadgeMediaImport.inputArgs(path, ext);
          final info = await Process.run('ffprobe', [
            '-v',
            'error',
            '-print_format',
            'json',
            '-show_format',
            '-show_streams',
            ...args,
          ]);
          expect(info.exitCode, 0, reason: info.stderr.toString());
          final encode = await Process.run(
            'ffmpeg',
            BadgeMediaImport.videoArgs(
              path,
              ext,
              '$dir/$ext.png',
              '$dir/$ext.mp4',
              keepWebm: ext == 'webm',
            ),
          );
          expect(encode.exitCode, 0, reason: encode.stderr.toString());
          expect(await File('$dir/$ext.png').length(), greaterThan(45));
        }
      },
    );
}
