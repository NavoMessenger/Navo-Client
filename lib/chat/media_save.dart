//
//  media_save.dart
//
//  Save a TDLib-downloaded image to the device photo library (mobile) or via
//  a save dialog / Downloads folder (desktop).
//

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

import '../platform/desktop_save_copy.dart';
import '../platform/download_file_name.dart';
import '../platform/download_storage.dart';
import '../platform/open_local_file.dart'
    show ensureFileNameExtension, inferMimeType;
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';

export '../platform/download_file_name.dart' show sanitizeExportFileName;

@immutable
class GallerySavePolicy {
  const GallerySavePolicy({required this.toAlbum, this.album});

  final bool toAlbum;
  final String? album;
}

/// iOS deliberately uses PhotoKit's add-only capability. Creating or finding
/// a named album requires read/write access and is unnecessary for saving.
GallerySavePolicy gallerySavePolicy({
  required bool isIOS,
  required bool isAndroid,
}) {
  if (isIOS) return const GallerySavePolicy(toAlbum: false);
  if (isAndroid) {
    return const GallerySavePolicy(toAlbum: true, album: 'Navo');
  }
  return const GallerySavePolicy(toAlbum: false);
}

String gallerySaveErrorCode(GalExceptionType type) => switch (type) {
  GalExceptionType.accessDenied => 'permission_denied',
  GalExceptionType.notEnoughSpace => 'not_enough_space',
  GalExceptionType.notSupportedFormat => 'unsupported_format',
  GalExceptionType.unexpected => 'unexpected',
};

/// Saves a complete local media file. iOS requests add-only Photos access;
/// Android keeps the Navo album. Callers must verify TDLib completion first.
Future<String?> saveDownloadedMediaToGallery(
  String path, {
  required bool video,
  String? fileName,
  String? mimeType,
  void Function(String? location, String? fileName)? onSaved,
}) async {
  Directory? staging;
  try {
    final policy = gallerySavePolicy(
      isIOS: Platform.isIOS,
      isAndroid: Platform.isAndroid,
    );
    if (!await Gal.hasAccess(toAlbum: policy.toAlbum) &&
        !await Gal.requestAccess(toAlbum: policy.toAlbum)) {
      return 'permission_denied';
    }
    final source = File(path);
    final resolvedMime =
        mimeType ??
        inferMimeType(fileName: fileName, path: path) ??
        (video ? 'video/mp4' : 'image/jpeg');
    final extensionName =
        ensureFileNameExtension(
          fileName ??
              resolveDownloadName(
                kind: video ? 'video' : 'photo',
                mimeType: resolvedMime,
              ).fileName,
          resolvedMime,
        ) ??
        (video ? 'video.mp4' : 'image.jpg');
    staging = await Directory.systemTemp.createTemp('navo-gallery-');
    final staged = File(
      '${staging.path}${Platform.pathSeparator}'
      '${sanitizeExportFileName(extensionName)}',
    );
    if (!await hasDownloadStorageCapacity(
      await source.length(),
      path: staging.path,
    )) {
      return 'not_enough_space';
    }
    await source.copy(staged.path);
    var nativeSaved = false;
    try {
      final raw = await const MethodChannel('navo/export_local_file')
          .invokeMethod<dynamic>('saveGallery', {
            'path': staged.path,
            'fileName': sanitizeExportFileName(extensionName),
            'video': video,
            'mimeType': resolvedMime,
          });
      nativeSaved = true;
      if (raw is Map) {
        onSaved?.call(raw['location'] as String?, raw['fileName'] as String?);
      }
    } on PlatformException catch (error) {
      if (!Platform.isAndroid || error.code != 'gallery_legacy') rethrow;
    }
    if (!nativeSaved) {
      if (video) {
        await Gal.putVideo(staged.path, album: policy.album);
      } else {
        await Gal.putImage(staged.path, album: policy.album);
      }
      // Legacy Gal does not report the provider's actual chosen basename.
      onSaved?.call(null, null);
    }
    return null;
  } on GalException catch (error) {
    return gallerySaveErrorCode(error.type);
  } catch (error) {
    return error.toString();
  } finally {
    try {
      await staging?.delete(recursive: true);
    } on FileSystemException {
      // A successful PhotoKit/MediaStore write must stay successful.
    }
  }
}

/// Downloads [file] if needed, then exports it to the platform gallery or a
/// user-chosen path. Returns null on success, or an error message key/detail.
Future<String?> saveImageToDevice(
  TdFileRef file, {
  String? suggestedName,
  int? accountSlot,
  void Function(String path)? onSaved,
  void Function(String? location, String? fileName)? onGallerySaved,
}) async {
  final path = await TdFileCenter.shared.path(
    file.id,
    accountSlot: accountSlot,
  );
  if (path == null || path.isEmpty) {
    return 'download_failed';
  }
  final source = File(path);
  if (!await source.exists()) return 'download_failed';
  if (!await hasDownloadStorageCapacity(await source.length(), path: path)) {
    return 'not_enough_space';
  }

  final name = resolveDownloadName(
    originalFileName: suggestedName,
    kind: 'photo',
    mimeType: inferMimeType(fileName: suggestedName) ?? 'image/jpeg',
  ).fileName;

  if (Platform.isAndroid || Platform.isIOS) {
    return saveDownloadedMediaToGallery(
      path,
      video: false,
      fileName: name,
      mimeType: inferMimeType(fileName: name) ?? 'image/jpeg',
      onSaved: onGallerySaved,
    );
  }

  // Desktop: use the system Downloads folder; keep the save panel for Save As.
  try {
    final savedPath = await saveToDesktopDownloads(source, name);
    onSaved?.call(savedPath);
    return null;
  } catch (e) {
    return e.toString();
  }
}

/// Downloads [file] if needed, then exports a video to the platform gallery
/// (mobile) or a user-chosen path (desktop). Returns null on success, or an
/// error message key/detail.
Future<String?> saveVideoToDevice(
  TdFileRef file, {
  String? suggestedName,
  int? accountSlot,
  void Function(String path)? onSaved,
  void Function(String? location, String? fileName)? onGallerySaved,
}) async {
  final path = await TdFileCenter.shared.path(
    file.id,
    accountSlot: accountSlot,
  );
  if (path == null || path.isEmpty) {
    return 'download_failed';
  }
  final source = File(path);
  if (!await source.exists()) return 'download_failed';
  if (!await hasDownloadStorageCapacity(await source.length(), path: path)) {
    return 'not_enough_space';
  }

  final name = resolveDownloadName(
    originalFileName: suggestedName,
    kind: 'video',
    mimeType: inferMimeType(fileName: suggestedName) ?? 'video/mp4',
  ).fileName;

  if (Platform.isAndroid || Platform.isIOS) {
    return saveDownloadedMediaToGallery(
      path,
      video: true,
      fileName: name,
      onSaved: onGallerySaved,
    );
  }

  // Desktop: use the system Downloads folder; keep the save panel for Save As.
  try {
    final savedPath = await saveToDesktopDownloads(source, name);
    onSaved?.call(savedPath);
    return null;
  } catch (e) {
    return e.toString();
  }
}

bool get supportsNativeGallerySave =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);
