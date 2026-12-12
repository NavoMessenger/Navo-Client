import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';
import 'package:navo/chat/media_save.dart';
import 'package:navo/media/media_download_coordinator.dart';
import 'package:navo/platform/download_file_name.dart';
import 'package:navo/settings/auto_download_media_controller.dart';
import 'package:navo/settings/download_coordinator.dart';
import 'package:navo/settings/download_manager_controller.dart';

void main() {
  test(
    'managed full download suppresses playback seek cursor changes',
    () async {
      final media = MediaDownloadCoordinator.shared;
      media.beginManagedDownload(999, accountSlot: 7);
      expect(await media.requestSeek(999, 4096, 1024, accountSlot: 7), isNull);
      expect(await media.requestPlaybackPrefix(999, accountSlot: 7), isNull);
      media.endManagedDownload(999, accountSlot: 7);
    },
  );

  test('all platforms preserve original filename and extension', () {
    final name = resolveDownloadName(originalFileName: '报告.mp4');
    expect(name.fileName, '报告.mp4');
    expect(name.origin, DownloadNameOrigin.original);
  });
  test('download keys isolate identical file ids across accounts', () {
    const first = DownloadKey(0, 42);
    const second = DownloadKey(1, 42);
    expect(first, isNot(second));
    expect({first: 'first', second: 'second'}, hasLength(2));
  });

  test('download record round trips account and export state', () {
    const record = DownloadRecord(
      key: DownloadKey(3, 91),
      kind: DownloadMediaKind.document,
      requestedPurposes: {DownloadPurpose.offline, DownloadPurpose.export},
      transferState: DownloadTransferState.completed,
      offlineState: DownloadOfflineState.available,
      exportState: DownloadExportState.exported,
      chatId: 11,
      messageId: 12,
      fileName: '报告.pdf',
      mimeType: 'application/pdf',
      total: 2048,
      tdlibCachedPath: '/private/cache/91',
      offlinePath: '/support/offline/3/91/报告.pdf',
      exportedPath: 'content://downloads/91',
    );
    final restored = DownloadRecord.fromJson(record.toJson());
    expect(restored, isNotNull);
    expect(restored!.key, record.key);
    expect(restored.state, DownloadState.exported);
    expect(restored.offlineState, DownloadOfflineState.available);
    expect(restored.offlinePath, '/support/offline/3/91/报告.pdf');
    expect(restored.exportedPath, 'content://downloads/91');
  });

  test('clearing list visibility preserves offline and exported locations', () {
    const saved = DownloadRecord(
      key: DownloadKey(2, 7),
      kind: DownloadMediaKind.photo,
      transferState: DownloadTransferState.completed,
      offlineState: DownloadOfflineState.available,
      exportState: DownloadExportState.exported,
      offlinePath: '/support/offline/2/7/photo.jpg',
      exportedPath: 'photos://recents',
    );
    final hidden = DownloadRecord.fromJson(
      saved.copyWith(historyVisible: false).toJson(),
    )!;
    expect(hidden.historyVisible, isFalse);
    expect(hidden.offlinePath, saved.offlinePath);
    expect(hidden.exportedPath, saved.exportedPath);
    expect(hidden.copyWith(historyVisible: true).historyVisible, isTrue);
  });

  test('v1 exporting record migrates to resumable awaiting export', () {
    final restored = DownloadRecord.fromJson({
      'account_slot': 2,
      'file_id': 9,
      'purpose': 'export',
      'kind': 'video',
      'state': 'exporting',
      'cached_path': '/cache/video.mp4',
    });
    expect(restored, isNotNull);
    expect(restored!.transferState, DownloadTransferState.completed);
    expect(restored.exportState, DownloadExportState.awaitingExport);
  });

  test('offline and export intents remain independent', () {
    const record = DownloadRecord(
      key: DownloadKey(1, 7),
      kind: DownloadMediaKind.audio,
      requestedPurposes: {DownloadPurpose.offline, DownloadPurpose.export},
      transferState: DownloadTransferState.completed,
      offlineState: DownloadOfflineState.available,
      exportState: DownloadExportState.failed,
      offlinePath: '/support/offline/1/7/song.mp3',
      exportError: 'cancelled',
    );
    expect(record.state, DownloadState.cached);
    expect(record.offlineState, DownloadOfflineState.available);
    expect(record.exportState, DownloadExportState.failed);
  });

  test('auto-download merge preserves fields outside Navo controls', () {
    final merged = mergeAutoDownloadSettings(
      current: {
        '@type': 'autoDownloadSettings',
        '@extra': 'request-token',
        'future_tdlib_field': 77,
        'video_upload_bitrate': 999,
        'preload_stories': true,
      },
      highResolutionPhotos: true,
      networkType: 'networkTypeOther',
    );
    expect(merged['future_tdlib_field'], 77);
    expect(merged['video_upload_bitrate'], 999);
    expect(merged['preload_stories'], isTrue);
    expect(merged['max_video_file_size'], 100 * 1024 * 1024);
    expect(merged['max_other_file_size'], 100 * 1024 * 1024);
    expect(merged, isNot(contains('@extra')));
  });

  test('export filenames cannot escape or use Windows device names', () {
    expect(sanitizeExportFileName('../../secret.pdf'), '.._.._secret.pdf');
    expect(sanitizeExportFileName('CON.txt'), '_CON.txt');
    expect(sanitizeExportFileName('bad:name?.zip'), 'bad_name_.zip');
    expect(sanitizeExportFileName('   ', fallback: 'download'), 'download');
  });

  test('iOS gallery export uses add-only access without a named album', () {
    final policy = gallerySavePolicy(isIOS: true, isAndroid: false);
    expect(policy.toAlbum, isFalse);
    expect(policy.album, isNull);
  });

  test('Android gallery export keeps the Navo album', () {
    final policy = gallerySavePolicy(isIOS: false, isAndroid: true);
    expect(policy.toAlbum, isTrue);
    expect(policy.album, 'Navo');
  });

  test('gallery failures expose stable application error codes', () {
    expect(
      gallerySaveErrorCode(GalExceptionType.accessDenied),
      'permission_denied',
    );
    expect(
      gallerySaveErrorCode(GalExceptionType.notEnoughSpace),
      'not_enough_space',
    );
    expect(
      gallerySaveErrorCode(GalExceptionType.notSupportedFormat),
      'unsupported_format',
    );
  });
}
