import 'dart:io';

import '../tdlib/json_helpers.dart';

/// Only use already downloaded small files. A notification must not initiate a
/// download, decode a full resolution photo or expose self-destructing media.
Future<String?> cachedNotificationArtwork({
  required TdObject? chat,
  required TdObject? message,
  required bool preview,
}) async {
  if (!preview ||
      chat?.obj('type')?.type == 'chatTypeSecret' ||
      message?.obj('self_destruct_type') != null ||
      message?.boolean('is_content_secret') == true) {
    return null;
  }
  final content = message?.obj('content');
  final candidates = <TdObject?>[];
  if (content?.type == 'messagePhoto' &&
      content?.boolean('has_spoiler') != true) {
    final sizes = content?.obj('photo')?['sizes'];
    if (sizes is List) {
      for (final size in sizes.whereType<TdObject>()) {
        if ((size.integer('width') ?? 9999) <= 512 &&
            (size.integer('height') ?? 9999) <= 512) {
          candidates.add(size.obj('photo'));
        }
      }
    }
  } else if (content?.type == 'messageVideo' &&
      content?.boolean('has_spoiler') != true) {
    candidates.add(content?.obj('video')?.obj('thumbnail')?.obj('file'));
  }
  candidates.add(chat?.obj('photo')?.obj('small'));
  for (final file in candidates) {
    final local = file?.obj('local');
    final path = local?.str('path');
    if (path == null ||
        local?.boolean('is_downloading_completed') != true ||
        !RegExp(r'\.(?:jpe?g|png)$', caseSensitive: false).hasMatch(path)) {
      continue;
    }
    try {
      final size = await File(path).length();
      if (size > 0 && size <= 512 * 1024) return path;
    } on FileSystemException {
      // Cache eviction is normal.
    }
  }
  return null;
}

/// Apple can take ownership of an attachment. Keep TDLib's cached file intact.
Future<File?> copyNotificationAttachment(String? path) async {
  if (path == null) return null;
  Directory? directory;
  try {
    directory = await Directory.systemTemp.createTemp('navo-alert-');
    return await File(
      path,
    ).copy('${directory.path}/preview.${path.split('.').last}');
  } on FileSystemException {
    await removeNotificationAttachment(directory);
    return null;
  }
}

Future<void> removeNotificationAttachment(Directory? directory) async {
  if (directory == null) return;
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // The system may have removed the temporary file already.
  }
}
