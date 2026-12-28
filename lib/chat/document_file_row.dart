//
//  document_file_row.dart
//
//  Inline document download row matching official Telegram: blue circle glyph
//  (download / cancel+progress / file), size + action subtitle, desktop open
//  with secondary reveal-in-folder. Downloads continue when the row is disposed.
//

import '../chat_tools/tools_ui.dart' as ct;
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import 'media_save.dart';
import '../platform/navo_clipboard.dart';
import '../platform/export_local_file.dart';
import '../platform/open_local_file.dart';
import '../platform/resolve_downloaded_path.dart';
import '../platform/reveal_file.dart';
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../components/overlay_frame.dart';

enum _DocPhase { idle, downloading, done }

/// Runs [action] with a short blocking spinner, then dismisses it.
///
/// Dismisses the spinner before returning so subsequent share sheets / system
/// choosers are not covered. Times out after [timeout] and toasts on failure.
Future<T?> runWithOpenFileFeedback<T>(
  BuildContext context,
  Future<T> Function() action, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (!context.mounted) return null;
  final navigator = Navigator.of(context, rootNavigator: true);
  Route<void>? busyRoute;
  try {
    unawaited(
      showOverlayRoute<void>(
        context: context,
        presentation: OverlayPresentation.confirmation,
        dismissible: false,
        enableDrag: false,
        maxWidth: 160,
        onRouteCreated: (route) => busyRoute = route,
        builder: (_) => const PopScope(
          canPop: false,
          child: Padding(
            padding: EdgeInsets.all(24),
            child: SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ),
        ),
      ),
    );
    // Let the dialog paint before heavy work.
    await Future<void>.delayed(Duration.zero);
    final result = await action().timeout(timeout);
    return result;
  } on TimeoutException {
    return null;
  } catch (_) {
    return null;
  } finally {
    final route = busyRoute;
    if (route != null && route.isActive && navigator.mounted) {
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    }
  }
}

/// Opens a completed local document with the platform-appropriate action.
Future<OpenLocalFileResult> openOrRevealDocument(
  BuildContext context,
  String path, {
  String? fileName,
  String? mimeType,
}) async {
  if (ct.ToolFlags.skills &&
      (fileName ?? path).toLowerCase().endsWith('.skill.json')) {
    await ct.importSkill(context, path);
    return const OpenLocalFileResult(OpenLocalFileStatus.opened);
  }
  final result = await openLocalFile(
    path: path,
    fileName: fileName,
    mimeType: mimeType,
    onInstallError: (failure) {
      if (context.mounted) _toastOpenResult(context, failure);
    },
  );
  if (!context.mounted) return result;
  _toastOpenResult(context, result);
  return result;
}

/// Reveals [path] in the system file manager (desktop secondary action).
Future<bool> revealDocumentInFolder(BuildContext context, String path) async {
  final ok = await revealFileInFolder(path);
  if (!ok && context.mounted) {
    showToast(
      context,
      AppStrings.t(AppStringKeys.fileDetailShowInFolderFailed),
    );
  }
  return ok;
}

void _toastOpenResult(BuildContext context, OpenLocalFileResult result) {
  if (result.isSuccess) return;
  final key = switch (result.status) {
    OpenLocalFileStatus.missing => AppStringKeys.fileDetailFileMissing,
    OpenLocalFileStatus.permissionDenied =>
      AppStringKeys.fileDetailPermissionDenied,
    OpenLocalFileStatus.noApp => AppStringKeys.fileDetailNoAppCanOpenFile,
    OpenLocalFileStatus.failed => AppStringKeys.fileDetailOpenFailed,
    OpenLocalFileStatus.opened => null,
  };
  if (key != null) showToast(context, AppStrings.t(key));
}

String documentDoneActionLabel() => AppStrings.t(AppStringKeys.fileDetailOpen);

String documentRevealActionLabel() {
  if (!kIsWeb && Platform.isMacOS) {
    return AppStrings.t(AppStringKeys.fileDetailShowInFinder);
  }
  return AppStrings.t(AppStringKeys.fileDetailShowInFolder);
}

String documentCopyActionLabel() =>
    AppStrings.t(AppStringKeys.messageActionCopy);

