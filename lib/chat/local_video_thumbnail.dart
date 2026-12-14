import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'local_video_metadata.dart';

class LocalVideoThumbnail extends StatefulWidget {
  const LocalVideoThumbnail({
    super.key,
    required this.path,
    required this.fallback,
    this.fit = BoxFit.cover,
  });
  final String path;
  final Widget fallback;
  final BoxFit fit;
  @override
  State<LocalVideoThumbnail> createState() => _LocalVideoThumbnailState();
}

class _LocalVideoThumbnailState extends State<LocalVideoThumbnail> {
  Uint8List? _bytes;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LocalVideoThumbnail old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final info = await LocalVideoMetadata.shared.load(
        widget.path,
        thumbnail: true,
        isCurrent: () => mounted && generation == _generation,
      );
      if (mounted && generation == _generation) {
        setState(() => _bytes = info?.thumbnail);
      }
    } catch (_) {
      /* Static fallback remains visible for inaccessible media. */
    }
  }

  @override
  Widget build(BuildContext context) => _bytes == null
      ? widget.fallback
      : Image.memory(
          _bytes!,
          fit: widget.fit,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => widget.fallback,
        );
}
