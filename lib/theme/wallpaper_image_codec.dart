//
//  wallpaper_image_codec.dart
//
//  Official photo wallpaper prep: downscale to fit a 450×450 box, then
//  stack-blur with radius 12 (official Android `Utilities.blurWallpaper`:
//  fit in 450×450, then `stackBlurBitmap(b, 12)`).
//

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

abstract final class WallpaperImageCodec {
  static const int blurBoxEdge = 450;
  static const int blurRadius = 12;

  static final Map<String, Future<String>> _inflight = {};

  /// Returns a path ready for [Image.file] / [BoxFit.cover].
  /// When [blur] is false, returns [sourcePath] unchanged.
  static Future<String> preparePhoto({
    required String sourcePath,
    required bool blur,
  }) async {
    if (!blur) return sourcePath;
    final src = File(sourcePath);
    if (!await src.exists()) return sourcePath;
    final stat = await src.stat();
    final key =
        '${src.absolute.path}|${stat.modified.millisecondsSinceEpoch}|$blurBoxEdge|$blurRadius';
    return _inflight.putIfAbsent(key, () async {
      try {
        final cacheDir = await _cacheDir();
        final out = File(
          '${cacheDir.path}/blur_${(key.hashCode & 0xffffffff).toRadixString(16)}.jpg',
        );
        if (await out.exists()) return out.path;
        final bytes = await src.readAsBytes();
        final prepared = await compute(_prepareBlurIsolate, bytes);
        if (prepared == null || prepared.isEmpty) return sourcePath;
        await out.writeAsBytes(prepared, flush: true);
        return out.path;
      } catch (_) {
        return sourcePath;
      } finally {
        _inflight.remove(key);
      }
    });
  }

  static Future<Directory> _cacheDir() async {
    final root = await getTemporaryDirectory();
    final dir = Directory('${root.path}/wallpaper_blur');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Exposes the official StackBlur port for unit tests.
  @visibleForTesting
  static img.Image stackBlurForTesting(img.Image src, int radius) =>
      _boxBlur(src, radius);
}

/// Isolate: decode → fit in 450×450 → box blur r=12 → JPEG.
Uint8List? _prepareBlurIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = decoded;
  final longest = math.max(image.width, image.height);
  if (longest > WallpaperImageCodec.blurBoxEdge) {
    final scale = WallpaperImageCodec.blurBoxEdge / longest;
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  image = _boxBlur(image, WallpaperImageCodec.blurRadius);
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

/// Official StackBlur (image.cpp `stackBlurBitmap`) — sliding-window blur,
/// O(w·h) regardless of radius. Radius 12 matches official wallpaper blur.
img.Image _boxBlur(img.Image src, int radius) {
  if (radius < 1) return src;
  if ((src.palette?.format ?? src.format) != img.Format.uint8) {
    src = src.convert(format: img.Format.uint8);
  }
  final w = src.width;
  final h = src.height;
  final wm = w - 1;
  final hm = h - 1;
  final wh = w * h;
  final div = radius + radius + 1;
  final r1 = radius + 1;
  final divsum = ((div + 1) >> 1) * ((div + 1) >> 1);

  final r = Uint8List(wh);
  final g = Uint8List(wh);
  final b = Uint8List(wh);
  final a = Uint8List(wh);

  final dv = Uint8List(256 * divsum);
  for (var i = 0; i < dv.length; i++) {
    dv[i] = i ~/ divsum;
  }

  final stack = Uint8List(div * 4);
  final vmin = List<int>.filled(w > h ? w : h, 0);

  // The working channels and input pixels share the JPEG's 8-bit domain.
  final pixels = Uint8List(wh * 4);
  var pi = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      pixels[pi++] = p.r.toInt();
      pixels[pi++] = p.g.toInt();
      pixels[pi++] = p.b.toInt();
      pixels[pi++] = p.a.toInt();
    }
  }