class DocumentFileRow extends StatefulWidget {
  const DocumentFileRow({
    super.key,
    required this.doc,
    this.chatId,
    this.messageId,
    this.titleColor,
    this.secondaryColor,
    this.linkColor,
    this.uploading = false,
    this.uploadGlyph,
    this.compact = false,
    this.onOpenBuiltin,
    this.revealOnContextGesture = true,
    this.trailing,
  });

  final MessageDocument doc;

  /// When both are set, downloads go through [DownloadManagerController]
  /// (`addFileToDownloads`) so they appear in the global downloads tab.
  final int? chatId;
  final int? messageId;
  final Color? titleColor;
  final Color? secondaryColor;
  final Color? linkColor;
  final bool uploading;
  final Widget? uploadGlyph;

  /// Slightly smaller glyph for album / topic rows.
  final bool compact;
  final bool revealOnContextGesture;

  /// When set, a completed download opens with this in-app action instead of
  /// the system file opener (used for image / video documents in chats). The
  /// caller resolves the built-in viewer (image viewer / video player).
  final Future<void> Function()? onOpenBuiltin;

  /// Optional message metadata kept on the same bottom row as the subtitle.
  final Widget? trailing;

  @override
  State<DocumentFileRow> createState() => _DocumentFileRowState();
}

