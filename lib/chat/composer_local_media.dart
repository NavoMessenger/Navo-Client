//
//  composer_local_media.dart
//
//  Shared classification + send path for local files from the attachment
//  picker, desktop drag-drop, and clipboard paste.
//

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../app/performance_watchdog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../platform/navo_clipboard.dart';
import 'chat_view_model.dart';
import 'gallery/live_photo_files.dart';
import 'outgoing_media_files.dart';
import 'image_edit_view.dart';
import 'media_send_prepare.dart';
import 'media_send_sheet.dart';
import 'schedule_models.dart';

enum ComposerLocalMediaKind { photo, video, animation, document }

enum MediaSendQuality { compressed, original }

class MediaSendPermissions {
  const MediaSendPermissions({
    required this.clientId,
    required this.chatId,
    required this.threadId,
    required this.photos,
    required this.videos,
    required this.animations,
    required this.documents,
    this.paidStars = 0,
    this.loadUnlockLimit,
  });
  final int clientId, chatId;
  final int paidStars;
  // The viewer's unlock price is independent of sender-side message charges.
  final Future<int> Function(int clientId)? loadUnlockLimit;
  bool get canSellMedia => loadUnlockLimit != null && paidStars == 0;
  final int? threadId;
  final bool photos, videos, animations, documents;
  bool allows(ComposerLocalMediaKind kind, {bool asFile = false}) => asFile
      ? documents
      : switch (kind) {
          ComposerLocalMediaKind.photo => photos,
          ComposerLocalMediaKind.video => videos,
          ComposerLocalMediaKind.animation => animations,
          ComposerLocalMediaKind.document => documents,
        };
  bool sameScope(MediaSendPermissions other) =>
      clientId == other.clientId &&
      chatId == other.chatId &&
      threadId == other.threadId;
}

class MediaSendItem {
  MediaSendItem({
    required this.path,
    required this.kind,
    this.mimeType,
    this.editedPath,
    this.permissions,
  });

  final String path;
  final ComposerLocalMediaKind kind;
  final String? mimeType;
  final MediaSendPermissions? permissions;
  String? editedPath;

  String get effectivePath => editedPath ?? path;
}

bool supportsPaidMedia(List<MediaSendItem> items, {required bool asFile}) =>
    !asFile &&
    items.isNotEmpty &&
    items.length <= 10 &&
    items.every(
      (item) =>
          item.kind == ComposerLocalMediaKind.photo ||
          item.kind == ComposerLocalMediaKind.video,
    );

class MediaSendResult {
  const MediaSendResult({
    required this.items,
    this.caption = '',
    this.captionEntities = const [],
    this.sendAsFile = false,
    this.quality = MediaSendQuality.compressed,
    this.schedule,
    this.unlockStars = 0,
  });

  final List<MediaSendItem> items;
  final String caption;
  final List<Map<String, dynamic>> captionEntities;
  final bool sendAsFile;
  final MediaSendQuality quality;
  final SchedulePlan? schedule;
  final int unlockStars;
}

const _videoExtensions = <String>{
  '.3g2',
  '.3gp',
  '.avi',
  '.flv',
  '.m4v',
  '.mkv',
  '.mov',
  '.mp4',
  '.mpeg',
  '.mpg',
  '.webm',
  '.wmv',
};
const _imageExtensions = <String>{
  '.avif',
  '.bmp',
  '.gif',
  '.heic',
  '.heif',
  '.jpeg',
  '.jpg',
  '.png',
  '.tif',
  '.tiff',
  '.webp',
};

/// Opens a mixed image/video selector with the same accepted media set on
/// every desktop target. `image_picker_macos` currently passes its UTI values
/// as filename extensions for `pickMultipleMedia`, so macOS can omit videos.
/// FilePicker's explicit extension filter avoids that platform discrepancy.
Future<List<XFile>> pickMultipleComposerMedia() async {
  if (isDesktopPlatform) {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>{
        ..._imageExtensions,
        ..._videoExtensions,
      }.map((extension) => extension.substring(1)).toList()..sort(),
      allowMultiple: true,
    );
    return result?.files
            .map((file) => file.path)
            .whereType<String>()
            .where((path) => path.isNotEmpty)
            .map(XFile.new)
            .toList() ??
        const <XFile>[];
  }
  return ImagePicker().pickMultipleMedia();
}

