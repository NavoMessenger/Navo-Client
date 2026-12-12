import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';

/// Paints shared raw pixels with their container's display transform while
/// retaining the legacy intrinsic extent and ordinary-frame fast path.
class SharedAnimationFrameImage extends StatelessWidget {
  const SharedAnimationFrameImage({
    super.key,
    required this.image,
    required this.physicalSizeBucket,
    this.fit = BoxFit.contain,
    this.rotationDegrees = 0,
    this.pixelAspectRatio = 1,
  }) : assert(physicalSizeBucket > 0);

  final ui.Image image;
  final int physicalSizeBucket;
  final BoxFit fit;
  final int rotationDegrees;
  final double pixelAspectRatio;

  @override
  Widget build(BuildContext context) {
    final rotation = ((rotationDegrees % 360) + 360) % 360;
    final turns = rotation % 90 == 0 ? rotation ~/ 90 : 0;
    final par =
        pixelAspectRatio.isFinite &&
            pixelAspectRatio > 0 &&
            pixelAspectRatio <= 100
        ? pixelAspectRatio
        : 1.0;
    // Keep the ordinary square-pixel path unchanged. Correct only raw frame
    // painting; native video textures and encoded posters already orient.
    if (turns != 0 || par != 1) {
      final width = image.width * par;
      final height = image.height.toDouble();
      final scale = math.max(width, height) / physicalSizeBucket;
      return _LiveFrameBoundary(
        child: FittedBox(
          fit: fit,
          clipBehavior: Clip.hardEdge,
          child: RotatedBox(
            quarterTurns: turns,
            child: SizedBox(
              width: width / scale,
              height: height / scale,
              child: RawImage(
                image: image,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.low,
              ),
            ),
          ),
        ),
      );
    }
    return _LiveFrameBoundary(
      child: RawImage(
        image: image,
        scale:
            (image.width > image.height ? image.width : image.height) /
            physicalSizeBucket,
        fit: fit,
        filterQuality: FilterQuality.low,
      ),
    );
  }
}

/// Raw decoded pixels are already a GPU image. Keep animated paints isolated
/// from surrounding text without raster-caching another copy of every frame.
class _LiveFrameBoundary extends SingleChildRenderObjectWidget {
  const _LiveFrameBoundary({required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLiveFrameBoundary();
}

class _RenderLiveFrameBoundary extends RenderProxyBox {
  @override
  bool get isRepaintBoundary => true;
  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    context.setWillChangeHint();
  }
}
