//
//  video_stream_range_test.dart
//
//  Guards the local stream server's HTTP Range parsing (normal ranges,
//  suffix ranges, out-of-bounds clamping) and the readable-region logic
//  that must never serve sparse-file holes as real bytes.
//

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/video_player_view.dart';

void main() {
  const total = 1000;

  group('videoHasMoovAtom', () {
    test('finds a complete top-level moov atom', () {
      final bytes = Uint8List.fromList(<int>[
        0,
        0,
        0,
        8,
        0x66,
        0x74,
        0x79,
        0x70,
        0,
        0,
        0,
        8,
        0x6d,
        0x6f,
        0x6f,
        0x76,
      ]);
      expect(videoHasMoovAtom(bytes), isTrue);
    });

    test('rejects truncated and oversized atoms', () {
      expect(
        videoHasMoovAtom(
          Uint8List.fromList(<int>[0, 0, 1, 0, 0x66, 0x74, 0x79, 0x70]),
        ),
        isFalse,
      );
    });
  });

  test('no Range header describes the logical range from 0 to EOF', () {
    expect(videoRequestedRange(null, total), (0, 999));
  });

  test('open range preserves the requested logical end', () {
    expect(videoRequestedRange('bytes=50-', total), (50, 999));
  });

  test('explicit end is honored when inside chunk', () {
    expect(videoRequestedRange('bytes=50-70', total), (50, 70));
  });

  test('explicit end to EOF is honored', () {
    expect(videoRequestedRange('bytes=50-999', total), (50, 999));
  });

  test('suffix range starts from the tail', () {
    expect(videoRequestedRange('bytes=-40', total), (960, 999));
  });

  test('out-of-bounds start clamps to the last byte', () {
    expect(videoRequestedRange('bytes=5000-6000', total), (999, 999));
  });

  test('range beyond the file end clamps end to total - 1', () {
    expect(videoRequestedRange('bytes=990-5000', total), (990, 999));
  });

  group('bounded Range responses', () {
    test('adaptive segment targets about ten seconds of media', () {
      expect(
        videoAdaptiveSegmentBytes(
          total: 60 * 1024 * 1024,
          durationSeconds: 120,
        ),
        5 * 1024 * 1024,
      );
      expect(
        videoAdaptiveSegmentBytes(
          total: 1024 * 1024 * 1024,
          durationSeconds: 100,
        ),
        16 * 1024 * 1024,
      );
      expect(
        videoAdaptiveSegmentBytes(total: 40 * 1024 * 1024),
        4 * 1024 * 1024,
      );
    });

    test('open-ended request only advertises a readable bounded segment', () {
      expect(
        videoBoundedResponseEnd(
          start: 0,
          requestedEnd: 99 * 1024 * 1024 - 1,
          readableBytes: 6 * 1024 * 1024,
          fileLength: 100 * 1024 * 1024,
          segmentBytes: 4 * 1024 * 1024,
        ),
        4 * 1024 * 1024 - 1,
      );
    });

    test('explicit small range is returned exactly', () {
      expect(
        videoBoundedResponseEnd(
          start: 50,
          requestedEnd: 70,
          readableBytes: 100,
          fileLength: 1000,
          segmentBytes: 4 * 1024 * 1024,
        ),
        70,
      );
    });

    test('never advertises sparse bytes or bytes beyond the real file', () {
      expect(
        videoBoundedResponseEnd(
          start: 1024,
          requestedEnd: 9999,
          readableBytes: 512,
          fileLength: 4096,
          segmentBytes: 4096,
        ),
        1535,
      );
      expect(
        videoBoundedResponseEnd(
          start: 4096,
          requestedEnd: 9999,
          readableBytes: 0,
          fileLength: 4096,
          segmentBytes: 4096,
        ),
        4095,
      );
    });

    test('bounds each disk read without truncating the logical response', () {
      expect(
        videoStreamChunkEnd(
          cursor: 0,
          requestedEnd: 20 * 1024 * 1024 - 1,
          readableBytes: 20 * 1024 * 1024,
          fileLength: 20 * 1024 * 1024,
        ),
        1024 * 1024 - 1,
      );
      expect(
        videoStreamChunkEnd(
          cursor: 1024 * 1024,
          requestedEnd: 20 * 1024 * 1024 - 1,
          readableBytes: 19 * 1024 * 1024,
          fileLength: 20 * 1024 * 1024,
        ),
        2 * 1024 * 1024 - 1,
      );
    });

    test('waits instead of reading beyond the sparse readable prefix', () {
      expect(
        videoStreamChunkEnd(
          cursor: 4 * 1024,
          requestedEnd: 16 * 1024,
          readableBytes: 0,
          fileLength: 64 * 1024,
        ),
        4 * 1024 - 1,
      );
    });
  });

  group('videoReadableFrom', () {
    int readable({
      int start = 0,
      int total = 1000,
      bool isCompleted = false,
      int downloadOffset = 0,
      int headReady = 0,
      bool tailReady = false,
      int tailStart = 0,
      int probeStart = 0,
      int probeReadyPrefix = 0,
      int maxHeadReady = 0,
      List<(int, int)> readyRanges = const [],
    }) => videoReadableFrom(
      start: start,
      total: total,
      isCompleted: isCompleted,
      downloadOffset: downloadOffset,
      headReady: headReady,
      tailReady: tailReady,
      tailStart: tailStart,
      probeStart: probeStart,
      probeReadyPrefix: probeReadyPrefix,
      maxHeadReady: maxHeadReady,
      readyRanges: readyRanges,
    );

    test('head prefix is readable only up to the contiguous ready bytes', () {
      expect(readable(headReady: 400), 400);
      expect(readable(start: 300, headReady: 400), 100);
      expect(readable(start: 400, headReady: 400), 0);
      expect(readable(start: 500, headReady: 400), 0);
    });

    test('prefetched tail is readable without touching the sparse middle', () {
      expect(readable(start: 900, tailReady: true, tailStart: 900), 100);
      expect(readable(start: 999, tailReady: true, tailStart: 900), 1);
      // 中间空洞（800 < tailStart）不可读，即使 File.length 已被尾部落盘撑大。
      expect(readable(start: 800, tailReady: true, tailStart: 900), 0);
    });

    test('completed file serves any in-range start', () {
      expect(readable(start: 500, isCompleted: true), 500);
      expect(readable(start: 999, isCompleted: true), 1);
      expect(readable(start: 1000, isCompleted: true), 0);
      expect(readable(start: -1, isCompleted: true), 0);
    });

    test('tail-relative prefix is never treated as head readiness', () {
      // download_offset > 0 时 downloaded_prefix_size 从尾部起算，
      // 不能当作文件头就绪长度。
      expect(readable(downloadOffset: 900, headReady: 100), 0);
    });

    test('on-demand probe range is readable only within its ready prefix', () {
      // 探测区间的可读性以已就绪前缀为准：前缀覆盖范围内按剩余量供给，
      // 起点之前、前缀边界及边界之后都不可读（绝不把空洞当字节）。
      expect(
        readable(
          total: 20000,
          start: 5000,
          probeStart: 5000,
          probeReadyPrefix: 4000,
        ),
        4000,
      );
      expect(
        readable(
          total: 20000,
          start: 8000,
          probeStart: 5000,
          probeReadyPrefix: 4000,
        ),
        1000,
      );
      expect(
        readable(
          total: 20000,
          start: 4900,
          probeStart: 5000,
          probeReadyPrefix: 4000,
        ),
        0,
      );
      expect(readable(total: 20000, start: 5000, probeStart: 5000), 0);
    });

    test('incremental probe prefix serves bytes as they land', () {
      // 定位下载进行中：只供给已就绪前缀，不读空洞。
      expect(
        readable(
          total: 20000,
          start: 5000,
          probeStart: 5000,
          probeReadyPrefix: 1000,
        ),
        1000,
      );
      expect(
        readable(
          total: 20000,
          start: 5200,
          probeStart: 5000,
          probeReadyPrefix: 1000,
        ),
        800,
      );
      expect(
        readable(
          total: 20000,
          start: 6100,
          probeStart: 5000,
          probeReadyPrefix: 1000,
        ),
        0,
      );
    });

    test('completed probe ranges stay servable after reposition', () {
      // 旧探测已被新 seek 重定位后，其完整落盘区间仍可直接供给，避免
      // 播放器回头读旧区域时再次触发探测重定位（拖动后的缓冲卡死）。
      const ranges = [(437382080, 504889344)];
      expect(
        readable(
          total: 1408182134,
          start: 437803640,
          probeStart: 622928105,
          probeReadyPrefix: 1498903,
          readyRanges: ranges,
        ),
        504889344 - 437803640,
      );
      expect(
        readable(
          total: 1408182134,
          start: 504889344,
          probeStart: 622928105,
          probeReadyPrefix: 1498903,
          readyRanges: ranges,
        ),
        0,
      );
      expect(
        readable(
          total: 1408182134,
          start: 622928105,
          probeStart: 622928105,
          probeReadyPrefix: 1498903,
          readyRanges: ranges,
        ),
        1498903,
      );
    });

    test('probe region is not readable before any prefix lands', () {
      // probeReadyPrefix=0（定位下载尚未返回字节）时绝不能把空洞当可读
      // 字节供给；请求落在前缀边界时同样不可读，等待推进后再供给。
      expect(readable(total: 20000, start: 5000, probeStart: 5000), 0);
      expect(
        readable(
          total: 20000,
          start: 5000,
          probeStart: 5000,
          probeReadyPrefix: 4000,
        ),
        4000,
      );
      expect(
        readable(
          total: 20000,
          start: 9000,
          probeStart: 5000,
          probeReadyPrefix: 4000,
        ),
        0,
      );
    });

    test('max head prefix stays readable while the download repositions', () {
      // 尾部预取/探测把 downloadOffset 移到别处时，headReady 不可信，
      // 但历史最大连续前缀仍在盘上、可继续供给。
      expect(
        readable(
          start: 100,
          downloadOffset: 900,
          headReady: 100,
          maxHeadReady: 500,
        ),
        400,
      );
      expect(
        readable(
          start: 500,
          downloadOffset: 900,
          headReady: 100,
          maxHeadReady: 500,
        ),
        0,
      );
    });
  });

  group('videoShouldPrefetchTail', () {
    bool should({
      int start = 900,
      int total = 1000,
      bool fastStart = false,
      bool tailReady = false,
      bool isCompleted = false,
      int tailBytes = 100,
    }) => videoShouldPrefetchTail(
      start: start,
      total: total,
      fastStart: fastStart,
      tailReady: tailReady,
      isCompleted: isCompleted,
      tailBytes: tailBytes,
    );

    test('requests near the tail trigger the on-demand prefetch', () {
      expect(should(), isTrue);
      expect(should(start: 999), isTrue);
    });

    test('head requests do not trigger the tail prefetch', () {
      expect(should(start: 0), isFalse);
      expect(should(start: 899), isFalse);
    });

    test('fast-start / tail-ready / completed files skip the prefetch', () {
      expect(should(fastStart: true), isFalse);
      expect(should(tailReady: true), isFalse);
      expect(should(isCompleted: true), isFalse);
    });

    test('whole-file-sized tail never triggers (tailStart would be 0)', () {
      expect(should(start: 500, tailBytes: 2000), isFalse);
    });
  });

  group('probeRangeForRequest', () {
    const pad = 1000;

    test('covers the requested range with head pad', () {
      expect(probeRangeForRequest(5000, 9000, total: 10000, pad: pad), (
        4000,
        6000,
      ));
    });

    test('open-ended request reaches EOF', () {
      expect(probeRangeForRequest(9900, 9999, total: 10000, pad: pad), (
        8900,
        1100,
      ));
    });

    test('cap bounds the probe length', () {
      expect(probeRangeForRequest(0, 999, total: 10000, pad: pad, cap: 500), (
        0,
        500,
      ));
    });

    test('negative start clamps to zero', () {
      expect(probeRangeForRequest(-100, 999, total: 10000, pad: pad), (
        0,
        2000,
      ));
    });

    test('start beyond EOF clamps to the last byte', () {
      expect(probeRangeForRequest(50000, 60000, total: 10000, pad: pad), (
        8999,
        1001,
      ));
    });

    test('empty file yields no probe range', () {
      expect(probeRangeForRequest(0, 0, total: 0), (0, 0));
    });
  });

  group('TDLib download ownership', () {
    test('stable partial path avoids repeated disk validation', () {
      expect(
        videoShouldValidateLocalPath(
          incomingPath: '/tmp/video.part',
          validatedPath: '/tmp/video.part',
          isCompleted: false,
        ),
        isFalse,
      );
      expect(
        videoShouldValidateLocalPath(
          incomingPath: '/tmp/video.part',
          validatedPath: null,
          isCompleted: false,
        ),
        isTrue,
      );
      expect(
        videoShouldValidateLocalPath(
          incomingPath: '/tmp/video.mp4',
          validatedPath: '/tmp/video.mp4',
          isCompleted: true,
        ),
        isTrue,
      );
    });

    test('an active transfer is never restarted by the Range waiter', () {
      expect(
        videoShouldRestartDownload(
          downloadActive: true,
          isCompleted: false,
          readableBefore: 1024,
          readableAfter: 1024,
        ),
        isFalse,
      );
    });

    test('new progress and completed files are not restarted', () {
      expect(
        videoShouldRestartDownload(
          downloadActive: false,
          isCompleted: false,
          readableBefore: 1024,
          readableAfter: 2048,
        ),
        isFalse,
      );
      expect(
        videoShouldRestartDownload(
          downloadActive: false,
          isCompleted: true,
          readableBefore: 1024,
          readableAfter: 1024,
        ),
        isFalse,
      );
    });

    test('a stopped unchanged transfer restores the current demand', () {
      expect(
        videoShouldRestartDownload(
          downloadActive: false,
          isCompleted: false,
          readableBefore: 1024,
          readableAfter: 1024,
        ),
        isTrue,
      );
    });
  });
}
