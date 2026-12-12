import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Android currently requires a texture-free poster until the existing
/// Surface_getSurface failure is independently closed on physical devices.
bool get supportsLocalVideoTexturePreview =>
    !kIsWeb && defaultTargetPlatform != TargetPlatform.android;

/// Round up so resizing does not request another decode for each window pixel.
int mediaPreviewDecodeHeight(
  double logicalHeight,
  double devicePixelRatio, {
  double maxZoom = 1,
}) {
  const bucket = 256;
  return math.max(
    bucket,
    (logicalHeight * devicePixelRatio * maxZoom / bucket).ceil() * bucket,
  );
}