class _DocumentFileRowState extends State<DocumentFileRow> {
  late final int _accountSlot;
  late final TdMediaReports _reports;
  StreamSubscription<TdFileProgress>? _sub;
  _DocPhase _phase = _DocPhase.idle;
  int _downloaded = 0;
  int _total = 0;
  String? _path;
  bool _userCancelled = false;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _accountSlot = TdClient.shared.activeSlot;
    _reports = TdMediaReports(accountSlot: _accountSlot);
    _total = widget.doc.size;
    if (_managed) {
      DownloadManagerController.shared.addListener(_onManagerChanged);
    }
    _bootstrap();
  }

  @override
  void didUpdateWidget(covariant DocumentFileRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasManaged =
        (oldWidget.chatId ?? 0) != 0 && (oldWidget.messageId ?? 0) != 0;
    if (wasManaged != _managed) {
      if (wasManaged) {
        DownloadManagerController.shared.removeListener(_onManagerChanged);
      }
      if (_managed) {
        DownloadManagerController.shared.addListener(_onManagerChanged);
      }
    }
    if (oldWidget.doc.file?.id != widget.doc.file?.id) {
      unawaited(_sub?.cancel());
      _sub = null;
      _phase = _DocPhase.idle;
      _downloaded = 0;
      _total = widget.doc.size;
      _path = null;
      _userCancelled = false;
      _starting = false;
      _bootstrap();
    } else if (widget.doc.isDownloaded && _phase != _DocPhase.done) {
      final cached = TdFileCenter.shared.cachedPath(
        _fileId,
        accountSlot: _accountSlot,
      );
      if (cached != null) {
        setState(() {
          _phase = _DocPhase.done;
          _path = cached;
          _downloaded = _total;
        });
      }
    }
  }

  void _bootstrap() {
    final id = _fileId;
    if (id == 0) return;
    final center = TdFileCenter.shared;
    final ref = widget.doc.file;
    final hasDownloadSnapshot =
        ref?.hasLocalState == true && !ref!.localIsCompleted;
    final cached =
        center.cachedPath(id, accountSlot: _accountSlot) ??
        (ref?.localIsCompleted == true &&
                (ref?.localPath?.isNotEmpty ?? false) &&
                center.rememberCompletedPath(
                  id,
                  ref!.localPath!,
                  accountSlot: _accountSlot,
                )
            ? ref.localPath
            : null);
    if (cached != null) {
      // Only mark done when we have a verified on-disk path. TDLib may report
      // isDownloaded without a session-local path (stale flag / cleared cache).
      _phase = _DocPhase.done;
      _path = cached;
      _downloaded = _total;
      widget.doc.isDownloaded = true;
    } else if (hasDownloadSnapshot && ref.localIsDownloadingActive) {
      _phase = _DocPhase.downloading;
      _total = ref.size > 0 ? ref.size : _total;
      _downloaded = math.max(
        ref.localDownloadedSize,
        ref.localDownloadedPrefixSize,
      );
    } else if (widget.doc.isDownloaded) {
      // Stay idle until progress/getFile confirms a real path, or the user taps.
      _phase = _DocPhase.idle;
      _path = null;
    }
    _sub = center
        .progress(
          id,
          accountSlot: _accountSlot,
          fetchInitial: cached == null && !hasDownloadSnapshot,
        )
        .listen(_onProgress);
  }

  void _onProgress(TdFileProgress p) {
    if (!mounted) return;
    if (p.total > 0) _total = p.total;
    if (p.isCompleted) {
      final path =
          p.path ??
          TdFileCenter.shared.cachedPath(_fileId, accountSlot: _accountSlot);
      if (path != null && path.isNotEmpty) {
        widget.doc.isDownloaded = true;
        setState(() {
          _phase = _DocPhase.done;
          _downloaded = p.total > 0 ? p.total : p.downloaded;
          _path = path;
          _starting = false;
        });
      } else {
        // Completed update without a verified path — stay/return to idle.
        widget.doc.isDownloaded = false;
        setState(() {
          _phase = _DocPhase.idle;
          _starting = false;
        });
      }
      return;
    }
    if (p.isActive) {
      if (_userCancelled) return;
      setState(() {
        _phase = _DocPhase.downloading;
        _downloaded = p.downloaded;
        _starting = false;
      });
      return;
    }
    if (_phase == _DocPhase.downloading && !_starting) {
      // May have finished via download manager before this inactive snapshot.
      final managed = DownloadManagerController.shared.itemFor(
        _fileId,
        accountSlot: _accountSlot,
      );
      if (managed?.isCompleted == true) {
        _applyManagedItem(managed!);
        return;
      }
      final cached = TdFileCenter.shared.cachedPath(
        _fileId,
        accountSlot: _accountSlot,
      );
      if (cached != null) {
        widget.doc.isDownloaded = true;
        setState(() {
          _phase = _DocPhase.done;
          _path = cached;
          _downloaded = _total;
          _starting = false;
        });
        return;
      }
      setState(() {
        _phase = _DocPhase.idle;
        _starting = false;
      });
    }
  }

  void _applyManagedItem(DownloadItem item) {
    if (!mounted || _userCancelled) return;
    if (item.isCompleted) {
      final path =
          item.localPath ??
          TdFileCenter.shared.cachedPath(_fileId, accountSlot: _accountSlot);
      widget.doc.isDownloaded = path != null;
      setState(() {
        if (path != null) {
          _phase = _DocPhase.done;
          _path = path;
          _downloaded = item.total > 0 ? item.total : item.downloaded;
        } else {
          _phase = _DocPhase.idle;
        }
        _starting = false;
        if (item.total > 0) _total = item.total;
      });
      return;
    }
    setState(() {
      _phase = _DocPhase.downloading;
      _downloaded = item.downloaded;
      if (item.total > 0) _total = item.total;
      _starting = false;
    });
  }

  void _onManagerChanged() {
    if (!_managed || _fileId == 0 || _userCancelled) return;
    final item = DownloadManagerController.shared.itemFor(
      _fileId,
      accountSlot: _accountSlot,
    );
    if (item == null) return;
    _applyManagedItem(item);
  }

  int get _fileId => widget.doc.file?.id ?? 0;
  double get _glyphSize => widget.compact ? 40.0 : 44.0;

  bool get _managed =>
      (widget.chatId ?? 0) != 0 && (widget.messageId ?? 0) != 0;

  Future<void> _startDownload() async {
    final id = _fileId;
    if (id == 0 || _phase == _DocPhase.downloading || _starting) return;
    _userCancelled = false;
    setState(() {
      _phase = _DocPhase.downloading;
      _starting = true;
    });
    showToast(context, AppStringKeys.downloadManagerAdded);
    final record = await DownloadCoordinator.shared.prepareExport(
      fileId: id,
      kind: widget.doc.looksLikeVideo
          ? DownloadMediaKind.video
          : widget.doc.looksLikeImage
          ? DownloadMediaKind.photo
          : DownloadMediaKind.document,
      accountSlot: _accountSlot,
      chatId: widget.chatId,
      messageId: widget.messageId,
      fileName: widget.doc.fileName,
      mimeType: widget.doc.mimeType,
      total: widget.doc.size,
    );
    if (!mounted || _userCancelled) return;
    if (record.cachedPath != null) {
      widget.doc.isDownloaded = true;
      setState(() {
        _phase = _DocPhase.done;
        _path = record.cachedPath;
        _downloaded = _total;
        _starting = false;
      });
      await _saveDone();
      return;
    }
    setState(() {
      _phase = _DocPhase.idle;
      _starting = false;
    });
    if (mounted) {
      showToast(context, AppStringKeys.fileDetailDownloadFailed);
    }
  }

  void _cancel() {
    final id = _fileId;
    if (id == 0) return;
    _userCancelled = true;
    setState(() {
      _phase = _DocPhase.idle;
      _starting = false;
    });
    if (_managed) {
      unawaited(
        DownloadCoordinator.shared.cancelTransfer(
          DownloadKey(_accountSlot, id),
        ),
      );
    } else {
      unawaited(
        DownloadCoordinator.shared.cancelTransfer(
          DownloadKey(_accountSlot, id),
        ),
      );
    }
  }

  void _markMissingLocal() {
    final id = _fileId;
    if (id != 0) {
      TdFileCenter.shared.clearCachedPath(id, accountSlot: _accountSlot);
    }
    widget.doc.isDownloaded = false;
    if (!mounted) return;
    setState(() {
      _phase = _DocPhase.idle;
      _path = null;
      _downloaded = 0;
      _starting = false;
    });
  }

  Future<String?> _resolveLocalPath() async {
    final offline = DownloadCoordinator.shared
        .recordFor(_fileId, accountSlot: _accountSlot)
        ?.offlinePath;
    return resolveExistingDownloadedPath(
      fileId: _fileId,
      accountSlot: _accountSlot,
      hintPath: offline ?? _path,
    );
  }

  Future<void> _openDone() async {
    if (!mounted) return;
    try {
      final builtin = widget.onOpenBuiltin;
      if (builtin != null) {
        // 聊天内已下载完成的图片/视频文档：校验本地文件后交给应用内置
        // 浏览器，不再拉起设备打开方式。
        final path = await _resolveLocalPath();
        if (!mounted) return;
        if (path == null || path.isEmpty) {
          showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
          _markMissingLocal();
          return;
        }
        _path = path;
        await builtin();
        return;
      }
      final path = await runWithOpenFileFeedback(context, _resolveLocalPath);
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
        _markMissingLocal();
        return;
      }
      _path = path;
      final result = await openOrRevealDocument(
        context,
        path,
        fileName: widget.doc.fileName,
        mimeType: widget.doc.mimeType,
      );
      if (result.status == OpenLocalFileStatus.opened &&
          widget.chatId != null &&
          widget.messageId != null) {
        unawaited(_reports.opened(widget.chatId!, widget.messageId!));
      }
      if (result.status == OpenLocalFileStatus.missing) {
        _markMissingLocal();
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.fileDetailOpenFailed));
      }
    }
  }

  Future<void> _copyDone() async {
    if (!isDesktopPlatform) return;
    if (!mounted) return;
    try {
      final path = await runWithOpenFileFeedback(context, _resolveLocalPath);
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
        _markMissingLocal();
        return;
      }
      _path = path;
      final ok = await NavoClipboard.writeFiles([path]);
      if (!mounted) return;
      showToast(
        context,
        ok
            ? AppStringKeys.mediaClipboardCopied
            : AppStringKeys.mediaClipboardCopyFailed,
      );
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.mediaClipboardCopyFailed);
      }
    }
  }

  Future<void> _revealDone() async {
    if (!isDesktopPlatform) return;
    if (!mounted) return;
    try {
      final path = await runWithOpenFileFeedback(context, _resolveLocalPath);
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
        _markMissingLocal();
        return;
      }
      _path = path;
      final ok = await revealDocumentInFolder(context, path);
      if (!ok) {
        final exists = await File(path).exists();
        if (!exists) _markMissingLocal();
      }
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.fileDetailShowInFolderFailed),
        );
      }
    }
  }

  Future<void> _saveDone() async {
    if (!mounted) return;
    final path = await runWithOpenFileFeedback(context, _resolveLocalPath);
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
      _markMissingLocal();
      return;
    }
    final key = DownloadKey(_accountSlot, _fileId);
    final record = await DownloadCoordinator.shared.prepareExport(
      fileId: _fileId,
      kind: widget.doc.looksLikeVideo
          ? DownloadMediaKind.video
          : widget.doc.looksLikeImage
          ? DownloadMediaKind.photo
          : DownloadMediaKind.document,
      accountSlot: _accountSlot,
      chatId: widget.chatId,
      messageId: widget.messageId,
      fileName: widget.doc.fileName,
      mimeType: widget.doc.mimeType,
      total: widget.doc.size,
    );
    if (!mounted || record.cachedPath == null) return;
    if (!await DownloadCoordinator.shared.beginExport(key)) return;
    if ((Platform.isIOS || Platform.isAndroid) &&
        (widget.doc.looksLikeVideo || widget.doc.looksLikeImage)) {
      String? savedLocation;
      String? savedName;
      final error = await saveDownloadedMediaToGallery(
        record.cachedPath!,
        video: widget.doc.looksLikeVideo,
        fileName: record.fileName ?? widget.doc.fileName,
        onSaved: (location, name) {
          savedLocation = location;
          savedName = name;
        },
        mimeType: widget.doc.mimeType,
      );
      if (error == null) {
        await DownloadCoordinator.shared.markExportCompleted(
          key,
          exportedPath: savedLocation,
          exportedFileName: savedName,
        );
      } else {
        await DownloadCoordinator.shared.markExportFailed(key, error);
      }
      if (mounted) {
        showToast(
          context,
          error == null
              ? AppStringKeys.downloadManagerSavedToDevice
              : AppStringKeys.downloadManagerSaveFailed,
        );
      }
      return;
    }
    final result = await exportLocalFile(
      context,
      path: record.cachedPath!,
      fileName: record.fileName ?? widget.doc.fileName,
      mimeType: widget.doc.mimeType,
    );
    if (result.status == ExportLocalFileStatus.cancelled) {
      await DownloadCoordinator.shared.markExportCancelled(key);
      return;
    }
    if (result.status == ExportLocalFileStatus.exported) {
      await DownloadCoordinator.shared.markExportCompleted(
        key,
        exportedPath: result.location,
        exportedFileName: result.fileName,
      );
    } else {
      await DownloadCoordinator.shared.markExportFailed(
        key,
        result.message ?? result.status.name,
      );
    }
    if (!mounted) return;
    showToast(
      context,
      AppStrings.t(
        result.status == ExportLocalFileStatus.exported
            ? AppStringKeys.downloadManagerSavedToDevice
            : AppStringKeys.downloadManagerSaveFailed,
      ),
    );
  }

  Future<void> _onRowTap() async {
    if (widget.uploading) return;
    switch (_phase) {
      case _DocPhase.idle:
        await _startDownload();
        return;
      case _DocPhase.downloading:
        // Row tap does nothing while downloading; cancel is on the glyph.
        return;
      case _DocPhase.done:
        await _openDone();
    }
  }

  @override
  void dispose() {
    // Intentionally do not cancel — downloads continue in the background.
    if (_managed) {
      DownloadManagerController.shared.removeListener(_onManagerChanged);
    }
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final titleColor = widget.titleColor ?? c.textPrimary;
    final secondaryColor = widget.secondaryColor ?? c.textSecondary;
    final linkColor = widget.linkColor ?? c.linkBlue;
    // Use the paired action colors independently of outgoing link text.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(_onRowTap()),
      onSecondaryTap:
          widget.revealOnContextGesture &&
              isDesktopPlatform &&
              _phase == _DocPhase.done
          ? () => unawaited(_revealDone())
          : null,
      onLongPress:
          widget.revealOnContextGesture &&
              isDesktopPlatform &&
              _phase == _DocPhase.done
          ? () => unawaited(_revealDone())
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.uploading && widget.uploadGlyph != null)
            widget.uploadGlyph!
          else
            _glyph(c.action, c.onAction),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.doc.fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(
                    titleColor,
                    weight: AppTextWeight.medium,
                  ).copyWith(height: 1.25),
                ),
                const SizedBox(height: 3),
                _subtitle(secondaryColor, linkColor),
              ],
            ),
          ),
          if (widget.trailing != null) ...[
            const SizedBox(width: 8),
            widget.trailing!,
          ],
        ],
      ),
    );
  }

  Widget _subtitle(Color secondary, Color link) {
    // 上传中：进度由左侧圆形环呈现（点击取消），副标题仅显示文件大小。
    if (widget.uploading) {
      return Text(
        _bytes(_total > 0 ? _total : widget.doc.size),
        style: AppTextStyle.footnote(secondary),
      );
    }
    if (_phase == _DocPhase.downloading) {
      final managed = DownloadManagerController.shared.itemFor(
        _fileId,
        accountSlot: _accountSlot,
      );
      if (managed != null && managed.isPaused) {
        return Text(
          '${AppStrings.t(AppStringKeys.downloadManagerPaused)} · ${AppStrings.t(AppStringKeys.fileDetailInlineProgress, {'value1': _bytes(_downloaded), 'value2': _bytes(_total > 0 ? _total : widget.doc.size)})}',
          style: AppTextStyle.footnote(secondary),
        );
      }
      if (managed != null && managed.isQueued) {
        return Text(
          '${AppStrings.t(AppStringKeys.downloadManagerQueued)} · ${AppStrings.t(AppStringKeys.fileDetailInlineProgress, {'value1': _bytes(_downloaded), 'value2': _bytes(_total > 0 ? _total : widget.doc.size)})}',
          style: AppTextStyle.footnote(secondary),
        );
      }
      return Text(
        AppStrings.t(AppStringKeys.fileDetailInlineProgress, {
          'value1': _bytes(_downloaded),
          'value2': _bytes(_total > 0 ? _total : widget.doc.size),
        }),
        style: AppTextStyle.footnote(secondary),
      );
    }
    final size = _bytes(_total > 0 ? _total : widget.doc.size);
    if (_phase != _DocPhase.done) {
      return Text.rich(
        TextSpan(
          style: AppTextStyle.footnote(secondary),
          children: [
            TextSpan(text: '$size - '),
            TextSpan(
              text: AppStrings.t(AppStringKeys.fileDetailDownload),
              style: AppTextStyle.footnote(link, weight: AppTextWeight.medium),
            ),
          ],
        ),
      );
    }

    // Done: primary "Open"; desktop also shows reveal as a secondary hint.
    final children = <InlineSpan>[
      TextSpan(text: '$size - '),
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(_openDone()),
          child: Text(
            documentDoneActionLabel(),
            style: AppTextStyle.footnote(link, weight: AppTextWeight.medium),
          ),
        ),
      ),
      TextSpan(text: ' · ', style: AppTextStyle.footnote(secondary)),
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(_saveDone()),
          child: Text(
            AppStrings.t(AppStringKeys.downloadManagerSaveToDevice),
            style: AppTextStyle.footnote(
              link.withValues(alpha: 0.9),
              weight: AppTextWeight.medium,
            ),
          ),
        ),
      ),
    ];
    if (isDesktopPlatform) {
      children.addAll([
        TextSpan(text: ' · ', style: AppTextStyle.footnote(secondary)),
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_revealDone()),
            child: Text(
              documentRevealActionLabel(),
              style: AppTextStyle.footnote(link.withValues(alpha: 0.85)),
            ),
          ),
        ),
        TextSpan(text: ' · ', style: AppTextStyle.footnote(secondary)),
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_copyDone()),
            child: Text(
              documentCopyActionLabel(),
              style: AppTextStyle.footnote(link.withValues(alpha: 0.85)),
            ),
          ),
        ),
      ]);
    }
    return Text.rich(
      TextSpan(style: AppTextStyle.footnote(secondary), children: children),
    );
  }

  Widget _glyph(Color accent, Color foreground) {
    final size = _glyphSize;
    final progress = _total > 0 ? (_downloaded / _total).clamp(0.0, 1.0) : null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_phase == _DocPhase.downloading) {
          _cancel();
        } else {
          unawaited(_onRowTap());
        }
      },
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            if (_phase == _DocPhase.downloading)
              SizedBox(
                width: size,
                height: size,
                child: CircularProgressIndicator(
                  value: (_downloaded > 0 && progress != null)
                      ? progress
                      : null,
                  strokeWidth: 2.4,
                  color: foreground,
                  backgroundColor: foreground.withValues(alpha: 0.28),
                ),
              ),
            AppIcon(
              _phase == _DocPhase.downloading
                  ? HeroAppIcons.xmark
                  : _phase == _DocPhase.done
                  ? HeroAppIcons.solidFile
                  : HeroAppIcons.arrowDown,
              size: _phase == _DocPhase.done ? size * 0.48 : size * 0.42,
              color: foreground,
            ),
          ],
        ),
      ),
    );
  }

  static String _bytes(int b) {
    if (b <= 0) return '0 B';
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(1)} KB';
    return '$b B';
  }
}
