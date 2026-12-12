import '../plus/plus_ad_prompt.dart';
//
//  video_player_view.dart
//
//  Fullscreen player for a `messageVideo`. Starts TDLib download on demand and
//  begins playback as soon as a readable local path exists; the scrubber marks
//  the downloaded/buffered range separately from the played range.
//

import 'dart:async';
import '../call/call_session_coordinator.dart';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ads/ad_audio_guard.dart';
import '../ads/video_interstitial_controller.dart';
import '../app/video_split_controller.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../media/media_download_coordinator.dart';
import '../media/media_session_coordinator.dart';
import '../media/video_resume_store.dart';
import '../platform/navo_clipboard.dart';
import '../app/independent_window_coordinator.dart';
import '../platform/export_local_file.dart';
import '../platform/permission_settings_guide.dart';
import '../platform/system_picture_in_picture.dart' show SystemPictureInPicture;
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'chat_picker_view.dart';
import 'forward_options.dart';
import 'media_save.dart';
import 'video_player_orientation.dart';

/// 播放器阶段：加载 / 就绪 / 失败。控制层按阶段渲染同一套布局。
enum _PlayerPhase { loading, ready, failed }

/// 解析 HTTP Range 请求为 `(start, end)`（含后缀范围与越界夹紧）。
/// 提取为纯函数便于单元测试。
(int, int) videoRequestedRange(String? rangeHeader, int total) {
  var start = 0;
  int? requestedEnd;
  if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
    final value = rangeHeader
        .substring('bytes='.length)
        .split(',')
        .first
        .trim();
    final parts = value.split('-');
    if (parts.first.isEmpty && parts.length > 1) {
      final suffixLength = int.tryParse(parts[1]) ?? 0;
      if (suffixLength > 0) {
        start = math.max(0, total - suffixLength);
        requestedEnd = total - 1;
      }
    } else {
      start = int.tryParse(parts.first) ?? 0;
      if (parts.length > 1 && parts[1].isNotEmpty) {
        requestedEnd = int.tryParse(parts[1]);
      }
    }
  }
  start = start.clamp(0, math.max(0, total - 1));
  // 这里只解析播放器的逻辑请求范围。实际 HTTP 206 响应会由
  // videoBoundedResponseEnd 按当前已落盘的连续区间和自适应分段大小再截断。
  final end = requestedEnd == null
      ? math.max(start, total - 1)
      : math.min(math.max(requestedEnd, start), math.max(start, total - 1));
  return (start, end);
}

/// 从 [start] 起当前真实可读的字节数。只按 TDLib 报告的已就绪数据计算，
/// 绝不依赖稀疏文件长度（File.length 会把尾部空洞算进去）。
int videoReadableFrom({
  required int start,
  required int total,
  required bool isCompleted,
  required int downloadOffset,
  required int headReady,
  required bool tailReady,
  required int tailStart,
  int probeStart = 0,
  int probeReadyPrefix = 0,
  int maxHeadReady = 0,
  List<(int, int)> readyRanges = const [],
}) {
  if (total <= 0 || start < 0 || start >= total) return 0;
  if (isCompleted) return total - start;
  if (downloadOffset <= 0 && headReady > start) return headReady - start;
  // 历史上已连续下载的头部前缀始终在盘上（reposition 不会丢弃已落盘
  // 字节）：尾部预取/探测期间头部请求仍可供给，避免误触发头部探测。
  if (maxHeadReady > start) return maxHeadReady - start;
  if (tailReady && start >= tailStart) return total - start;
  // 已完成探测/中断探测留下的完整落盘区间：请求落在其中时直接从磁盘
  // 供给，不触发新的下载重定位（避免多路请求互相抢下载导致缓冲卡死）。
  for (final (rangeStart, rangeEnd) in readyRanges) {
    if (start >= rangeStart && start < rangeEnd) {
      return math.min(rangeEnd, total) - start;
    }
  }
  // 定位探测进行中：从 _probeStart 起按已就绪前缀逐步供给（边下边播）。
  // 前缀未覆盖 [start]（如请求恰好落在前缀边界）时返回 0，由调用方阻塞
  // 等待下载推进后再供给，绝不把尚未落盘的探测区间整段当作可读。
  if (probeReadyPrefix > 0 &&
      start >= probeStart &&
      start < probeStart + probeReadyPrefix) {
    return probeReadyPrefix - (start - probeStart);
  }
  return 0;
}

/// 是否应对 [start] 区间触发「尾部按需预取」（moov-at-tail 场景的纯逻辑）。
/// 靠近文件尾、非 fast-start、尾部尚未就绪且未完整下载时返回 true。
bool videoShouldPrefetchTail({
  required int start,
  required int total,
  required bool fastStart,
  required bool tailReady,
  required bool isCompleted,
  required int tailBytes,
}) {
  if (fastStart || tailReady || isCompleted || total <= 0 || start < 0) {
    return false;
  }
  final tailStart = math.max(0, total - tailBytes);
  return tailStart > 0 && start >= tailStart;
}

/// 按 ExoPlayer 请求区间计算定位探测下载范围：覆盖 [start, end] 并各留
/// [pad] 余量，夹紧到文件内，整体不超 [cap]。纯函数便于单元测试。
const int videoProbePadBytes = 512 * 1024;
const int videoProbeCapBytes = 96 * 1024 * 1024;

(int, int) probeRangeForRequest(
  int start,
  int end, {
  required int total,
  int pad = videoProbePadBytes,
  int cap = videoProbeCapBytes,
}) {
  if (total <= 0) return (0, 0);
  final last = math.max(0, total - 1);
  final safeStart = start.clamp(0, last);
  final safeEnd = end.clamp(safeStart, last);
  final probeFrom = math.max(0, safeStart - pad);
  final wantedEnd = math.min(last, safeEnd + pad);
  final wantedLen = wantedEnd - probeFrom + 1;
  final probeLen = math.min(
    wantedLen,
    math.max(0, math.min(cap, total - probeFrom)),
  );
  return (probeFrom, probeLen);
}

/// Parses top-level MP4 atoms without retaining a full media buffer.
///
/// The stream server calls this in a worker isolate; keeping the parser pure
/// also makes malformed-size handling independently testable.
@visibleForTesting
bool videoHasMoovAtom(Uint8List bytes) {
  var offset = 0;
  while (offset + 8 <= bytes.length) {
    final size =
        (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
    if (type == 'moov') return true;
    if (size == 1) {
      if (offset + 16 > bytes.length) return false;
      final ext = ByteData.sublistView(
        bytes,
        offset + 8,
        offset + 16,
      ).getUint64(0);
      if (ext < 16 || ext > bytes.length - offset) return false;
      offset += ext.toInt();
    } else if (size == 0) {
      return false;
    } else {
      if (size < 8 || size > bytes.length - offset) return false;
      offset += size;
    }
  }
  return false;
}

/// Returns the inclusive end of a bounded disk read. Kept as a pure helper for
/// sparse-file tests; HTTP responses now use [videoBoundedResponseEnd].
@visibleForTesting
int videoStreamChunkEnd({
  required int cursor,
  required int requestedEnd,
  required int readableBytes,
  required int fileLength,
  int chunkBytes = 1024 * 1024,
}) {
  if (readableBytes <= 0 || fileLength <= cursor || requestedEnd < cursor) {
    return cursor - 1;
  }
  return math.min(
    requestedEnd,
    math.min(
      cursor + readableBytes - 1,
      math.min(fileLength - 1, cursor + chunkBytes - 1),
    ),
  );
}

/// Target size for one HTTP 206 response.
///
/// A response must be large enough to keep MDK's demuxer fed, but it must not
/// advertise the whole unfinished file. Some demuxers wait for that declared
/// response to finish before completing prepare(), which silently turns a
/// streaming source into a full-download source.
@visibleForTesting
int videoAdaptiveSegmentBytes({required int total, int durationSeconds = 0}) {
  const minBytes = 1024 * 1024;
  const defaultBytes = 4 * 1024 * 1024;
  const normalMaxBytes = 8 * 1024 * 1024;
  const highBitrateMaxBytes = 16 * 1024 * 1024;
  if (total <= 0) return minBytes;
  if (durationSeconds <= 0) return math.min(defaultBytes, total);
  final bytesPerSecond = total / durationSeconds;
  final maxBytes = bytesPerSecond >= 1024 * 1024
      ? highBitrateMaxBytes
      : normalMaxBytes;
  final target = (bytesPerSecond * 10).round();
  return target.clamp(minBytes, maxBytes).clamp(1, total).toInt();
}

/// Inclusive end of the bounded response that can be truthfully served now.
/// Explicit small ranges stay exact; open-ended ranges are segmented.
@visibleForTesting
int videoBoundedResponseEnd({
  required int start,
  required int requestedEnd,
  required int readableBytes,
  required int fileLength,
  required int segmentBytes,
}) {
  if (start < 0 ||
      requestedEnd < start ||
      readableBytes <= 0 ||
      fileLength <= start ||
      segmentBytes <= 0) {
    return start - 1;
  }
  return math.min(
    requestedEnd,
    math.min(
      start + readableBytes - 1,
      math.min(fileLength - 1, start + segmentBytes - 1),
    ),
  );
}

/// A quiet Range waiter may restore demand only after TDLib says the transfer
/// stopped. Active transfers own their network retry/reconnect lifecycle.
@visibleForTesting
bool videoShouldRestartDownload({
  required bool downloadActive,
  required bool isCompleted,
  required int readableBefore,
  required int readableAfter,
}) => !downloadActive && !isCompleted && readableAfter <= readableBefore;

/// Stable partial paths have already been validated and must not be statted
/// for every updateFile progress event. Completion is revalidated because
/// TDLib can rename the sparse file when the download finishes.
@visibleForTesting
bool videoShouldValidateLocalPath({
  required String incomingPath,
  required String? validatedPath,
  required bool isCompleted,
}) => isCompleted || incomingPath != validatedPath;

class _VideoRequestGate {
  static const maxActive = 2;
  static const maxQueued = 4;

  final Queue<Completer<bool>> _waiters = Queue<Completer<bool>>();
  var _active = 0;
  var _closed = false;

  Future<bool> acquire() {
    if (_closed) return Future<bool>.value(false);
    if (_active < maxActive) {
      _active++;
      return Future<bool>.value(true);
    }
    if (_waiters.length >= maxQueued) return Future<bool>.value(false);
    final waiter = Completer<bool>();
    _waiters.addLast(waiter);
    return waiter.future;
  }

  void release() {
    if (_active > 0) _active--;
    while (!_closed && _waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (waiter.isCompleted) continue;
      _active++;
      waiter.complete(true);
      return;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) waiter.complete(false);
    }
  }
}

/// Account-bound file state used by the HTTP bridge. Tests can drive genuine
/// loopback requests without opening a TDLib database or a native decoder.
abstract class VideoStreamFileState {
  bool get ownsAccount;
  Stream<void> get accountChanges;
  Stream<TdFileProgress> get progress;
  Future<Map<String, dynamic>?> getFile();
}

class _TdVideoStreamFileState implements VideoStreamFileState {
  _TdVideoStreamFileState(this.fileId, this.slot, this.clientId);
  final int fileId;
  final int slot;
  final int? clientId;
  @override
  bool get ownsAccount =>
      clientId != null &&
      TdClient.shared.activeSlot == slot &&
      TdClient.shared.clientId(slot) == clientId;
  @override
  Stream<void> get accountChanges => TdClient.shared.onUnreadCacheChanged;
  @override
  Stream<TdFileProgress> get progress => TdFileCenter.shared.progress(
    fileId,
    accountSlot: slot,
    fetchInitial: false,
  );
  @override
  Future<Map<String, dynamic>?> getFile() async =>
      (await TdFileCenter.shared.resolveUsableFile(
        fileId,
        accountSlot: slot,
      )).file;
}

/// A prefix begins at downloadOffset, not at tailStart. Its end must actually
/// reach EOF before the whole tail can be advertised as readable.
@visibleForTesting
bool videoTailIsReadable({
  required int total,
  required int tailStart,
  required int downloadOffset,
  required int prefix,
}) =>
    tailStart > 0 &&
    downloadOffset > 0 &&
    downloadOffset <= tailStart &&
    downloadOffset + prefix >= total;

class TdVideoStreamServer {
  TdVideoStreamServer(
    this.fileId, {
    int? accountSlot,
    this.durationSeconds = 0,
    VideoStreamFileState? fileState,
    MediaDownloadCoordinator? downloads,
  }) : playbackSessionId = _nextPlaybackSessionId++,
       accountSlot = accountSlot ?? TdClient.shared.activeSlot,
       clientId = TdClient.shared.clientId(
         accountSlot ?? TdClient.shared.activeSlot,
       ) {
    _fileState =
        fileState ??
        _TdVideoStreamFileState(fileId, this.accountSlot, clientId);
    _downloads = downloads ?? MediaDownloadCoordinator.shared;
  }

  late final VideoStreamFileState _fileState;
  late final MediaDownloadCoordinator _downloads;
  static int _nextPlaybackSessionId = 1;

  final int fileId;
  final int durationSeconds;
  final int playbackSessionId;
  final int accountSlot;
  final int? clientId;
  final Stopwatch _startupWatch = Stopwatch()..start();
  bool _loggedFirstRange = false;
  HttpServer? _server;
  final _requestGate = _VideoRequestGate();
  Future<Uri?>? _startFuture;
  bool _closed = false;
  Completer<void> _availabilityChanged = Completer<void>();
  String? _path;
  int _total = 0;

  /// 整片后台下载的 Future 引用（防止被 GC 中断；limit 0 = 剩余全部）。
  Future<Map<String, dynamic>?>? _wholeDownload;
  bool _downloadLeaseHeld = false;

  StreamSubscription<TdFileProgress>? _progressSub;
  StreamSubscription<void>? _accountSub;
  bool _accountInvalidated = false;

  bool get _ownsAccount => !_accountInvalidated && _fileState.ownsAccount;

  bool get _isUsable => !_closed && _ownsAccount;

  void _validateAccountOwner() {
    if (_closed || _ownsAccount) return;
    _accountInvalidated = true;
    unawaited(close());
  }

  Future<Map<String, dynamic>?> _getFile() async {
    if (!_isUsable) return null;
    try {
      final file = await _fileState.getFile();
      if (!_isUsable) return null;
      return file;
    } catch (_) {
      return null;
    }
  }

  /// TDLib 当前下载偏移。整片下载期间为 0；非 0 时
  /// downloaded_prefix_size 从该偏移起算，不能当作文件头就绪长度。
  int _downloadOffset = 0;

  /// 从文件头开始的连续就绪字节数（仅 _downloadOffset <= 0 时有效），
  /// 由 updateFile 的 downloaded_prefix_size 实时更新。
  int _headReady = 0;

  /// 历史上从文件头开始的连续就绪字节数最大值：尾部预取/探测把下载偏移
  /// 临时移到别处时，已落盘的头部仍可读（reposition 不会丢弃已下载字节）。
  int _maxHeadReady = 0;

  /// 文件是否已完整下载。TDLib 完成时会先把临时文件改名成正式路径，
  /// 因此 _path 必须跟随更新，否则完成后继续读旧路径会失败。
  bool _isCompleted = false;
  bool _downloadActive = false;

