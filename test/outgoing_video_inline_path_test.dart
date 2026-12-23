import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/inline_animation_file.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('empty completed animation falls back to the TDLib download', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navo-empty-animation-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final source = await File('${directory.path}/empty.mp4').create();
    final result = await resolveInlineAnimationFile(
      TdFileRef(id: 42, localPath: source.path, localIsCompleted: true),
      allowUploadingLocalPath: false,
      downloadPath: (_) async => '/tdlib/recovered.mp4',
    );
    expect(result, '/tdlib/recovered.mp4');
  });

  test('TDLib records the sender upload path on the video file', () {
    final file = TDParse.fileRef({
      '@type': 'file',
      'id': 42,
      'local': {
        '@type': 'localFile',
        'path': '/local/send/video.mp4',
        'is_downloading_completed': false,
      },
      'remote': {'@type': 'remoteFile', 'is_uploading_active': true},
    });
    expect(file?.localPath, '/local/send/video.mp4');
    expect(file?.localIsCompleted, isFalse);
    expect(file?.localIsUploadSource, isTrue);
  });

  test('a received partial download is not treated as an upload source', () {
    final file = TDParse.fileRef({
      '@type': 'file',
      'id': 43,
      'local': {
        '@type': 'localFile',
        'path': '/local/partial/video.mp4',
        'is_downloading_completed': false,
      },
      'remote': {
        '@type': 'remoteFile',
        'is_uploading_active': false,
        'is_uploading_completed': true,
      },
    });
    expect(file?.localIsUploadSource, isFalse);
  });

  test(
    'sender upload plays locally and a stale path falls back to TDLib',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-inline-video-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = File('${directory.path}/upload.mp4');
      await source.writeAsBytes([0, 0, 0, 0]);
      final file = TdFileRef(id: 42, localPath: source.path);
      var downloadCalls = 0;
      Future<String?> download(int id) async {
        expect(id, 42);
        downloadCalls++;
        return '/tdlib/downloaded.mp4';
      }

      expect(
        await resolveInlineAnimationFile(
          file,
          allowUploadingLocalPath: true,
          downloadPath: download,
        ),
        source.path,
      );
      expect(downloadCalls, 0);
      expect(
        await resolveInlineAnimationFile(
          file,
          allowUploadingLocalPath: false,
          downloadPath: download,
        ),
        '/tdlib/downloaded.mp4',
      );
      await source.delete();
      expect(
        await resolveInlineAnimationFile(
          file,
          allowUploadingLocalPath: true,
          downloadPath: download,
        ),
        '/tdlib/downloaded.mp4',
      );
      expect(downloadCalls, 2);
    },
  );

  test('sendSucceeded can replace the file id without losing upload path', () {
    final pending = TdFileRef(
      id: 42,
      localPath: '/local/send/video.mp4',
      localIsUploadSource: true,
    );
    final confirmed = TdFileRef(id: 84);
    final retained = retainOutgoingVideoLocalPath(pending, confirmed);
    expect(retained.id, 84);
    expect(retained.localPath, pending.localPath);
    expect(retained.localIsUploadSource, isTrue);
  });

  test('a sent channel video keeps the original upload path provenance', () {
    final pending = TdFileRef(id: 42, localPath: '/local/send/video.mp4');
    final confirmed = TdFileRef(id: 84);
    final retained = retainOutgoingVideoLocalPath(
      pending,
      confirmed,
      previousWasSending: true,
    );
    expect(retained.localPath, pending.localPath);
    expect(retained.localIsUploadSource, isTrue);
  });

  test(
    'upload source plays even when a channel post is not marked outgoing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-channel-video-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = File('${directory.path}/upload.mp4');
      await source.writeAsBytes([0, 0, 0, 0]);
      final file = TdFileRef(
        id: 42,
        localPath: source.path,
        localIsUploadSource: true,
      );
      expect(
        await resolveInlineAnimationFile(
          file,
          allowUploadingLocalPath: false,
          downloadPath: (_) async => '/tdlib/downloaded.mp4',
        ),
        source.path,
      );
    },
  );

  test('historical channel upload uses its intact local original', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navo-channel-history-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final source = File('${directory.path}/post.mp4');
    await source.writeAsBytes(List<int>.filled(64, 1));
    final file = TDParse.fileRef({
      '@type': 'file',
      'id': 84,
      'size': 64,
      'local': {
        '@type': 'localFile',
        'path': source.path,
        'is_downloading_completed': false,
        'is_downloading_active': false,
        'downloaded_size': 0,
        'downloaded_prefix_size': 0,
      },
      'remote': {
        '@type': 'remoteFile',
        'is_uploading_active': false,
        'is_uploading_completed': true,
      },
    })!;
    expect(file.localIsUploadSource, isFalse);
    expect(
      await resolveInlineAnimationFile(
        file,
        allowUploadingLocalPath: false,
        allowChannelUploadSource: true,
        downloadPath: (_) async => '/tdlib/downloaded.mp4',
      ),
      source.path,
    );
  });

  test('channel partial cache cannot masquerade as upload original', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navo-channel-partial-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final partial = File('${directory.path}/partial.mp4');
    await partial.writeAsBytes(List<int>.filled(32, 1));
    Future<String?> resolve(TdFileRef candidate) => resolveInlineAnimationFile(
      candidate,
      allowUploadingLocalPath: false,
      allowChannelUploadSource: true,
      downloadPath: (_) async => '/tdlib/downloaded.mp4',
    );
    expect(
      await resolve(
        TdFileRef(
          id: 84,
          localPath: partial.path,
          remoteIsUploadCompleted: true,
          size: 64,
        ),
      ),
      '/tdlib/downloaded.mp4',
    );
    await partial.writeAsBytes(List<int>.filled(64, 1));
    expect(
      await resolve(
        TdFileRef(
          id: 84,
          localPath: partial.path,
          remoteIsUploadCompleted: true,
          localDownloadedPrefixSize: 16,
          size: 64,
        ),
      ),
      '/tdlib/downloaded.mp4',
    );
  });

  test('confirmed sender video prefers a completed TDLib copy', () async {
    final directory = await Directory.systemTemp.createTemp('navo-sent-video-');
    addTearDown(() => directory.delete(recursive: true));
    final source = File('${directory.path}/upload.mp4');
    await source.writeAsBytes([0, 0, 0, 0]);
    final file = TdFileRef(id: 84, localPath: source.path);
    var downloaded = false;

    expect(
      await resolveInlineAnimationFile(
        file,
        allowUploadingLocalPath: true,
        preferCompletedPath: true,
        completedPath: (id) async {
          expect(id, 84);
          return '/tdlib/complete.mp4';
        },
        downloadPath: (_) async {
          downloaded = true;
          return null;
        },
      ),
      '/tdlib/complete.mp4',
    );
    expect(downloaded, isFalse);
  });
}
