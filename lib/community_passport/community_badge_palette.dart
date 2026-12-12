import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;

/// Decode and sample artwork outside the UI isolate. Only the first frame is
/// needed; decoding every frame of a GIF wastes memory for a static palette.
Future<List<String>?> extractCommunityBadgePalette(Uint8List bytes) =>
    compute(_extractPalette, bytes);

List<String>? _extractPalette(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  image.Image? decoded;
  try {
    decoded = image.decodeImage(bytes, frame: 0);
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;
  final buckets = <int, List<int>>{};
  final stepX = math.max(1, decoded.width ~/ 32);
  final stepY = math.max(1, decoded.height ~/ 32);
  for (var y = 0; y < decoded.height; y += stepY) {
    for (var x = 0; x < decoded.width; x += stepX) {
      final pixel = decoded.getPixel(x, y);
      final r = pixel.r.toInt();
      final g = pixel.g.toInt();
      final b = pixel.b.toInt();
      final maximum = math.max(r, math.max(g, b));
      final minimum = math.min(r, math.min(g, b));
      if (maximum - minimum < 24 || maximum < 34 || minimum > 235) continue;
      final key = (r ~/ 48) << 8 | (g ~/ 48) << 4 | (b ~/ 48);
      final bucket = buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
      bucket[0] += r;
      bucket[1] += g;
      bucket[2] += b;
      bucket[3]++;
    }
  }
  final ranked = buckets.values.toList()..sort((a, b) => b[3].compareTo(a[3]));
  if (ranked.length < 3) return null;
  return ranked
      .take(3)
      .map((bucket) {
        final count = math.max(1, bucket[3]);
        final rgb =
            (bucket[0] ~/ count) << 16 |
            (bucket[1] ~/ count) << 8 |
            (bucket[2] ~/ count);
        return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
      })
      .toList(growable: false);
}
