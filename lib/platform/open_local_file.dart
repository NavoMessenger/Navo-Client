//
//  open_local_file.dart
//
//  Cross-platform open / reveal for downloaded local files: exists check,
//  MIME/UTI inference, mobile OpenFilex + share fallback, desktop system open.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'download_file_name.dart' show sanitizeExportFileName;
import 'file_name_extension.dart';
import 'reveal_file.dart';

export 'file_name_extension.dart';

const _androidOpenChannel = MethodChannel('navo/open_local_file');

/// Outcome of [openLocalFile].
enum OpenLocalFileStatus { opened, missing, permissionDenied, noApp, failed }

class OpenLocalFileResult {
  const OpenLocalFileResult(this.status, {this.message});

  final OpenLocalFileStatus status;
  final String? message;

  bool get isSuccess => status == OpenLocalFileStatus.opened;
}

const androidApkMimeType = 'application/vnd.android.package-archive';

bool isAndroidApkFile({String? fileName, String? path, String? mimeType}) =>
    mimeType?.trim().toLowerCase() == androidApkMimeType ||
    _extensionOf(fileName?.trim() ?? '') == 'apk' ||
    _extensionOf(path ?? '') == 'apk';

/// A system installer/settings launch is acknowledged immediately. Terminal
/// permission-return events clear the single error callback without retaining
/// a Flutter result or the file's bytes across the external Settings activity.
class AndroidApkInstaller {
  AndroidApkInstaller._();
  static int _sequence = 0;
  static String? _pendingId;
  static void Function(OpenLocalFileResult)? _onError;
  static bool _listening = false;

  static Future<OpenLocalFileResult> open(
    String path, {
    void Function(OpenLocalFileResult)? onError,
  }) async {
    if (!_listening) {
      _listening = true;
      _androidOpenChannel.setMethodCallHandler((call) async {
        if (call.method != 'installError' && call.method != 'installFinished') {
          return;
        }
        final raw = call.arguments;
        if (raw is! Map || raw['requestId'] != _pendingId) return;
        final callback = _onError;
        _pendingId = null;
        _onError = null;
        if (call.method == 'installError') {
          callback?.call(_decodeOpenResult(raw));
        }
      });
    }
    final id = '${DateTime.now().microsecondsSinceEpoch}-${++_sequence}';
    _pendingId = id;
    _onError = onError;
    try {
      final raw = await _androidOpenChannel.invokeMethod<dynamic>(
        'installApk',
        {'path': path, 'requestId': id},
      );
      if (raw is! Map || raw['pendingInstall'] != true) _clear(id);
      return _decodeOpenResult(raw);
    } catch (error) {
      _clear(id);
      // APKs never fall through to chooser, wildcard MIME or sharing.
      return OpenLocalFileResult(
        OpenLocalFileStatus.failed,
        message: error.toString(),
      );
    }
  }

  static void _clear(String id) {
    if (_pendingId != id) return;
    _pendingId = null;
    _onError = null;
  }
}

OpenLocalFileResult _decodeOpenResult(dynamic raw) {
  if (raw is! Map) return const OpenLocalFileResult(OpenLocalFileStatus.failed);
  final status = raw['status']?.toString();
  final message = raw['message']?.toString();
  return switch (status) {
    'opened' => const OpenLocalFileResult(OpenLocalFileStatus.opened),
    'missing' => OpenLocalFileResult(
      OpenLocalFileStatus.missing,
      message: message,
    ),
    'noApp' => OpenLocalFileResult(OpenLocalFileStatus.noApp, message: message),
    'permissionDenied' => OpenLocalFileResult(
      OpenLocalFileStatus.permissionDenied,
      message: message,
    ),
    _ => OpenLocalFileResult(OpenLocalFileStatus.failed, message: message),
  };
}

/// Infers a MIME type from an explicit value, [fileName], or path extension.
String? inferMimeType({String? mimeType, String? fileName, String? path}) {
  final explicit = mimeType?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit.toLowerCase();

  final name = (fileName != null && fileName.trim().isNotEmpty)
      ? fileName.trim()
      : (path ?? '');
  final ext = _extensionOf(name);
  if (ext == null) return null;
  return _mimeForExtension(ext);
}

