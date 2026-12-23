import 'dart:io';

import '../tdlib/td_models.dart';

/// An outgoing upload can be played from its original input file before TDLib
/// considers its own file downloaded. Validate that path each time because a
/// temporary send file may be removed after the upload succeeds.
Future<String?> resolveInlineAnimationFile(
  TdFileRef file, {
  required bool allowUploadingLocalPath,
  bool allowChannelUploadSource = false,
  required Future<String?> Function(int fileId) downloadPath,
  Future<String?> Function(int fileId)? completedPath,
  bool preferCompletedPath = false,
}) async {
  if (preferCompletedPath && file.id > 0 && completedPath != null) {
    final completed = await completedPath(file.id);
    if (completed != null) return completed;
  }
  final localPath = file.localPath;
  if (localPath != null && localPath.isNotEmpty) {
    final candidate = File(localPath);
    if (file.localIsCompleted ||
        file.localIsUploadSource ||
        allowUploadingLocalPath) {
      try {
        final stat = await candidate.stat();
        if (stat.type == FileSystemEntityType.file && stat.size > 0) {
          return localPath;
        }
      } on FileSystemException {
        // A temporary or stale completed path can disappear during lookup.
      }
    } else if (allowChannelUploadSource &&
        file.remoteIsUploadCompleted &&
        !file.localIsDownloadingActive &&
        file.localDownloadedSize == 0 &&
        file.localDownloadedPrefixSize == 0 &&
        file.size > 0) {
      // TDLib can retain the sender's original file after the channel post
      // becomes history, with no outgoing/upload state on the message. A
      // partial TDLib download can have the same path field, so require an
      // intact file of at least the advertised size before using it.
      try {
        if (await candidate.length() >= file.size) return localPath;
      } on FileSystemException {
        // The source was removed; use TDLib's cloud copy below.
      }
    }
  }
  if (file.id <= 0) return null;
  return downloadPath(file.id);
}

/// Carry the upload source into the confirmed message while it is still in
/// memory. TDLib may replace the file id and omit local.path in sendSucceeded.
/// Playback validates the path and falls back to the confirmed TDLib file id.
TdFileRef retainOutgoingVideoLocalPath(
  TdFileRef previous,
  TdFileRef current, {
  bool previousWasSending = false,
}) {
  final previousPath = previous.localPath;
  final currentPath = current.localPath;
  if (previousPath == null ||
      previousPath.isEmpty ||
      (currentPath != null &&
          currentPath.isNotEmpty &&
          currentPath != previousPath)) {
    return current;
  }
  return TdFileRef(
    id: current.id,
    miniThumb: current.miniThumb,
    thumbnail: current.thumbnail,
    animation: current.animation,
    localPath: currentPath?.isNotEmpty == true ? currentPath : previousPath,
    localIsCompleted: current.localIsCompleted || previous.localIsCompleted,
    localIsUploadSource:
        current.localIsUploadSource ||
        previous.localIsUploadSource ||
        previousWasSending,
    localIsDownloadingActive: current.localIsDownloadingActive,
    localDownloadedSize: current.localDownloadedSize,
    localDownloadedPrefixSize: current.localDownloadedPrefixSize,
    remoteIsUploadCompleted: current.remoteIsUploadCompleted,
    size: current.size,
    emojiStickerId: current.emojiStickerId,
  );
}
