import 'dart:math' as math;

/// Shared wallpaper budgets for Android, iOS, macOS and Windows. Keep decoded
/// gradient surfaces small; display size belongs to the compositor transform.
abstract final class WallpaperRenderPolicy {
  static const gradientWidth = 60;
  static const gradientHeight = 80;
  static const gradientFrameEntries = 16;
  static const gradientFrameBytes = 2 << 20;
  static const geometryMapPixels = 65536;
  static const patternMaxEdge = 2560;
  static const decodeSizeStep = 64;
  static const motionCycleMs = 16000;
  static const motionCycle = Duration(milliseconds: motionCycleMs);
  static const frameInterval = Duration(milliseconds: 33);

  static int decodeEdge(
    double width,
    double height,
    double dpr, {
    bool preview = false,
  }) {
    if (preview) return 256;
    final ratio = dpr.isFinite && dpr > 0 ? dpr : 1.0;
    final physical = math.max(width, height) * ratio;
    if (!physical.isFinite) return patternMaxEdge;
    return ((physical / decodeSizeStep).ceil() * decodeSizeStep).clamp(
      decodeSizeStep,
      patternMaxEdge,
    );
  }
}
