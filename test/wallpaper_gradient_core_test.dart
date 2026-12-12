import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/td_background_preview.dart';

int hashPixels(List<int> pixels) {
  var hash = 2166136261;
  for (final byte in pixels) {
    hash = ((hash ^ byte) * 16777619) & 0xffffffff;
  }
  return hash;
}

void main() {
  test('gradient core matches the reference phase corpus', () {
    FreeformGradientCodec.clearForTesting();
    final before =
        FreeformGradientCodec.debugSnapshot['wallpaper_geometry_builds']!;
    final hashes = <int>[];
    for (var phase = 0; phase < 8; phase++) {
      for (final progress in [0.0, 0.5, 1.0]) {
        hashes.add(
          hashPixels(
            FreeformGradientCodec.renderPixelsForTesting(
              argb: [0xff1e3557, 0xff151a36, 0xff1c4352, 0xff2a4541],
              width: 60,
              height: 80,
              phase: phase,
              progress: progress,
            ),
          ),
        );
      }
    }
    expect(
      FreeformGradientCodec.debugSnapshot['wallpaper_geometry_builds'],
      before + 1,
    );
    expect(
      FreeformGradientCodec.debugSnapshot['wallpaper_geometry_bytes'],
      60 * 80 * 16,
    );
    expect(hashes, [
      3401688330,
      1995133603,
      3441445340,
      1923596964,
      3747865375,
      3401688330,
      87206513,
      1428065656,
      1923596964,
      1468278077,
      2941635241,
      87206513,
      2055807191,
      2751497797,
      1468278077,
      2704477171,
      966131109,
      2055807191,
      728150829,
      570706502,
      2704477171,
      3441445340,
      2176119118,
      728150829,
    ]);
  });
}
