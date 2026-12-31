import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

/// A small PNG keeps transparent community icons intact and fits in the
/// studio draft. Motion and larger artwork are separate from this cover.
class CommunityBadgeReference {
  CommunityBadgeReference._(this.bytes, [this.mediaKind, this.mediaBytes]);
  // A single color pixel has no foreground to separate.
  bool get isSwatch =>
      mediaBytes == null &&
      bytes.length >= 24 &&
      ByteData.sublistView(bytes).getUint32(16) == 1 &&
      ByteData.sublistView(bytes).getUint32(20) == 1;
  bool get photoFit => _photo;
  bool _photo = false;
  CommunityBadgeReference asPhoto() => this.._photo = true;
  final String? mediaKind;
  final Uint8List? mediaBytes;
  CommunityBadgeReference withMedia(String kind, Uint8List data) =>
      CommunityBadgeReference._(bytes, kind, data);

  final Uint8List bytes;
  late final String digest = sha256.convert(mediaBytes ?? bytes).toString();
  static const maxSourceBytes = 10 * 1024 * 1024;
  static const maxBytes = 512 * 1024;
  static const maxDimension = 511;

  String get dataUrl => 'data:image/png;base64,${base64Encode(bytes)}';

  static CommunityBadgeReference? restore(Object? value) {
    if (value == null) return null;
    try {
      if (value is! String ||
          !value.startsWith('data:image/png;base64,') ||
          value.length > 699074) {
        return null;
      }
      final bytes = base64Decode(value.substring(22));
      if (bytes.length < 45 || bytes.length > maxBytes) return null;
      final header = ByteData.sublistView(bytes);
      if (header.getUint32(0) != 0x89504e47 ||
          header.getUint32(4) != 0x0d0a1a0a ||
          header.getUint32(8) != 13 ||
          header.getUint32(12) != 0x49484452 ||
          header.getUint32(bytes.length - 8) != 0x49454e44) {
        return null;
      }
      final width = header.getUint32(16);
      final height = header.getUint32(20);
      if (width < 1 ||
          height < 1 ||
          width > maxDimension ||
          height > maxDimension) {
        return null;
      }
      return CommunityBadgeReference._(bytes);
    } catch (_) {
      return null;
    }
  }

  static Future<CommunityBadgeReference> prepare(
    Uint8List source, {
    int maxInputBytes = maxSourceBytes,
  }) async {
    if (source.isEmpty || source.length > maxInputBytes) {
      throw const FormatException('reference_image_too_large');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(source);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        for (final edge in [maxDimension, 384, 256]) {
          final scale =
              edge /
              (descriptor.width > descriptor.height
                  ? descriptor.width
                  : descriptor.height);
          final factor = scale < 1 ? scale : 1.0;
          final codec = await descriptor.instantiateCodec(
            targetWidth: (descriptor.width * factor).round().clamp(1, edge),
            targetHeight: (descriptor.height * factor).round().clamp(1, edge),
          );
          try {
            final frame = await codec.getNextFrame();
            try {
              final data = await frame.image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data != null && data.lengthInBytes <= maxBytes) {
                return CommunityBadgeReference._(
                  data.buffer.asUint8List(
                    data.offsetInBytes,
                    data.lengthInBytes,
                  ),
                );
              }
            } finally {
              frame.image.dispose();
            }
          } finally {
            codec.dispose();
          }
        }
        throw const FormatException('reference_image_too_large');
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }
}
