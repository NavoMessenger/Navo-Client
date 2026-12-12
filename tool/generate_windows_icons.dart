// Windows shell icons are not automatically masked like mobile launcher icons.
// Keep the existing logo artwork; generate a consistent transparent silhouette
// at every common shell/DPI size. Run from the repository root with Dart.
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

const _sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
const _sources = {
  'app_icon': 'assets/app_icon.png',
  'app_icon_white': 'assets/app_icons/white.png',
  'app_icon_blue': 'assets/app_icons/blue.png',
  'app_icon_purple': 'assets/app_icons/purple.png',
  'app_icon_pixel': 'assets/app_icons/pixel.png',
};

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

img.Image _rounded(img.Image source, int size, {bool pixelArt = false}) {
  final scale = size <= 256 ? 4 : 1;
  final resolution = size * scale;
  final image = img.copyResize(
    source.convert(numChannels: 4),
    width: resolution,
    height: resolution,
    interpolation: pixelArt
        ? img.Interpolation.nearest
        : img.Interpolation.cubic,
  );
  // A little breathing room plus a soft rounded square, identical at all DPIs.
  final half = resolution * .46;
  final radius = half * 2 * .28;
  final center = resolution / 2;
  for (final pixel in image) {
    final dx = (pixel.x + .5 - center).abs() - (half - radius);
    final dy = (pixel.y + .5 - center).abs() - (half - radius);
    final distance =
        math.sqrt(math.pow(math.max(dx, 0), 2) + math.pow(math.max(dy, 0), 2)) +
        math.min(math.max(dx, dy), 0) -
        radius;
    final coverage = (.5 - distance).clamp(0.0, 1.0);
    // Retain RGB in transparent samples so straight-alpha downsampling does
    // not introduce a dark fringe along the blue/white silhouette.
    pixel.a = (pixel.a * coverage).round();
  }
  return scale == 1
      ? image
      : img.copyResize(
          image,
          width: size,
          height: size,
          interpolation: img.Interpolation.average,
        );
}

void main(List<String> args) {
  final check = args.contains('--check');
  final directory = Directory('windows/runner/resources');
  for (final entry in _sources.entries) {
    final source = img.decodePng(File(entry.value).readAsBytesSync());
    if (source == null) throw StateError('Invalid icon source: ${entry.value}');
    final frames = [
      for (final size in _sizes)
        _rounded(source, size, pixelArt: entry.key == 'app_icon_pixel'),
    ];
    final collection = frames.first;
    for (final frame in frames.skip(1)) {
      collection.addFrame(frame);
    }
    final bytes = img.encodeIco(collection);
    final target = File('${directory.path}/${entry.key}.ico');
    if (check) {
      final actual = target.readAsBytesSync();
      if (!_sameBytes(actual, bytes)) {
        throw StateError('Outdated Windows icon: ${target.path}');
      }
    } else if (!target.existsSync() ||
        !_sameBytes(target.readAsBytesSync(), bytes)) {
      target.writeAsBytesSync(bytes);
    }
    for (final frame in frames) {
      if (frame.getPixel(0, 0).a != 0 ||
          frame.getPixel(frame.width ~/ 2, frame.height ~/ 2).a != 255 ||
          !frame.any((pixel) => pixel.a > 0 && pixel.a < 255)) {
        throw StateError('Invalid alpha contour: ${entry.key}/${frame.width}');
      }
    }
    if (!check && entry.key == 'app_icon') {
      File(
        '${directory.path}/app_icon.png',
      ).writeAsBytesSync(img.encodePng(_rounded(source, 1024)));
    }
    stdout.writeln(
      '${check ? 'Checked' : 'Generated'} ${target.path}: ${_sizes.join(', ')}',
    );
  }
}