String _extensionOf(String path) {
  final name = path.split(Platform.pathSeparator).last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot < 0) return '';
  return name.substring(dot);
}

/// 按“原始 MIME 优先、扩展名兜底”归类本地媒体（粘贴、拖拽、编辑替换共用）。
/// 系统提供的原始类型不再被扩展名推断覆盖；未知时才用扩展名兜底。
ComposerLocalMediaKind classifyLocalMedia(
  String nameOrPath, {
  String? mimeType,
  bool treatUnknownAsPhoto = false,
}) {
  final mime = (mimeType ?? '').toLowerCase();
  if (mime == 'image/gif') return ComposerLocalMediaKind.animation;
  if (mime.startsWith('video/')) return ComposerLocalMediaKind.video;
  if (mime.startsWith('image/')) return ComposerLocalMediaKind.photo;
  final lower = nameOrPath.toLowerCase();
  final dot = lower.lastIndexOf('.');
  final ext = dot < 0 ? '' : lower.substring(dot);
  if (ext == '.gif') return ComposerLocalMediaKind.animation;
  if (_videoExtensions.contains(ext)) return ComposerLocalMediaKind.video;
  if (_imageExtensions.contains(ext)) return ComposerLocalMediaKind.photo;
  if (treatUnknownAsPhoto) return ComposerLocalMediaKind.photo;
  return ComposerLocalMediaKind.document;
}

/// 剪贴板粘贴内容：统一为“路径 + 原始 MIME”条目（图片字节已落盘为临时
/// 文件）。文本/链接不在此列（由调用方走文字粘贴）。
class ClipboardPasteContent {
  const ClipboardPasteContent(this.entries);

  final List<({String path, String? mimeType})> entries;

  bool get isEmpty => entries.isEmpty;
}

/// 读取剪贴板媒体：优先系统文件通道（返回原始 MIME），否则回退位图
/// 通道（GIF/PNG/JPEG…字节按原始 MIME 落盘临时文件）。空结果表示剪贴板
/// 是文本/链接，调用方应走文字粘贴。
Future<ClipboardPasteContent> readClipboardPasteContent() async {
  final files = await NavoClipboard.readFiles();
  if (files.isNotEmpty) {
    return ClipboardPasteContent(await _normalizeClipboardFiles(files));
  }
  final image = await NavoClipboard.readImage();
  final nativePath = image?['path'];
  if (nativePath is String && nativePath.isNotEmpty) {
    if (image?['owned'] == true) OutgoingMediaFiles.register(nativePath);
    return ClipboardPasteContent(
      await _normalizeClipboardFiles([
        (path: nativePath, mimeType: image?['mimeType'] as String?),
      ]),
    );
  }
  final data = image?['data'];
  if (data is! Uint8List || data.isEmpty) {
    return const ClipboardPasteContent([]);
  }
  final mimeType = (image?['mimeType'] as String?) ?? 'image/png';
  final entry = await materializeImageBytes(data, mimeType);
  return ClipboardPasteContent([entry]);
}

/// Normalizes both Android commitContent forms: eager bytes and URI-only.
Future<({String path, String? mimeType})?> readKeyboardInsertedImage(
  KeyboardInsertedContent content,
) async {
  if (!content.mimeType.toLowerCase().startsWith('image/')) return null;
  final data = content.data;
  if (data != null && data.isNotEmpty) {
    return materializeImageBytes(data, content.mimeType);
  }
  final uri = Uri.tryParse(content.uri);
  if (uri == null || (uri.scheme != 'content' && uri.scheme != 'file'))
    return null;
  final result = await NavoClipboard.readInsertedContent(
    content.uri,
    content.mimeType,
  );
  final path = result?['path'];
  if (path is! String || path.isEmpty) return null;
  if (result?['owned'] == true && result?['path'] is String)
    OutgoingMediaFiles.register(result!['path'] as String);
  final entries = await _normalizeClipboardFiles([
    (path: path, mimeType: result?['mimeType'] as String?),
  ]);
  return entries.single;
}

