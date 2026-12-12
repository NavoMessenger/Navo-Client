import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> fileState({
  required bool completed,
  String path = '/missing/source.mp4',
  bool canDownload = true,
  bool active = false,
  String remoteId = 'remote-file-id',
  bool remoteReady = true,
}) => {
  '@type': 'file',
  'id': 77,
  'local': {
    'path': path,
    'can_be_downloaded': canDownload,
    'is_downloading_active': active,
    'is_downloading_completed': completed,
  },
  'remote': {'id': remoteId, 'is_uploading_completed': remoteReady},
};

void main() {
  test(
    'visual lookup uses completed attachment paths without TDLib queries',
    () async {
      final folder = await Directory.systemTemp.createTemp('td-visual-seed-');
      addTearDown(() => folder.delete(recursive: true));
      final file = await File(
        '${folder.path}/sticker.webp',
      ).writeAsString('image');
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          fail('an attachment with a usable file must not call TDLib');
        },
      );
      final center = TdFileCenter.forTesting(client);
      addTearDown(center.clearAllCachedPaths);
      final ref = TdFileRef(
        id: 77,
        localPath: file.path,
        localIsCompleted: true,
      );
      expect(await center.visualPath(ref, accountSlot: 0), file.path);
      expect(center.peekCompletedPath(77, accountSlot: 0), file.path);
    },
  );

  test('download rejection keeps local-only attachments readable', () async {
    final folder = await Directory.systemTemp.createTemp(
      'td-local-attachment-',
    );
    addTearDown(() => folder.delete(recursive: true));
    final file = await File('${folder.path}/photo.jpg').writeAsString('image');
    final requests = <String>[];
    final client = TdClient.forTesting(
      clients: {0: 10},
      query: (query, _) async {
        final type = query['@type'] as String;
        requests.add(type);
        if (type == 'downloadFile') {
          throw TdError({'code': 400, 'message': 'File cannot be downloaded'});
        }
        return fileState(completed: true, path: file.path, canDownload: false);
      },
    );
    final center = TdFileCenter.forTesting(client);
    addTearDown(center.clearAllCachedPaths);
    expect(await center.path(77), file.path);
    expect(requests, ['downloadFile', 'getFile']);
  });

  test(
    'a cold display request starts download without awaiting getFile',
    () async {
      final folder = await Directory.systemTemp.createTemp('td-first-frame-');
      addTearDown(() => folder.delete(recursive: true));
      final file = await File(
        '${folder.path}/photo.jpg',
      ).writeAsString('image');
      final response = Completer<Map<String, dynamic>>();
      final requests = <Map<String, dynamic>>[];
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (query, _) {
          requests.add(query);
          return response.future;
        },
      );
      final center = TdFileCenter.forTesting(client);
      addTearDown(center.clearAllCachedPaths);
      final stream = center.progress(77, fetchInitial: false).listen((_) {});
      addTearDown(stream.cancel);
      final path = center.path(77, intent: MediaImageLoadIntent.thumbnail);
      expect(identical(path, center.path(77)), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((query) => query['@type']), ['downloadFile']);
      expect(requests.single['priority'], 32);
      response.complete(fileState(completed: false, active: true));
      await Future<void>.delayed(Duration.zero);
      client.applyUpdateForTesting({
        '@type': 'updateFile',
        '@client_id': 10,
        'file': fileState(completed: true, path: file.path),
      });
      expect(await path, file.path);
      expect(await center.path(77), file.path);
      expect(requests, hasLength(1));
    },
  );

  test('stopped downloads release partial paths and can resume', () async {
    final directory = await Directory.systemTemp.createTemp('td-partial-');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/partial.mp4',
    ).writeAsString('ab');
    final client = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (_, _) async => {},
    );
    final center = TdFileCenter.forTesting(client);
    addTearDown(center.clearAllCachedPaths);
    final events = <TdFileProgress>[];
    final closed = Completer<void>();
    final subscription = center
        .progress(77)
        .listen(events.add, onDone: closed.complete);
    addTearDown(subscription.cancel);

    void update(int clientId, {bool active = false, bool completed = false}) {
      client.applyUpdateForTesting({
        '@type': 'updateFile',
        '@client_id': clientId,
        'file': fileState(
          completed: completed,
          active: active,
          path: file.path,
        ),
      });
    }

    update(10, active: true);
    update(20, active: true);
    await Future<void>.delayed(Duration.zero);
    expect(center.activeDownloadCount, 2);
    expect(center.retainedPartialPathCount, 1);
    expect(events.single.isActive, isTrue);
    expect(events.single.path, file.path);

    update(10);
    update(20);
    await Future<void>.delayed(Duration.zero);
    expect(center.activeDownloadCount, 0);
    expect(center.retainedPartialPathCount, 0);
    expect(events, hasLength(2));
    expect(events.last.isActive, isFalse);
    expect(events.last.isCompleted, isFalse);

    update(10, active: true);
    update(10, completed: true);
    await closed.future;
    expect(events, hasLength(4));
    expect(events.last.isCompleted, isTrue);
    expect(center.cachedPath(77, accountSlot: 0), file.path);
    expect(center.cachedPath(77, accountSlot: 1), isNull);
    expect(center.activeDownloadCount, 0);
    expect(center.retainedPartialPathCount, 0);
  });

  test('playback receives a partial path without progress listeners', () async {
    final directory = await Directory.systemTemp.createTemp('td-playback-');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/partial.mp4',
    ).writeAsString('ab');
    final lookup = Completer<Map<String, dynamic>>();
    final client = TdClient.forTesting(
      clients: {0: 10},
      query: (_, _) => lookup.future,
    );
    final center = TdFileCenter.forTesting(client);
    addTearDown(center.clearAllCachedPaths);
    final playback = center.playbackPath(77);
    client.applyUpdateForTesting({
      '@type': 'updateFile',
      '@client_id': 10,
      'file': fileState(completed: false, active: true, path: file.path),
    });
    expect(await playback.timeout(const Duration(seconds: 1)), file.path);
    lookup.complete({});
  });

  test(
    'display cache peek avoids I/O while strict lookup drops stale path',
    () async {
      final directory = await Directory.systemTemp.createTemp('td-path-peek-');
      final file = File('${directory.path}/preview.jpg');
      await file.writeAsBytes(const <int>[1, 2, 3]);
      const fileId = 918273645;
      const slot = 92837465;
      final center = TdFileCenter.shared;

      expect(
        center.rememberCompletedPath(fileId, file.path, accountSlot: slot),
        isTrue,
      );
      await file.delete();

      // Painting may optimistically try the previously validated path and let
      // Image.file's errorBuilder recover without blocking the UI isolate.
      expect(center.peekCompletedPath(fileId, accountSlot: slot), file.path);
      // File actions retain strict validation and remove the stale cache entry.
      expect(center.cachedPath(fileId, accountSlot: slot), isNull);
      expect(center.peekCompletedPath(fileId, accountSlot: slot), isNull);

      await directory.delete(recursive: true);
    },
  );

  group('stale completed TDLib file classification', () {
    test('keeps a completed file only when its path is usable', () {
      expect(
        classifyTdFileAvailability(
          fileState(completed: true, path: '/cache/video.mp4'),
          isUsablePath: (path) => path == '/cache/video.mp4',
        ),
        TdFileAvailability.usableLocal,
      );
    });

    test('recovers a missing completed file from a ready remote copy', () {
      expect(
        classifyTdFileAvailability(
          fileState(completed: true),
          isUsablePath: (_) => false,
        ),
        TdFileAvailability.remoteRecoverable,
      );
    });

    test('does not reset unsafe or unavailable remote sources', () {
      final cases = [
        fileState(completed: true, canDownload: false),
        fileState(completed: true, remoteReady: false),
        fileState(completed: true, remoteId: ''),
        fileState(completed: true, remoteId: 'https://example.com/video.mp4'),
      ];
      for (final file in cases) {
        expect(
          classifyTdFileAvailability(file, isUsablePath: (_) => false),
          TdFileAvailability.staleCompletedLocal,
        );
      }
    });

    test('leaves ordinary downloadable partial files in download flow', () {
      expect(
        classifyTdFileAvailability(
          fileState(completed: false),
          isUsablePath: (_) => false,
        ),
        TdFileAvailability.partialLocal,
      );
    });
  });

  test('concurrent stale recovery callers share one operation', () async {
    final gate = TdFileRecoverySingleFlight();
    final release = Completer<void>();
    var calls = 0;
    Future<TdFileResolution> operation() async {
      calls++;
      await release.future;
      return TdFileResolution(
        availability: TdFileAvailability.partialLocal,
        file: fileState(completed: false),
        recovered: true,
      );
    }

    final first = gate.run('1:10:77', operation);
    final second = gate.run('1:10:77', operation);
    expect(identical(first, second), isTrue);
    expect(calls, 1);
    release.complete();
    expect((await first).recovered, isTrue);
    expect(await second, same(await first));
    expect(gate.activeCount, 0);
  });
}
