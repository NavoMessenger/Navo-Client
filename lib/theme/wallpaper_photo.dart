import 'dart:io';

import 'package:flutter/material.dart';

import 'wallpaper_render_policy.dart';

/// Photo backdrops are decoded for the displayed area, never at camera size.
/// The square fit bound preserves aspect ratio without upscaling. Bucketing
/// avoids another decoded image for every pixel of desktop window resizing.
class WallpaperPhoto extends StatelessWidget {
  const WallpaperPhoto({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.repeat = ImageRepeat.noRepeat,
    this.alignment = Alignment.center,
    this.frameBuilder,
    this.errorBuilder,
  });

  final String path;
  final BoxFit fit;
  final ImageRepeat repeat;
  final AlignmentGeometry alignment;
  final ImageFrameBuilder? frameBuilder;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    // Retained tab navigators otherwise keep live decoded backdrops outside
    // ImageCache's LRU byte budget. Keep page state, release the image stream.
    if (!TickerMode.valuesOf(context).enabled) return const SizedBox.expand();
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = MediaQuery.sizeOf(context);
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : viewport.width;
        final height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : viewport.height;
        final edge = WallpaperRenderPolicy.decodeEdge(
          width,
          height,
          MediaQuery.devicePixelRatioOf(context),
        );
        return Image(
          key: ValueKey(path),
          image: ResizeImage(
            FileImage(File(path)),
            width: edge,
            height: edge,
            policy: ResizeImagePolicy.fit,
          ),
          fit: fit,
          repeat: repeat,
          alignment: alignment,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          frameBuilder: frameBuilder,
          errorBuilder: errorBuilder,
        );
      },
    );
  }
}