  /// 尾部预取区间 [_tailStart, _total)：moov 原子通常在文件尾，预取后
  /// 非 faststart 视频的初始化请求立即可满足，无需等整片下完。
  int _tailStart = 0;
  bool _tailReady = false;

  /// 头部前 1MB 已解析到 moov 原子（fast-start）：无需尾部预取即可起播。
  bool _fastStart = false;

  /// 手动定位按需探测区间 [probeStart, probeStart+probeLen)：seek 到中段
  /// 空洞时先拉取目标一小段（秒级起播），再恢复整片顺序下载。
  int _probeStart = 0;
  int _probeLen = 0;

  /// 定位下载进行中已就绪的前缀字节数（从 _probeStart 起算）。
  int _probeReadyPrefix = 0;

  /// 当前探测区间是否已恢复整片顺序下载（避免重复 downloadFile offset 0）。
  bool _probeRestorePending = false;

  /// 当前探测是否为初始化 moov 探测（其区间内请求不按 32MB 截断，保证
  /// moov 原子一次拿全）；用户 seek 的探测则一律按流式封顶供给。

  /// 已完成/被中断探测留下的完整落盘区间（含端点），请求落在其中时直接
  /// 从磁盘供给。防止多路请求互相触发探测重定位（拖动后的缓冲卡死）。
  final List<(int, int)> _readyRanges = [];
  static const _maxReadyRanges = 8;

  /// 仅用于获取文件对象（路径/期望大小）的轻量触发。
  static const _primeBytes = 256 * 1024;
  static const _startupBufferWait = Duration(seconds: 2);

  /// Decoder requests inside this tail window are treated as metadata probes.
  /// The actual download begins at the requested offset rather than fetching
  /// this whole window before any bytes become readable.
  static const _tailBytes = 8 * 1024 * 1024;

  /// 初始化探测上限：moov-at-end 文件首次拉取时同步等待的最大字节数。
  /// 覆盖常见 moov 大小；超出部分由后续异步探测/整片下载继续供给。
  static const _initialProbeLimit = 16 * 1024 * 1024;

  /// seek 到目标点后的起播缓冲：先攒足该字节数再放播放器开播，避免
  /// 拿到几个字节就起播、随后被下载节奏拖着走导致一卡一卡。
  static const _seekStartBufferBytes = 1024 * 1024;

  /// 起播缓冲的等待上限：慢网下攒不够也按已就绪量开播，防止缓冲卡死。
  static const _seekBufferWait = Duration(seconds: 5);

  /// 顺序续读跟随窗口：请求起点离当前探测前缀终点小于该值时复用现有
  /// 探测等待其自然推进；更大的前向 seek 必须把下载重定位到目标点，
  /// 否则远距离拖动会一直等顺序下载爬过去（表现为"往前拉不动"）。
  static const _probeFollowBytes = 16 * 1024 * 1024;

  /// 记录一段完整落盘的字节区间（合并相邻/重叠，控制条数上限）。
  void _rememberReadyRange(int start, int end) {
    if (end <= start) return;
    var mergedStart = start;
    var mergedEnd = end;
    final kept = <(int, int)>[];
    for (final (s, e) in _readyRanges) {
      if (e < mergedStart || s > mergedEnd) {
        kept.add((s, e));
      } else {
        mergedStart = math.min(mergedStart, s);
        mergedEnd = math.max(mergedEnd, e);
      }
    }
    kept.add((mergedStart, mergedEnd));
    kept.sort((a, b) => a.$1.compareTo(b.$1));
    if (kept.length > _maxReadyRanges) {
      kept.removeRange(0, kept.length - _maxReadyRanges);
    }
    _readyRanges
      ..clear()
      ..addAll(kept);
  }

  Future<Uri?> start() => _startFuture ??= _startSafely();

  Future<Uri?> _startSafely() async {
    try {
      return await _start();
    } catch (_) {
      await close();
      return null;
    }
  }