/// Best-effort iOS UTI for [open_filex].
String? inferUti({String? mimeType, String? fileName, String? path}) {
  final mime = inferMimeType(
    mimeType: mimeType,
    fileName: fileName,
    path: path,
  );
  if (mime != null) {
    final fromMime = _utiForMime(mime);
    if (fromMime != null) return fromMime;
  }
  final name = (fileName != null && fileName.trim().isNotEmpty)
      ? fileName.trim()
      : (path ?? '');
  final ext = _extensionOf(name);
  if (ext == null) return null;
  return _utiForExtension(ext);
}

/// Opens [path] with the system default handler.
///
/// On Android/iOS uses [OpenFilex] with MIME/UTI, optionally retries after
/// copying to a temp file with [fileName], then falls back to the share sheet.
/// On desktop launches the OS default opener (not reveal).
Future<OpenLocalFileResult> openLocalFile({
  required String path,
  String? fileName,
  String? mimeType,
  bool allowShareFallback = true,
  void Function(OpenLocalFileResult)? onInstallError,
}) async {
  if (kIsWeb) {
    return const OpenLocalFileResult(OpenLocalFileStatus.failed);
  }

  final file = File(path);
  if (!await file.exists()) {
    return const OpenLocalFileResult(OpenLocalFileStatus.missing);
  }

  if (Platform.isAndroid &&
      isAndroidApkFile(fileName: fileName, path: path, mimeType: mimeType)) {
    return AndroidApkInstaller.open(path, onError: onInstallError);
  }

  final mime = inferMimeType(
    mimeType: mimeType,
    fileName: fileName,
    path: path,
  );
  final uti = inferUti(mimeType: mime, fileName: fileName, path: path);
  final preferredName = _preferredDisplayName(
    fileName: fileName,
    path: path,
    mime: mime,
  );

  if (Platform.isAndroid || Platform.isIOS) {
    final result = await _openMobile(
      path: path,
      mime: mime,
      uti: uti,
      preferredName: preferredName,
      allowShareFallback: allowShareFallback,
    );
    unawaited(_cleanupTempCopies());
    return result;
  }

  final result = await _openDesktop(path);
  unawaited(_cleanupTempCopies());
  return result;
}

/// Paths stay data even when filenames contain PowerShell interpolation,
/// backticks, ASCII quotes or Unicode smart quotes.
String windowsOpenLocalFileCommand(String path) {
  final encoded = base64Encode(utf8.encode(path));
  return "Invoke-Item -LiteralPath ([System.Text.Encoding]::UTF8.GetString("
      "[System.Convert]::FromBase64String('$encoded')))";
}

Future<OpenLocalFileResult> _openDesktop(String path) async {
  try {
    late final ProcessResult result;
    if (Platform.isMacOS) {
      result = await Process.run('open', [path]);
    } else if (Platform.isWindows) {
      // Invoke-Item -LiteralPath handles spaces / & / quotes better than
      // `cmd /c start`.
      result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        windowsOpenLocalFileCommand(path),
      ]);
    } else if (Platform.isLinux) {
      result = await Process.run('xdg-open', [path]);
    } else {
      return const OpenLocalFileResult(OpenLocalFileStatus.failed);
    }
    if (result.exitCode == 0) {
      return const OpenLocalFileResult(OpenLocalFileStatus.opened);
    }
    return OpenLocalFileResult(
      OpenLocalFileStatus.failed,
      message: result.stderr.toString().trim().isEmpty
          ? null
          : result.stderr.toString().trim(),
    );
  } catch (e) {
    return OpenLocalFileResult(
      OpenLocalFileStatus.failed,
      message: e.toString(),
    );
  }
}

