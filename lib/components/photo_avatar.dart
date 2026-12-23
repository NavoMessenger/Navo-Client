//
//  photo_avatar.dart
//
//  Avatar that shows a real TDLib profile photo when available (with an instant
//  minithumbnail placeholder), falling back to a colored monogram. Callers choose
//  circle vs rounded-square. Port of the Swift `PhotoAvatar`/`TDImage`.
//

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../media/local_upload_preview.dart';
import '../chat/custom_emoji.dart';
import '../chat/inline_animation_view.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'viewport_visibility.dart';

/// Clips its child to a circle or rounded square.
class AvatarClip extends StatelessWidget {
  const AvatarClip({
    super.key,
    required this.child,
    required this.size,
    this.square = false,
  });
  final Widget child;
  final double size;
  final bool square;

  @override
  Widget build(BuildContext context) {
    if (square) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(
          size * AppTheme.groupAvatarCornerRatio,
        ),
        child: child,
      );
    }
    return ClipOval(child: child);
  }
}

String _initial(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return '?';
  return trimmed.characters.first.toUpperCase();
}

/// Profile/group avatar with a real TDLib photo, placeholder, and monogram.
class PhotoAvatar extends StatefulWidget {
  const PhotoAvatar({
    super.key,
    required this.title,
    this.photo,
    this.networkUrl,
    this.fallbackPath,
    this.size = 50,
    this.square = false,
    this.showOnlineDot = false,
  });

  final String title;
  final TdFileRef? photo;

  /// 服务端解析的头像 CDN URL（photo 为空时使用；不依赖 TDLib，零限流）。
  final String? networkUrl;

  /// Local file shown while [photo] is null or still downloading.
  final String? fallbackPath;
  final double size;
  final bool square;
  final bool showOnlineDot;

  @override
  State<PhotoAvatar> createState() => _PhotoAvatarState();
}