/// Some system screenshot sheets expose an image as generic `public.data`.
/// The native provider then has no usable extension and it arrives as `.bin`.
/// Sniff image headers before classification so it is always sent as a photo,
/// while real unknown binary files remain documents.
Future<List<({String path, String? mimeType})>> _normalizeClipboardFiles(
  List<({String path, String? mimeType})> entries,
) async {
  final normalized = <({String path, String? mimeType})>[];
  for (final entry in entries) {
    try {
      final file = File(entry.path);
      final handle = await file.open();
      late Uint8List header;
      try {
        header = await handle.read(32);
      } finally {
        await handle.close();
      }
      final inferred = imageMimeFromBytes(header);
      if (inferred == null) {
        normalized.add(entry);
        continue;
      }
      normalized.add((
        path: await _renameGenericImagePath(file, inferred),
        mimeType: inferred,
      ));
    } catch (_) {
      for (final candidate in {
        ...entries.map((e) => e.path),
        ...normalized.map((e) => e.path),
      }) {
        await OutgoingMediaFiles.release(candidate);
      }
      rethrow;
    }
  }
  return normalized;
}

Future<String> _renameGenericImagePath(File file, String mimeType) async {
  final path = file.path;
  final extension = _extensionOf(path);
  if (extension.isNotEmpty && extension != '.bin' && extension != '.dat') {
    return path;
  }
  final target = await OutgoingMediaFiles.copy(
    path,
    extension: extensionForImageMime(mimeType),
  );
  if (OutgoingMediaFiles.owns(path)) await OutgoingMediaFiles.release(path);
  return target;
}

/// Returns an image MIME only when the bytes carry an unambiguous signature.
/// Kept independent of file extensions because clipboard providers often omit
/// them (notably iOS screenshot quick actions).
String? imageMimeFromBytes(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0d &&
      bytes[5] == 0x0a &&
      bytes[6] == 0x1a &&
      bytes[7] == 0x0a) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'image/jpeg';
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    return 'image/gif';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4d) {
    return 'image/bmp';
  }
  return null;
}

/// 把图片字节按原始 MIME 落盘为临时文件并返回 (path, mime) 条目
/// （剪贴板位图、键盘插入图片等共用；分类以 MIME 为准）。
Future<({String path, String? mimeType})> materializeImageBytes(
  Uint8List data,
  String mimeType,
) async {
  final dir = await OutgoingMediaFiles.root();
  final resolvedMime = imageMimeFromBytes(data) ?? mimeType.toLowerCase();
  final ext = extensionForImageMime(resolvedMime);
  final file = File(
    '${dir.path}/navo-paste-${DateTime.now().microsecondsSinceEpoch}.$ext',
  );
  await file.writeAsBytes(data, flush: true);
  OutgoingMediaFiles.register(file.path);
  return (path: file.path, mimeType: resolvedMime);
}

bool isGifPath(String path) => _extensionOf(path) == '.gif';

String extensionForImageMime(String mimeType) {
  switch (mimeType.toLowerCase()) {
    case 'image/jpeg':
      return 'jpg';
    case 'image/gif':
      return 'gif';
    case 'image/webp':
      return 'webp';
    case 'image/heic':
      return 'heic';
    case 'image/heif':
      return 'heif';
    case 'image/bmp':
      return 'bmp';
    default:
      return 'png';
  }
}

Future<ImageEditResult?> openImageEditor(
  BuildContext context,
  String path, {
  bool includeCaption = true,
}) {
  return openImageEditorRoute(context, path, includeCaption: includeCaption);
}

/// Collect existing local paths, open the unified send sheet, then dispatch.
///
/// When [treatUnknownAsPhoto] is true (gallery multi-pick), non-video/non-GIF
/// paths without a known image extension are still treated as photos.
/// When [forceDocument] is true, every selected file uses document permission
/// and remains a document even if its extension is an image or video.
///
/// If a [MediaSendSheet] is already open, paths are appended there instead of
/// stacking another send window (official paste / drop behavior).
typedef ComposerMediaPreview =
    Future<MediaSendResult?> Function(
      BuildContext context,
      List<MediaSendItem> items, {
      String initialCaption,
      bool allowWhenOnline,
    });