  // Horizontal pass.
  var yi = 0;
  for (var y = 0; y < h; y++) {
    var ainsum = 0, aoutsum = 0, asum = 0;
    var rinsum = 0, ginsum = 0, binsum = 0;
    var routsum = 0, goutsum = 0, boutsum = 0;
    var rsum = 0, gsum = 0, bsum = 0;

    for (var i = -radius; i <= radius; i++) {
      final si = (i + radius) * 4;
      final xx = i < 0 ? 0 : (i > wm ? wm : i);
      final offset = (y * w + xx) * 4;
      stack[si] = pixels[offset];
      stack[si + 1] = pixels[offset + 1];
      stack[si + 2] = pixels[offset + 2];
      stack[si + 3] = pixels[offset + 3];

      final rbs = r1 - (i < 0 ? -i : i);
      rsum += stack[si] * rbs;
      gsum += stack[si + 1] * rbs;
      bsum += stack[si + 2] * rbs;
      asum += stack[si + 3] * rbs;
      if (i > 0) {
        rinsum += stack[si];
        ginsum += stack[si + 1];
        binsum += stack[si + 2];
        ainsum += stack[si + 3];
      } else {
        routsum += stack[si];
        goutsum += stack[si + 1];
        boutsum += stack[si + 2];
        aoutsum += stack[si + 3];
      }
    }
    var stackpointer = radius;

    for (var x = 0; x < w; x++) {
      r[yi] = dv[rsum];
      g[yi] = dv[gsum];
      b[yi] = dv[bsum];
      a[yi] = dv[asum];

      rsum -= routsum;
      gsum -= goutsum;
      bsum -= boutsum;
      asum -= aoutsum;

      final stackstart = stackpointer - radius + div;
      var si = (stackstart % div) * 4;
      routsum -= stack[si];
      goutsum -= stack[si + 1];
      boutsum -= stack[si + 2];
      aoutsum -= stack[si + 3];

      if (y == 0) {
        vmin[x] = x + radius + 1 < wm ? x + radius + 1 : wm;
      }

      final xx = vmin[x];
      final offset = (y * w + xx) * 4;
      stack[si] = pixels[offset];
      stack[si + 1] = pixels[offset + 1];
      stack[si + 2] = pixels[offset + 2];
      stack[si + 3] = pixels[offset + 3];
      rinsum += stack[si];
      ginsum += stack[si + 1];
      binsum += stack[si + 2];
      ainsum += stack[si + 3];

      rsum += rinsum;
      gsum += ginsum;
      bsum += binsum;
      asum += ainsum;

      stackpointer = (stackpointer + 1) % div;
      si = stackpointer * 4;
      routsum += stack[si];
      goutsum += stack[si + 1];
      boutsum += stack[si + 2];
      aoutsum += stack[si + 3];

      rinsum -= stack[si];
      ginsum -= stack[si + 1];
      binsum -= stack[si + 2];
      ainsum -= stack[si + 3];

      yi++;
    }
  }

  // Vertical pass.
  for (var x = 0; x < w; x++) {
    var ainsum = 0, aoutsum = 0, asum = 0;
    var rinsum = 0, ginsum = 0, binsum = 0;
    var routsum = 0, goutsum = 0, boutsum = 0;
    var rsum = 0, gsum = 0, bsum = 0;
    var yp = -radius * w;
    for (var i = -radius; i <= radius; i++) {
      final yIndex = (yp < 0 ? 0 : yp) + x;
      final si = (i + radius) * 4;
      stack[si] = r[yIndex];
      stack[si + 1] = g[yIndex];
      stack[si + 2] = b[yIndex];
      stack[si + 3] = a[yIndex];

      final rbs = r1 - (i < 0 ? -i : i);
      rsum += r[yIndex] * rbs;
      gsum += g[yIndex] * rbs;
      bsum += b[yIndex] * rbs;
      asum += a[yIndex] * rbs;

      if (i > 0) {
        rinsum += stack[si];
        ginsum += stack[si + 1];
        binsum += stack[si + 2];
        ainsum += stack[si + 3];
      } else {
        routsum += stack[si];
        goutsum += stack[si + 1];
        boutsum += stack[si + 2];
        aoutsum += stack[si + 3];
      }

      if (i < hm) {
        yp += w;
      }
    }
    var stackpointer = radius;

    for (var y = 0; y < h; y++) {
      final offset = (y * w + x) * 4;
      pixels[offset] = dv[rsum];
      pixels[offset + 1] = dv[gsum];
      pixels[offset + 2] = dv[bsum];
      pixels[offset + 3] = dv[asum];

      rsum -= routsum;
      gsum -= goutsum;
      bsum -= boutsum;
      asum -= aoutsum;

      final stackstart = stackpointer - radius + div;
      var si = (stackstart % div) * 4;
      routsum -= stack[si];
      goutsum -= stack[si + 1];
      boutsum -= stack[si + 2];
      aoutsum -= stack[si + 3];

      if (x == 0) {
        vmin[y] = (y + r1 < hm ? y + r1 : hm) * w;
      }
      final p = x + vmin[y];
      stack[si] = r[p];
      stack[si + 1] = g[p];
      stack[si + 2] = b[p];
      stack[si + 3] = a[p];

      rinsum += stack[si];
      ginsum += stack[si + 1];
      binsum += stack[si + 2];
      ainsum += stack[si + 3];

      rsum += rinsum;
      gsum += ginsum;
      bsum += binsum;
      asum += ainsum;

      stackpointer = (stackpointer + 1) % div;
      si = stackpointer * 4;
      routsum += stack[si];
      goutsum += stack[si + 1];
      boutsum += stack[si + 2];
      aoutsum += stack[si + 3];

      rinsum -= stack[si];
      ginsum -= stack[si + 1];
      binsum -= stack[si + 2];
      ainsum -= stack[si + 3];
    }
  }

  final out = img.Image(width: w, height: h, numChannels: src.numChannels);
  var i = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      out.setPixelRgba(
        x,
        y,
        pixels[i],
        pixels[i + 1],
        pixels[i + 2],
        pixels[i + 3],
      );
      i += 4;
    }
  }
  return out;
}