Future<OpenLocalFileResult> _openMobile({
  required String path,
  required String? mime,
  required String? uti,
  required String? preferredName,
  required bool allowShareFallback,
}) async {
  // TDLib paths are often content-addressed hashes without an extension.
  // Copy first so system handlers can match MIME by filename.
  final prepared = await stageNamedLocalFile(path, preferredName) ?? path;
  final openMime =
      mime ?? inferMimeType(fileName: preferredName, path: prepared);
  final openUti =
      uti ??
      inferUti(mimeType: openMime, fileName: preferredName, path: prepared);

  OpenLocalFileResult result;
  if (Platform.isAndroid) {
    result = await _openWithAndroidChooser(prepared, mime: openMime);
    if (result.status == OpenLocalFileStatus.opened ||
        result.status == OpenLocalFileStatus.missing) {
      return result;
    }
    // OpenFilex only when the native channel is unavailable.
    if (result.message == 'navo/open_local_file missing') {
      var viaPlugin = await _openWithOpenFilex(
        prepared,
        mime: openMime,
        uti: openUti,
      );
      if (viaPlugin.status == OpenLocalFileStatus.opened) return viaPlugin;
      if (openMime != null && openMime != '*/*') {
        final wildcard = await _openWithOpenFilex(
          prepared,
          mime: '*/*',
          uti: openUti,
        );
        if (wildcard.status == OpenLocalFileStatus.opened) return wildcard;
        viaPlugin = wildcard;
      }
      result = viaPlugin;
    }
  } else {
    result = await _openWithOpenFilex(prepared, mime: openMime, uti: openUti);
    if (result.status == OpenLocalFileStatus.opened) return result;
  }

  if (allowShareFallback &&
      (result.status == OpenLocalFileStatus.noApp ||
          result.status == OpenLocalFileStatus.failed)) {
    final shared = await _shareAsFallback(
      path: prepared,
      mime: openMime,
      preferredName: preferredName,
    );
    if (shared == _ShareFallbackOutcome.shared) {
      return const OpenLocalFileResult(OpenLocalFileStatus.opened);
    }
    // User cancelled the sheet, or share failed — surface as noApp so UI toasts.
    return OpenLocalFileResult(
      OpenLocalFileStatus.noApp,
      message: result.message,
    );
  }

  return result;
}

Future<OpenLocalFileResult> _openWithAndroidChooser(
  String path, {
  String? mime,
}) async {
  try {
    final raw = await _androidOpenChannel.invokeMethod<dynamic>('open', {
      'path': path,
      'mimeType': mime,
    });
    return _decodeOpenResult(raw);
  } on MissingPluginException {
    return const OpenLocalFileResult(
      OpenLocalFileStatus.failed,
      message: 'navo/open_local_file missing',
    );
  } catch (e) {
    return OpenLocalFileResult(
      OpenLocalFileStatus.failed,
      message: e.toString(),
    );
  }
}

enum _ShareFallbackOutcome { shared, dismissedOrFailed }

Future<_ShareFallbackOutcome> _shareAsFallback({
  required String path,
  required String? mime,
  required String? preferredName,
}) async {
  try {
    final sharePath = await stageNamedLocalFile(path, preferredName) ?? path;
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile(
            sharePath,
            mimeType: mime,
            name: preferredName ?? _basename(sharePath),
          ),
        ],
      ),
    );
    // Dismissed = user cancelled; do not treat as opened.
    if (result.status == ShareResultStatus.dismissed) {
      return _ShareFallbackOutcome.dismissedOrFailed;
    }
    return _ShareFallbackOutcome.shared;
  } catch (_) {
    return _ShareFallbackOutcome.dismissedOrFailed;
  }
}

Future<OpenLocalFileResult> _openWithOpenFilex(
  String path, {
  String? mime,
  String? uti,
}) async {
  try {
    final r = await OpenFilex.open(
      path,
      type: mime,
      uti: Platform.isIOS ? uti : null,
    );
    return _mapOpenResult(r);
  } catch (e) {
    return OpenLocalFileResult(
      OpenLocalFileStatus.failed,
      message: e.toString(),
    );
  }
}

OpenLocalFileResult _mapOpenResult(OpenResult r) {
  switch (r.type) {
    case ResultType.done:
      return const OpenLocalFileResult(OpenLocalFileStatus.opened);
    case ResultType.fileNotFound:
      return OpenLocalFileResult(
        OpenLocalFileStatus.missing,
        message: r.message,
      );
    case ResultType.permissionDenied:
      return OpenLocalFileResult(
        OpenLocalFileStatus.permissionDenied,
        message: r.message,
      );
    case ResultType.noAppToOpen:
      return OpenLocalFileResult(OpenLocalFileStatus.noApp, message: r.message);
    case ResultType.error:
      return OpenLocalFileResult(
        OpenLocalFileStatus.failed,
        message: r.message,
      );
  }
}

/// Stages each open/share operation independently without changing source bytes.
Future<String?> stageNamedLocalFile(String path, String? preferredName) async {
  if (preferredName == null || preferredName.isEmpty) return null;
  try {
    final dir = await getTemporaryDirectory();
    final destDir = Directory('${dir.path}/open_local_file');
    if (!await destDir.exists()) {
      await destDir.create(recursive: true);
    }
    final operation = await destDir.createTemp('open-');
    final safe = sanitizeExportFileName(preferredName);
    final dest = File('${operation.path}/$safe');
    await File(path).copy(dest.path);
    return dest.path;
  } catch (_) {
    return null;
  }
}

