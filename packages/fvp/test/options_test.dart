import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/src/options.dart';

void main() {
  test('per-source texture budget can only tighten the global limit', () {
    final headers = fvpTextureSizeOptions(maxWidth: 640, maxHeight: 480);
    expect(
      fvpTextureLimit(headers, fvpTextureMaxWidthHeader, 3840),
      640,
    );
    expect(
      fvpTextureLimit(headers, fvpTextureMaxHeightHeader, 360),
      360,
    );
  });

  test('fitted render targets never upscale and preserve the source ratio', () {
    expect(
      fvpFitTextureSize(
          width: 160, height: 90, maxWidth: 1920, maxHeight: 1920),
      (width: 160, height: 90),
    );
    expect(
      fvpFitTextureSize(
          width: 3840, height: 2160, maxWidth: 1920, maxHeight: 1920),
      (width: 1920, height: 1080),
    );
    expect(
      fvpFitTextureSize(
          width: 2160, height: 3840, maxWidth: 1920, maxHeight: 1080),
      (width: 608, height: 1080),
    );
    expect(
      fvpFitTextureSize(width: 3840, height: 2160, maxHeight: 720),
      (width: 1280, height: 720),
    );
  });

  test('reserved options are identified case-insensitively', () {
    expect(isFvpInternalHeader(fvpTextureMaxWidthHeader.toUpperCase()), isTrue);
    expect(isFvpInternalHeader('authorization'), isFalse);
  });
}
