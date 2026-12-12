import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'desktop_save_copy.dart';
import 'download_file_name.dart';
import 'download_storage.dart';
import 'open_local_file.dart';

const _exportChannel = MethodChannel('navo/export_local_file');

enum ExportLocalFileStatus { exported, cancelled, missing, failed }

class ExportLocalFileResult {
  const ExportLocalFileResult(
    this.status, {
    this.location,
    this.fileName,
    this.message,
  });

  final ExportLocalFileStatus status;
  final String? location;
  final String? fileName;
  final String? message;
}

/// Exports an already-downloaded sandbox file to a user-visible destination.
Future<ExportLocalFileResult> exportLocalFile(
  BuildContext context, {
  required String path,
  required String fileName,
  String? mimeType,
  bool chooseLocation = false,
}) async {
  if (kIsWeb) return const ExportLocalFileResult(ExportLocalFileStatus.failed);
  final source = File(path);
  if (!await source.exists()) {
    return const ExportLocalFileResult(ExportLocalFileStatus.missing);
  }
  if (!context.mounted) {
    return const ExportLocalFileResult(ExportLocalFileStatus.cancelled);
  }
  if (!await hasDownloadStorageCapacity(await source.length(), path: path)) {
    return const ExportLocalFileResult(
      ExportLocalFileStatus.failed,
      message: 'not_enough_space',
    );
  }
  final withExtension = ensureFileNameExtension(fileName, mimeType) ?? fileName;
  final safeName = sanitizeExportFileName(withExtension);

  if (Platform.isAndroid) {
    try {
      final raw = await _exportChannel.invokeMethod<dynamic>('save', {
        'path': path,
        'fileName': safeName,
        'mimeType': mimeType ?? 'application/octet-stream',
        'chooseLocation': chooseLocation,
      });
      return decodeExportLocalFileResult(raw);
    } on PlatformException catch (error) {
      return ExportLocalFileResult(
        ExportLocalFileStatus.failed,
        message: error.message,
      );
    }
  }

  if (Platform.isIOS) {
    try {
      final raw = await _exportChannel.invokeMethod<dynamic>('save', {
        'path': path,
        'fileName': safeName,
        'mimeType': mimeType ?? 'application/octet-stream',
      });
      return decodeExportLocalFileResult(raw);
    } catch (error) {
      return ExportLocalFileResult(
        ExportLocalFileStatus.failed,
        message: error.toString(),
      );
    }
  }

  if (chooseLocation) return _saveWithPicker(source, safeName);
  try {
    final destination = await saveToDesktopDownloads(source, safeName);
    return ExportLocalFileResult(
      ExportLocalFileStatus.exported,
      location: destination,
      fileName: Uri.file(destination).pathSegments.last,
    );
  } catch (error) {
    return ExportLocalFileResult(
      ExportLocalFileStatus.failed,
      message: error.toString(),
    );
  }
}

Future<ExportLocalFileResult> _saveWithPicker(
  File source,
  String safeName, {
  String? failureMessage,
}) async {
  try {
    final initialDirectory = Platform.isWindows
        ? (await getDownloadsDirectory())?.path
        : null;
    final destination = await FilePicker.platform.saveFile(
      dialogTitle: 'Save File',
      fileName: safeName,
      initialDirectory: initialDirectory,
    );
    if (destination == null || destination.isEmpty) {
      return const ExportLocalFileResult(ExportLocalFileStatus.cancelled);
    }
    await copyToSelectedDesktopFile(source, destination);
    return ExportLocalFileResult(
      ExportLocalFileStatus.exported,
      location: destination,
      fileName: Uri.file(destination).pathSegments.last,
    );
  } catch (error) {
    return ExportLocalFileResult(
      ExportLocalFileStatus.failed,
      message: failureMessage ?? error.toString(),
    );
  }
}

/// Accept the previous native string response during engine/plugin upgrades.
ExportLocalFileResult decodeExportLocalFileResult(dynamic raw) {
  final location = raw is String
      ? raw
      : raw is Map
      ? raw['location'] as String?
      : null;
  final name = raw is Map ? raw['fileName'] as String? : null;
  return ExportLocalFileResult(
    location == null || location.isEmpty
        ? ExportLocalFileStatus.cancelled
        : ExportLocalFileStatus.exported,
    location: location,
    fileName: name,
  );
}