class _PhotoAvatarState extends State<PhotoAvatar> {
  File? _file;
  MemoryImage? _miniProvider;
  int? _loadedId;
  int? _loadedSlot;
  int? _pendingPathId;
  int? _pendingPathSlot;
  StreamSubscription<TdFileProgress>? _progressSub;
  int _pathRetryCount = 0;
  Timer? _retryTimer;
  bool _fileRecoveryScheduled = false;
  String? _rejectedFallbackPath;
  String? _rejectedPhotoPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PhotoAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fallbackPath != widget.fallbackPath)
      _rejectedFallbackPath = null;
    if (oldWidget.photo?.id != widget.photo?.id ||
        TdClient.shared.activeSlot != _loadedSlot) {
      _pathRetryCount = 0;
      _rejectedPhotoPath = null;
      _progressSub?.cancel();
      _progressSub = null;
      _retryTimer?.cancel();
    }
    _load();
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }

  void _load() {
    final ref = widget.photo;
    final bytes = ref?.miniThumb;
    if (!listEquals(_miniProvider?.bytes, bytes)) {
      _miniProvider = bytes == null ? null : MemoryImage(bytes);
    }
    final slot = TdClient.shared.activeSlot;
    if (ref == null || ref.id <= 0) {
      _progressSub?.cancel();
      _progressSub = null;
      _retryTimer?.cancel();
      _file = null;
      _loadedId = null;
      _loadedSlot = null;
      return;
    }
    // File ids are per-account; reload when either id or active account changes.
    if (_loadedId == ref.id && _loadedSlot == slot && _file != null) {
      // TdFileCenter validates a completed path before publishing it. Trust
      // that lease during ordinary parent rebuilds; Image.file reports the
      // exceptional stale/deleted path through _recoverFailedFile.
      _progressSub?.cancel();
      _progressSub = null;
      return;
    }
    if (_loadedId != ref.id || _loadedSlot != slot) _file = null;
    _loadedId = ref.id;
    _loadedSlot = slot;
    final cached = TdFileCenter.shared.peekCompletedPath(
      ref.id,
      accountSlot: slot,
    );
    final seed = ref.localIsCompleted ? ref.localPath : null;
    final local = cached ?? seed;
    if (local != null && local.isNotEmpty && local != _rejectedPhotoPath) {
      _file = File(local);
      _progressSub?.cancel();
      _progressSub = null;
      return;
    }
    // A path request may legitimately complete with null while TDLib is
    // still downloading.  Listen for the eventual updateFile completion so
    // avatars do not remain stuck on their initial placeholder.
    if (_progressSub == null) {
      _progressSub = TdFileCenter.shared
          .progress(ref.id, accountSlot: slot, fetchInitial: false)
          .listen((progress) {
            if (!mounted || _loadedId != ref.id || _loadedSlot != slot) return;
            if (progress.isCompleted) {
              _progressSub?.cancel();
              _progressSub = null;
              _pathRetryCount = 0;
              setState(_load);
            }
          });
    }
    // in-flight 去重：父级每 rebuild 一次 didUpdateWidget → _load() 都会走到
    // 这里；同文件查询未完成时不再重复发起，结果返回后清除标志。
    if (_pendingPathId == ref.id && _pendingPathSlot == slot) return;
    _pendingPathId = ref.id;
    _pendingPathSlot = slot;
    TdFileCenter.shared
        .path(
          ref.id,
          accountSlot: slot,
          intent: ref.thumbnail == null
              ? MediaImageLoadIntent.thumbnail
              : MediaImageLoadIntent.visiblePreview,
        )
        .then((path) {
          if (_pendingPathId == ref.id && _pendingPathSlot == slot) {
            _pendingPathId = null;
            _pendingPathSlot = null;
          }
          if (!mounted || _loadedId != ref.id || _loadedSlot != slot) return;
          if (path != null) {
            _pathRetryCount = 0;
            _progressSub?.cancel();
            _progressSub = null;
            if (mounted) setState(() => _file = File(path));
          } else if (mounted && _pathRetryCount < 3) {
            // Bounded retry covers a completed updateFile that raced the initial
            // getFile response without creating an unbounded timer/request loop.
            _pathRetryCount++;
            _retryTimer?.cancel();
            _retryTimer = Timer(
              Duration(milliseconds: 300 * _pathRetryCount),
              () {
                if (mounted && _loadedId == ref.id && _loadedSlot == slot)
                  _load();
              },
            );
          }
        });
  }

  File? _fallbackFile() {
    final path = widget.fallbackPath;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    return path == _rejectedFallbackPath ? null : file;
  }

  void _recoverFailedFile(File failed) {
    if (_fileRecoveryScheduled) return;
    _fileRecoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _fileRecoveryScheduled = false;
      if (!mounted) return;
      if (_file?.path != failed.path) {
        if (_fallbackFile()?.path == failed.path) {
          setState(() => _rejectedFallbackPath = failed.path);
        }
        return;
      }
      final alreadyRetried = _rejectedPhotoPath == failed.path;
      _rejectedPhotoPath = failed.path;
      if (failed.path == widget.fallbackPath) {
        _rejectedFallbackPath = failed.path;
      }
      final ref = widget.photo;
      if (ref != null && ref.id > 0) {
        TdFileCenter.shared.clearCachedPath(ref.id, accountSlot: _loadedSlot);
      }
      await FileImage(failed).evict();
      if (!mounted || _file?.path != failed.path) return;
      setState(() => _file = null);
      if (!alreadyRetried) _load();
    });
  }

  @override
  Widget build(BuildContext context) => ViewportVisibility(
    useGlobalBounds: true,
    builder: (context, visible) => _buildAvatar(context, visible),
  );

  Widget _buildAvatar(BuildContext context, bool visible) {
    final size = widget.size;
    Widget avatar = AvatarClip(
      size: size,
      square: widget.square,
      child: SizedBox(width: size, height: size, child: _content(visible)),
    );

    if (widget.showOnlineDot) {
      final dot = size * 0.26;
      avatar = Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: context.colors.success,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: size * 0.05),
              ),
            ),
          ),
        ],
      );
    }
    return avatar;
  }

  Widget _content(bool visible) {
    final ref = widget.photo;
    final cacheSize = _cacheSizePx(context, widget.size);
    final thumbnail = ref?.thumbnail;
    final fallback = thumbnail == null
        ? _fallback(ref, cacheSize)
        : Stack(
            fit: StackFit.expand,
            children: [
              _fallback(ref, cacheSize),
              TDImage(
                photo: thumbnail,
                cornerRadius: 0,
                cacheWidth: cacheSize,
                cacheHeight: cacheSize,
                loadIntent: MediaImageLoadIntent.thumbnail,
                placeholderColor: Colors.transparent,
              ),
            ],
          );
    // 动态表情头像（chatPhotoStickerTypeCustomEmoji）：直接渲染动画自定义表情。
    final emojiId = ref?.emojiStickerId ?? 0;
    if (emojiId > 0) {
      return CustomEmojiView(
        id: emojiId,
        size: widget.size,
        forceAnimate: true,
        active: visible,
      );
    }
    // 动态头像（视频/GIF profile photo）：优先播放循环视频；未下载/失败时由
    // InlineAnimationView 回退到静态缩略图，不闪空白。
    final animation = ref?.animation;
    if (animation != null && animation.id > 0) {
      return InlineAnimationView(
        file: animation,
        thumb: ref,
        cornerRadius: 0,
        fit: BoxFit.cover,
        active: visible,
      );
    }
    final file = _file ?? _fallbackFile();
    if (file != null) {
      return Image.file(
        file,
        fit: BoxFit.cover,
        cacheWidth: cacheSize,
        cacheHeight: cacheSize,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          // Keep minithumb / monogram visible while the file decodes so the
          // avatar never flashes as an empty transparent circle.
          return fallback;
        },
        errorBuilder: (_, _, _) {
          _recoverFailedFile(file);
          return fallback;
        },
      );
    }
    final networkUrl = widget.networkUrl;
    if (networkUrl != null && networkUrl.isNotEmpty) {
      return Image.network(
        networkUrl,
        fit: BoxFit.cover,
        cacheWidth: cacheSize,
        cacheHeight: cacheSize,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return fallback;
        },
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return fallback;
  }

  Widget _fallback(TdFileRef? ref, int cacheSize) {
    if (ref?.miniThumb != null) {
      return Image(
        image: ResizeImage.resizeIfNeeded(cacheSize, cacheSize, _miniProvider!),
        fit: BoxFit.cover,
        key: ValueKey((_loadedSlot, ref!.id)),
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null ? child : _placeholder(),
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    return _placeholder();
  }

  Widget _placeholder() {
    final size = widget.size;
    return Container(
      color: AppTheme.avatarColor(widget.title),
      alignment: Alignment.center,
      child: Text(
        _initial(widget.title),
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

int _cacheSizePx(BuildContext context, double logicalSize) =>
    (logicalSize * MediaQuery.devicePixelRatioOf(context)).ceil();

/// Circular monogram avatar (fallback / simple cases like "我").
class MonogramAvatar extends StatelessWidget {
  const MonogramAvatar({
    super.key,
    required this.title,
    this.size = 50,
    this.showOnlineDot = false,
    this.square = false,
  });

  final String title;
  final double size;
  final bool showOnlineDot;
  final bool square;

  @override
  Widget build(BuildContext context) {
    return PhotoAvatar(
      title: title,
      size: size,
      square: square,
      showOnlineDot: showOnlineDot,
    );
  }
}

/// Generic TDLib-file image (e.g. photo-message thumbnails).
class TDImageDiagnostics {
  TDImageDiagnostics._();

  static int priorityRequests = 0;
  static int retries = 0;
  static int? lastPriorityFileId;
}

enum ProgressiveImageState { mini, thumbnail, preview, failed }

class TDImage extends StatefulWidget {
  const TDImage({
    super.key,
    this.photo,
    this.cornerRadius = 8,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.cacheHeight,
    this.showProgress = false,
    this.fitDecodeBounds = false,
    this.downloadPriority = 16,
    this.downloadTimeout = const Duration(seconds: 180),
    this.downloadRetries = 0,
    this.loadIntent = MediaImageLoadIntent.visiblePreview,
    this.upgradeToPreview = true,
    this.placeholderColor,
    this.onFrame,
    this.allowUploadingLocalPath = false,
  });
  final VoidCallback? onFrame;
  final bool allowUploadingLocalPath;
  final TdFileRef? photo;
  final double cornerRadius;
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;
  final bool showProgress;
  final bool fitDecodeBounds;
  final int downloadPriority;
  final Duration downloadTimeout;
  final int downloadRetries;
  final MediaImageLoadIntent loadIntent;
  final bool upgradeToPreview;
  final Color? placeholderColor;

  @override
  State<TDImage> createState() => _TDImageState();
}

class _TDImageState extends State<TDImage> {
  bool get _startsPreviewWithThumbnail =>
      widget.loadIntent == MediaImageLoadIntent.fullResolution ||
      (widget.showProgress &&
          widget.loadIntent == MediaImageLoadIntent.visiblePreview);
  File? _file;
  MemoryImage? _miniProvider;
  File? _thumbnailFile;
  int? _loadedId;
  int? _loadedThumbnailId;
  int? _loadedSlot;
  int? _pendingThumbId;
  int? _pendingThumbSlot;
  int? _pendingMainId;
  int? _pendingMainSlot;
  TdFileProgress? _progress;
  StreamSubscription<TdFileProgress>? _progressSub;
  DateTime? _lastProgressPaint;
  ProgressiveImageState? _imageState;
  final Set<String> _rejectedLocalSeeds = {};
  bool _failed = false;
  int _loadGeneration = 0;
  developer.TimelineTask? _firstImageTrace;
  final Set<String> _fileRecoveries = <String>{};

  @visibleForTesting
  ProgressiveImageState? get debugImageState => _imageState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(TDImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 同一文件（id/thumbnail/slot 未变）时无需重新 _load：避免行重建时
    // 反复取消/重建进度订阅与重复发起 path 查询。
    if (_loadedSlot == TdClient.shared.activeSlot &&
        _loadedThumbnailId == widget.photo?.thumbnail?.id &&
        listEquals(_miniProvider?.bytes, widget.photo?.miniThumb) &&
        identical(oldWidget.photo, widget.photo) &&
        oldWidget.allowUploadingLocalPath == widget.allowUploadingLocalPath &&
        oldWidget.showProgress == widget.showProgress &&
        oldWidget.cacheWidth == widget.cacheWidth &&
        oldWidget.cacheHeight == widget.cacheHeight &&
        oldWidget.downloadPriority == widget.downloadPriority &&
        oldWidget.downloadTimeout == widget.downloadTimeout &&
        oldWidget.downloadRetries == widget.downloadRetries &&
        oldWidget.loadIntent == widget.loadIntent &&
        oldWidget.upgradeToPreview == widget.upgradeToPreview) {
      return;
    }
    _load();
  }

  final _retryDelays = <Timer, Completer<void>>{};

  void _invalidateRequests() {
    _firstImageTrace?.finish(arguments: {'ready': false});
    _firstImageTrace = null;
    _loadGeneration++;
    for (final entry in _retryDelays.entries) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _retryDelays.clear();
  }

  @override
  void dispose() {
    _invalidateRequests();
    _progressSub?.cancel();
    super.dispose();
  }

  void _load() {
    final ref = widget.photo;
    final bytes = ref?.miniThumb;
    if (!listEquals(_miniProvider?.bytes, bytes)) {
      _miniProvider = bytes == null ? null : MemoryImage(bytes);
    }
    final slot = TdClient.shared.activeSlot;
    final thumbnailId = ref?.thumbnail?.id;
    if (ref == null) {
      _invalidateRequests();
      _pendingThumbId = null;
      _pendingMainId = null;
      _loadedId = null;
      _loadedThumbnailId = null;
      _loadedSlot = null;
      _progressSub?.cancel();
      _progressSub = null;
      _failed = false;
      _imageState = null;
      if (_file != null || _thumbnailFile != null || _progress != null) {
        setState(() {
          _file = null;
          _thumbnailFile = null;
          _progress = null;
        });
      } else {
        _progress = null;
      }
      return;
    }
    final refChanged =
        _loadedId != ref.id ||
        _loadedThumbnailId != thumbnailId ||
        _loadedSlot != slot;
    if (!refChanged &&
        oldProgressModeUnchanged() &&
        (_file != null || ref.id <= 0)) {
      return;
    }
    if (refChanged) {
      _invalidateRequests();
      if (!kReleaseMode && ref.id > 0) {
        _firstImageTrace = developer.TimelineTask()
          ..start('Media.imageFirstDecoded');
      }
      _pendingThumbId = null;
      _pendingMainId = null;
      _rejectedLocalSeeds.clear();
    }
    _loadedId = ref.id;
    _loadedThumbnailId = thumbnailId;
    _loadedSlot = slot;
    _failed = false;
    // 进度订阅只在 ref 实际变化或进度显示模式变化时重建；同一文件被行
    // 重建反复 didUpdateWidget 时保留现有订阅，避免 cancel/重建风暴。
    if (refChanged || !oldProgressModeUnchanged()) {
      _progress = null;
      _lastProgressPaint = null;
      _progressSub?.cancel();
      _progressSub = null;
      if (widget.showProgress) {
        _progressSub = TdFileCenter.shared
            .progress(ref.id, accountSlot: slot, fetchInitial: false)
            .listen((progress) {
              if (!mounted || _loadedId != ref.id || _loadedSlot != slot)
                return;
              if (progress.isCompleted) return;
              final now = DateTime.now();
              final previous = _lastProgressPaint;
              if (previous != null &&
                  now.difference(previous) <
                      const Duration(milliseconds: 120)) {
                _progress = progress;
                return;
              }
              _lastProgressPaint = now;
              setState(() => _progress = progress);
            });
      }
    }

    File? nextFile;
    File? nextThumb;
    var needMainDownload = false;
    var needThumbDownload = false;

    final thumbnail = ref.thumbnail;
    if (thumbnail != null && thumbnail.id > 0 && thumbnail.id != ref.id) {
      final cachedThumb = TdFileCenter.shared.peekCompletedPath(
        thumbnail.id,
        accountSlot: slot,
      );
      if (cachedThumb != null) {
        nextThumb = File(cachedThumb);
      } else {
        needThumbDownload = true;
      }
    }

    if (nextThumb == null &&
        thumbnail?.localIsCompleted == true &&
        (thumbnail?.localPath?.isNotEmpty ?? false)) {
      final candidate = File(thumbnail!.localPath!);
      if (!_rejectedLocalSeeds.contains(candidate.path)) {
        nextThumb = candidate;
        needThumbDownload = false;
        unawaited(
          TdFileCenter.shared.rememberCompletedPathAsync(
            thumbnail.id,
            candidate.path,
            accountSlot: slot,
            canCommit: () =>
                mounted &&
                _loadedSlot == slot &&
                _loadedThumbnailId == thumbnail.id,
          ),
        );
      }
    }

    // id <= 0 is a minithumbnail-only placeholder (e.g. document preview
    // before TDLib attaches a downloadable thumb) — paint JPEG bytes only.
    if (ref.id > 0) {
      final cached = TdFileCenter.shared.peekCompletedPath(
        ref.id,
        accountSlot: slot,
      );
      if (cached != null) {
        nextFile = File(cached);
      } else {
        needMainDownload = true;
      }
    }
    if (nextFile == null &&
        ref.localIsCompleted &&
        (ref.localPath?.isNotEmpty ?? false)) {
      final candidate = File(ref.localPath!);
      if (!_rejectedLocalSeeds.contains(candidate.path)) {
        nextFile = candidate;
        needMainDownload = false;
        unawaited(
          TdFileCenter.shared.rememberCompletedPathAsync(
            ref.id,
            candidate.path,
            accountSlot: slot,
            canCommit: () =>
                mounted && _loadedSlot == slot && _loadedId == ref.id,
          ),
        );
      }
    }

    if (nextFile == null &&
        !_rejectedLocalSeeds.contains(ref.localPath) &&
        hasLocalUploadPreview(ref, outgoing: widget.allowUploadingLocalPath)) {
      needMainDownload = false;
      unawaited(_seedUploadPreview(ref, slot));
    }

    if (_file?.path != nextFile?.path ||
        _thumbnailFile?.path != nextThumb?.path) {
      setState(() {
        _file = nextFile;
        _thumbnailFile = nextThumb;
        _imageState = nextFile != null
            ? ProgressiveImageState.preview
            : nextThumb != null
            ? ProgressiveImageState.thumbnail
            : ref.miniThumb != null
            ? ProgressiveImageState.mini
            : null;
      });
    } else {
      _file = nextFile;
      _thumbnailFile = nextThumb;
      _imageState = nextFile != null
          ? ProgressiveImageState.preview
          : nextThumb != null
          ? ProgressiveImageState.thumbnail
          : ref.miniThumb != null
          ? ProgressiveImageState.mini
          : null;
    }

    if (nextFile == null &&
        needThumbDownload &&
        thumbnail != null &&
        thumbnail.id > 0 &&
        thumbnail.id != ref.id) {
      _requestThumbnailPath(ref, thumbnail, slot);
    }
    if (needMainDownload &&
        ref.id > 0 &&
        widget.upgradeToPreview &&
        (_startsPreviewWithThumbnail || !needThumbDownload)) {
      _requestMainPath(ref, slot);
    }
  }

  Future<void> _seedUploadPreview(TdFileRef ref, int slot) async {
    final path = await verifiedLocalUploadPreview(
      ref,
      outgoing: widget.allowUploadingLocalPath,
    );
    if (!mounted || _loadedId != ref.id || _loadedSlot != slot) return;
    if (path == null) {
      _rejectedLocalSeeds.add(ref.localPath ?? '');
      _load();
      return;
    }
    await TdFileCenter.shared.rememberCompletedPathAsync(
      ref.id,
      path,
      accountSlot: slot,
      canCommit: () => mounted && _loadedId == ref.id && _loadedSlot == slot,
    );
    if (!mounted || _loadedId != ref.id || _loadedSlot != slot) return;
    setState(() {
      _file = File(path);
      _imageState = ProgressiveImageState.preview;
    });
  }

  void _requestThumbnailPath(TdFileRef ref, TdFileRef thumbnail, int slot) {
    // didUpdateWidget can run repeatedly while the same download is pending.
    // Returning here is essential: TdFileCenter singleflights the TDLib work,
    // but every extra `.then` would still retain this State until completion.
    if (_pendingThumbId == thumbnail.id && _pendingThumbSlot == slot) return;
    _pendingThumbId = thumbnail.id;
    _pendingThumbSlot = slot;
    unawaited(_loadThumbnailPath(ref, thumbnail, slot, _loadGeneration));
  }

  Future<void> _loadThumbnailPath(
    TdFileRef ref,
    TdFileRef thumbnail,
    int slot,
    int generation,
  ) async {
    final path = await _downloadPathWithRetry(
      thumbnail.id,
      slot,
      MediaImageLoadIntent.thumbnail,
      generation,
    );
    if (!mounted || generation != _loadGeneration) return;
    if (_pendingThumbId == thumbnail.id && _pendingThumbSlot == slot) {
      _pendingThumbId = null;
      _pendingThumbSlot = null;
    }
    if (!mounted ||
        _loadedId != ref.id ||
        _loadedThumbnailId != thumbnail.id ||
        _loadedSlot != slot) {
      return;
    }
    if (path != null && _file == null) {
      setState(() {
        _failed = false;
        _thumbnailFile = File(path);
        _imageState = ProgressiveImageState.thumbnail;
      });
    }
    if ((path == null && !widget.upgradeToPreview ||
            widget.upgradeToPreview && !_startsPreviewWithThumbnail) &&
        ref.id > 0 &&
        _file == null) {
      _requestMainPath(ref, slot);
    } else if (path == null &&
        _pendingMainId == null &&
        _file == null &&
        ref.miniThumb == null) {
      setState(() {
        _failed = true;
        _imageState = ProgressiveImageState.failed;
      });
    }
  }

  Future<String?> _downloadPathWithRetry(
    int fileId,
    int slot,
    MediaImageLoadIntent intent,
    int generation,
  ) async {
    final configuredRetries = widget.downloadRetries > 0
        ? widget.downloadRetries
        : intent.retries;
    final attempts = configuredRetries.clamp(0, 4) + 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (!mounted || generation != _loadGeneration) return null;
      if (kDebugMode && widget.downloadPriority != 16) {
        TDImageDiagnostics.priorityRequests++;
        TDImageDiagnostics.lastPriorityFileId = fileId;
      }
      final path = await TdFileCenter.shared.path(
        fileId,
        accountSlot: slot,
        priority: intent == MediaImageLoadIntent.visiblePreview
            ? widget.downloadPriority
            : intent.priority,
        timeout: widget.downloadTimeout == const Duration(seconds: 180)
            ? intent.timeout
            : widget.downloadTimeout,
        intent: intent,
      );
      if (path != null) return path;
      final stillRequested =
          fileId == _pendingMainId || fileId == _pendingThumbId;
      if (attempt + 1 >= attempts ||
          !mounted ||
          generation != _loadGeneration ||
          _loadedSlot != slot ||
          !stillRequested) {
        break;
      }
      if (kDebugMode) TDImageDiagnostics.retries++;
      final ready = Completer<void>();
      final timer = Timer(
        Duration(milliseconds: 300 * (attempt + 1)),
        ready.complete,
      );
      _retryDelays[timer] = ready;
      await ready.future;
      _retryDelays.remove(timer);
    }
    return null;
  }

  void _requestMainPath(TdFileRef ref, int slot) {
    if (_pendingMainId == ref.id && _pendingMainSlot == slot) return;
    _pendingMainId = ref.id;
    _pendingMainSlot = slot;
    unawaited(_loadMainPath(ref, slot, _loadGeneration));
  }

  Future<void> _loadMainPath(TdFileRef ref, int slot, int generation) async {
    final path = await _downloadPathWithRetry(
      ref.id,
      slot,
      widget.loadIntent,
      generation,
    );
    if (!mounted || generation != _loadGeneration) return;
    if (_pendingMainId == ref.id && _pendingMainSlot == slot) {
      _pendingMainId = null;
      _pendingMainSlot = null;
    }
    if (!mounted || _loadedId != ref.id || _loadedSlot != slot) return;
    if (path != null) {
      setState(() {
        _file = File(path);
        _failed = false;
        _imageState = ProgressiveImageState.preview;
      });
    } else if (_pendingThumbId == null &&
        _thumbnailFile == null &&
        ref.miniThumb == null) {
      setState(() {
        _failed = true;
        _imageState = ProgressiveImageState.failed;
      });
    }
  }

  void _retry() {
    if (_loadedId == null) return;
    setState(() => _failed = false);
    _invalidateRequests();
    _pendingThumbId = null;
    _pendingMainId = null;
    _load();
  }

  bool oldProgressModeUnchanged() {
    if (widget.showProgress) return _progressSub != null;
    return _progressSub == null;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.cornerRadius),
      // Prefer an explicit cache size path — LayoutBuilder cannot participate in
      // dry layout (e.g. IntrinsicWidth → SelectableText → WidgetSpan → TDImage).
      child: widget.cacheWidth != null || widget.cacheHeight != null
          ? _buildDecoded(context, widget.cacheWidth, widget.cacheHeight)
          : LayoutBuilder(
              builder: (context, constraints) {
                return _buildDecoded(
                  context,
                  _cacheSizePxFromConstraint(context, constraints.maxWidth),
                  _cacheSizePxFromConstraint(context, constraints.maxHeight),
                );
              },
            ),
    );
  }

  Widget _buildDecoded(
    BuildContext context,
    int? rawCacheWidth,
    int? rawCacheHeight,
  ) {
    final cacheSize = _boundedImageCacheSize(rawCacheWidth, rawCacheHeight);
    final cacheWidth = cacheSize?.width;
    final cacheHeight = cacheSize?.height;
    final fallback = _tdImageFallback(
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
    );
    Widget decoded(
      File file, {
      required bool thumbnail,
      required Widget preview,
    }) => Image(
      image: widget.fitDecodeBounds && cacheSize != null
          ? ResizeImage(
              FileImage(file),
              width: cacheWidth,
              height: cacheHeight,
              policy: ResizeImagePolicy.fit,
            )
          : ResizeImage.resizeIfNeeded(
              cacheWidth,
              cacheHeight,
              FileImage(file),
            ),
      // Reuse pixels only within this account and media item. An index-
      // reused cell must never show the preceding item's decoded image.
      key: ValueKey((_loadedSlot, _loadedId, thumbnail)),
      fit: widget.fit,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, synchronous) {
        final ready = synchronous || frame != null;
        if (ready && _firstImageTrace != null) {
          _firstImageTrace?.finish(
            arguments: {'ready': true, 'thumbnail': thumbnail},
          );
          _firstImageTrace = null;
        }
        if (ready && !thumbnail && widget.onFrame != null) {
          final onFrame = widget.onFrame;
          final identity = (_loadedSlot, widget.photo?.id);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && identity == (_loadedSlot, widget.photo?.id))
              onFrame?.call();
          });
        }
        return ready ? child : preview;
      },
      errorBuilder: (_, _, _) {
        _recoverFailedImage(file, thumbnail: thumbnail);
        return preview;
      },
    );
    final thumbnail = _thumbnailFile;
    final preview = thumbnail == null
        ? fallback
        : decoded(thumbnail, thumbnail: true, preview: fallback);
    final useThumbnail =
        widget.fitDecodeBounds && !widget.upgradeToPreview && thumbnail != null;
    Widget child = _file == null || useThumbnail
        ? preview
        : decoded(_file!, thumbnail: false, preview: preview);
    final hasPlaceholder =
        _thumbnailFile != null || widget.photo?.miniThumb != null;
    final showLoadingProgress =
        widget.showProgress &&
        _file == null &&
        !hasPlaceholder &&
        (_progress?.isActive == true ||
            _pendingThumbId != null ||
            _pendingMainId != null);
    if (showLoadingProgress) {
      child = Stack(
        fit: StackFit.expand,
        children: [
          child,
          _MediaLoadingProgress(progress: _progress),
        ],
      );
    }
    if (_failed && !hasPlaceholder) {
      child = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _retry,
          child: Center(
            child: Icon(
              NavoGlyph.arrowsRotate,
              color: context.colors.textTertiary,
            ),
          ),
        ),
      );
    }
    return child;
  }

  void _recoverFailedImage(File failed, {required bool thumbnail}) {
    final key = '${thumbnail ? 'thumbnail' : 'preview'}:${failed.path}';
    if (!_fileRecoveries.add(key)) return;
    _rejectedLocalSeeds.add(failed.path);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        final current = thumbnail ? _thumbnailFile : _file;
        if (current?.path != failed.path) return;
        final ref = widget.photo;
        final fileId = thumbnail ? ref?.thumbnail?.id : ref?.id;
        if (fileId != null && fileId > 0) {
          TdFileCenter.shared.clearCachedPath(fileId, accountSlot: _loadedSlot);
        }
        await FileImage(failed).evict();
        if (!mounted) return;
        final latest = thumbnail ? _thumbnailFile : _file;
        if (latest?.path != failed.path) return;
        setState(() {
          if (thumbnail) {
            _thumbnailFile = null;
          } else {
            _file = null;
          }
          _failed = false;
        });
        _load();
      } finally {
        _fileRecoveries.remove(key);
      }
    });
  }

  /// Prefer minithumbnail when the downloaded file is not a still image
  /// (e.g. MPEG4 animation thumbnails mis-assigned as [TDImage] sources).
  Widget _tdImageFallback({int? cacheWidth, int? cacheHeight}) {
    final mini = widget.photo?.miniThumb;
    if (mini != null) {
      return Image(
        image: ResizeImage.resizeIfNeeded(
          cacheWidth,
          cacheHeight,
          _miniProvider!,
        ),
        fit: widget.fit,
        key: ValueKey((_loadedSlot, _loadedId, 'mini')),
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null
            ? child
            : Container(
                color:
                    widget.placeholderColor ?? context.colors.groupedBackground,
              ),
        errorBuilder: (_, _, _) => Container(
          color: widget.placeholderColor ?? context.colors.groupedBackground,
        ),
      );
    }
    return Container(
      color: widget.placeholderColor ?? context.colors.groupedBackground,
    );
  }
}