  Future<Uri?> _start() async {
    if (!_isUsable) return null;
    _accountSub ??= _fileState.accountChanges.listen((_) {
      _validateAccountOwner();
    });
    // Acquire the file lease before the first TDLib request. A closing old
    // player must not cancel a newly opened player for the same video.
    if (!_downloadLeaseHeld) {
      _downloadLeaseHeld = true;
      _downloads.retain(fileId, accountSlot: accountSlot);
    }
    _progressSub = _fileState.progress.listen(_onProgress);
    final initialFile = await _getFile();
    if (initialFile != null) _updateFileInfo(initialFile);
    if (!_isUsable) return null;

    if (_path == null || _path!.isEmpty || _total <= 0) {
      await _primePlaybackFile();
      if (!_isUsable) return null;
    }
    if (_total <= 0) {
      final refreshedFile = await _getFile();
      if (refreshedFile != null) _updateFileInfo(refreshedFile);
      if (!_isUsable) return null;
    }
    if (_total <= 0 && _path != null && _path!.isNotEmpty) {
      try {
        final localSize = await File(_path!).length();
        if (localSize > 0) _total = localSize;
      } catch (_) {}
      if (!_isUsable) return null;
    }
    if (_total <= 0) {
      await close();
      return null;
    }
    if (kDebugMode) {
      debugPrint(
        '[video-stream-startup] session=$playbackSessionId '
        'file-ready=${_startupWatch.elapsedMilliseconds}ms',
      );
    }
    _tailStart = math.max(0, _total - _tailBytes);

    if (kDebugMode) {
      debugPrint(
        '[video-stream] session=$playbackSessionId start file=$fileId total=$_total '
        'tail=${_total > _tailBytes ? _total - _tailBytes : 0}-$_total',
      );
    }
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: true,
    );
    if (!_isUsable) {
      await server.close(force: true);
      return null;
    }
    _server = server;
    server.listen(_handleRequest);
    // The head range is startup-critical. Issue it before background
    // completion can occupy TDLib's single cursor for this file.
    unawaited(_primePlaybackFile());
    // This is a warm-up budget, not a network failure deadline. The HTTP
    // handler waits for authoritative bytes, so a slow first connection can
    // keep loading instead of destroying and recreating the player every 2s.
    await _waitForFirstBytes(_startupBufferWait);
    if (!_isUsable || !identical(_server, server)) return null;
    await _detectFastStart();
    if (!_isUsable || !identical(_server, server)) return null;
    if (kDebugMode) {
      debugPrint(
        '[video-stream-startup] session=$playbackSessionId '
        'url-ready=${_startupWatch.elapsedMilliseconds}ms',
      );
    }
    // The decoder receives the URL first and gets a short opportunity to ask
    // for metadata/tail ranges. A later critical intent can still supersede
    // this background completion request.
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_isUsable && _probeStart == 0) {
        _wholeDownload ??= _startWholeDownload();
      }
    }());
    return Uri.parse('http://127.0.0.1:${server.port}/video/$fileId.mp4');
  }

  void _onProgress(TdFileProgress p) {
    if (!_isUsable) return;
    if (p.total > 0) _total = p.total;
    // updateFile can publish the partial path after downloadFile has already
    // returned an empty one. It is validated by TdFileCenter before emission.
    if (p.path != null && p.path!.isNotEmpty) _path = p.path;
    if (p.isCompleted) {
      _isCompleted = true;
      _downloadActive = false;
      _headReady = _total;
      if (p.path != null && p.path!.isNotEmpty) _path = p.path;
      _afterDownloadStateChanged(_total);
      _signalAvailabilityChanged();
      return;
    }
    _isCompleted = false;
    _downloadActive = p.isActive;
    final offset = p.downloadOffset ?? _downloadOffset;
    _downloadOffset = offset;
    _headReady = offset <= 0 ? p.prefixDownloaded : 0;
    if (offset <= 0) {
      _maxHeadReady = math.max(_maxHeadReady, _headReady);
    }
    _afterDownloadStateChanged(p.prefixDownloaded);
    _signalAvailabilityChanged();
  }

  void _signalAvailabilityChanged() {
    final previous = _availabilityChanged;
    _availabilityChanged = Completer<void>();
    if (!previous.isCompleted) previous.complete();
  }

  Future<void> _waitForAvailabilityChange([Duration? timeout]) async {
    final signal = _availabilityChanged.future;
    await Future.any<void>([
      signal,
      Future<void>.delayed(timeout ?? const Duration(seconds: 1)),
    ]);
  }

  Future<bool> _waitForFirstBytes(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    final target = math.min(_primeBytes, _total);
    while (_isUsable && DateTime.now().isBefore(deadline)) {
      if (_readableFrom(0) >= target) return true;
      await _waitForAvailabilityChange(const Duration(milliseconds: 250));
    }
    // On very slow links a smaller but useful header is still safer than
    // handing the decoder a one-byte response or failing the whole open.
    return _isUsable && _readableFrom(0) >= math.min(64 * 1024, _total);
  }

  /// 头部前 1MB 内能否解析到 moov 原子（fast-start MP4）。fast-start 视频
  /// 播放器可直接从头部起播，无需尾部预取。
  Future<void> _detectFastStart() async {
    final path = _path;
    if (path == null || path.isEmpty || _headReady <= 0) return;
    final scanLen = math.min(_headReady, 1024 * 1024);
    try {
      final detected = await Isolate.run(() {
        final raf = File(path).openSync();
        try {
          return videoHasMoovAtom(raf.readSync(scanLen));
        } finally {
          raf.closeSync();
        }
      });
      if (_isUsable) _fastStart = detected;
    } catch (_) {
      if (_isUsable) _fastStart = false;
    }
    if (kDebugMode) {
      debugPrint('[video-stream] faststart=$_fastStart file=$fileId');
    }
  }

  Future<Map<String, dynamic>?> _startWholeDownload() async {
    final file = await _downloads.continueToCompletion(
      fileId,
      total: _total,
      accountSlot: accountSlot,
    );
    if (_isUsable && file != null) _updateFileInfo(file);
    return file;
  }

  /// 下载状态变化后的统一判定：尾部就绪翻转、定位探测就绪前缀。
  void _afterDownloadStateChanged(int prefix) {
    if (_isCompleted) {
      _tailReady = true;
      _probeReadyPrefix = _probeLen;
      return;
    }
    // 尾部就绪：前缀覆盖整段尾部即置位（含上一会话遗留的已下载尾部）；
    // 定位探测恰好穿过尾部区间时不在此处重定位，否则会打断探测下载，
    // moov 剩余字节将停滞。
    if (!_tailReady &&
        videoTailIsReadable(
          total: _total,
          tailStart: _tailStart,
          downloadOffset: _downloadOffset,
          prefix: prefix,
        )) {
      _tailReady = true;
    }
    // 定位探测就绪前缀：仅当 download_offset 恰好等于当前探测起点时更新
    //（旧探测/整片下载的迟到事件不得污染当前探测），且只增不减——重触发
    // 下载会把 TDLib 侧前缀清零重拉，但已落盘字节仍在盘上，前缀即真实
    // 可读量，收缩只会把已就绪字节误判为空洞。
    if (_probeStart > 0 &&
        _downloadOffset == _probeStart &&
        prefix > _probeReadyPrefix) {
      _probeReadyPrefix = prefix;
    }
    // 探测下载完成（前缀达到探测区间终点）后恢复整片顺序下载，让文件
    // 中段继续填充；已就绪的探测字节保留在盘上，不会被重复下载。
    if (_probeStart > 0 &&
        !_probeRestorePending &&
        _probeReadyPrefix >= _probeLen) {
      _probeRestorePending = true;
      _rememberReadyRange(_probeStart, _probeStart + _probeReadyPrefix);
      _wholeDownload = _startWholeDownload();
    }
  }

  /// 本地文件是否已完整下载（系统 PiP 只接本地完整文件，AVPlayer 需要
  /// 完整可解析的 MP4 才能稳定渲染画面）。
  Future<bool> get isLocalComplete async {
    if (_isCompleted) return true;
    await _refreshFileState();
    return _isCompleted;
  }

  Future<void> close({bool cancelWhenUnused = false}) async {
    if (_closed) return;
    _closed = true;
    _signalAvailabilityChanged();
    _requestGate.close();
    await _accountSub?.cancel();
    _accountSub = null;
    await _progressSub?.cancel();
    _progressSub = null;
    await _server?.close(force: true);
    _server = null;
    if (_downloadLeaseHeld) {
      _downloadLeaseHeld = false;
      _downloads.release(
        fileId,
        accountSlot: accountSlot,
        cancelWhenUnused: cancelWhenUnused,
      );
    }
  }

  void _updateFileInfo(Map<String, dynamic> file) {
    final expected = file.integer('expected_size') ?? 0;
    final size = file.integer('size') ?? 0;
    if (expected > 0 || size > 0) {
      _total = expected > 0 ? expected : size;
    }
    final local = file.obj('local');
    final path = local?.str('path');
    final completed = local?.boolean('is_downloading_completed') == true;
    // A partial TDLib path is stable while the transfer is active. Progress
    // can arrive many times per second, so validate only a new path. Recheck a
    // completed path because TDLib may rename the partial file at completion.
    final pathExists =
        path != null &&
        path.isNotEmpty &&
        (!videoShouldValidateLocalPath(
              incomingPath: path,
              validatedPath: _path,
              isCompleted: completed,
            ) ||
            File(path).existsSync());
    _path = pathExists ? path : null;
    _downloadOffset = file.obj('local')?.integer('download_offset') ?? 0;
    _isCompleted = pathExists && completed;
    _downloadActive = local?.boolean('is_downloading_active') == true;
    final prefix = file.obj('local')?.integer('downloaded_prefix_size') ?? 0;
    _headReady = _isCompleted ? _total : (_downloadOffset <= 0 ? prefix : 0);
    if (_downloadOffset <= 0) {
      _maxHeadReady = math.max(_maxHeadReady, _headReady);
    }
    _afterDownloadStateChanged(prefix);
    _signalAvailabilityChanged();
  }

  /// 从 [start] 起当前真实可读的字节数。只按 TDLib 报告的已就绪数据
  /// 计算，绝不依赖稀疏文件长度（File.length 会把尾部空洞算进去）。
  int _readableFrom(int start) {
    return videoReadableFrom(
      start: start,
      total: _total,
      isCompleted: _isCompleted,
      downloadOffset: _downloadOffset,
      headReady: _headReady,
      tailReady: _tailReady,
      tailStart: _tailStart,
      probeStart: _probeStart,
      probeReadyPrefix: _probeReadyPrefix,
      maxHeadReady: _maxHeadReady,
      readyRanges: _readyRanges,
    );
  }

  Future<void> _refreshFileState() async {
    final file = await _getFile();
    if (_isUsable && file != null) _updateFileInfo(file);
  }

  Future<void> _primePlaybackFile() async {
    final file = await _downloads.requestPlaybackPrefix(
      fileId,
      bytes: _primeBytes,
      accountSlot: accountSlot,
    );
    if (_isUsable && file != null) _updateFileInfo(file);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    var acquired = false;
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        request.response.statusCode = HttpStatus.methodNotAllowed;
        await request.response.close();
        return;
      }

      request.response.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentType = ContentType('video', 'mp4');

      if (_total <= 0) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      if (request.method == 'HEAD') {
        request.response
          ..statusCode = HttpStatus.ok
          ..contentLength = _total;
        await request.response.close();
        return;
      }

      acquired = await _requestGate.acquire();
      if (!acquired || !_isUsable) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }

      final (start, end) = _requestedRange(request);
      if (kDebugMode && !_loggedFirstRange) {
        _loggedFirstRange = true;
        debugPrint(
          '[video-stream-startup] session=$playbackSessionId '
          'first-range=${_startupWatch.elapsedMilliseconds}ms',
        );
      }
      if (!await _ensureRange(start, end) || !_isUsable) {
        if (kDebugMode) {
          debugPrint(
            '[video-stream] req=${request.method} bytes=$start-$end '
            'status=503 served=0 readable=${_readableFrom(start)} '
            'probe=$_probeStart+$_probeLen/${_probeReadyPrefix}B '
            'tail=$_tailStart+$_tailReady completed=$_isCompleted',
          );
        }
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }

      final path = _path;
      if (path == null || path.isEmpty) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      int fileLength;
      try {
        fileLength = await File(path).length();
      } catch (_) {
        await _refreshFileState();
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }
      final segmentBytes = videoAdaptiveSegmentBytes(
        total: _total,
        durationSeconds: durationSeconds,
      );
      final responseEnd = videoBoundedResponseEnd(
        start: start,
        requestedEnd: end,
        readableBytes: _readableFrom(start),
        fileLength: fileLength,
        segmentBytes: segmentBytes,
      );
      if (responseEnd < start) {
        // `_ensureRange` normally prevents this. A TDLib temporary-file rename
        // can race the final length check; let MDK retry instead of claiming
        // bytes that are not readable from the current path.
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }

      request.response
        ..statusCode = HttpStatus.partialContent
        ..contentLength = responseEnd - start + 1;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$responseEnd/$_total',
      );
      await request.response.addStream(
        File(path).openRead(start, responseEnd + 1),
      );
      final served = responseEnd - start + 1;
      await request.response.close();
      if (kDebugMode) {
        debugPrint(
          '[video-stream] session=$playbackSessionId req=${request.method} '
          'requested=$start-$end response=$start-$responseEnd '
          'status=206 served=$served readable=${_readableFrom(start)} '
          'probe=$_probeStart+$_probeLen/${_probeReadyPrefix}B '
          'tail=$_tailStart+$_tailReady completed=$_isCompleted',
        );
      }
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    } finally {
      if (acquired) _requestGate.release();
    }
  }

  (int, int) _requestedRange(HttpRequest request) {
    return videoRequestedRange(
      request.headers.value(HttpHeaders.rangeHeader),
      _total,
    );
  }

  Future<bool> _ensureRange(int start, int end) async {
    // 热路径先按已缓存的就绪窗口直接命中，避免 fvp/MDK 的 512KB–2MB
    // 小块连续请求每次都发一次 getFile；未就绪时才刷新并等待下载推进。
    final requestedBytes = math.max(1, end - start + 1);
    // Never hand the decoder a one-byte tail just because the first byte of a
    // new range has arrived. That creates a sequence of tiny HTTP responses;
    // FVP/AVPlayer treats each response boundary as a buffer seam and can
    // briefly blank the texture. Keep a modest contiguous chunk ready before
    // completing a normal playback read (EOF is handled by the existing
    // readable-window logic).
    final normalChunk = math.min(requestedBytes, 256 * 1024);
    final immediateMinimum = start == 0
        ? math.min(_primeBytes, math.min(requestedBytes, _total))
        : normalChunk;
    if (_readableFrom(start) >= immediateMinimum) return true;
    await _refreshFileState();
    if (_readableFrom(start) >= immediateMinimum) return true;
    // 请求起点是否紧贴当前探测前缀终点（顺序续读：等探测自然推进即可）。
    // 前向 seek 落到前缀之外时必须重定位下载，不能等顺序下载慢慢爬。
    final probeHead = _probeStart + _probeReadyPrefix;
    final nearProbeHead =
        _probeStart > 0 &&
        start >= _probeStart &&
        start < _probeStart + _probeLen &&
        start - probeHead < _probeFollowBytes;
    final followsWholeDownload =
        _downloadOffset <= 0 &&
        start >= _maxHeadReady &&
        start - _maxHeadReady < _probeFollowBytes;
    final needsTailProbe = videoShouldPrefetchTail(
      start: start,
      total: _total,
      fastStart: _fastStart,
      tailReady: _tailReady,
      isCompleted: _isCompleted,
      tailBytes: _tailBytes,
    );
    if (_isCompleted ||
        nearProbeHead ||
        (followsWholeDownload && !needsTailProbe)) {
      return _waitForReadableRange(
        start,
        end,
        minReadable: immediateMinimum,
        bufferWait: const Duration(seconds: 4),
      );
    }
    // 尾部按需：moov-at-tail 的初始化/结尾请求，预取最后一段即可起播。
    // 若当前探测区间已覆盖尾部（如 moov 探测从尾部附近拉到 EOF），则
    // 不重复触发尾部预取，避免把探测下载重定位走。
    final probeCoversTail =
        _probeStart > 0 &&
        _probeStart <= _tailStart &&
        _probeStart + _probeLen >= _tailStart;
    if (!probeCoversTail &&
        videoShouldPrefetchTail(
          start: start,
          total: _total,
          fastStart: _fastStart,
          tailReady: _tailReady,
          isCompleted: _isCompleted,
          tailBytes: _tailBytes,
        )) {
      // Serve the exact decoder-requested tail range incrementally. Starting
      // a fixed 8MB window here delays small MP4 metadata reads unnecessarily.
      unawaited(_probeDownload(start, end));
      return _waitForReadableRange(
        start,
        end,
        minReadable: immediateMinimum,
        bufferWait: const Duration(seconds: 2),
      );
    }
    // 手动定位：请求落在中段空洞（非头部前缀、非当前探测前缀附近）时，
    // 把下载精确重定位到目标偏移（秒级起播），而不是等顺序整片下载推进。
    if (!nearProbeHead &&
        start >= 0 &&
        start < _total &&
        start >= _maxHeadReady) {
      // 初始化探测（本会话首个、非 fast-start、且目标在文件末尾探测窗内
      // ——即 moov-at-end 首拉）：等目标区间完整落盘后再响应，避免播放器
      // 拿到半个 moov 就判定 invalid or unsupported media。用户 seek 到
      // 中段（即使这是首个探测）走异步增量，秒开不等待。
      if (_probeStart == 0 &&
          !_fastStart &&
          (_total - start) <= _initialProbeLimit) {
        await _probeDownloadInitial(start, end);
      } else {
        unawaited(_probeDownload(start, end));
      }
    }
    // seek 到目标点（start == _probeStart）时先攒起播缓冲再开播；顺序
    // 续读请求（start > 探测起点）按已就绪量直接供给。
    final adaptiveSegment = videoAdaptiveSegmentBytes(
      total: _total,
      durationSeconds: durationSeconds,
    );
    return _waitForReadableRange(
      start,
      end,
      minReadable: start == 0
          ? math.min(_primeBytes, _total)
          : start == _probeStart
          ? math.min(_seekStartBufferBytes, _total - start)
          : math.min(
              math.min(adaptiveSegment, 1024 * 1024),
              math.max(1, end - start + 1),
            ),
      bufferWait: start == 0
          ? _startupBufferWait
          : start == _probeStart
          ? _seekBufferWait
          : const Duration(seconds: 4),
    );
  }

  /// Starts an initialization probe near the tail without waiting for the
  /// entire probe to finish. Bounded HTTP responses expose each contiguous
  /// prefix as it lands; updateFile restores the whole download after the
  /// probe range is complete.
  Future<void> _probeDownloadInitial(int start, int end) async {
    final total = _total;
    if (total <= 0) return;
    final (probeFrom, probeLen) = probeRangeForRequest(
      start,
      end,
      total: total,
      cap: _initialProbeLimit,
    );
    if (probeLen <= 0) return;
    if (_probeStart > 0 && _probeReadyPrefix > 0) {
      _rememberReadyRange(_probeStart, _probeStart + _probeReadyPrefix);
    }
    _probeStart = probeFrom;
    _probeLen = probeLen;
    _probeReadyPrefix = 0;
    _probeRestorePending = false;
    try {
      await _downloads.requestSeek(
        fileId,
        probeFrom,
        probeLen,
        accountSlot: accountSlot,
      );
    } catch (_) {
      // 失败交给 _waitForReadableRange 轮询与整片下载兜底。
    }
    if (kDebugMode) {
      debugPrint(
        '[video-stream] initial probe fired start=$probeFrom len=$probeLen '
        'ready=$_probeReadyPrefix',
      );
    }
  }

  /// 定位按需探测：把下载精确重定位到目标偏移（offset=start、无 pad/
  /// 上限），从该点续拉到 EOF；字节落盘即按 _probeReadyPrefix 增量供给，
  /// 播放器从目标位置连续前进。
  Future<void> _probeDownload(int start, int end) async {
    final total = _total;
    if (total <= 0) return;
    final probeFrom = start.clamp(0, math.max(0, total - 1)).toInt();
    if (total - probeFrom <= 0) return;
    if (_probeStart > 0 && _probeReadyPrefix > 0) {
      _rememberReadyRange(_probeStart, _probeStart + _probeReadyPrefix);
    }
    _probeStart = probeFrom;
    _probeLen = total - probeFrom;
    _probeReadyPrefix = 0;
    _probeRestorePending = false;
    try {
      // 从定位点续拉到 EOF：播放器可连续前进，不卡在探测边界。
      await _downloads.continueFrom(
        fileId,
        probeFrom,
        accountSlot: accountSlot,
      );
    } catch (_) {
      // 失败交给 _waitForReadableRange 轮询与整片下载兜底。
    }
    if (kDebugMode) {
      debugPrint('[video-stream] probe fired start=$probeFrom len=$_probeLen');
    }
  }

  Future<bool> _waitForReadableRange(
    int start,
    int end, {
    int minReadable = 1,
    Duration bufferWait = _seekBufferWait,
  }) async {
    // 官方语义：read() 在字节落盘前阻塞等待，绝不提前向播放器返回错误。
    // 90s 仅为网络永久丢失时的最后兜底（播放器另有超时/重试层）。
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    final bufferDeadline = minReadable > 1
        ? DateTime.now().add(bufferWait)
        : null;
    DateTime lastProgress = DateTime.now();
    var lastReadable = -1;
    while (_isUsable && DateTime.now().isBefore(deadline)) {
      final readable = _readableFrom(start);
      // 起播缓冲等待阶段过了时限后降级为"有字节就开播"。
      final target =
          (bufferDeadline != null && DateTime.now().isBefore(bufferDeadline))
          ? minReadable
          : 1;
      if (readable >= target) return true;
      // updateFile is authoritative. Do not poll getFile or reissue
      // downloadFile while TDLib still owns an active transfer: doing so moves
      // its single per-file cursor and creates the very buffer seams the
      // player is waiting to recover from. A low-frequency watchdog refreshes
      // state only after a genuinely quiet interval and restarts demand only
      // when TDLib reports that the transfer has stopped.
      if (readable != lastReadable) {
        lastReadable = readable;
        lastProgress = DateTime.now();
      } else if (DateTime.now().difference(lastProgress) >=
          const Duration(seconds: 5)) {
        lastProgress = DateTime.now();
        await _refreshFileState();
        final refreshed = _readableFrom(start);
        if (refreshed >= target) return true;
        if (refreshed != readable) {
          lastReadable = refreshed;
          lastProgress = DateTime.now();
        } else if (videoShouldRestartDownload(
          downloadActive: _downloadActive,
          isCompleted: _isCompleted,
          readableBefore: readable,
          readableAfter: refreshed,
        )) {
          await _retriggerDownload(start);
        }
      }
      await _waitForAvailabilityChange();
    }
    if (kDebugMode) {
      debugPrint(
        '[video-stream] range timeout file=$fileId start=$start end=$end '
        'head=$_headReady tail=$_tailReady completed=$_isCompleted',
      );
    }
    return false;
  }

  /// 等待期间重新触发下载：按当前定位点（探测/尾部）或请求起点重发
  /// downloadFile（幂等；limit:0 从该点续拉到 EOF）。
  Future<void> _retriggerDownload(int start) async {
    final int offset;
    if (_probeStart > 0 && start >= _probeStart) {
      offset = _probeStart;
    } else if (_tailStart > 0 && start >= _tailStart && !_tailReady) {
      offset = _tailStart;
    } else {
      offset = start;
    }
    await _downloads.continueFrom(fileId, offset, accountSlot: accountSlot);
  }
}

enum VideoPlayerPresentation { fullscreen, embedded, pictureInPicture }

enum VideoDisplayMode { fullscreen, pictureInPicture, split }

class _VideoControlsLayout {
  const _VideoControlsLayout({
    required this.left,
    required this.right,
    required this.playButtonSize,
    required this.playIconSize,
    required this.playGap,
    required this.timeGap,
    required this.timeStyle,
    required this.actionButtonSize,
    required this.actionGap,
    required this.bottomPadding,
    required this.timelineCompact,
    required this.timelineAtBottom,
  });

  final double left;
  final double right;
  final Size playButtonSize;
  final double playIconSize;
  final double playGap;
  final double timeGap;
  final TextStyle timeStyle;
  final double actionButtonSize;
  final double actionGap;
  final double bottomPadding;
  final bool timelineCompact;
  final bool timelineAtBottom;
}

class VideoPlayerView extends StatefulWidget
    implements DesktopAuxMediaLaunchable {
  const VideoPlayerView({
    super.key,
    required this.video,
    this.thumb,
    this.width,
    this.height,
    this.presentation = VideoPlayerPresentation.fullscreen,
    this.onClose,
    this.compactControls = false,
    this.sourceChatId,
    this.messageId,
    this.currentMode = VideoDisplayMode.fullscreen,
    this.onSwitchMode,
    this.initialMuted = false,
    this.looping = false,
    this.videoDuration,
    this.messageContext,
  });

  final TdFileRef video;
  final TdFileRef? thumb;
  final int? width;
  final int? height;
  final VideoPlayerPresentation presentation;
  final VoidCallback? onClose;
  final bool compactControls;
  final int? sourceChatId;
  final int? messageId;
  final VideoDisplayMode currentMode;
  final ValueChanged<VideoDisplayMode>? onSwitchMode;
  final bool initialMuted;

  /// When true (GIF / messageAnimation), loop muted-friendly playback.
  final bool looping;

  /// Known video duration (from the chat message metadata). Null when
  /// unknown — pre-roll ads are skipped for unknown/short durations.
  final Duration? videoDuration;
  final VideoMessageContext? messageContext;

  @override
  DesktopMediaOpenRequest desktopMediaRequest() => DesktopMediaOpenRequest(
    title: messageContext?.chatTitle ?? '',
    sourceChatId: sourceChatId,
    items: [
      DesktopMediaItem(
        kind: DesktopMediaKind.video,
        fileId: video.id,
        thumbnailFileId: thumb?.id,
        width: width,
        height: height,
        looping: looping,
        muted: initialMuted,
        durationSeconds: videoDuration?.inSeconds ?? 0,
        messageId: messageId,
        sourceChatId: sourceChatId,
      ),
    ],
  );

  @override
  State<VideoPlayerView> createState() => _VideoPlayerViewState();
}

