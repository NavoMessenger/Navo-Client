import 'dart:ui' as ui;

/// Bound the long edge rather than width: portrait masks otherwise decode
/// far beyond their budget, and small source masks get needlessly upscaled.
Future<ui.Image?> decodePatternRaster(String path, int edge) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = descriptor.width > descriptor.height
        ? descriptor.width
        : descriptor.height;
    final scale = longest > edge ? edge / longest : 1.0;
    codec = await descriptor.instantiateCodec(
      targetWidth: (descriptor.width * scale).round().clamp(1, edge),
      targetHeight: (descriptor.height * scale).round().clamp(1, edge),
    );
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Identical mounted wallpapers own handles to one decoded tile. Entries live
/// only while a consumer owns them, so sharing does not add a second cold LRU.
class PatternTileRepository {
  static final shared = PatternTileRepository();
  final _entries = <(String, int), _TileEntry>{};
  int get entryCount => _entries.length;
  int get decodedBytes => _entries.values.fold(0, (sum, e) => sum + e.bytes);

  Future<PatternTileLease?> acquire({
    required String source,
    required int edge,
    required Future<ui.Image?> Function() decode,
  }) async {
    final key = (source, edge);
    final entry = _entries.putIfAbsent(key, _TileEntry.new);
    entry.references++;
    entry.pending ??= _decode(entry, decode);
    final image = await entry.pending!;
    if (image == null) {
      _release(key, entry);
      return null;
    }
    return PatternTileLease._(this, key, entry, image.clone());
  }

  Future<ui.Image?> _decode(
    _TileEntry entry,
    Future<ui.Image?> Function() decode,
  ) async {
    try {
      final image = await decode();
      entry.image = image;
      entry.bytes = image == null ? 0 : image.width * image.height * 4;
      return image;
    } catch (_) {
      return null;
    }
  }

  void _release((String, int) key, _TileEntry entry) {
    entry.references--;
    if (entry.references != 0 || !identical(_entries[key], entry)) return;
    _entries.remove(key);
    entry.image?.dispose();
  }
}

class PatternTileLease {
  PatternTileLease._(this._repository, this._key, this._entry, this.image);
  final PatternTileRepository _repository;
  final (String, int) _key;
  final _TileEntry _entry;
  final ui.Image image;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    image.dispose();
    _repository._release(_key, _entry);
  }
}

class _TileEntry {
  Future<ui.Image?>? pending;
  ui.Image? image;
  int references = 0;
  int bytes = 0;
}
