//
//  gallery_asset_thumbnail.dart
//
//  Cached thumbnail widget for [AssetEntity] grid cells.
//

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../theme/app_theme.dart';
import '../../components/first_frame_image.dart';

/// Loads and displays a square thumbnail for [asset].
class GalleryAssetThumbnail extends StatefulWidget {
  const GalleryAssetThumbnail({
    super.key,
    required this.asset,
    this.size = 200,
    this.fit = BoxFit.cover,
  });

  final AssetEntity asset;
  final int size;
  final BoxFit fit;

  @override
  State<GalleryAssetThumbnail> createState() => _GalleryAssetThumbnailState();
}

class _GalleryAssetThumbnailState extends State<GalleryAssetThumbnail> {
  Uint8List? _bytes;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant GalleryAssetThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id ||
        oldWidget.size != widget.size) {
      if (oldWidget.asset.id != widget.asset.id) _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    Uint8List? data;
    try {
      data = await widget.asset.thumbnailDataWithSize(
        ThumbnailSize.square(widget.size),
        quality: 80,
      );
    } catch (_) {
      return;
    }
    if (!mounted || token != _loadToken) return;
    setState(() => _bytes = data);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bytes = _bytes;
    if (bytes == null) {
      return ColoredBox(color: c.groupedBackground);
    }
    return FirstFrameImage(
      image: MemoryImage(bytes),
      mediaIdentity: widget.asset.id,
      fit: widget.fit,
      filterQuality: FilterQuality.low,
      placeholder: ColoredBox(color: c.groupedBackground),
    );
  }
}