/// Keeps the external texture element stable while the surrounding player
/// chrome rebuilds for position, buffering and download updates. Reusing the
/// exact child widget prevents a harmless controls update from being treated
/// as a texture subtree update on affected Flutter/FVP combinations.
class _StableVideoSurface extends StatefulWidget {
  const _StableVideoSurface({required this.controller});

  final VideoPlayerController controller;

  @override
  State<_StableVideoSurface> createState() => _StableVideoSurfaceState();
}

class _StableVideoSurfaceState extends State<_StableVideoSurface> {
  late Widget _surface = _buildSurface(widget.controller);

  static Widget _buildSurface(VideoPlayerController controller) =>
      RepaintBoundary(child: VideoPlayer(controller));

  @override
  void didUpdateWidget(covariant _StableVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _surface = _buildSurface(widget.controller);
    }
  }

  @override
  Widget build(BuildContext context) => _surface;
}

class _VideoPlayerViewState extends State<VideoPlayerView> {
  late final int _accountSlot;
  late final TdMediaReports _contentReports;
  bool _contentReported = false;
  late final int? _accountClientId;
  VideoPlayerController? _controller;
  MediaSession? _session;
  bool _failed = false;
  bool _localSourceMissingWithoutRemote = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  StreamSubscription<TdFileProgress>? _progressSub;
  TdFileProgress? _progress;
  double _speed = 1;
  double _volume = 1;
  String? _localPath;
  int _lastProgressBytes = 0;
  DateTime? _lastProgressAt;
  double _downloadSpeed = 0;
  bool _lastTickPlaying = false;
  int _lastTickPosMs = 0;

  /// 拖动进度条期间的本地拖拽值（毫秒）。拖动时滑块跟随手指显示该值，
  /// 松手（onChangeEnd）才真正 seekTo——否则每次 onChanged 都发起异步
  /// seek，拇指会被播放器旧位置拽回去，表现为"不跟手"。
  double? _scrubbingMs;
  bool _postRollFired = false;
  bool _pausedForAd = false;
  int _lastSavedPositionMs = 0;
  late final VideoResumeStore _resumeStore;
  TdVideoStreamServer? _streamServer;
  bool _openedCompletedLocalFile = false;
  bool _systemPiPHandoff = false;
  bool _systemPiPSupported = false;
  String? _systemPiPId;
  bool _screenWakeHeld = false;

  /// Null keeps the decoded-video automatic orientation; a non-null value is
  /// the user's temporary override for this playback surface.
  bool? _manualLandscapeOverride;

  /// 状态切换单飞/幂等守卫：防重复加载、重复关闭、重复模式切换。
  bool _loadInFlight = false;
  bool _closed = false;
  bool _displayModeBusy = false;
  bool _systemPiPStarting = false;
  bool _landscapeToggling = false;
  bool _automaticRecoveryInFlight = false;
  bool _savingVideoToDevice = false;
  int _automaticRecoveryCount = 0;
  DateTime? _lastPlaybackAdvanceAt;
  PlusMediaSession? _ownedPlusSession;
  int _watchdogPositionMs = 0;
  Timer? _playbackWatchdogTimer;
  Timer? _bufferingIndicatorTimer;
  Timer? _playbackErrorTimer;
  bool _showBufferingIndicator = false;
  bool _hasPresentedVideoFrame = false;
  final Stopwatch _startupWatch = Stopwatch();
  DateTime? _lastUiRefreshAt;
  Size? _stableVideoSize;

  /// Android/桌面应用内悬浮窗交接：同一视频进入 PiP 会话后，原播放器
  /// 暂停且 dispose 时不再取消下载（供悬浮窗新播放器快速初始化）。
  bool _handedOffToPiP = false;

  /// 进入分屏（移动端/桌面端通用）：原全屏播放器释放时保留当前朝向与
  /// 已下载文件，由分屏宿主接管；分屏关闭时再恢复应用默认朝向。
  bool _handedOffToSplit = false;
  bool _orientationHeld = false;
  final Object _orientationOwner = Object();
  static const _speeds = <double>[0.5, 0.75, 1, 1.25, 1.5, 2];

  bool get _ownsAccount =>
      _accountClientId != null &&
      TdClient.shared.activeSlot == _accountSlot &&
      TdClient.shared.clientId(_accountSlot) == _accountClientId;

