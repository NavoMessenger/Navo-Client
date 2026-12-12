import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Decode enough source pixels for the actual crop, without distorting aspect
/// ratio or enlarging small originals. A wide cover image needs more pixels
/// than an image fitted *inside* the same box.
ui.TargetImageSize displayImageTargetSize(
  int sourceWidth,
  int sourceHeight,
  int? width,
  int? height,
  BoxFit fit,
) {
  if (fit == BoxFit.none || (width == null && height == null)) {
    return ui.TargetImageSize(width: sourceWidth, height: sourceHeight);
  }
  final widthIsLarger =
      width != null &&
      height != null &&
      width * sourceHeight >= height * sourceWidth;
  final useWidth =
      width != null &&
      (height == null ||
          switch (fit) {
            BoxFit.cover || BoxFit.fill => widthIsLarger,
            BoxFit.fitWidth => true,
            BoxFit.fitHeight => false,
            _ => !widthIsLarger,
          });
  final numerator = useWidth ? width : height!;
  final denominator = useWidth ? sourceWidth : sourceHeight;
  int scaled(int value) => numerator >= denominator
      ? value
      : ((value * numerator + denominator - 1) ~/ denominator).clamp(1, value);
  return ui.TargetImageSize(
    width: scaled(sourceWidth),
    height: scaled(sourceHeight),
  );
}

@immutable
class DisplayImageKey {
  const DisplayImageKey(this.source, this.width, this.height, this.fit);
  final Object source;
  final int? width, height;
  final BoxFit fit;
  @override
  bool operator ==(Object other) =>
      other is DisplayImageKey &&
      source == other.source &&
      width == other.width &&
      height == other.height &&
      fit == other.fit;
  @override
  int get hashCode => Object.hash(source, width, height, fit);
}

/// Delegates file/asset identity, decoding, animation and errors to Flutter.
/// Only the decoder's target-size callback and cache identity are specialized.
class DisplayImageProvider extends ImageProvider<DisplayImageKey> {
  const DisplayImageProvider(
    this.source, {
    this.width,
    this.height,
    required this.fit,
  });
  final ImageProvider<Object> source;
  final int? width, height;
  final BoxFit fit;

  @override
  Future<DisplayImageKey> obtainKey(ImageConfiguration configuration) => source
      .obtainKey(configuration)
      .then((key) => DisplayImageKey(key, width, height, fit));

  @override
  ImageStreamCompleter loadImage(
    DisplayImageKey key,
    ImageDecoderCallback decode,
  ) {
    final completer = source.loadImage(key.source, (buffer, {getTargetSize}) {
      assert(getTargetSize == null, 'Use an unresized source provider');
      return decode(
        buffer,
        getTargetSize: (w, h) =>
            displayImageTargetSize(w, h, key.width, key.height, key.fit),
      );
    });
    completer.addEphemeralErrorListener((error, stack) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
    });
    return completer;
  }
}

/// For bounded UI previews only; original files and zoom/editor paths retain
/// their own full-resolution providers. Decode targets follow the real DPR.
class DisplayImage extends StatelessWidget {
  DisplayImage.file(
    File file, {
    super.key,
    required this.width,
    required this.height,
    this.fit = BoxFit.cover,
    this.filterQuality = FilterQuality.medium,
    this.errorBuilder,
  }) : source = FileImage(file),
       frameBuilder = null;

  DisplayImage.asset(
    String asset, {
    super.key,
    required this.width,
    required this.height,
    this.fit = BoxFit.cover,
    this.filterQuality = FilterQuality.medium,
    this.errorBuilder,
  }) : source = AssetImage(asset),
       frameBuilder = null;

  /// Omit a dimension to use the parent's available size on that axis.
  DisplayImage.network(
    String url, {
    super.key,
    this.width = double.infinity,
    this.height = double.infinity,
    this.fit = BoxFit.cover,
    this.filterQuality = FilterQuality.medium,
    this.frameBuilder,
    this.errorBuilder,
  }) : source = NetworkImage(url);

  final ImageProvider<Object> source;
  final double width, height;
  final BoxFit fit;
  final FilterQuality filterQuality;
  final ImageFrameBuilder? frameBuilder;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    if (width.isFinite && height.isFinite) {
      return _image(context, width, height);
    }
    return LayoutBuilder(
      builder: (context, constraints) => _image(
        context,
        width.isFinite ? width : constraints.maxWidth,
        height.isFinite ? height : constraints.maxHeight,
      ),
    );
  }

  Widget _image(BuildContext context, double paintWidth, double paintHeight) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    int? decodePixels(double extent, {required bool fromLayout}) {
      if (!extent.isFinite) return null;
      final pixels = math.max(1, (extent * dpr).ceil());
      // Keep the same decoded image while a desktop window is resized within
      // a small range. Round up to cover every physical pixel in that range.
      const bucket = 64;
      return fromLayout ? ((pixels + bucket - 1) ~/ bucket) * bucket : pixels;
    }

    final followsLayout = !width.isFinite || !height.isFinite;
    return Image(
      key: followsLayout ? ValueKey(source) : null,
      image: DisplayImageProvider(
        source,
        width: decodePixels(paintWidth, fromLayout: !width.isFinite),
        height: decodePixels(paintHeight, fromLayout: !height.isFinite),
        fit: fit,
      ),
      width: paintWidth.isFinite ? paintWidth : null,
      height: paintHeight.isFinite ? paintHeight : null,
      fit: fit,
      gaplessPlayback: followsLayout,
      filterQuality: filterQuality,
      frameBuilder: frameBuilder,
      errorBuilder: errorBuilder,
    );
  }
}