Future<void> _cleanupTempCopies({
  Duration maxAge = const Duration(hours: 1),
}) async {
  try {
    final dir = await getTemporaryDirectory();
    final destDir = Directory('${dir.path}/open_local_file');
    if (!await destDir.exists()) return;
    final cutoff = DateTime.now().subtract(maxAge);
    await for (final entity in destDir.list(followLinks: false)) {
      if (entity is! File && entity is! Directory) continue;
      try {
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          await entity.delete(recursive: true);
        }
      } catch (_) {}
    }
  } catch (_) {}
}

String? _preferredDisplayName({
  String? fileName,
  required String path,
  String? mime,
}) {
  final name = fileName?.trim();
  final base = (name != null && name.isNotEmpty) ? name : _basename(path);
  if (base.isEmpty) return null;
  return ensureFileNameExtension(base, mime);
}

String _basename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final i = normalized.lastIndexOf('/');
  return i >= 0 ? normalized.substring(i + 1) : normalized;
}

String? _extensionOf(String name) {
  final base = _basename(name);
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot >= base.length - 1) return null;
  return base.substring(dot + 1).toLowerCase();
}

String? _mimeForExtension(String ext) {
  switch (ext) {
    case 'pdf':
      return 'application/pdf';
    case 'txt':
    case 'log':
      return 'text/plain';
    case 'csv':
      return 'text/csv';
    case 'html':
    case 'htm':
      return 'text/html';
    case 'json':
      return 'application/json';
    case 'xml':
      return 'application/xml';
    case 'zip':
      return 'application/zip';
    case 'rar':
      return 'application/vnd.rar';
    case '7z':
      return 'application/x-7z-compressed';
    case 'tar':
      return 'application/x-tar';
    case 'gz':
      return 'application/gzip';
    case 'doc':
      return 'application/msword';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    case 'xls':
      return 'application/vnd.ms-excel';
    case 'xlsx':
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    case 'ppt':
      return 'application/vnd.ms-powerpoint';
    case 'pptx':
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    case 'rtf':
      return 'application/rtf';
    case 'epub':
      return 'application/epub+zip';
    case 'apk':
      return 'application/vnd.android.package-archive';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'bmp':
      return 'image/bmp';
    case 'svg':
      return 'image/svg+xml';
    case 'heic':
      return 'image/heic';
    case 'mp3':
      return 'audio/mpeg';
    case 'm4a':
      return 'audio/mp4';
    case 'aac':
      return 'audio/aac';
    case 'wav':
      return 'audio/wav';
    case 'ogg':
      return 'audio/ogg';
    case 'flac':
      return 'audio/flac';
    case 'mp4':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'mkv':
      return 'video/x-matroska';
    case 'webm':
      return 'video/webm';
    case 'avi':
      return 'video/x-msvideo';
    case '3gp':
      return 'video/3gpp';
    default:
      return null;
  }
}

String? _utiForMime(String mime) {
  switch (mime) {
    case 'application/pdf':
      return 'com.adobe.pdf';
    case 'text/plain':
      return 'public.plain-text';
    case 'text/html':
      return 'public.html';
    case 'image/jpeg':
      return 'public.jpeg';
    case 'image/png':
      return 'public.png';
    case 'image/gif':
      return 'com.compuserve.gif';
    case 'image/heic':
      return 'public.heic';
    case 'audio/mpeg':
      return 'public.mp3';
    case 'video/mp4':
      return 'public.mpeg-4';
    case 'video/quicktime':
      return 'com.apple.quicktime-movie';
    case 'application/zip':
      return 'public.zip-archive';
    case 'application/msword':
      return 'com.microsoft.word.doc';
    case 'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
      return 'org.openxmlformats.wordprocessingml.document';
    case 'application/vnd.ms-excel':
      return 'com.microsoft.excel.xls';
    case 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':
      return 'org.openxmlformats.spreadsheetml.sheet';
    case 'application/vnd.ms-powerpoint':
      return 'com.microsoft.powerpoint.ppt';
    case 'application/vnd.openxmlformats-officedocument.presentationml.presentation':
      return 'org.openxmlformats.presentationml.presentation';
    default:
      return null;
  }
}

String? _utiForExtension(String ext) {
  final mime = _mimeForExtension(ext);
  if (mime != null) return _utiForMime(mime);
  return null;
}

/// Re-export so callers can import either this file or [reveal_file.dart].
Future<bool> revealLocalFileInFolder(String path) => revealFileInFolder(path);
