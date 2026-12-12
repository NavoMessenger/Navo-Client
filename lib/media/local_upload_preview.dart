import 'dart:io';
import '../tdlib/td_models.dart';

/// A path on an incomplete received download is not the sender's input file.
bool hasLocalUploadPreview(TdFileRef file, {bool outgoing = false}) =>
    (file.localPath?.isNotEmpty ?? false) &&
    !file.localIsDownloadingActive &&
    file.localDownloadedSize == 0 &&
    file.localDownloadedPrefixSize == 0 &&
    (file.localIsUploadSource || outgoing || file.remoteIsUploadCompleted);

Future<String?> verifiedLocalUploadPreview(
  TdFileRef file, {
  bool outgoing = false,
}) async {
  if (!hasLocalUploadPreview(file, outgoing: outgoing)) return null;
  try {
    final stat = await File(file.localPath!).stat();
    if (stat.type == FileSystemEntityType.file &&
        stat.size > 0 &&
        (file.size <= 0
            ? outgoing || file.localIsUploadSource
            : stat.size >= file.size))
      return file.localPath;
  } on FileSystemException {
    /* A cleaned-up source uses the TDLib copy. */
  }
  return null;
}
