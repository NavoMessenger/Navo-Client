//
//  media_send_prepare.dart
//
//  Local preprocessing before TDLib upload: compress photos to a Telegram-like
//  long-edge JPEG, leave videos/documents as-is (no re-encode this phase).
//

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'composer_local_media.dart';
import 'local_video_metadata.dart';
import 'outgoing_media_files.dart';

class MediaCompressionException implements Exception {
  const MediaCompressionException();
}

enum OutgoingMediaProbeSource { imageDecoder, flutterCodec, fvpContainer }

Map<String, int>? _probePhotoGeometryWorker(String path) {
  final bytes = File(path).readAsBytesSync();
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xd8) {
    final info = img.JpegDecoder().startDecode(bytes);
    if (info != null) {
      final orientation = img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1;
      final swap = orientation >= 5 && orientation <= 8;
      // Keep the existing display-oriented geometry contract without decoding
      // every pixel of an original-resolution JPEG just to read its dimensions.
      return {
        'width': swap ? info.height : info.width,
        'height': swap ? info.width : info.height,
        'orientation': 1,
        'sourceOrientation': orientation,
      };
    }
  }
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  return {
    'width': decoded.width,
    'height': decoded.height,
    'orientation': decoded.exif.imageIfd.orientation ?? 1,
  };
}

Map<String, int> _encodeSampledPhotoWorker(Map<String, Object> request) {
  final buffer = (request['pixels']! as TransferableTypedData).materialize();
  final image = img.Image.fromBytes(
    width: request['width']! as int,
    height: request['height']! as int,
    bytes: buffer,
    numChannels: 4,
  );
  return _writeUploadJpeg(
    image,
    request['outputPath']! as String,
    request['quality']! as int,
  );
}

// Telegram's photo upload limit is 20:1. Expand the short edge with a
// background sampled from the source so all of the original content fits.
const _photoAspectLimit = 20;
const _photoDimensionSumLimit = 10000;

bool _photoAspectTooWideOrTall(int width, int height) =>
    width > height * _photoAspectLimit || height > width * _photoAspectLimit;

Map<String, int> _writeUploadJpeg(
  img.Image image,
  String outputPath,
  int quality,
) {
  final width = math.max(
    image.width,
    (image.height + _photoAspectLimit - 1) ~/ _photoAspectLimit,
  );
  final height = math.max(
    image.height,
    (image.width + _photoAspectLimit - 1) ~/ _photoAspectLimit,
  );
  final output = width == image.width && height == image.height
      ? image
      : img.copyExpandCanvas(
          image,
          newWidth: width,
          newHeight: height,
          backgroundColor: image.getPixel(0, 0),
        );
  File(outputPath).writeAsBytesSync(img.encodeJpg(output, quality: quality));
  return {'width': output.width, 'height': output.height};
}