Future<void> sendLocalMediaPaths({
  required BuildContext context,
  required ChatViewModel vm,
  required Iterable<String> paths,
  Map<String, String?>? mimeByPath,
  bool treatUnknownAsPhoto = false,
  bool forceDocument = false,
  String? initialCaption,
  ComposerMediaPreview openPreview = openMediaSendSheet,
}) async {
  PerformanceWatchdog.shared.markComposerInteraction(
    ComposerInteraction.pickerReturn,
  );
  final route = ModalRoute.of(context);
  final previewGeneration = MediaSendSheetHost.generation;
  bool ownsInput() =>
      context.mounted &&
      ((route?.isCurrent ?? true) ||
          MediaSendSheetHost.acceptsScope(vm.mediaSendPermissions));
  if (!ownsInput()) {
    for (final path in paths) {
      await LivePhotoFiles.release(path);
    }
    return;
  }
  final transferredDraft = initialCaption ?? vm.draft;
  final dispatch = vm.captureMediaSend(transferredDraft: transferredDraft);
  final items = <MediaSendItem>[];
  var inaccessible = false;
  final permissions = vm.mediaSendPermissions;
  for (final raw in paths) {
    final path = raw.trim();
    if (path.isEmpty) continue;
    final file = File(path);
    bool readable;
    try {
      readable =
          await file.exists() && !await FileSystemEntity.isDirectory(path);
    } catch (_) {
      readable = false;
    }
    if (!readable) {
      inaccessible = true;
      await OutgoingMediaFiles.release(path);
      continue;
    }
    final kind = forceDocument
        ? ComposerLocalMediaKind.document
        : classifyLocalMedia(
            path,
            mimeType: mimeByPath?[path],
            treatUnknownAsPhoto: treatUnknownAsPhoto,
          );
    items.add(
      MediaSendItem(
        path: path,
        mimeType: mimeByPath?[path],
        kind: kind,
        permissions: permissions,
      ),
    );
  }
  if (items.isEmpty || !context.mounted || !ownsInput()) {
    for (final item in items) {
      await LivePhotoFiles.release(item.path);
    }
    if (context.mounted) {
      showToast(context, AppStringKeys.composerMessageTypeNotAllowed);
    }
    return;
  }

  if (inaccessible) {
    if (context.mounted) showToast(context, 'mediaInputUnavailable');
    for (final item in items) {
      await OutgoingMediaFiles.release(item.path);
    }
    return;
  }
  if (MediaSendSheetHost.tryAppendItems(items)) return;
  if (previewGeneration != MediaSendSheetHost.generation) {
    if (context.mounted) showToast(context, 'mediaSelectionBusy');
    for (final item in items) {
      await OutgoingMediaFiles.release(item.path);
    }
    return;
  }

  MediaSendResult? result;
  try {
    result = await openPreview(
      context,
      items,
      initialCaption: transferredDraft,
      allowWhenOnline: !vm.isGroup,
    );
  } catch (_) {
    for (final item in items) {
      await LivePhotoFiles.release(item.path);
    }
    rethrow;
  }
  // A mobile fullscreen preview returns its result before the reverse
  // transition re-enables the underlying chat's tickers. TickerMode controls
  // animation, not permission to submit an already confirmed transaction.
  // Confirmation transfers ownership to the app queue. Leaving the route now
  // must not discard the accepted send; the captured dispatcher checks account.
  if (result == null) {
    for (final item in items) {
      await LivePhotoFiles.release(item.path);
    }
    return;
  }
  try {
    await dispatch(result);
  } on MediaCompressionException {
    // The application task retains its inputs and exposes explicit retry.
    return;
  } on OutgoingMediaGeometryException {
    if (context.mounted) {
      showToast(context, AppStringKeys.mediaSendInvalidGeometry);
    }
    return;
  } catch (e) {
    if (context.mounted) showToast(context, 'mediaTaskFailed');
  }
}
