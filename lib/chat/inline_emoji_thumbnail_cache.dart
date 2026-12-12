import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import 'inline_emoji_playback_coordinator.dart';

class InlineEmojiThumbnailKey {
  const InlineEmojiThumbnailKey({
    required this.accountSlot,
    required this.fileId,
    required this.physicalSizeBucket,
  });

  final int accountSlot;
  final int fileId;
  final int physicalSizeBucket;

  @override
  bool operator ==(Object other) =>
      other is InlineEmojiThumbnailKey &&
      accountSlot == other.accountSlot &&
      fileId == other.fileId &&
      physicalSizeBucket == other.physicalSizeBucket;

  @override
  int get hashCode => Object.hash(accountSlot, fileId, physicalSizeBucket);
}

class InlineEmojiThumbnailLease {
  InlineEmojiThumbnailLease._(this._cache, this.key, this._entry, this.image);

  final InlineEmojiThumbnailCache _cache;
  final InlineEmojiThumbnailKey key;
  final _ThumbnailEntry _entry;
  final ui.Image image;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _cache._release(key, _entry);
  }
}

/// Process-wide decoded thumbnail cache. Tint is deliberately absent from the
/// key because it is applied by the paragraph painter.
class InlineEmojiThumbnailCache extends ChangeNotifier {
  InlineEmojiThumbnailCache._({
    Future<String?> Function(TdFileRef, int)? resolvePath,
    int? maximumBytes,
  }) : _resolvePath = resolvePath ?? _filePath,
       _byteLimit = maximumBytes {
    InlineEmojiPlaybackBudget.shared.addListener(_onBudgetChanged);
  }

  static final shared = InlineEmojiThumbnailCache._();

  @visibleForTesting
  factory InlineEmojiThumbnailCache.forTesting({
    required Future<String?> Function(TdFileRef, int) resolvePath,
    int? maximumBytes,
  }) => InlineEmojiThumbnailCache._(
    resolvePath: resolvePath,
    maximumBytes: maximumBytes,
  );

  static Future<String?> _filePath(TdFileRef file, int slot) =>
      TdFileCenter.shared.visualPath(
        file,
        accountSlot: slot,
        intent: MediaImageLoadIntent.thumbnail,
      );

  final Future<String?> Function(TdFileRef, int) _resolvePath;
  final int? _byteLimit;

  final Map<InlineEmojiThumbnailKey, _ThumbnailEntry> _entries = {};
  int _bytes = 0;
  int get entryCount => _entries.length;
  int get decodedBytes => _bytes;

  int get _maximumEntries =>
      InlineEmojiPlaybackBudget.shared.compact ? 64 : 256;
  int get _maximumBytes =>
      _byteLimit ??
      (InlineEmojiPlaybackBudget.shared.compact ? 2 << 20 : 8 << 20);

  void _onBudgetChanged() {
    // Listeners synchronously release their old image references. Reacquiring
    // is deferred to the next frame so compact limits can be enforced first.
    notifyListeners();
    _trim();
  }

  Future<InlineEmojiThumbnailLease?> acquire({
    required InlineEmojiThumbnailKey key,
    required TdFileRef file,
    required ImageConfiguration configuration,
  }) async {
    var entry = _entries[key];
    if (entry == null) {
      _trim(requiredSlots: 1);
      if (_entries.length >= _maximumEntries) return null;
      entry = _ThumbnailEntry(_decode(key, file));
      _entries[key] = entry;
    }
    entry.references++;
    entry.lastUsed = DateTime.now();
    final image = await entry.future;
    if (image == null || entry.rejected || !identical(_entries[key], entry)) {
      entry.references = (entry.references - 1).clamp(0, 1 << 30);
      if (identical(_entries[key], entry)) _entries.remove(key);
      return null;
    }
    if (!entry.accounted) {
      entry.accounted = true;
      entry.bytes = image.width * image.height * 4;
      _bytes += entry.bytes;
      _trim(protected: key);
      if (_bytes > _maximumBytes) {
        entry.rejected = true;
        _entries.remove(key);
        _bytes -= entry.bytes;
        image.dispose();
        return null;
      }
    }
    return InlineEmojiThumbnailLease._(this, key, entry, image);
  }

  Future<ui.Image?> _decode(InlineEmojiThumbnailKey key, TdFileRef file) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final path = await _resolvePath(file, key.accountSlot);
      if (path == null) return null;
      // This cache owns the decoded frame. Resolving a FileImage here also
      // retained it in Flutter's independent LRU and delivered an ImageInfo
      // handle that used to be cloned without being disposed. Decode once and
      // transfer the first frame directly to our reference-counted entry.
      buffer = await ui.ImmutableBuffer.fromFilePath(path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Match ResizeImage's exact policy with allowUpscaling=false.
      codec = await descriptor.instantiateCodec(
        targetWidth: key.physicalSizeBucket.clamp(1, descriptor.width),
        targetHeight: key.physicalSizeBucket.clamp(1, descriptor.height),
      );
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void _release(InlineEmojiThumbnailKey key, _ThumbnailEntry entry) {
    if (!identical(_entries[key], entry)) return;
    entry.references = (entry.references - 1).clamp(0, 1 << 30);
    entry.lastUsed = DateTime.now();
    _trim();
  }

  /// Pressure can reclaim unused thumbnails without touching a painted lease.
  void clearInactive() {
    for (final item in _entries.entries.toList(growable: false)) {
      if (item.value.references != 0) continue;
      _entries.remove(item.key);
      if (item.value.accounted) _bytes -= item.value.bytes;
      item.value.imageOrNull?.dispose();
    }
  }

  @override
  void dispose() {
    InlineEmojiPlaybackBudget.shared.removeListener(_onBudgetChanged);
    clearInactive();
    super.dispose();
  }

  void _trim({int requiredSlots = 0, InlineEmojiThumbnailKey? protected}) {
    final candidates =
        _entries.entries
            .where(
              (item) => item.key != protected && item.value.references == 0,
            )
            .toList()
          ..sort((a, b) => a.value.lastUsed.compareTo(b.value.lastUsed));
    for (final item in candidates) {
      if (_entries.length + requiredSlots <= _maximumEntries &&
          _bytes <= _maximumBytes) {
        break;
      }
      if (!identical(_entries[item.key], item.value)) continue;
      _entries.remove(item.key);
      if (item.value.accounted) _bytes -= item.value.bytes;
      item.value.imageOrNull?.dispose();
    }
  }
}

class _ThumbnailEntry {
  _ThumbnailEntry(this.future) {
    future.then((value) => imageOrNull = value);
  }

  final Future<ui.Image?> future;
  ui.Image? imageOrNull;
  int references = 0;
  int bytes = 0;
  bool accounted = false;
  bool rejected = false;
  DateTime lastUsed = DateTime.now();
}
