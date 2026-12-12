import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/video_player_view.dart';
import 'package:navo/media/media_download_coordinator.dart';
import 'package:navo/tdlib/td_image_loader.dart';

class _FileState implements VideoStreamFileState {
  _FileState(this.total);
  final int total;
  final updates = StreamController<TdFileProgress>.broadcast(sync: true);
  bool valid = true;
  Map<String, dynamic> file = {};
  @override
  bool get ownsAccount => valid;
  @override
  Stream<void> get accountChanges => const Stream.empty();
  @override
  Stream<TdFileProgress> get progress => updates.stream;
  @override
  Future<Map<String, dynamic>?> getFile() async => {'size': total, ...file};
  void emit(String path, int prefix, {int offset = 0}) {
    file = {
      'local': {
        'path': path,
        'is_downloading_completed': false,
        'is_downloading_active': true,
        'download_offset': offset,
        'downloaded_prefix_size': prefix,
      },
    };
    updates.add(
      TdFileProgress(
        fileId: 42,
        downloaded: prefix,
        prefixDownloaded: prefix,
        total: total,
        isActive: true,
        isCompleted: false,
        path: path,
        downloadOffset: offset,
      ),
    );
  }
}

void main() {
  test(
    'foreground seek supersedes background completion, then completion resumes',
    () async {
      final requests = <(int, int, int)>[];
      final background = Completer<Map<String, dynamic>?>();
      final media = MediaDownloadCoordinator.forTesting(
        download:
            (
              fileId, {
              required priority,
              required offset,
              required limit,
              required accountSlot,
            }) async {
              requests.add((priority, offset, limit));
              if (requests.length == 1) return background.future;
              return {'id': fileId};
            },
      );
      media.retain(42, accountSlot: 7);
      final whole = media.continueToCompletion(
        42,
        total: 10000000,
        accountSlot: 7,
      );
      await Future<void>.delayed(Duration.zero);
      await media.requestSeek(42, 9000000, 1000000, accountSlot: 7);
      expect(requests, [(24, 0, 0), (32, 9000000, 1000000)]);
      background.complete({'id': 42});
      expect(
        await whole,
        isNull,
      ); // superseded response cannot own current state
      await media.continueToCompletion(42, total: 10000000, accountSlot: 7);
      expect(requests.last, (24, 0, 0));
      await media.continueFrom(42, 5000000, accountSlot: 7);
      expect(requests.last, (32, 5000000, 0));
      media.release(42, accountSlot: 7);
    },
  );

  test(
    'managed download still suppresses all playback cursor changes',
    () async {
      var calls = 0;
      final media = MediaDownloadCoordinator.forTesting(
        download:
            (
              fileId, {
              required priority,
              required offset,
              required limit,
              required accountSlot,
            }) async {
              calls++;
              return null;
            },
      );
      media.beginManagedDownload(42, accountSlot: 7);
      await media.requestSeek(42, 100, 100, accountSlot: 7);
      await media.continueFrom(42, 100, accountSlot: 7);
      await media.requestPlaybackPrefix(42, accountSlot: 7);
      expect(calls, 0);
      media.endManagedDownload(42, accountSlot: 7);
    },
  );

  test('tail readiness never includes a hole before EOF', () {
    expect(
      videoTailIsReadable(
        total: 1000,
        tailStart: 900,
        downloadOffset: 800,
        prefix: 100,
      ),
      isFalse,
    );
    expect(
      videoTailIsReadable(
        total: 1000,
        tailStart: 900,
        downloadOffset: 800,
        prefix: 200,
      ),
      isTrue,
    );
    expect(
      videoTailIsReadable(
        total: 1000,
        tailStart: 900,
        downloadOffset: 950,
        prefix: 50,
      ),
      isFalse,
    );
  });

  test(
    'first bytes after warmup still play and adopt the late partial path',
    () async {
      const total = 4 * 1024 * 1024;
      final state = _FileState(total);
      final dir = await Directory.systemTemp.createTemp('navo-video-late-');
      final path = '${dir.path}/partial.mp4';
      final bytes = Uint8List(256 * 1024)..fillRange(0, 256 * 1024, 0x5a);
      final media = MediaDownloadCoordinator.forTesting(
        download:
            (
              fileId, {
              required priority,
              required offset,
              required limit,
              required accountSlot,
            }) async => {
              'size': total,
              'local': {'path': ''},
            },
      );
      final server = TdVideoStreamServer(
        42,
        accountSlot: 7,
        fileState: state,
        downloads: media,
      );
      final client = HttpClient();
      try {
        final uri = await server.start(); // no bytes during the 2s warmup
        expect(uri, isNotNull);
        final request = await client.getUrl(uri!);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-262143');
        final responseFuture = request.close();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await File(path).writeAsBytes(bytes);
        state.emit(path, bytes.length);
        final response = await responseFuture.timeout(
          const Duration(seconds: 5),
        );
        expect(response.statusCode, HttpStatus.partialContent);
        final received = await response.fold<List<int>>(
          [],
          (out, data) => out..addAll(data),
        );
        expect(received, bytes);
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-262143/$total',
        );
      } finally {
        client.close(force: true);
        await server.close();
        await state.updates.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'tail metadata inside sequential follow window repositions immediately',
    () async {
      const total = 12 * 1024 * 1024;
      const head = 256 * 1024;
      final state = _FileState(total);
      final dir = await Directory.systemTemp.createTemp('navo-video-tail-');
      final path = '${dir.path}/sparse.mp4';
      final file = await File(path).open(mode: FileMode.write);
      await file.writeFrom(Uint8List(head));
      await file.truncate(total);
      await file.close();
      state.emit(path, head);
      final requests = <int>[];
      final tailBytes = Uint8List(4096)..fillRange(0, 4096, 0x77);
      final media = MediaDownloadCoordinator.forTesting(
        download:
            (
              fileId, {
              required priority,
              required offset,
              required limit,
              required accountSlot,
            }) async {
              requests.add(offset);
              if (offset > 0) {
                final raf = await File(
                  path,
                ).open(mode: FileMode.writeOnlyAppend);
                await raf.setPosition(offset);
                await raf.writeFrom(tailBytes);
                await raf.close();
                state.emit(path, tailBytes.length, offset: offset);
              }
              return await state.getFile();
            },
      );
      final server = TdVideoStreamServer(
        42,
        accountSlot: 7,
        fileState: state,
        downloads: media,
      );
      final client = HttpClient();
      try {
        final uri = await server.start();
        expect(uri, isNotNull);
        // Let the ordinary background completion request run first.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final offset = total - tailBytes.length;
        final request = await client.getUrl(uri!);
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=$offset-${total - 1}',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 5),
        );
        expect(response.statusCode, HttpStatus.partialContent);
        expect(requests, contains(offset));
        final received = await response.fold<List<int>>(
          [],
          (out, data) => out..addAll(data),
        );
        expect(received, tailBytes);
      } finally {
        client.close(force: true);
        await server.close();
        await state.updates.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