int? _cacheSizePxFromConstraint(BuildContext context, double logicalSize) {
  if (!logicalSize.isFinite || logicalSize <= 0) return null;
  return _cacheSizePx(context, logicalSize);
}

_DecodedImageSize? _boundedImageCacheSize(int? width, int? height) {
  if (width == null && height == null) return null;
  final maxSide = defaultTargetPlatform == TargetPlatform.android ? 1280 : 1920;
  final maxPixels = defaultTargetPlatform == TargetPlatform.android
      ? 1280 * 1280
      : 1920 * 1920;
  var boundedWidth = _boundedImageDimension(width, maxSide);
  var boundedHeight = _boundedImageDimension(height, maxSide);
  if (boundedWidth != null && boundedHeight != null) {
    final pixels = boundedWidth * boundedHeight;
    if (pixels > maxPixels) {
      final scale = math.sqrt(maxPixels / pixels);
      boundedWidth = math.max(1, (boundedWidth * scale).round());
      boundedHeight = math.max(1, (boundedHeight * scale).round());
    }
  }
  return _DecodedImageSize(width: boundedWidth, height: boundedHeight);
}

int? _boundedImageDimension(int? value, int maxSide) {
  if (value == null || value <= 0) return null;
  return value > maxSide ? maxSide : value;
}

class _DecodedImageSize {
  const _DecodedImageSize({required this.width, required this.height});

  final int? width;
  final int? height;
}

class _MediaLoadingProgress extends StatelessWidget {
  const _MediaLoadingProgress({this.progress});

  final TdFileProgress? progress;

  @override
  Widget build(BuildContext context) {
    final value = progress?.fraction;
    final text = value == null || value <= 0 || value >= 1
        ? null
        : '${(value * 100).clamp(1, 99).round()}%';
    return Center(
      child: Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.38),
          shape: BoxShape.circle,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 46,
              height: 46,
              child: CircularProgressIndicator(
                value: value != null && value > 0 && value < 1 ? value : null,
                strokeWidth: 3,
                valueColor: const AlwaysStoppedAnimation(Colors.white),
                backgroundColor: Colors.white.withValues(alpha: 0.24),
              ),
            ),
            if (text != null)
              Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
