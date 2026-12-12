import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/gallery/motion_photo_parser.dart';

List<int> box(String type, List<int> data) => [
  ...(ByteData(4)..setUint32(0, data.length + 8)).buffer.asUint8List(),
  ...ascii.encode(type),
  ...data,
];
final video = [
  ...box('ftyp', [...ascii.encode('isom'), 0, 0, 0, 0]),
  ...box(
    'moov',
    box(
      'trak',
      box('mdia', box('hdlr', [...List.filled(8, 0), ...ascii.encode('vide')])),
    ),
  ),
  ...box('mdat', List.filled(24, 42)),
];
String xmp({
  int? videoLength,
  String camera = 'C',
  String container = 'D',
  String item = 'I',
  String flag = '1',
  bool gainmap = false,
}) =>
    '''<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:$camera="http://ns.google.com/photos/1.0/camera/" xmlns:$container="http://ns.google.com/photos/1.0/container/" xmlns:$item="http://ns.google.com/photos/1.0/container/item/" $camera:MotionPhoto="$flag"><$container:Directory><rdf:Seq><rdf:li rdf:parseType="Resource"><$container:Item $item:Mime="image/jpeg" $item:Semantic="Primary" $item:Padding="0"/></rdf:li>${gainmap ? '<rdf:li><$container:Item $item:Mime="image/jpeg" $item:Semantic="GainMap" $item:Length="10"/></rdf:li>' : ''}<rdf:li><$container:Item $item:Mime="video/mp4" $item:Semantic="MotionPhoto" $item:Length="${videoLength ?? video.length}"/></rdf:li></rdf:Seq></$container:Directory></rdf:Description></rdf:RDF></x:xmpmeta>''';
List<int> jpeg(String packet, {bool appendVideo = true, bool gainmap = false}) {
  final app1 = [
    ...ascii.encode('http://ns.adobe.com/xap/1.0/'),
    0,
    ...utf8.encode(packet),
  ];
  return [
    0xff,
    0xd8,
    0xff,
    0xe1,
    (app1.length + 2) >> 8,
    (app1.length + 2) & 255,
    ...app1,
    0xff,
    0xd9,
    if (gainmap) ...List.filled(10, 12),
    if (appendVideo) ...video,
  ];
}

void main() {
  late Directory temp;
  setUp(
    () async => temp = await Directory.systemTemp.createTemp('motion_test_'),
  );
  tearDown(() async => temp.delete(recursive: true));
  Future<File> fixture(List<int> data) async =>
      File('${temp.path}/image').writeAsBytes(data);

  test(
    'JPEG: namespace aliases, gainmap, exact streaming extraction',
    () async {
      final file = await fixture(
        jpeg(
          xmp(
            camera: 'Photo',
            container: 'Files',
            item: 'Entry',
            gainmap: true,
          ),
          gainmap: true,
        ),
      );
      final range = await detectMotionPhoto(file.path);
      expect(range, isNotNull);
      expect(range!.length, video.length);
      final out = '${temp.path}/video.mp4';
      await extractMotionPhoto(file.path, range, out);
      expect(await File(out).readAsBytes(), video);
    },
  );
  for (final brand in ['heic', 'avif']) {
    test('$brand primary container with final mpvd', () async {
      final file = await fixture([
        ...box('ftyp', [...ascii.encode(brand), 0, 0, 0, 0]),
        ...box('mdat', utf8.encode(xmp())),
        ...box('mpvd', video),
      ]);
      expect((await detectMotionPhoto(file.path))?.length, video.length);
    });
  }
  test('plain photo and stale metadata never become motion video', () async {
    expect(
      await detectMotionPhoto((await fixture([0xff, 0xd8, 0xff, 0xd9])).path),
      isNull,
    );
    expect(
      await detectMotionPhoto(
        (await fixture(jpeg(xmp(), appendVideo: false))).path,
      ),
      isNull,
    );
  });
  test(
    'reject disabled flag, wrong namespace, legacy-only and huge lengths',
    () async {
      for (final packet in [
        xmp(flag: '0'),
        xmp().replaceAll('photos/1.0/camera/', 'invalid/'),
        xmp().replaceAll('MotionPhoto="1"', 'MicroVideo="1"'),
        xmp(videoLength: 999999999),
      ]) {
        expect(
          await detectMotionPhoto((await fixture(jpeg(packet))).path),
          isNull,
        );
      }
    },
  );
  test('reject truncated video and invalid ISO box lengths', () async {
    final data = jpeg(xmp());
    expect(
      await detectMotionPhoto(
        (await fixture(data.sublist(0, data.length - 5))).path,
      ),
      isNull,
    );
    expect(
      await detectMotionPhoto(
        (await fixture([
          ...box('ftyp', ascii.encode('heic0000')),
          0,
          0,
          0,
          1,
          ...ascii.encode('mpvd'),
        ])).path,
      ),
      isNull,
    );
  });
  test('HEIF mpvd must be final and must agree with XMP', () async {
    for (final data in [
      [
        ...box('ftyp', ascii.encode('heic0000')),
        ...box('mdat', utf8.encode(xmp(videoLength: video.length - 1))),
        ...box('mpvd', video),
      ],
      [
        ...box('ftyp', ascii.encode('heic0000')),
        ...box('mdat', utf8.encode(xmp())),
        ...box('mpvd', video),
        ...box('free', []),
      ],
    ]) {
      expect(await detectMotionPhoto((await fixture(data)).path), isNull);
    }
  });
}