Future<({TransferableTypedData pixels, int width, int height})?>
_samplePhotoPixels(String sourcePath, int maxEdge) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(sourcePath);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longEdge = math.max(descriptor.width, descriptor.height);
    final scale = longEdge > maxEdge ? maxEdge / longEdge : 1.0;
    codec = await descriptor.instantiateCodec(
      targetWidth: (descriptor.width * scale).round().clamp(1, maxEdge),
      targetHeight: (descriptor.height * scale).round().clamp(1, maxEdge),
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final pixels = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (pixels == null) return null;
    return (
      pixels: TransferableTypedData.fromList([
        pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
      ]),
      width: image.width,
      height: image.height,
    );
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// Uses the engine's sampled decoder and releases its native resources before
/// the JPEG encoder starts. Only the bounded RGBA payload reaches the isolate.
@visibleForTesting
Future<OutgoingMediaGeometry?> preparePhotoWithNativeCodec(
  String sourcePath,
  String outputPath, {
  int maxEdge = 1280,
  int quality = 80,
}) async {
  final sampled = await _samplePhotoPixels(sourcePath, maxEdge);
  if (sampled == null) return null;
  final encoded = await compute(_encodeSampledPhotoWorker, <String, Object>{
    'pixels': sampled.pixels,
    'width': sampled.width,
    'height': sampled.height,
    'quality': quality,
    'outputPath': outputPath,
  }, debugLabel: 'navo-sampled-photo-encode');
  return normalizeOutgoingMediaGeometry(
    encodedWidth: encoded['width']!,
    encodedHeight: encoded['height']!,
    source: OutgoingMediaProbeSource.flutterCodec,
  );
}

Map<String, int>? _preparePhotoForSendWorker(Map<String, Object> request) {
  final sourcePath = request['sourcePath']! as String;
  final outputPath = request['outputPath']! as String;
  final maxEdge = request['maxEdge']! as int;
  final quality = request['quality']! as int;
  final decoded = img.decodeImage(File(sourcePath).readAsBytesSync());
  if (decoded == null) return null;
  final orientation = decoded.exif.imageIfd.orientation ?? 1;
  final image = orientation == 1 ? decoded : img.bakeOrientation(decoded);
  final width = image.width;
  final height = image.height;
  final longEdge = math.max(width, height);
  final scale = longEdge <= maxEdge ? 1.0 : maxEdge / longEdge;
  final outputWidth = (width * scale).round().clamp(1, width);
  final outputHeight = (height * scale).round().clamp(1, height);
  final encoded = outputWidth == width && outputHeight == height
      ? image
      : img.copyResize(image, width: outputWidth, height: outputHeight);
  return _writeUploadJpeg(encoded, outputPath, quality);
}

/// Authoritative geometry for the exact file supplied to TDLib.
@immutable
class OutgoingMediaGeometry {
  const OutgoingMediaGeometry({
    required this.encodedWidth,
    required this.encodedHeight,
    required this.displayWidth,
    required this.displayHeight,
    required this.source,
    this.rotationDegrees = 0,
    this.pixelAspectRatio = 1,
    this.durationMilliseconds = 0,
  });

  final int encodedWidth;
  final int encodedHeight;
  final int displayWidth;
  final int displayHeight;
  final int rotationDegrees;
  final double pixelAspectRatio;
  final int durationMilliseconds;
  final OutgoingMediaProbeSource source;

  bool get isValid =>
      displayWidth > 0 &&
      displayHeight > 0 &&
      displayWidth <= outgoingMediaMaximumDimension &&
      displayHeight <= outgoingMediaMaximumDimension;

  int get durationSeconds => durationMilliseconds <= 0
      ? 0
      : math.max(1, (durationMilliseconds / 1000).ceil());
}

const int outgoingMediaMaximumDimension = 65535;

class OutgoingMediaGeometryException implements Exception {
  const OutgoingMediaGeometryException(this.kind);

  final ComposerLocalMediaKind kind;

  @override
  String toString() => 'Unable to determine valid ${kind.name} geometry';
}

class OutgoingMediaDiagnostics {
  OutgoingMediaDiagnostics._();

  static int photoProbeSuccess = 0;
  static int videoProbeSuccess = 0;
  static int probeFailure = 0;
  static int invalidGeometryRejected = 0;
  static int orientationNormalizations = 0;
  static int pixelAspectNormalizations = 0;
  static int sendResultAspectMismatch = 0;
  static int nativePhotoPreparations = 0;
  static int lastPhotoPreparationMicros = 0;
  static int lastVideoProbeMicros = 0;
  static int lastQueueWaitMicros = 0;
  static int lastLocalSendMicros = 0;

  static Map<String, int> get debugSnapshot => <String, int>{
    'outgoingPhotoProbeSuccess': photoProbeSuccess,
    'outgoingNativePhotoPreparations': nativePhotoPreparations,
    'outgoingPhotoPreparationUs': lastPhotoPreparationMicros,
    'outgoingVideoProbeUs': lastVideoProbeMicros,
    'outgoingMediaQueueWaitUs': lastQueueWaitMicros,
    'outgoingMediaLocalSendUs': lastLocalSendMicros,
    'outgoingVideoProbeSuccess': videoProbeSuccess,
    'outgoingMediaProbeFailure': probeFailure,
    'outgoingMediaInvalidRejected': invalidGeometryRejected,
    'outgoingMediaOrientationNormalized': orientationNormalizations,
    'outgoingMediaPixelAspectNormalized': pixelAspectNormalizations,
    'outgoingMediaSendAspectMismatch': sendResultAspectMismatch,
  };
}

OutgoingMediaGeometry? normalizeOutgoingMediaGeometry({
  required int encodedWidth,
  required int encodedHeight,
  required OutgoingMediaProbeSource source,
  int rotationDegrees = 0,
  double pixelAspectRatio = 1,
  int durationMilliseconds = 0,
}) {
  if (encodedWidth <= 0 ||
      encodedHeight <= 0 ||
      encodedWidth > outgoingMediaMaximumDimension ||
      encodedHeight > outgoingMediaMaximumDimension) {
    return null;
  }
  var rotation = rotationDegrees % 360;
  if (rotation < 0) rotation += 360;
  if (rotation != 0 && rotation != 90 && rotation != 180 && rotation != 270) {
    return null;
  }
  var par = pixelAspectRatio;
  if (!par.isFinite || par <= 0 || par > 100) par = 1;
  var width = (encodedWidth * par).round();
  var height = encodedHeight;
  if (rotation == 90 || rotation == 270) {
    final swap = width;
    width = height;
    height = swap;
  }
  if (width <= 0 ||
      height <= 0 ||
      width > outgoingMediaMaximumDimension ||
      height > outgoingMediaMaximumDimension) {
    return null;
  }
  return OutgoingMediaGeometry(
    encodedWidth: encodedWidth,
    encodedHeight: encodedHeight,
    displayWidth: width,
    displayHeight: height,
    rotationDegrees: rotation,
    pixelAspectRatio: par,
    durationMilliseconds: math.max(0, durationMilliseconds),
    source: source,
  );
}

Future<OutgoingMediaGeometry> probeOutgoingMediaGeometry(
  String path, {
  required ComposerLocalMediaKind kind,
}) async {
  try {
    if (kind == ComposerLocalMediaKind.photo) {
      // The engine descriptor reads dimensions/orientation without allocating
      // a full-resolution raster. Decoder fallback remains off the UI isolate.
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      try {
        buffer = await ui.ImmutableBuffer.fromFilePath(path);
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final geometry = normalizeOutgoingMediaGeometry(
          encodedWidth: descriptor.width,
          encodedHeight: descriptor.height,
          source: OutgoingMediaProbeSource.flutterCodec,
        );
        if (geometry != null) {
          OutgoingMediaDiagnostics.photoProbeSuccess++;
          return geometry;
        }
      } catch (_) {
        /* Formats unsupported by the engine use the existing worker. */
      } finally {
        descriptor?.dispose();
        buffer?.dispose();
      }
      final photo = await compute(
        _probePhotoGeometryWorker,
        path,
        debugLabel: 'navo-photo-geometry',
      );
      if (photo != null) {
        final orientation = photo['orientation'] ?? 1;
        final swapsAxes = orientation >= 5 && orientation <= 8;
        final geometry = normalizeOutgoingMediaGeometry(
          encodedWidth: photo['width'] ?? 0,
          encodedHeight: photo['height'] ?? 0,
          rotationDegrees: swapsAxes ? 90 : 0,
          source: OutgoingMediaProbeSource.imageDecoder,
        );
        if (geometry != null) {
          OutgoingMediaDiagnostics.photoProbeSuccess++;
          if ((photo['sourceOrientation'] ?? orientation) != 1) {
            OutgoingMediaDiagnostics.orientationNormalizations++;
          }
          return geometry;
        }
      }
    }

    if (kind == ComposerLocalMediaKind.video) {
      final watch = Stopwatch()..start();
      final metadata = (await LocalVideoMetadata.shared.load(path))?.metadata;
      OutgoingMediaDiagnostics.lastVideoProbeMicros = watch.elapsedMicroseconds;
      if (metadata != null) {
        final geometry = normalizeOutgoingMediaGeometry(
          encodedWidth: metadata.width,
          encodedHeight: metadata.height,
          rotationDegrees: metadata.rotationDegrees,
          pixelAspectRatio: metadata.pixelAspectRatio,
          durationMilliseconds: metadata.durationMilliseconds,
          source: OutgoingMediaProbeSource.fvpContainer,
        );
        if (geometry != null) {
          OutgoingMediaDiagnostics.videoProbeSuccess++;
          if (geometry.rotationDegrees != 0) {
            OutgoingMediaDiagnostics.orientationNormalizations++;
          }
          if ((geometry.pixelAspectRatio - 1).abs() > 0.0001) {
            OutgoingMediaDiagnostics.pixelAspectNormalizations++;
          }
          return geometry;
        }
      }
    }
  } catch (error) {
    if (kDebugMode) {
      debugPrint('[outgoing-media] ${kind.name} metadata probe failed: $error');
    }
  }
  OutgoingMediaDiagnostics.probeFailure++;
  OutgoingMediaDiagnostics.invalidGeometryRejected++;
  throw OutgoingMediaGeometryException(kind);
}

/// Per-send transaction cache. File identity includes size and mtime so an
/// editor replacing a path cannot reuse stale geometry.
class OutgoingMediaGeometryCache {
  void clear() {
    _entries.clear();
    _prepared.clear();
  }

  final Map<String, Future<OutgoingMediaGeometry>> _entries = {};
  final Map<(ComposerLocalMediaKind, String), OutgoingMediaGeometry> _prepared =
      {};

  void remember(
    String path, {
    required ComposerLocalMediaKind kind,
    required OutgoingMediaGeometry geometry,
  }) {
    _prepared[(kind, path)] = geometry;
  }

  Future<OutgoingMediaGeometry> probe(
    String path, {
    required ComposerLocalMediaKind kind,
  }) async {
    final prepared = _prepared[(kind, path)];
    if (prepared != null) return prepared;
    FileStat stat;
    try {
      stat = await File(path).stat();
    } catch (_) {
      return probeOutgoingMediaGeometry(path, kind: kind);
    }
    final key =
        '${kind.name}|$path|${stat.size}|${stat.modified.microsecondsSinceEpoch}';
    return _entries.putIfAbsent(
      key,
      () => probeOutgoingMediaGeometry(path, kind: kind),
    );
  }
}

Future<Map<String, dynamic>> buildOutgoingPhotoContent(
  String path, {
  Map<String, dynamic>? caption,
  OutgoingMediaGeometryCache? geometryCache,
}) async {
  final geometry =
      await (geometryCache?.probe(path, kind: ComposerLocalMediaKind.photo) ??
          probeOutgoingMediaGeometry(path, kind: ComposerLocalMediaKind.photo));
  return {
    '@type': 'inputMessagePhoto',
    'photo': {
      '@type': 'inputPhoto',
      'photo': {'@type': 'inputFileLocal', 'path': path},
      'width': geometry.displayWidth,
      'height': geometry.displayHeight,
    },
    'caption': ?caption,
  };
}

Future<Map<String, dynamic>> buildOutgoingVideoContent(
  String path, {
  Map<String, dynamic>? caption,
  OutgoingMediaGeometryCache? geometryCache,
}) async {
  final geometry =
      await (geometryCache?.probe(path, kind: ComposerLocalMediaKind.video) ??
          probeOutgoingMediaGeometry(path, kind: ComposerLocalMediaKind.video));
  return {
    '@type': 'inputMessageVideo',
    'video': {
      '@type': 'inputVideo',
      'video': {'@type': 'inputFileLocal', 'path': path},
      'duration': geometry.durationSeconds,
      'width': geometry.displayWidth,
      'height': geometry.displayHeight,
      'supports_streaming': true,
    },
    'caption': ?caption,
  };
}

/// Prepare a Telegram-compatible photo with the selected quality.
Future<String> prepareLocalMediaPath(
  String path, {
  required ComposerLocalMediaKind kind,
  required MediaSendQuality quality,
  required bool sendAsFile,
  OutgoingMediaGeometryCache? geometryCache,
}) async {
  if (sendAsFile || kind != ComposerLocalMediaKind.photo) return path;

  var maxEdge = 1280;
  var jpegQuality = 80;
  if (quality == MediaSendQuality.original) {
    final geometry =
        await (geometryCache?.probe(path, kind: kind) ??
            probeOutgoingMediaGeometry(path, kind: kind));
    if (!_photoAspectTooWideOrTall(
      geometry.displayWidth,
      geometry.displayHeight,
    )) {
      return path;
    }
    // Leave room for short-edge padding in the upload dimensions.
    maxEdge = math.min(
      math.max(geometry.displayWidth, geometry.displayHeight),
      _photoDimensionSumLimit * _photoAspectLimit ~/ (_photoAspectLimit + 1),
    );
    jpegQuality = 95;
  }

  final watch = Stopwatch()..start();
  Directory? directory;
  try {
    directory = await (await OutgoingMediaFiles.root()).createTemp('photo-');
    final file = File('${directory.path}/photo.jpg');
    try {
      final geometry = await preparePhotoWithNativeCodec(
        path,
        file.path,
        maxEdge: maxEdge,
        quality: jpegQuality,
      );
      if (geometry != null) {
        OutgoingMediaFiles.register(file.path);
        OutgoingMediaDiagnostics.nativePhotoPreparations++;
        geometryCache?.remember(file.path, kind: kind, geometry: geometry);
        return file.path;
      }
    } catch (_) {
      /* Unsupported engine codecs retain the existing fallback. */
    }
    // package:image performs JPEG decode, EXIF orientation baking, resize and
    // encode synchronously. Keep that entire memory-heavy transaction off the
    // Flutter isolate so selecting a large photo cannot block input or frames.
    final result = await compute(_preparePhotoForSendWorker, <String, Object>{
      'sourcePath': path,
      'outputPath': file.path,
      'maxEdge': maxEdge,
      'quality': jpegQuality,
    }, debugLabel: 'navo-photo-send-prepare');
    if (result == null) throw const MediaCompressionException();
    final geometry = normalizeOutgoingMediaGeometry(
      encodedWidth: result['width'] ?? 0,
      encodedHeight: result['height'] ?? 0,
      source: OutgoingMediaProbeSource.imageDecoder,
    );
    if (geometry == null) throw const MediaCompressionException();
    OutgoingMediaFiles.register(file.path);
    geometryCache?.remember(
      file.path,
      kind: ComposerLocalMediaKind.photo,
      geometry: geometry,
    );
    return file.path;
  } catch (_) {
    try {
      await directory?.delete(recursive: true);
    } catch (_) {}
    throw const MediaCompressionException();
  } finally {
    OutgoingMediaDiagnostics.lastPhotoPreparationMicros =
        watch.elapsedMicroseconds;
  }
}

String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String fileNameOf(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.isEmpty ? path : parts.last;
}
