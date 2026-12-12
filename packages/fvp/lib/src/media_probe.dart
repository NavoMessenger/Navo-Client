import 'dart:typed_data';

/// Immutable container metadata returned without creating a Flutter texture.
class FvpMediaProbeResult {
  const FvpMediaProbeResult({
    required this.width,
    required this.height,
    required this.durationMilliseconds,
    this.pixelAspectRatio = 1,
    this.rotationDegrees = 0,
    this.previewRgba,
    this.previewWidth = 0,
    this.previewHeight = 0,
  });

  /// Optional packed BGRA readback from the native preview frame. The historic
  /// field name refers to a four-channel buffer, not its native channel order.
  final Uint8List? previewRgba;
  final int previewWidth, previewHeight;
  final int width;
  final int height;
  final int durationMilliseconds;
  final double pixelAspectRatio;
  final int rotationDegrees;
}