  @override
  void initState() {
    super.initState();
    CallSessionCoordinator.shared.registerInterruption(this, _pauseForCall);
    _startupWatch.start();
    _accountSlot = TdClient.shared.activeSlot;
    _contentReports = TdMediaReports(accountSlot: _accountSlot);
    _accountClientId = TdClient.shared.clientId(_accountSlot);
    _resumeStore = VideoResumeStore(
      VideoResumeIdentity(
        accountSlot: _accountSlot,
        fileId: widget.video.id,
        sourceChatId: widget.sourceChatId,
        messageId: widget.messageId,
      ),
    );
    AdAudioGuard.instance.register(pause: _pauseForAd, resume: _resumeAfterAd);
    if (widget.initialMuted || CallSessionCoordinator.shared.occupied)
      _volume = 0;
    _syncOrientationHold();
    VideoPiPController.instance.addListener(_onPiPControllerChanged);
    VideoSplitController.instance.addListener(_onSplitControllerChanged);
    IndependentWindowCoordinator.instance.addListener(
      _onIndependentPresentationChanged,
    );
    unawaited(VideoInterstitialController.shared.preload());
    VideoInterstitialController.shared.enterVideoSession(widget.video.id);
    // iOS 15 can deadlock VideoToolbox/FVP when a native texture opens in the
    // same frame as the fullscreen route. Paint the opaque player shell first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (isDesktopPlatform ||
        widget.presentation != VideoPlayerPresentation.fullscreen ||
        PlusMediaScope.of(context) != null ||
        _ownedPlusSession != null) {
      return;
    }
    _ownedPlusSession = PlusMediaSession(
      chatContext: context,
      sourceValid: () => mounted && _ownsAccount,
    );
  }

  PlusMediaSession? get _plusSession =>
      PlusMediaScope.of(context) ?? _ownedPlusSession;

  void _onIndependentPresentationChanged() {
    if (mounted) setState(() {});
  }

  void _onPiPControllerChanged() {
    if (widget.presentation == VideoPlayerPresentation.pictureInPicture) {
      // 悬浮窗本体是 PiP 会话的宿主；它切换到全屏/分屏时在自身 dispose
      // 前暂停并保留下载，避免双播与重复下载。
      final pip = VideoPiPController.instance;
      if (!pip.isHandingOff ||
          pip.session?.video.id != widget.video.id ||
          _handedOffToPiP) {
        return;
      }
      _handedOffToPiP = true;
      final c = _controller;
      if (c != null && c.value.isPlaying) {
        unawaited(c.pause());
      }
      return;
    }
    final session = VideoPiPController.instance.session;
    if (session == null || session.video.id != widget.video.id) return;
    if (_handedOffToPiP) return;
    _handedOffToPiP = true;
    if (kDebugMode) {
      debugPrint(
        '[video-pip] in-app handoff video=${widget.video.id} '
        'chat=${widget.sourceChatId}',
      );
    }
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      unawaited(c.pause());
    }
  }

  void _onSplitControllerChanged() {
    if (widget.currentMode != VideoDisplayMode.split) return;
    final split = VideoSplitController.instance;
    if (!split.isHandingOff ||
        split.session?.video.id != widget.video.id ||
        _handedOffToSplit) {
      return;
    }
    _handedOffToSplit = true;
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      unawaited(c.pause());
    }
  }

  @override
  void didUpdateWidget(covariant VideoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presentation != widget.presentation) {
      _syncOrientationHold();
    }
  }

  bool get _shouldHoldOrientation =>
      widget.presentation == VideoPlayerPresentation.fullscreen;

  void _syncOrientationHold() {
    final want = _shouldHoldOrientation;
    if (want && !_orientationHeld) {
      _orientationHeld = true;
      unawaited(VideoPlayerOrientation.acquire(owner: _orientationOwner));
    } else if (!want && _orientationHeld) {
      _releaseOrientationHold();
    }
  }

  void _releaseOrientationHold({bool keepLandscape = false}) {
    if (!_orientationHeld) return;
    _orientationHeld = false;
    unawaited(
      VideoPlayerOrientation.release(
        owner: _orientationOwner,
        keepLandscape: keepLandscape,
        freeForSplit: VideoSplitController.instance.isOpen,
      ),
    );
  }

  /// 移动端全屏播放器内手动横屏/竖屏切换。
  Future<void> _toggleLandscape() async {
    if (_landscapeToggling || _closed || !_orientationHeld) return;
    _landscapeToggling = true;
    final landscape = _usesPhoneLandscape(context);
    _manualLandscapeOverride = !landscape;
    if (kDebugMode) {
      debugPrint('[video-pip] landscape override $_manualLandscapeOverride');
    }
    await VideoPlayerOrientation.setLandscapeOverride(
      _manualLandscapeOverride!,
      owner: _orientationOwner,
    );
    _landscapeToggling = false;
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    if (_loadInFlight || !_ownsAccount) return;
    _loadInFlight = true;
    try {
      _progressSub = TdFileCenter.shared
          .progress(
            widget.video.id,
            accountSlot: _accountSlot,
            fetchInitial: false,
          )
          .listen((progress) {
            if (!mounted || !_ownsAccount) return;
            final now = DateTime.now();
            final previousAt = _lastProgressAt;
            final deltaBytes = progress.downloaded - _lastProgressBytes;
            if (previousAt != null && deltaBytes > 0) {
              final seconds =
                  now.difference(previousAt).inMilliseconds /
                  Duration.millisecondsPerSecond;
              if (seconds > 0) {
                _downloadSpeed = deltaBytes / seconds;
              }
            }
            _lastProgressAt = now;
            _lastProgressBytes = progress.downloaded;
            // Download progress is only shown in the optional technical
            // overlay.  Avoid rebuilding the video texture for every TDLib
            // progress event while the controls are hidden.
            _progress = progress;
            if (mounted && _controlsVisible) {
              final now = DateTime.now();
              if (_lastUiRefreshAt == null ||
                  now.difference(_lastUiRefreshAt!) >=
                      const Duration(milliseconds: 200)) {
                _lastUiRefreshAt = now;
                setState(() {});
              }
            }
          });
      final completedPath = await _completedLocalVideoPath();
      if (!mounted || !_ownsAccount) return;
      if (completedPath != null) {
        _localPath = completedPath;
        _openedCompletedLocalFile = true;
        final initialized = await _initializeFromFile(completedPath);
        if (initialized || !mounted) return;
        _openedCompletedLocalFile = false;
      }
      // 长视频 pre-roll：本地已下载/短视频/PiP/GIF 一律跳过；广告未就绪
      // 直接跳过（绝不等待）；展示期间不启动流服务器，取消后正常播放。
      final longEnough = isLongVideo(widget.videoDuration);
      final preRollExempt =
          completedPath != null ||
          widget.looping ||
          widget.presentation == VideoPlayerPresentation.pictureInPicture ||
          !longEnough;
      final preRoll = await VideoInterstitialController.shared.maybeShowPreRoll(
        videoId: widget.video.id,
        exempt: preRollExempt,
        placement: _plusSession?.placement(AdPlacementKind.preRoll, context),
      );
      await preRoll.settled;
      if (!mounted || !_ownsAccount) return;
      final server = TdVideoStreamServer(
        widget.video.id,
        accountSlot: _accountSlot,
        durationSeconds: widget.videoDuration?.inSeconds ?? 0,
      );
      _streamServer = server;
      final uri = await server.start();
      if (kDebugMode) {
        debugPrint(
          '[video-startup] stream-ready=${_startupWatch.elapsedMilliseconds}ms',
        );
      }
      if (!mounted || !_ownsAccount) {
        unawaited(server.close());
        return;
      }
      if (uri == null) {
        await _handleTransientLoadFailure();
        return;
      }
      _localPath = uri.toString();
      final initialized = await _initializeFromUri(uri);
      if (kDebugMode &&
          widget.presentation == VideoPlayerPresentation.pictureInPicture) {
        debugPrint(
          '[video-pip] overlay player ${initialized ? "ready" : "failed"} '
          'video=${widget.video.id}',
        );
      }
      if (initialized || !mounted) return;
      await _handleTransientLoadFailure();
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('[video-player] load failed: $error\n$stackTrace');
      }
      await _releasePlaybackResources(cancelDownload: false);
      if (!mounted) return;
      await _handleTransientLoadFailure();
    } finally {
      _loadInFlight = false;
      // Do not tear down a newly opened texture from a transient native error
      // reported in the same frame.  The playback watchdog confirms errors
      // for a short period before scheduling recovery.
    }
  }

  /// 失败态重试：释放旧资源后重新加载。
  Future<void> _retry() async {
    if (_loadInFlight) return;
    _automaticRecoveryCount = 0;
    _initialLoadRetryCount = 0;
    await _releasePlaybackResources(cancelDownload: true);
    if (!mounted) return;
    setState(() => _failed = false);
    await _load();
  }

  int _initialLoadRetryCount = 0;

  /// Range startup and hardware texture creation can fail transiently while
  /// TDLib is extending the file prefix.  Do a few quiet, bounded retries so
  /// users do not get a retry button for a recoverable startup race.
  Future<void> _handleTransientLoadFailure() async {
    if (!mounted || _closed) return;
    if (_initialLoadRetryCount < 3) {
      _initialLoadRetryCount++;
      await _releasePlaybackResources(cancelDownload: false);
      if (!mounted || _closed) return;
      final delay = Duration(milliseconds: 500 * _initialLoadRetryCount);
      Future<void>.delayed(delay, () {
        if (mounted && !_closed && !_loadInFlight && !_failed) {
          unawaited(_load());
        }
      });
      return;
    }
    setState(() => _failed = true);
    showToast(context, _loadFailureKey);
  }

  String get _loadFailureKey => _localSourceMissingWithoutRemote
      ? AppStringKeys.videoPlayerLocalFileMissing
      : AppStringKeys.videoPlayerLoadFailed;

  /// 释放播放资源（控制器/流服务器/下载/PiP 准备）。dispose 与重试共用。
  Future<void> _releasePlaybackResources({required bool cancelDownload}) async {
    _scrubbingMs = null;
    _hideTimer?.cancel();
    _hideTimer = null;
    _playbackWatchdogTimer?.cancel();
    _playbackWatchdogTimer = null;
    _playbackErrorTimer?.cancel();
    _playbackErrorTimer = null;
    unawaited(_progressSub?.cancel());
    _progressSub = null;
    final preparedPiPId = _systemPiPId;
    if (!_systemPiPHandoff && preparedPiPId != null) {
      unawaited(
        IndependentWindowCoordinator.instance
            .cancelPreparedVideoPictureInPicture(preparedPiPId),
      );
    }
    _systemPiPId = null;
    final shouldCancelDownload =
        cancelDownload &&
        !_systemPiPHandoff &&
        !_handedOffToPiP &&
        !_handedOffToSplit &&
        !_openedCompletedLocalFile &&
        _progress?.isCompleted != true;
    await _streamServer?.close(cancelWhenUnused: shouldCancelDownload);
    _streamServer = null;
    final session = _session;
    _session = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      c.removeListener(_onTick);
    }
    if (session != null) {
      session.removeReleaseListener(_onSessionReleased);
      await session.release();
      try {
        // release() detaches Flutter ownership immediately, while MDK finishes
        // FrameReader teardown on mdk.read. A retry/seek recovery must not
        // create its replacement until that native worker has exited.
        await session.nativeReleaseDone.timeout(const Duration(seconds: 6));
      } catch (_) {
        // The coordinator keeps the unfinished release quarantined; open()
        // will refuse an overlapping user-facing player and retry safely.
      }
    } else if (c != null) {
      await MediaSessionCoordinator.shared.disposeController(c);
    }
    _syncScreenWake();
  }

  /// 播放中保持屏幕常亮（移动端防休眠黑屏）；仅状态变化时调用插件。
  void _syncScreenWake() {
    final want = _controller?.value.isPlaying ?? false;
    if (want == _screenWakeHeld) return;
    _screenWakeHeld = want;
    unawaited(want ? WakelockPlus.enable() : WakelockPlus.disable());
  }

  Future<String?> _completedLocalVideoPath() async {
    final clientId = _accountClientId;
    if (!_ownsAccount || clientId == null) return null;
    _localSourceMissingWithoutRemote = false;
    try {
      final resolution = await TdFileCenter.shared.resolveUsableFile(
        widget.video.id,
        accountSlot: _accountSlot,
      );
      if (!_ownsAccount) return null;
      _localSourceMissingWithoutRemote =
          resolution.availability == TdFileAvailability.staleCompletedLocal;
      final file = resolution.file;
      final local = file.obj('local');
      if (local?.boolean('is_downloading_completed') != true) return null;
      final path = resolution.path;
      if (path == null) return null;
      final localFile = File(path);
      if (!await localFile.exists()) return null;
      if (!_ownsAccount) return null;
      final length = await localFile.length();
      if (!_ownsAccount) return null;
      if (length <= 0) return null;
      final expected = file.integer('expected_size') ?? 0;
      final size = file.integer('size') ?? 0;
      final total = expected > 0 ? expected : size;
      if (total > 0 && length < total) return null;
      _progress = TdFileProgress(
        fileId: widget.video.id,
        downloaded: total > 0 ? total : length,
        prefixDownloaded: total > 0 ? total : length,
        total: total > 0 ? total : length,
        isActive: false,
        isCompleted: true,
      );
      return path;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _initializeFromFile(String path) async {
    return _initializeSource(MediaSource.file(path));
  }

  Future<bool> _initializeFromUri(Uri uri) async {
    return _initializeSource(MediaSource.network(uri));
  }

  Future<bool> _initializeSource(MediaSource source) async {
    // FVP/MDK does not reliably recover after a failed stream open. Each
    // attempt must own a fresh native texture and decoder; retrying initialize
    // on the failed controller is the cause of short-video "tap retry" loops.
    const retryDelays = [800];
    for (var attempt = 0; attempt < 2; attempt++) {
      MediaSession? session;
      try {
        session = await MediaSessionCoordinator.shared.open(
          source,
          kind: MediaKind.video,
          owner: MediaSessionOwner.fullscreen,
          textureBudget: _nativeTextureBudget(),
          encodedSizeBytes: widget.video.size,
        );
        if (!mounted || !_ownsAccount || _closed) {
          await session.release();
          return true;
        }
        final controller = session.controller;
        if (kDebugMode) {
          debugPrint(
            '[video-startup] initialized=${_startupWatch.elapsedMilliseconds}ms',
          );
        }
        unawaited(
          Future.wait<void>([
            controller.setLooping(widget.looping),
            controller.setPlaybackSpeed(_speed),
            controller.setVolume(
              CallSessionCoordinator.shared.occupied ? 0 : _volume,
            ),
          ]).timeout(const Duration(seconds: 4)).catchError((_) => <void>[]),
        );
        // Establish a healthy decoder/HTTP stream at byte zero before seeking.
        // Seeking an unopened sparse stream is a common source of native
        // initialization errors on both MDK and platform decoders.
        await controller.play().timeout(const Duration(seconds: 8));
        final resume = await _loadResumePosition(controller.value.duration);
        if (resume > Duration.zero) {
          await Future<void>.delayed(const Duration(milliseconds: 160));
          try {
            await controller
                .seekTo(resume)
                .timeout(const Duration(seconds: 15));
            await controller.play().timeout(const Duration(seconds: 8));
          } catch (error) {
            // Resume is best effort. Keep the already healthy playback session
            // instead of showing a failure that requires a manual retry.
            if (kDebugMode) {
              debugPrint('[video-player] resume seek deferred: $error');
            }
            if (controller.value.hasError) rethrow;
          }
        }
        if (!mounted || !_ownsAccount || _closed) {
          await session.release();
          return true;
        }
        _postRollFired = false;
        _scrubbingMs = null;
        _hasPresentedVideoFrame = false;
        _stableVideoSize = _initialVideoSize(controller);
        controller.addListener(_onTick);
        session.addReleaseListener(_onSessionReleased);
        setState(() {
          _session = session;
          _controller = controller;
        });
        _initialLoadRetryCount = 0;
        unawaited(_applyVideoOrientation(controller));
        _lastPlaybackAdvanceAt = DateTime.now();
        _watchdogPositionMs = controller.value.position.inMilliseconds;
        _playbackWatchdogTimer?.cancel();
        _playbackWatchdogTimer = Timer.periodic(
          const Duration(seconds: 5),
          (_) => _checkPlaybackHealth(),
        );
        _syncScreenWake();
        unawaited(_isSystemPictureInPictureSupported());
        _scheduleHide();
        return true;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[video-player] init attempt $attempt failed: $e');
        }
        if (session != null) {
          await session.release();
          try {
            await session.nativeReleaseDone.timeout(const Duration(seconds: 6));
          } catch (_) {}
        }
        if (!mounted || !_ownsAccount || _closed) return false;
        if (attempt < retryDelays.length) {
          await Future<void>.delayed(
            Duration(milliseconds: retryDelays[attempt]),
          );
          continue;
        }
        return false;
      }
    }
    return false;
  }

  // Rebuild for play/pause + scrubber position changes.
  void _onTick() {
    _syncScreenWake();
    final c = _controller;
    if (c != null && c.value.isInitialized) {
      final pos = c.value.position;
      final dur = c.value.duration;
      if (!_hasPresentedVideoFrame && pos > Duration.zero) {
        _hasPresentedVideoFrame = true;
        if (!_contentReported &&
            widget.sourceChatId != null &&
            widget.messageId != null &&
            _ownsAccount) {
          _contentReported = true;
          unawaited(
            _contentReports
                .opened(widget.sourceChatId!, widget.messageId!)
                .then((ok) {
                  if (!ok) _contentReported = false;
                }),
          );
        }
        if (kDebugMode) {
          debugPrint(
            '[video-startup] first-frame=${_startupWatch.elapsedMilliseconds}ms',
          );
        }
      }
      _checkPlaybackHealth();
      _syncBufferingIndicator(c.value.isBuffering);
      // 自然播放完成 → post-roll（与 pre-roll 共享频率池；手动 seek 不触发）。
      if (!_postRollFired &&
          dur > Duration.zero &&
          pos >= dur &&
          _lastTickPlaying &&
          pos.inMilliseconds - _lastTickPosMs <= 2500 &&
          !widget.looping &&
          widget.presentation != VideoPlayerPresentation.pictureInPicture) {
        _postRollFired = true;
        unawaited(
          VideoInterstitialController.shared.maybeShowPostRoll(
            videoId: widget.video.id,
            placement: _plusSession?.placement(
              AdPlacementKind.postRoll,
              context,
            ),
          ),
        );
      }
      _lastTickPlaying = c.value.isPlaying;
      _lastTickPosMs = pos.inMilliseconds;
    }
    _storePlaybackPositionIfNeeded();
    // VideoPlayer listens to its controller independently.  Rebuilding the
    // whole chrome for every native tick can briefly detach/repaint the FVP
    // texture on desktop and mobile, especially while a range request is
    // being buffered.  Keep the timeline responsive, but cap parent rebuilds.
    final now = DateTime.now();
    if (mounted &&
        (_controlsVisible || _scrubbingMs != null || _showBufferingIndicator) &&
        (_lastUiRefreshAt == null ||
            now.difference(_lastUiRefreshAt!) >=
                const Duration(milliseconds: 250))) {
      _lastUiRefreshAt = now;
      setState(() {});
    }
  }

  void _syncBufferingIndicator(bool buffering) {
    if (!mounted) return;
    if (!buffering) {
      _bufferingIndicatorTimer?.cancel();
      _bufferingIndicatorTimer = null;
      if (_showBufferingIndicator) {
        setState(() => _showBufferingIndicator = false);
      }
      return;
    }
    if (_showBufferingIndicator || _bufferingIndicatorTimer != null) return;
    // Do not paint a dark veil for a one-frame/short range-buffer event.  A
    // spinner is shown only when buffering is sustained, leaving the last
    // decoded frame visible underneath.
    _bufferingIndicatorTimer = Timer(const Duration(milliseconds: 350), () {
      _bufferingIndicatorTimer = null;
      final c = _controller;
      if (!mounted || c == null || !c.value.isBuffering) return;
      setState(() => _showBufferingIndicator = true);
    });
  }

  void _onSessionReleased() {
    final controller = _controller;
    controller?.removeListener(_onTick);
    _session = null;
    _controller = null;
    _playbackWatchdogTimer?.cancel();
    _playbackWatchdogTimer = null;
    _playbackErrorTimer?.cancel();
    _playbackErrorTimer = null;
    _bufferingIndicatorTimer?.cancel();
    _bufferingIndicatorTimer = null;
    _showBufferingIndicator = false;
    _syncScreenWake();
    if (!mounted || _closed) return;
    setState(() => _failed = false);
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && !_closed) unawaited(_recoverPlaybackAutomatically());
    });
  }

  void _checkPlaybackHealth() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final value = c.value;
    final now = DateTime.now();
    final positionMs = value.position.inMilliseconds;
    if (positionMs > _watchdogPositionMs + 120) {
      _watchdogPositionMs = positionMs;
      _lastPlaybackAdvanceAt = now;
    }
    final stalledFor = now.difference(_lastPlaybackAdvanceAt ?? now);
    final stalled =
        value.isPlaying &&
        value.duration > Duration.zero &&
        value.position < value.duration &&
        stalledFor >= const Duration(seconds: 25);
    if (value.hasError || stalled) {
      // FVP may briefly expose an error while a range is being replenished.
      // Releasing the controller immediately blanks the texture and creates
      // the visible flash reported on all four platforms. Confirm the error
      // remains present before rebuilding the decoder.
      _playbackErrorTimer ??= Timer(const Duration(seconds: 2), () {
        _playbackErrorTimer = null;
        final current = _controller?.value;
        final stillStalled =
            current != null &&
            current.isPlaying &&
            current.duration > Duration.zero &&
            current.position < current.duration &&
            DateTime.now().difference(
                  _lastPlaybackAdvanceAt ?? DateTime.now(),
                ) >=
                const Duration(seconds: 25);
        if (mounted && (current?.hasError == true || stillStalled)) {
          unawaited(_recoverPlaybackAutomatically());
        }
      });
    } else {
      _playbackErrorTimer?.cancel();
      _playbackErrorTimer = null;
    }
  }

  Future<void> _recoverPlaybackAutomatically() async {
    if (!mounted || _automaticRecoveryInFlight || _loadInFlight || _closed) {
      return;
    }
    // A short-lived Range/texture hiccup should not immediately replace the
    // player with a manual retry button. Keep a small bounded recovery budget
    // before declaring a genuine playback failure.
    if (_automaticRecoveryCount >= 4) {
      if (mounted && !_failed) setState(() => _failed = true);
      return;
    }
    _automaticRecoveryInFlight = true;
    _automaticRecoveryCount += 1;
    try {
      await _releasePlaybackResources(cancelDownload: false);
      if (!mounted || _closed) return;
      setState(() => _failed = false);
      await _load();
    } finally {
      _automaticRecoveryInFlight = false;
    }
  }

  Future<void> _pauseForAd() async {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      _pausedForAd = true;
      await controller.pause();
    }
  }

  Future<void> _resumeAfterAd() async {
    if (!_pausedForAd) return;
    _pausedForAd = false;
    await _controller?.play();
  }

  void _scheduleHide() {
    if (!mounted) return;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || _closed) return;
      final playing = _controller?.value.isPlaying ?? false;
      // 播放中或仍在加载（无控制器）时自动隐藏；暂停时保持可见。
      if (playing || _controller == null) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _revealControls() {
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleHide();
  }

  Future<void> _seekBy(Duration delta) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final duration = c.value.duration;
    var next = c.value.position + delta;
    if (next < Duration.zero) next = Duration.zero;
    if (duration > Duration.zero && next > duration) next = duration;
    await c.seekTo(next);
    if (!mounted) return;
    _revealControls();
  }

  void _nudgeVolume(double delta) {
    _setVolume(_volume + delta);
    _scheduleHide();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mods = HardwareKeyboard.instance.logicalKeysPressed;
    final shortcut =
        mods.contains(LogicalKeyboardKey.metaLeft) ||
        mods.contains(LogicalKeyboardKey.metaRight) ||
        mods.contains(LogicalKeyboardKey.controlLeft) ||
        mods.contains(LogicalKeyboardKey.controlRight);
    if (shortcut && key == LogicalKeyboardKey.keyC) {
      unawaited(_copyCurrent());
      return KeyEventResult.handled;
    }
    if (shortcut && key == LogicalKeyboardKey.keyV) {
      unawaited(DesktopComposerPasteBridge.paste());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      unawaited(_togglePlay());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(_seekBy(const Duration(seconds: -10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(_seekBy(const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _nudgeVolume(0.1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _nudgeVolume(-0.1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      final switchMode = widget.onSwitchMode;
      if (switchMode != null &&
          widget.currentMode != VideoDisplayMode.fullscreen) {
        unawaited(_selectDisplayMode(VideoDisplayMode.fullscreen, switchMode));
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Future<void> _copyCurrent() async {
    final path = await _completedLocalVideoPath();
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      showToast(context, AppStringKeys.mediaClipboardNotReady);
      return;
    }
    final ok = await NavoClipboard.writeFiles([path]);
    if (!mounted) return;
    showToast(
      context,
      ok
          ? AppStringKeys.mediaClipboardCopied
          : AppStringKeys.mediaClipboardCopyFailed,
    );
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
      if (!mounted) return;
      setState(() => _controlsVisible = true);
      _hideTimer?.cancel();
    } else {
      // Restart from the beginning if it finished.
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
      if (!mounted) return;
      setState(() => _controlsVisible = true);
      _scheduleHide();
    }
  }

  Future<void> _setSpeed(double speed) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final previous = _speed;
    final overlay = Overlay.of(context);
    final failureMessage = AppStringKeys.videoPlayerSpeedChangeFailed.l10n(
      context,
    );
    setState(() {
      // Update first so the synchronous controller listener persists the new
      // value rather than overwriting it with the previous resume rate.
      _speed = speed;
      _controlsVisible = true;
    });
    try {
      await c.setPlaybackSpeed(speed).timeout(const Duration(seconds: 3));
      if (!mounted || !identical(c, _controller)) return;
      if ((c.value.playbackSpeed - speed).abs() > 0.001) {
        throw StateError('playback speed was not committed');
      }
      _scheduleHide();
    } catch (error) {
      if (!mounted || !identical(c, _controller)) return;
      setState(() => _speed = previous);
      try {
        await c.setPlaybackSpeed(previous).timeout(const Duration(seconds: 1));
      } catch (_) {}
      if (!mounted || !identical(c, _controller)) return;
      showToastOverlay(overlay, failureMessage);
      if (kDebugMode) {
        debugPrint('[video-player] playback speed failed: $error');
      }
    }
  }

  Future<void> _pauseForCall() async {
    _volume = 0;
    final c = _controller;
    if (c != null && c.value.isInitialized) {
      await c.pause();
      await c.setVolume(0);
    }
    if (mounted) setState(() {});
  }

  Future<void> _setVolume(double volume) async {
    if (volume > 0 && !await CallSessionCoordinator.shared.requestStop())
      return;
    if (!mounted) return;
    final next = volume.clamp(0.0, 1.0);
    await _controller?.setVolume(
      CallSessionCoordinator.shared.occupied ? 0 : next,
    );
    if (!mounted) return;
    setState(() {
      _volume = next;
      _controlsVisible = true;
    });
  }

  void _toggleMute() {
    _hideTimer?.cancel();
    _setVolume(_volume <= 0.01 ? 1 : 0);
    _scheduleHide();
  }

  Future<Duration> _loadResumePosition(Duration duration) async {
    if (widget.looping ||
        duration <= VideoResumeStore.minimum + VideoResumeStore.endSlack) {
      return Duration.zero;
    }
    return _resumeStore.load(duration);
  }

  void _storePlaybackPositionIfNeeded() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final positionMs = c.value.position.inMilliseconds;
    if ((positionMs - _lastSavedPositionMs).abs() <
        VideoResumeStore.saveStep.inMilliseconds) {
      return;
    }
    unawaited(_storePlaybackPosition(force: true));
  }

  Future<void> _storePlaybackPosition({bool force = false}) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final value = c.value;
    final duration = value.duration;
    final position = value.position;
    if (!force &&
        (position.inMilliseconds - _lastSavedPositionMs).abs() <
            VideoResumeStore.saveStep.inMilliseconds) {
      return;
    }
    _lastSavedPositionMs = position.inMilliseconds;
    if (widget.looping) return;
    await _resumeStore.save(position, duration);
  }

  Future<bool> _startSystemPictureInPicture() async {
    if (_systemPiPStarting) return false;
    _systemPiPStarting = true;
    try {
      final c = _controller;
      final uri = _systemPiPSourceUri();
      if (c == null || !c.value.isInitialized || uri == null) return false;
      if (!await _isSystemPictureInPictureSupported()) return false;
      // 系统 PiP 只接本地完整文件：AVPlayer 需要完整可解析的 MP4 才能稳定
      // 渲染画面，流式半成品会出现“只有声音、画面黑/消失”。未完成时回退
      // 应用内悬浮窗（其他端同一套机制）。
      final sourceReady =
          SystemPictureInPicture.usesActivitySurface ||
          await _hasCompleteLocalSource();
      if (kDebugMode) {
        debugPrint(
          '[video-pip] system start chat=${widget.sourceChatId} '
          'video=${widget.video.id} complete=$sourceReady uri=$uri',
        );
      }
      if (!sourceReady) return false;

      // iOS creates an AVPlayer and decoder for system PiP. Only allocate
      // that second pipeline when the user actually requests the handoff.
      if (!mounted || _closed || !identical(_controller, c)) return false;
      final pauseForHandoff =
          !SystemPictureInPicture.usesActivitySurface && c.value.isPlaying;
      if (pauseForHandoff) {
        await c.pause();
        if (!mounted || _closed || !identical(_controller, c)) return false;
      }
      final id = '${widget.video.id}-${DateTime.now().microsecondsSinceEpoch}';
      _systemPiPId = id;
      final server = _streamServer;
      final started = await IndependentWindowCoordinator.instance
          .enterVideoPictureInPicture(
            id: id,
            uri: uri,
            position: c.value.position,
            speed: _speed,
            muted: _volume <= 0.01,
            aspectRatio: _mediaAspectRatio,
            onRestore: _systemPiPRestoreClosure(),
            onStop: SystemPictureInPicture.usesActivitySurface
                ? null
                : () async {
                    await server?.close();
                  },
          );
      if (!started) {
        if (_systemPiPId == id) _systemPiPId = null;
        if (pauseForHandoff &&
            mounted &&
            !_closed &&
            identical(_controller, c)) {
          await c.play();
        }
        return false;
      }
      if (!mounted || _closed || _systemPiPId != id) return false;
      if (kDebugMode) {
        debugPrint('[video-pip] system started video=${widget.video.id}');
      }
      if (SystemPictureInPicture.usesActivitySurface) {
        // Android PiP shrinks the current Activity, so the existing Flutter
        // video surface must remain mounted and playing.
        return true;
      }
      _systemPiPHandoff = true;
      _streamServer = null;
      if (!mounted) return false;
      _close();
      return true;
    } finally {
      _systemPiPStarting = false;
    }
  }

  Future<bool> _hasCompleteLocalSource() async {
    if (_openedCompletedLocalFile || _progress?.isCompleted == true) {
      return true;
    }
    final server = _streamServer;
    return server != null && await server.isLocalComplete;
  }

  Uri? _systemPiPSourceUri() {
    // 系统 PiP 一律用本地完整文件路径，避免把流式 URL 交给 AVPlayer
    // （半成品流会导致有声音无画面）。
    final local = _streamServer?._path;
    if (local != null && local.isNotEmpty) return Uri.file(local);
    final source = _localPath;
    if (source == null || source.isEmpty) return null;
    return source.startsWith('http://') || source.startsWith('https://')
        ? Uri.parse(source)
        : Uri.file(source);
  }

  /// 系统 PiP 恢复：点 PiP 窗口时重新打开全屏播放器（原生
  /// didRequestRestore → 本闭包）。
  Future<void> Function() _systemPiPRestoreClosure() {
    final nav = Navigator.of(context, rootNavigator: true);
    final video = widget.video;
    final thumb = widget.thumb;
    final width = widget.width;
    final height = widget.height;
    final sourceChatId = widget.sourceChatId;
    final messageId = widget.messageId;
    final initialMuted = widget.initialMuted;
    final looping = widget.looping;
    return () async {
      if (!nav.mounted) return;
      await showFullscreenMediaPage<void>(
        context: nav.context,
        builder: (_) => VideoPlayerView(
          video: video,
          thumb: thumb,
          width: width,
          height: height,
          sourceChatId: sourceChatId,
          messageId: messageId,
          initialMuted: initialMuted,
          looping: looping,
          presentation: VideoPlayerPresentation.fullscreen,
        ),
      );
    };
  }

  Future<bool> _isSystemPictureInPictureSupported() async {
    if (_systemPiPSupported) return true;
    final supported = await IndependentWindowCoordinator.instance
        .isSystemPictureInPictureSupported();
    if (mounted && _systemPiPSupported != supported) {
      setState(() => _systemPiPSupported = supported);
    }
    return supported;
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _releaseOrientationHold(
      keepLandscape: widget.presentation != VideoPlayerPresentation.fullscreen,
    );
    unawaited(_storePlaybackPosition(force: true));
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    CallSessionCoordinator.shared.unregisterInterruption(this);
    _ownedPlusSession?.dispose();
    AdAudioGuard.instance.unregister(
      pause: _pauseForAd,
      resume: _resumeAfterAd,
    );
    VideoPiPController.instance.removeListener(_onPiPControllerChanged);
    VideoSplitController.instance.removeListener(_onSplitControllerChanged);
    IndependentWindowCoordinator.instance.removeListener(
      _onIndependentPresentationChanged,
    );
    VideoInterstitialController.shared.leaveVideoSession(widget.video.id);
    // 非全屏播放器（分屏/悬浮窗）不拥有应用朝向，交给宿主决定：
    // 分屏保留自由旋转，悬浮窗本身不改变朝向。
    _releaseOrientationHold(
      keepLandscape:
          _handedOffToSplit ||
          widget.presentation != VideoPlayerPresentation.fullscreen,
    );
    unawaited(_storePlaybackPosition(force: true));
    _bufferingIndicatorTimer?.cancel();
    _playbackErrorTimer?.cancel();
    _bufferingIndicatorTimer = null;
    _playbackErrorTimer = null;
    unawaited(_releasePlaybackResources(cancelDownload: true));
    if (_screenWakeHeld) {
      _screenWakeHeld = false;
      unawaited(WakelockPlus.disable());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final ready = c != null && c.value.isInitialized;
    final windows = IndependentWindowCoordinator.instance;
    if (SystemPictureInPicture.usesActivitySurface &&
        windows.systemPictureInPictureActive &&
        windows.pictureInPictureOwner == PictureInPictureOwner.video) {
      return ColoredBox(
        color: Colors.black,
        child: ready
            ? Center(child: _StableVideoSurface(controller: c))
            : const SizedBox.expand(),
      );
    }
    final phase = _failed
        ? _PlayerPhase.failed
        : (ready ? _PlayerPhase.ready : _PlayerPhase.loading);
    final playerBody = Focus(
      autofocus: widget.presentation == VideoPlayerPresentation.fullscreen,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onHover: isDesktopPlatform ? (_) => _revealControls() : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 加载/就绪/失败均支持点按切换控制条（失败态点按无操作）。
          onTap: phase == _PlayerPhase.failed ? null : _toggleControls,
          onDoubleTap: ready
              ? () {
                  final switchMode = widget.onSwitchMode;
                  if (switchMode != null) {
                    final next =
                        widget.currentMode == VideoDisplayMode.fullscreen
                        ? VideoDisplayMode.pictureInPicture
                        : VideoDisplayMode.fullscreen;
                    unawaited(_selectDisplayMode(next, switchMode));
                  } else {
                    unawaited(_togglePlay());
                  }
                }
              : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              if (ready) _videoFrame(c) else _loadingState(),
              if (ready && !_hasPresentedVideoFrame) _loadingState(),
              if (ready && _showBufferingIndicator) _bufferingOverlay(),
              if (phase == _PlayerPhase.failed) _failedOverlay(),
              if (phase == _PlayerPhase.ready && _controlsVisible)
                ..._controlChromeBlocks(visible: true),
              if (ready &&
                  _controlsVisible &&
                  widget.presentation !=
                      VideoPlayerPresentation.pictureInPicture)
                _topTechnicalInfo(_debugText(c)),
              if (phase != _PlayerPhase.failed &&
                  _controlsVisible &&
                  phase == _PlayerPhase.loading &&
                  widget.presentation !=
                      VideoPlayerPresentation.pictureInPicture)
                _topTechnicalInfo(_loadingDebugText()),
              if (phase != _PlayerPhase.failed && _controlsVisible)
                ..._controls(c, phase),
              if (phase != _PlayerPhase.failed && (!ready || _controlsVisible))
                widget.presentation ==
                            VideoPlayerPresentation.pictureInPicture &&
                        ready
                    ? _pipTopBar(c)
                    : _closeButton(),
            ],
          ),
        ),
      ),
    );
    final wrapped = widget.presentation == VideoPlayerPresentation.fullscreen
        ? EscDismissible(enabled: false, onEscape: _close, child: playerBody)
        : playerBody;
    if (widget.presentation == VideoPlayerPresentation.embedded) {
      return Material(type: MaterialType.transparency, child: wrapped);
    }
    if (widget.presentation == VideoPlayerPresentation.pictureInPicture) {
      return Material(type: MaterialType.transparency, child: wrapped);
    }
    return Scaffold(backgroundColor: Colors.black, body: wrapped);
  }

  double get _mediaAspectRatio {
    final width = widget.width ?? 0;
    final height = widget.height ?? 0;
    return width > 0 && height > 0 ? width / height : 16 / 9;
  }

  bool _usesCompactChrome(BuildContext context) {
    return _usesPhoneFullscreen(context) ||
        widget.presentation == VideoPlayerPresentation.embedded;
  }

  List<Widget> _controlChromeBlocks({required bool visible}) {
    if (widget.presentation == VideoPlayerPresentation.pictureInPicture) {
      return const [];
    }
    final media = MediaQuery.of(context);
    final layout = _controlsLayout(context);
    final landscape = _usesPhoneLandscape(context);
    final topInset = widget.presentation == VideoPlayerPresentation.fullscreen
        ? media.padding.top
        : 0.0;
    final bottomInset =
        widget.presentation == VideoPlayerPresentation.fullscreen
        ? media.padding.bottom
        : 0.0;
    // Landscape immersive: thinner top veil (notch only + close row).
    final topHeight = landscape
        ? topInset + 48
        : topInset + (layout.timelineCompact ? 56 : 104);
    final bottomHeight = bottomInset + _bottomChromeHeight(layout);
    Widget block({required bool top}) {
      return IgnorePointer(
        child: AnimatedOpacity(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 160),
          ),
          curve: Curves.easeOut,
          opacity: visible ? 1 : 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: [
                  Colors.black.withValues(alpha: .68),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return [
      Positioned(
        left: 0,
        top: 0,
        right: 0,
        height: topHeight,
        child: block(top: true),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: bottomHeight,
        child: block(top: false),
      ),
    ];
  }

  double _bottomChromeHeight(_VideoControlsLayout layout) {
    final timelineHeight = layout.playButtonSize.height;
    final secondaryHeight = layout.actionButtonSize;
    final contentHeight = layout.timelineAtBottom
        ? secondaryHeight + layout.actionGap + timelineHeight
        : timelineHeight + 24 + secondaryHeight;
    return layout.bottomPadding + contentHeight + 14;
  }

  double _controlsBottom(_VideoControlsLayout layout) {
    final bottomInset =
        widget.presentation == VideoPlayerPresentation.fullscreen
        ? MediaQuery.of(context).padding.bottom
        : 0.0;
    return bottomInset + layout.bottomPadding;
  }

  Widget _topTechnicalInfo(Widget child) {
    final media = MediaQuery.of(context);
    final layout = _controlsLayout(context);
    final landscape = _usesPhoneLandscape(context);
    final topInset = widget.presentation == VideoPlayerPresentation.fullscreen
        ? media.padding.top
        : 0.0;
    return Positioned(
      top: topInset + (landscape ? 6 : (layout.timelineCompact ? 10 : 36)),
      right: layout.right,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: landscape ? 180 : (layout.timelineCompact ? 220 : 300),
        ),
        child: child,
      ),
    );
  }

  Widget _videoFrame(VideoPlayerController c) {
    final videoSize = _displayVideoSize(c);
    if (videoSize.width <= 0 || videoSize.height <= 0) {
      return const SizedBox.expand();
    }
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fitted = _containSize(videoSize, constraints.biggest);
          return Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: fitted.width,
              height: fitted.height,
              child: ClipRect(
                child: FittedBox(
                  child: SizedBox(
                    width: videoSize.width,
                    height: videoSize.height,
                    // Keep the native texture in its own layer. Controls,
                    // progress and buffering state may rebuild above it, but
                    // must not force a repaint of the video surface.
                    child: _StableVideoSurface(controller: c),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Size _displayVideoSize(VideoPlayerController c) {
    // Prefer decoded dimensions — TDLib metadata can be wrong/rotated and was
    // causing letterbox / stretch when opening the player.
    final size = c.value.size;
    if (size.width > 0 && size.height > 0) {
      // Decoder backends can briefly publish a zero/rotated size while a
      // range is being replenished. Keep one stable geometry for this
      // playback session so the texture is never visibly re-laid out.
      return _stableVideoSize ??= size;
    }
    if (_stableVideoSize != null) return _stableVideoSize!;

    final controllerAspect = c.value.aspectRatio;
    if (controllerAspect.isFinite && controllerAspect > 0) {
      return Size(controllerAspect, 1);
    }

    final metadataAspect = _metadataAspectRatio();
    if (metadataAspect != null) return Size(metadataAspect, 1);

    return Size.zero;
  }

  Size? _initialVideoSize(VideoPlayerController controller) {
    final size = controller.value.size;
    if (size.width > 0 && size.height > 0) return size;
    final aspect = controller.value.aspectRatio;
    if (aspect.isFinite && aspect > 0) return Size(aspect, 1);
    final metadata = _metadataAspectRatio();
    return metadata == null ? null : Size(metadata, 1);
  }

  /// FVP's BGRA output texture is otherwise created at source resolution.
  /// Bound it to the actual physical viewport (without ever upscaling above
  /// the source; FVP applies the fit) so a 1080p window does not retain a 4K
  /// texture. The route has painted once before initialization, making these
  /// constraints stable for the playback session.
  Size? _nativeTextureBudget() {
    if (!mounted) return null;
    final renderObject = context.findRenderObject();
    final logical = renderObject is RenderBox && renderObject.hasSize
        ? renderObject.size
        : MediaQuery.sizeOf(context);
    if (logical.width <= 0 || logical.height <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 4.0);
    const maxEdge = 4096.0;
    return Size(
      (logical.width * dpr).clamp(1.0, maxEdge),
      (logical.height * dpr).clamp(1.0, maxEdge),
    );
  }

  double? _metadataAspectRatio() {
    final width = widget.width;
    final height = widget.height;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return width / height;
  }

  Size _containSize(Size content, Size bounds) {
    if (bounds.width <= 0 || bounds.height <= 0) return Size.zero;
    final scale = math.min(
      bounds.width / content.width,
      bounds.height / content.height,
    );
    return Size(content.width * scale, content.height * scale);
  }

  bool _usesPhoneFullscreen(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return widget.presentation == VideoPlayerPresentation.fullscreen &&
        size.shortestSide < kVideoPlayerPhoneShortestSide;
  }

  Future<void> _applyVideoOrientation(VideoPlayerController controller) async {
    if (!mounted ||
        _closed ||
        !_orientationHeld ||
        !identical(_controller, controller) ||
        !_usesPhoneFullscreen(context) ||
        !videoPlayerIsPhoneFormFactor()) {
      return;
    }
    final desired =
        _manualLandscapeOverride ??
        videoPlayerShouldAutoLandscape(
          videoSize: _displayVideoSize(controller),
          isPhoneFullscreen: true,
          looping: widget.looping,
        );
    await VideoPlayerOrientation.setLandscapeOverride(
      desired,
      owner: _orientationOwner,
    );
  }

  bool _usesPhoneLandscape(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return _usesPhoneFullscreen(context) && size.width > size.height;
  }

  _VideoControlsLayout _controlsLayout(BuildContext context) {
    final embedded = widget.presentation == VideoPlayerPresentation.embedded;
    final compactChrome = _usesCompactChrome(context);
    final landscape = _usesPhoneLandscape(context);
    final media = MediaQuery.of(context);
    final left = landscape
        ? math.max(media.padding.left, 10.0)
        : (embedded ? 12.0 : (compactChrome ? 14.0 : 54.0));
    final right = landscape
        ? math.max(media.padding.right, 12.0)
        : (embedded ? 12.0 : (compactChrome ? 16.0 : 38.0));
    return _VideoControlsLayout(
      left: left,
      right: right,
      playButtonSize: compactChrome ? const Size(44, 44) : const Size(78, 64),
      playIconSize: compactChrome ? 30 : 58,
      playGap: compactChrome ? 8 : 10,
      timeGap: compactChrome ? 8 : 12,
      timeStyle: TextStyle(
        color: const Color(0xFF8E8E93),
        fontSize: compactChrome ? 15 : 20,
        fontWeight: FontWeight.w500,
      ),
      actionButtonSize: compactChrome ? 36 : 50,
      actionGap: compactChrome ? 8 : 12,
      bottomPadding: landscape ? 4 : (compactChrome ? 10 : 24),
      timelineCompact: compactChrome,
      timelineAtBottom: compactChrome,
    );
  }

  Widget _closeButton() {
    final pip = widget.presentation == VideoPlayerPresentation.pictureInPicture;
    final embedded = widget.presentation == VideoPlayerPresentation.embedded;
    final phoneFullscreen = _usesPhoneFullscreen(context);
    final landscape = _usesPhoneLandscape(context);
    final media = MediaQuery.of(context);
    return Positioned(
      top: pip
          ? 3
          : (embedded
                ? 8
                : media.padding.top +
                      (landscape ? 4 : (phoneFullscreen ? 6 : 12))),
      left: pip || embedded
          ? null
          : (landscape
                ? math.max(media.padding.left, 8.0)
                : (phoneFullscreen ? 8 : 12)),
      right: pip ? 4 : (embedded ? 8 : null),
      child: pip || embedded
          ? _plainIconButton(HeroAppIcons.xmark.data, _close)
          : _roundIconButton(
              // Always X for dismiss — never a back chevron.
              HeroAppIcons.xmark.data,
              _close,
              size: phoneFullscreen ? 44 : 48,
            ),
    );
  }

  Widget _pipTopBar(VideoPlayerController c) {
    return Positioned(
      top: 3,
      left: 8,
      right: 4,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: Text(
              _pipStatusLine(c),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Color(0xFF8E8E93),
                fontSize: 9,
                height: 1.1,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 4),
          _plainIconButton(
            HeroAppIcons.expand.data,
            () => widget.onSwitchMode?.call(VideoDisplayMode.fullscreen),
            size: 28,
          ),
          _plainIconButton(HeroAppIcons.xmark.data, _close, size: 28),
        ],
      ),
    );
  }

  String _pipStatusLine(VideoPlayerController c) {
    final size = c.value.size;
    final dimensions =
        '${size.width.round()}x${size.height.round()} · ${_speedText(_speed)}';
    final p = _progress;
    if (p == null) return dimensions;
    return '$dimensions · ${_byteString(p.downloaded)} / ${_byteString(p.total)}';
  }

  Widget _loadingState() {
    final aspect =
        (widget.width != null &&
            widget.height != null &&
            widget.width! > 0 &&
            widget.height! > 0)
        ? widget.width! / widget.height!
        : 16 / 9;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        if (widget.thumb != null)
          Center(
            child: AspectRatio(
              aspectRatio: aspect,
              child: TDImage(
                photo: widget.thumb,
                placeholderColor: Colors.black,
                fit: BoxFit.contain,
                showProgress: true,
              ),
            ),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.10),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.58),
                ],
                stops: const [0, 0.48, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 缓冲反馈：seek 到尚未下载区域时画面中央显示轻量加载圈，避免"画面
  /// 冻结无提示"。不触发广告、不打断控制条。
  Widget _bufferingOverlay() {
    return Positioned.fill(
      // Keep the decoded frame visible while the stream catches up.  A full
      // translucent black layer made short buffering events look like a
      // playback flash on both FVP hardware and software backends.
      child: const IgnorePointer(
        child: Center(
          child: SizedBox(
            width: 34,
            height: 34,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
        ),
      ),
    );
  }

  Widget _failedOverlay() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _loadFailureKey.l10n(context),
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_retry()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                AppStrings.t(AppStringKeys.videoPlayerRetry),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _controls(VideoPlayerController? c, _PlayerPhase phase) {
    if (widget.compactControls) return _compactControls(c, phase);
    final layout = _controlsLayout(context);
    final bottom = _controlsBottom(layout);
    final timeline = _timelineRow(c, layout, phase);
    final secondary = _secondaryControls(c, layout);
    return [
      Positioned(
        left: layout.left,
        right: layout.right,
        bottom: bottom,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: layout.timelineAtBottom
              ? [secondary, SizedBox(height: layout.actionGap), timeline]
              : [timeline, const SizedBox(height: 24), secondary],
        ),
      ),
    ];
  }

  Widget _timelineRow(
    VideoPlayerController? c,
    _VideoControlsLayout layout,
    _PlayerPhase phase,
  ) {
    final loading = phase == _PlayerPhase.loading || c == null;
    final value = c?.value;
    final playing = value?.isPlaying ?? false;
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: loading ? null : _togglePlay,
          child: SizedBox(
            width: layout.playButtonSize.width,
            height: layout.playButtonSize.height,
            child: Center(
              child: AppIcon(
                playing ? HeroAppIcons.pause : HeroAppIcons.play,
                color: Colors.white,
                size: layout.playIconSize,
              ),
            ),
          ),
        ),
        SizedBox(width: layout.playGap),
        Text(
          loading ? '00:00' : _fmt(value!.position),
          style: layout.timeStyle,
        ),
        SizedBox(width: layout.timeGap),
        Expanded(
          child: _scrubber(c, compact: layout.timelineCompact, phase: phase),
        ),
        SizedBox(width: layout.timeGap),
        Text(
          loading ? '--:--' : _fmt(value!.duration),
          style: layout.timeStyle,
        ),
      ],
    );
  }

  Widget _secondaryControls(
    VideoPlayerController? c,
    _VideoControlsLayout layout,
  ) {
    return Row(
      children: [
        const Spacer(),
        _secondaryVolumeSlider(layout),
        SizedBox(width: layout.actionGap),
        _speedMenu(compact: layout.timelineCompact),
        SizedBox(width: layout.actionGap),
        _roundIconButton(
          HeroAppIcons.download.data,
          () => unawaited(_onDownloadTap()),
          size: layout.actionButtonSize,
        ),
        if (widget.onSwitchMode != null) ...[
          SizedBox(width: layout.actionGap),
          _modeSwitchButton(size: layout.actionButtonSize),
        ],
        if (widget.presentation == VideoPlayerPresentation.fullscreen &&
            videoPlayerIsPhoneFormFactor()) ...[
          SizedBox(width: layout.actionGap),
          _roundIconButton(
            HeroAppIcons.rotate.data,
            () => unawaited(_toggleLandscape()),
            size: layout.actionButtonSize,
          ),
        ],
        if (_showsSystemPictureInPictureButton) ...[
          SizedBox(width: layout.actionGap),
          _systemPictureInPictureButton(size: layout.actionButtonSize),
        ],
        SizedBox(width: layout.actionGap),
        _roundIconButton(
          HeroAppIcons.share.data,
          _forwardVideo,
          size: layout.actionButtonSize,
        ),
      ],
    );
  }

  Widget _secondaryVolumeSlider(_VideoControlsLayout layout) {
    if (!layout.timelineCompact) return _volumeSlider();
    return SizedBox(width: 82, child: _volumeSlider(compact: true));
  }

  List<Widget> _compactControls(VideoPlayerController? c, _PlayerPhase phase) {
    final loading = phase == _PlayerPhase.loading || c == null;
    final value = c?.value;
    final pip = widget.presentation == VideoPlayerPresentation.pictureInPicture;
    return [
      Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: loading ? null : _togglePlay,
          child: SizedBox(
            width: 54,
            height: 54,
            child: Center(
              child: AppIcon(
                (value?.isPlaying ?? false)
                    ? HeroAppIcons.pause
                    : HeroAppIcons.play,
                color: Colors.white.withValues(alpha: loading ? 0.7 : 1),
                size: 32,
              ),
            ),
          ),
        ),
      ),
      Positioned(
        left: 12,
        right: 12,
        bottom: 10,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 220) {
              return _scrubber(c, phase: phase);
            }
            final showSystemPiP =
                !pip &&
                _showsSystemPictureInPictureButton &&
                constraints.maxWidth >= 360;
            return Row(
              children: [
                if (!pip && widget.onSwitchMode != null) ...[
                  _modeSwitchButton(size: 34),
                  const SizedBox(width: 8),
                ],
                if (showSystemPiP) ...[
                  _systemPictureInPictureButton(size: 34),
                  const SizedBox(width: 8),
                ],
                Text(
                  loading ? '00:00' : _fmt(value!.position),
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                const SizedBox(width: 8),
                Expanded(child: _scrubber(c, phase: phase)),
                const SizedBox(width: 8),
                if (pip)
                  _muteButton(size: 34)
                else if (constraints.maxWidth >= 320)
                  SizedBox(width: 104, child: _volumeSlider(compact: true)),
                if (constraints.maxWidth >= 320) const SizedBox(width: 8),
                if (constraints.maxWidth >= 280)
                  Text(
                    _speedText(_speed),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (pip && widget.onSwitchMode != null) ...[
                  const SizedBox(width: 8),
                  _fullscreenButton(size: 34),
                ],
              ],
            );
          },
        ),
      ),
    ];
  }

  Widget _scrubber(
    VideoPlayerController? c, {
    bool compact = false,
    _PlayerPhase phase = _PlayerPhase.ready,
  }) {
    final loading = phase == _PlayerPhase.loading || c == null;
    final value = c?.value;
    final duration = value?.duration.inMilliseconds ?? 0;
    final position = (_scrubbingMs ?? value?.position.inMilliseconds ?? 0)
        .clamp(0, duration);
    final loaded = _loadedFraction(value);
    return SizedBox(
      height: compact ? 28 : 34,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            left: compact ? 0 : 24,
            right: compact ? 0 : 24,
            child: Container(
              height: compact ? 2.5 : 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          Positioned(
            left: compact ? 0 : 24,
            right: compact ? 0 : 24,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: loaded,
              child: Container(
                height: compact ? 2.5 : 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: compact ? 2.5 : 4,
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: compact ? 5 : 8,
              ),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: compact ? 10 : 16,
              ),
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.transparent,
              disabledInactiveTrackColor: Colors.transparent,
              thumbColor: Colors.white,
              overlayColor: Colors.white.withValues(alpha: 0.14),
            ),
            child: Slider(
              padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 24),
              max: duration <= 0 ? 1 : duration.toDouble(),
              value: duration <= 0 ? 0 : position.toDouble(),
              onChangeStart: loading || duration <= 0
                  ? null
                  : (_) => _hideTimer?.cancel(),
              onChanged: loading || duration <= 0
                  ? null
                  : (v) => setState(() => _scrubbingMs = v),
              onChangeEnd: loading || duration <= 0
                  ? null
                  : (v) {
                      // 松手后保持目标值显示，直到 seek 完成再交还给播放器
                      // 位置，避免"回跳一下再前进"的顿挫。
                      unawaited(
                        c
                            .seekTo(Duration(milliseconds: v.round()))
                            .then((_) {
                              if (mounted) {
                                setState(() => _scrubbingMs = null);
                                _scheduleHide();
                              }
                            })
                            .catchError((_) {
                              if (mounted) {
                                setState(() => _scrubbingMs = null);
                                _scheduleHide();
                              }
                            }),
                      );
                    },
            ),
          ),
        ],
      ),
    );
  }

  double _loadedFraction(VideoPlayerValue? value) {
    final durationMs = value?.duration.inMilliseconds ?? 0;
    if (_progress?.isCompleted == true) return 1;
    final downloadFraction = _progress?.prefixFraction ?? _progress?.fraction;
    var loaded = downloadFraction ?? 0.0;
    final v = value;
    if (v != null && durationMs > 0 && v.buffered.isNotEmpty) {
      final bufferedEnd = v.buffered
          .map((r) => r.end.inMilliseconds)
          .reduce((a, b) => a > b ? a : b);
      loaded = math.max(loaded, (bufferedEnd / durationMs).clamp(0.0, 1.0));
    }
    if (v != null && durationMs > 0) {
      loaded = math.max(
        loaded,
        (v.position.inMilliseconds / durationMs).clamp(0.0, 1.0),
      );
    }
    return loaded.clamp(0.0, 1.0);
  }

  Widget _debugText(VideoPlayerController c) {
    final size = c.value.size;
    final p = _progress;
    final fileLine = p == null
        ? ''
        : '${_byteString(p.downloaded)} / ${_byteString(p.total)} · ${_speedString(_downloadSpeed)}/s';
    return DefaultTextStyle(
      style: const TextStyle(
        color: Color(0xFF8E8E93),
        fontSize: 11,
        height: 1.25,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${size.width.round()}x${size.height.round()} · ${_speedText(_speed)}',
            textAlign: TextAlign.right,
          ),
          Text(
            fileLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
          ),
        ],
      ),
    );
  }

  Widget _loadingDebugText() {
    final progress = _progress;
    final text = progress == null
        ? AppStringKeys.videoPlayerWaitingForFile.l10n(context)
        : '${_byteString(progress.downloaded)} / ${_byteString(progress.total)} · ${_speedString(_downloadSpeed)}/s';
    return DefaultTextStyle(
      style: const TextStyle(
        color: Color(0xFF8E8E93),
        fontSize: 11,
        height: 1.25,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${widget.width ?? 0}x${widget.height ?? 0} · ${_speedText(_speed)}',
            textAlign: TextAlign.right,
          ),
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
          ),
        ],
      ),
    );
  }

  Widget _speedMenu({bool compact = false}) {
    final c = context.colors;
    return GlassPopupMenu<double>(
      tooltip: AppStringKeys.videoPlayerPlaybackSpeed.l10n(context),
      trigger: SizedBox(
        height: compact ? 36 : 50,
        width: compact ? 44 : 62,
        child: Center(
          child: Text(
            _speedText(_speed),
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 13 : 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      items: [
        for (final speed in _speeds)
          glass.GlassMenuItem(
            title: _speedText(speed),
            isSelected: speed == _speed,
            titleStyle: TextStyle(
              color: speed == _speed ? c.textPrimary : c.textSecondary,
              fontWeight: speed == _speed ? FontWeight.w700 : FontWeight.w400,
            ),
            onTap: () => _setSpeed(speed),
          ),
      ],
    );
  }

  Widget _volumeSlider({bool compact = false}) {
    final iconSize = compact ? 15.0 : 18.0;
    return SizedBox(
      width: compact ? null : 152,
      height: compact ? 36 : 38,
      child: Row(
        mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleMute,
            child: SizedBox(
              width: compact ? 24 : 28,
              height: compact ? 36 : 38,
              child: Center(
                child: Icon(
                  _volumeIconData,
                  color: Colors.white,
                  size: iconSize,
                ),
              ),
            ),
          ),
          SizedBox(width: compact ? 0 : 7),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: compact ? 2.5 : 3,
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: compact ? 5 : 7,
                ),
                overlayShape: RoundSliderOverlayShape(
                  overlayRadius: compact ? 10 : 14,
                ),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                thumbColor: Colors.white,
                overlayColor: Colors.white.withValues(alpha: 0.14),
              ),
              child: Slider(
                padding: EdgeInsets.zero,
                value: _volume,
                onChangeStart: (_) => _hideTimer?.cancel(),
                onChanged: _setVolume,
                onChangeEnd: (_) => _scheduleHide(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData get _volumeIconData => _volume <= 0.01
      ? HeroAppIcons.volumeXmark.data
      : HeroAppIcons.volumeHigh.data;

  Widget _muteButton({required double size}) {
    return _roundIconButton(_volumeIconData, _toggleMute, size: size);
  }

  Widget _fullscreenButton({required double size}) {
    final callback = widget.onSwitchMode;
    if (callback == null) return const SizedBox.shrink();
    return _roundIconButton(HeroAppIcons.expand.data, () {
      callback(VideoDisplayMode.fullscreen);
      _scheduleHide();
    }, size: size);
  }

  /// 画中画快捷按钮：所有端一致显示。iOS 支持系统 PiP 时走原生，
  /// 其余端（或源未就绪）走应用内悬浮窗（onSwitchMode(pictureInPicture)）。
  bool get _showsSystemPictureInPictureButton =>
      widget.presentation != VideoPlayerPresentation.pictureInPicture &&
      (_systemPiPSupported || widget.onSwitchMode != null);

  Widget _systemPictureInPictureButton({required double size}) {
    if (!_showsSystemPictureInPictureButton) return const SizedBox.shrink();
    return _roundIconButton(HeroAppIcons.pictureInPicture.data, () async {
      if (_systemPiPSupported) {
        if (await _startSystemPictureInPicture()) {
          _scheduleHide();
          return;
        }
      }
      // 系统 PiP 不可用（源未就绪/不支持）：与模式菜单一致，走应用内
      // 悬浮窗。
      widget.onSwitchMode?.call(VideoDisplayMode.pictureInPicture);
      _scheduleHide();
    }, size: size);
  }

  Widget _modeSwitchButton({double size = 50}) {
    final callback = widget.onSwitchMode;
    if (callback == null) return const SizedBox.shrink();
    return GlassPopupMenu<VideoDisplayMode>(
      tooltip: AppStringKeys.videoPlayerToggleDisplayMode.l10n(context),
      trigger: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: AppIcon(
            HeroAppIcons.tableColumns,
            color: Colors.white.withValues(alpha: 0.92),
            size: size * 0.5,
          ),
        ),
      ),
      items: [
        _modeItem(
          VideoDisplayMode.fullscreen,
          AppStringKeys.videoPlayerFullscreen,
        ),
        _modeItem(
          VideoDisplayMode.pictureInPicture,
          AppStringKeys.videoPlayerPictureInPicture,
        ),
        _modeItem(VideoDisplayMode.split, AppStringKeys.videoPlayerSplitScreen),
      ],
    );
  }

  Future<void> _selectDisplayMode(
    VideoDisplayMode mode,
    ValueChanged<VideoDisplayMode> callback,
  ) async {
    if (_displayModeBusy) return;
    _displayModeBusy = true;
    try {
      if (mode == VideoDisplayMode.pictureInPicture &&
          await _startSystemPictureInPicture()) {
        return;
      }
      if (!mounted) return;
      // Leaving fullscreen (PiP / split): restore portrait before the host
      // tears down this route so the chat does not briefly stay unlocked.
      // PiP 回到应用竖屏；分屏保留当前朝向并放开横竖屏自由旋转，由分屏
      // 宿主在关闭时恢复默认朝向。
      if (mode == VideoDisplayMode.pictureInPicture) {
        _releaseOrientationHold();
      } else if (mode == VideoDisplayMode.split) {
        _handedOffToSplit = true;
        _releaseOrientationHold(keepLandscape: true);
        unawaited(VideoPlayerOrientation.allowFreeForSplit());
      }
      callback(mode);
    } finally {
      _displayModeBusy = false;
    }
  }

  glass.GlassMenuItem _modeItem(VideoDisplayMode mode, String label) {
    final c = context.colors;
    return glass.GlassMenuItem(
      title: label.l10n(context),
      isSelected: mode == widget.currentMode,
      trailing: mode == widget.currentMode
          ? AppIcon(HeroAppIcons.check, size: 14, color: c.textPrimary)
          : null,
      onTap: () {
        if (mode != widget.currentMode) {
          unawaited(_selectDisplayMode(mode, widget.onSwitchMode!));
        }
        _scheduleHide();
      },
    );
  }

  Widget _roundIconButton(
    IconData icon,
    VoidCallback onTap, {
    double size = 50,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Icon(
            icon,
            color: Colors.white.withValues(alpha: 0.92),
            size: size * 0.5,
          ),
        ),
      ),
    );
  }

  Widget _plainIconButton(
    IconData icon,
    VoidCallback onTap, {
    double size = 34,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Icon(
          icon,
          color: Colors.white.withValues(alpha: 0.92),
          size: size * 0.58,
        ),
      ),
    );
  }

  Future<void> _onDownloadTap() async {
    final fileId = widget.video.id;
    if (fileId == 0) return;
    await _saveVideoToDevice();
  }

  Future<void> _saveVideoToDevice() async {
    if (_savingVideoToDevice || !mounted) return;
    if (Platform.isIOS) {
      if (await PermissionSettingsGuide.explainPriorDenial(
        context,
        DevicePermission.photos,
      )) {
        return;
      }
    }
    if (!mounted) return;
    _savingVideoToDevice = true;
    final key = DownloadKey(_accountSlot, widget.video.id);
    if (!widget.video.localIsCompleted &&
        DownloadCoordinator.shared
                .recordFor(widget.video.id, accountSlot: _accountSlot)
                ?.transferState !=
            DownloadTransferState.completed) {
      showToast(context, AppStringKeys.downloadManagerAdded);
    }
    try {
      final record = await DownloadCoordinator.shared.prepareExport(
        fileId: widget.video.id,
        kind: DownloadMediaKind.video,
        accountSlot: _accountSlot,
        chatId: widget.sourceChatId,
        messageId: widget.messageId,
        fileName: null,
        mimeType: 'video/mp4',
        total: widget.video.size,
      );
      if (record.state != DownloadState.awaitingExport ||
          record.cachedPath == null) {
        if (mounted) {
          showToast(context, AppStringKeys.mediaSaveDownloadFailed);
        }
        return;
      }

      if (!mounted) return;

      if (!await DownloadCoordinator.shared.beginExport(key)) return;
      if (!mounted) {
        await DownloadCoordinator.shared.markExportCancelled(key);
        return;
      }
      if (!Platform.isIOS) {
        final result = await exportLocalFile(
          context,
          path: record.cachedPath!,
          fileName: record.fileName ?? 'Video.mp4',
          mimeType: 'video/mp4',
        );
        switch (result.status) {
          case ExportLocalFileStatus.exported:
            await DownloadCoordinator.shared.markExportCompleted(
              key,
              exportedPath: result.location,
              exportedFileName: result.fileName,
            );
            if (mounted) showToast(context, AppStringKeys.chatVideoSaved);
          case ExportLocalFileStatus.cancelled:
            await DownloadCoordinator.shared.markExportCancelled(key);
          case ExportLocalFileStatus.missing:
            await DownloadCoordinator.shared.markExportFailed(
              key,
              'download_failed',
            );
            if (mounted) {
              showToast(context, AppStringKeys.mediaSaveDownloadFailed);
            }
          case ExportLocalFileStatus.failed:
            await DownloadCoordinator.shared.markExportFailed(
              key,
              result.message ?? 'unexpected',
            );
            if (mounted) {
              showToast(context, AppStringKeys.mediaSaveUnexpected);
            }
        }
        return;
      }

      String? savedPath;
      String? savedName;
      final error = await saveVideoToDevice(
        widget.video,
        suggestedName: record.fileName,
        onGallerySaved: (location, name) {
          savedPath = location;
          savedName = name;
        },
        accountSlot: _accountSlot,
        onSaved: (path) => savedPath = path,
      );
      if (error == null) {
        await DownloadCoordinator.shared.markExportCompleted(
          key,
          exportedPath: Platform.isIOS
              ? savedPath ?? 'photos://recents'
              : savedPath,
          exportedFileName: savedName,
        );
        if (mounted) showToast(context, AppStringKeys.chatVideoSaved);
        return;
      }
      await DownloadCoordinator.shared.markExportFailed(key, error);
      if (!mounted) return;
      final errorKey = switch (error) {
        'permission_denied' => AppStringKeys.mediaSavePermissionDenied,
        'not_enough_space' => AppStringKeys.mediaSaveNotEnoughSpace,
        'unsupported_format' => AppStringKeys.mediaSaveUnsupportedFormat,
        'download_failed' => AppStringKeys.mediaSaveDownloadFailed,
        _ => AppStringKeys.mediaSaveUnexpected,
      };
      showToast(context, errorKey);
    } catch (_) {
      await DownloadCoordinator.shared.markExportFailed(key, 'download_failed');
      if (mounted) {
        showToast(context, AppStringKeys.mediaSaveDownloadFailed);
      }
    } finally {
      _savingVideoToDevice = false;
    }
  }

  Future<void> _forwardVideo() async {
    final sourceChatId = widget.sourceChatId;
    final messageId = widget.messageId;
    if (sourceChatId == null || messageId == null) {
      showToast(context, AppStringKeys.videoPlayerForwardUnsupported);
      return;
    }
    final result = await showFullscreenMediaPage<ChatPickerResult>(
      context: context,
      builder: (_) => const glass.GlassPage(
        enableBackgroundSampling: false,
        child: ChatPickerView(
          title: AppStringKeys.chatForwardToTitle,
          showForwardOptions: true,
        ),
      ),
    );
    if (result == null || !mounted) return;
    final target = result.chat;
    try {
      await forwardMessagesWithOptions(
        client: TdClient.shared,
        targetChatId: target.id,
        fromChatId: sourceChatId,
        messageIds: [messageId],
        options: result.forwardOptions,
      );
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatForwardedToName, {
            'value1': target.title,
          }),
        );
      }
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          isForwardProtectedError(e)
              ? AppStringKeys.chatForwardProtected
              : AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': e}),
        );
      }
    }
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  static String _speedText(double speed) =>
      speed == speed.roundToDouble() ? '${speed.toInt()}x' : '${speed}x';

  static String _byteString(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit += 1;
    }
    return '${value.toStringAsFixed(value >= 10 || unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  static String _speedString(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 KB';
    return _byteString(bytesPerSecond.round());
  }
}
