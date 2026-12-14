import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../media/local_upload_preview.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'local_video_metadata.dart';

/// A static local cover does not wait for upload, download or a decoder lease.
class LocalVideoPoster extends StatefulWidget {
  const LocalVideoPoster({
    super.key,
    required this.video,
    required this.fallback,
    this.outgoing = false,
  });
  final TdFileRef video;
  final Widget fallback;
  final bool outgoing;
  @override
  State<LocalVideoPoster> createState() => _LocalVideoPosterState();
}

class _LocalVideoPosterState extends State<LocalVideoPoster> {
  Uint8List? bytes;
  int generation = 0;
  int ownerSlot = TdClient.shared.activeSlot;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalVideoPoster old) {
    super.didUpdateWidget(old);
    if (old.video.id != widget.video.id ||
        old.video.localPath != widget.video.localPath ||
        old.video.localIsUploadSource != widget.video.localIsUploadSource ||
        old.video.localIsCompleted != widget.video.localIsCompleted ||
        old.outgoing != widget.outgoing ||
        ownerSlot != TdClient.shared.activeSlot) {
      ownerSlot = TdClient.shared.activeSlot;
      bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final owner = ++generation;
    final ref = widget.video;
    final slot = TdClient.shared.activeSlot;
    try {
      final path = await verifiedLocalUploadPreview(
        ref,
        outgoing: widget.outgoing,
      );
      if (path == null || !mounted || owner != generation) return;
      final result = await LocalVideoMetadata.shared.load(
        path,
        thumbnail: true,
        isCurrent: () =>
            mounted &&
            owner == generation &&
            TdClient.shared.activeSlot == slot,
      );
      if (mounted &&
          owner == generation &&
          TdClient.shared.activeSlot == slot) {
        setState(() => bytes = result?.thumbnail);
      }
    } catch (_) {
      /* Preserve the native thumbnail if the local source is gone. */
    }
  }

  @override
  Widget build(BuildContext context) =>
      bytes == null || ownerSlot != TdClient.shared.activeSlot
      ? widget.fallback
      : Image.memory(
          bytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, error, stack) => widget.fallback,
        );
}
