import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/gallery/live_photo_files.dart';
import 'package:navo/chat/gallery/live_photo_service.dart';
import 'package:navo/chat/media_send_prepare.dart';

import 'motion_photo_parser_test.dart' as fixtures;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LivePhotoSession session;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('live_session_');
    session = LivePhotoSession(temporaryDirectory: () async => temp);
  });
  tearDown(() async {
    session.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    if (await temp.exists()) await temp.delete(recursive: true);
  });
  Future<LivePhotoSource> source(String name) async {
    final file = await File(
      '${temp.path}/$name.jpg',
    ).writeAsBytes(fixtures.jpeg(fixtures.xmp()));
    return LivePhotoSource(path: file.path);
  }

  test(
    'motion is opt-in and independent choices persist across inspections',
    () async {
      final first = await source('a'), second = await source('b');
      await Future.wait([session.inspect(first), session.inspect(second)]);
      expect(session.enabled(first), isFalse);
      expect(session.enabled(second), isFalse);
      session.setEnabled(first, true);
      await session.inspect(first);
      expect(session.enabled(first), isTrue);
      expect(session.enabled(second), isFalse);
      session.setEnabled(first, false);
      expect(session.enabled(first), isFalse);
    },
  );
  test(
    'export remains a video, mixed paths keep photo/video classification',
    () async {
      final photo = await source('a');
      final video = await session.video(photo);
      expect(await video.readAsBytes(), fixtures.video);
      expect(classifyLocalMedia(video.path), ComposerLocalMediaKind.video);
      expect(classifyLocalMedia(photo.path!), ComposerLocalMediaKind.photo);
      expect((await session.video(photo)).path, video.path);
      final cache = OutgoingMediaGeometryCache();
      final geometry = normalizeOutgoingMediaGeometry(
        encodedWidth: 1080,
        encodedHeight: 1920,
        durationMilliseconds: 3000,
        source: OutgoingMediaProbeSource.fvpContainer,
      )!;
      cache.remember(
        video.path,
        kind: ComposerLocalMediaKind.video,
        geometry: geometry,
      );
      final content = await buildOutgoingVideoContent(
        video.path,
        geometryCache: cache,
      );
      expect(content['@type'], 'inputMessageVideo');
      expect(content['video']['duration'], 3);
      cache.remember(
        photo.path!,
        kind: ComposerLocalMediaKind.photo,
        geometry: geometry,
      );
      expect(
        (await buildOutgoingPhotoContent(
          photo.path!,
          geometryCache: cache,
        ))['@type'],
        'inputMessagePhoto',
      );
    },
  );
  test('file replacement invalidates detection cache', () async {
    final photo = await source('a');
    expect(await session.inspect(photo), isTrue);
    await File(photo.path!).writeAsBytes([0xff, 0xd8, 0xff, 0xd9]);
    expect(await session.inspect(photo), isFalse);
    expect(session.isLive(photo), isFalse);
  });
  test(
    'cancel cleans exports, transfer retains retry input until release',
    () async {
      final first = await source('a'), second = await source('b');
      final files = await Future.wait([
        session.video(first),
        session.video(second),
      ]);
      session.transfer([files[1].path]);
      session.dispose();
      session = LivePhotoSession(temporaryDirectory: () async => temp);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(await files[0].exists(), isFalse);
      expect(await files[1].exists(), isTrue);
      await LivePhotoFiles.release(files[1].path);
      expect(await files[1].exists(), isFalse);
    },
  );
  test('failed motion export is retryable without changing mode', () async {
    session.dispose();
    var calls = 0;
    session = LivePhotoSession(
      temporaryDirectory: () async {
        if (calls++ == 0) throw const FileSystemException('Temporary failure');
        return temp;
      },
    );
    final photo = await source('a');
    expect(await session.inspect(photo), isTrue);
    session.setEnabled(photo, true);
    await expectLater(
      session.video(photo),
      throwsA(isA<FileSystemException>()),
    );
    expect(session.enabled(photo), isTrue);
    expect(await (await session.video(photo)).exists(), isTrue);
  });
}
