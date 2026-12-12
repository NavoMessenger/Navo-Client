import 'dart:math' as math;

/// Reserved [DataSource.httpHeaders] entries consumed by FVP itself.
///
/// They are deliberately removed before normal HTTP headers are forwarded to
/// MDK. This keeps the public video_player data-source API source-compatible
/// while allowing a single preview controller to request a small texture.
const String fvpTextureMaxWidthHeader = 'x-fvp-option-texture-max-width';
const String fvpTextureMaxHeightHeader = 'x-fvp-option-texture-max-height';

Map<String, String> fvpTextureSizeOptions({
  required int maxWidth,
  required int maxHeight,
}) {
  if (maxWidth <= 0 || maxHeight <= 0) return const <String, String>{};
  return <String, String>{
    fvpTextureMaxWidthHeader: '$maxWidth',
    fvpTextureMaxHeightHeader: '$maxHeight',
  };
}

bool isFvpInternalHeader(String name) {
  final normalized = name.toLowerCase();
  return normalized == fvpTextureMaxWidthHeader ||
      normalized == fvpTextureMaxHeightHeader;
}

int? fvpTextureLimit(
  Map<String, String> headers,
  String name,
  int? globalLimit,
) {
  String? raw;
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name) {
      raw = entry.value;
      break;
    }
  }
  final requested = int.tryParse(raw ?? '');
  if (requested == null || requested <= 0) return globalLimit;
  if (globalLimit == null || globalLimit <= 0) return requested;
  return requested < globalLimit ? requested : globalLimit;
}

/// Fits a source into a render-target budget without allocating upscaled
/// pixels. Flutter scales the texture for presentation independently.
({int width, int height}) fvpFitTextureSize({
  required int width,
  required int height,
  int? maxWidth,
  int? maxHeight,
}) {
  final widthScale = maxWidth == null ? 1.0 : maxWidth / width;
  final heightScale = maxHeight == null ? 1.0 : maxHeight / height;
  final scale = math.min(1.0, math.min(widthScale, heightScale));
  if (scale == 1) return (width: width, height: height);
  return (
    width: (width * scale).round().clamp(1, maxWidth ?? width),
    height: (height * scale).round().clamp(1, maxHeight ?? height),
  );
}
