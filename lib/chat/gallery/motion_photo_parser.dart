// Standard Motion Photo reader. Never searches for a guessed MP4 signature.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

class MotionPhotoRange {
  const MotionPhotoRange(this.offset, this.length, this.extension);
  final int offset;
  final int length;
  final String extension;
}

const _camera = 'http://ns.google.com/photos/1.0/camera/';
const _container = 'http://ns.google.com/photos/1.0/container/';
const _item = 'http://ns.google.com/photos/1.0/container/item/';
const _maxXmp = 1024 * 1024;

String? _value(XmlElement element, String name, String namespace) {
  for (final a in element.attributes) {
    if (a.name.local == name && a.name.namespaceUri == namespace) {
      return a.value;
    }
  }
  for (final e in element.childElements) {
    if (e.name.local == name && e.namespaceUri == namespace) return e.innerText;
  }
  return null;
}

/// Validates namespace-qualified metadata; offsets are relative to EOF because
/// the standard requires MotionPhoto to be the final, tightly packed item.
MotionPhotoRange? motionPhotoRangeFromXmp(String xmp, int fileLength) {
  try {
    final document = XmlDocument.parse(xmp);
    final elements = document.descendants.whereType<XmlElement>().toList();
    final flags = elements
        .map((e) => _value(e, 'MotionPhoto', _camera))
        .whereType<String>()
        .toList();
    if (flags.isEmpty || flags.any((v) => v.trim() != '1')) return null;
    final directories = elements.where(
      (e) => e.name.local == 'Directory' && e.namespaceUri == _container,
    );
    if (directories.length != 1) return null;
    final items = directories.single.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == 'Item' && e.namespaceUri == _container)
        .toList();
    if (items.length < 2 ||
        _value(items.first, 'Semantic', _item) != 'Primary') {
      return null;
    }
    if (items.where((e) => _value(e, 'Semantic', _item) == 'Primary').length !=
            1 ||
        items
                .where((e) => _value(e, 'Semantic', _item) == 'MotionPhoto')
                .length !=
            1) {
      return null;
    }
    final primaryMime = _value(items.first, 'Mime', _item);
    if (!{'image/jpeg', 'image/heic', 'image/avif'}.contains(primaryMime)) {
      return null;
    }
    final padding = int.tryParse(_value(items.first, 'Padding', _item) ?? '0');
    if (padding == null || padding < 0 || padding >= fileLength) return null;
    final video = items.last;
    if (_value(video, 'Semantic', _item) != 'MotionPhoto') return null;
    final mime = _value(video, 'Mime', _item);
    if (mime != 'video/mp4' && mime != 'video/quicktime') return null;
    var secondaryLength = 0;
    for (final item in items.skip(1)) {
      final length = int.tryParse(_value(item, 'Length', _item) ?? '');
      if (length == null || length < 0) return null;
      secondaryLength += length;
    }
    final length = int.tryParse(_value(video, 'Length', _item) ?? '') ?? 0;
    if (length < 24 || secondaryLength >= fileLength) return null;
    return MotionPhotoRange(
      fileLength - length,
      length,
      mime == 'video/mp4' ? 'mp4' : 'mov',
    );
  } catch (_) {
    return null;
  }
}

int _u32(List<int> b, int at) =>
    ByteData.sublistView(Uint8List.fromList(b), at, at + 4).getUint32(0);

Future<({int size, int header, String type})?> _box(
  RandomAccessFile file,
  int at,
  int end,
) async {
  if (end - at < 8) return null;
  await file.setPosition(at);
  final bytes = await file.read(16);
  if (bytes.length < 8) return null;
  var size = _u32(bytes, 0);
  var header = 8;
  if (size == 1) {
    if (bytes.length < 16) return null;
    size = ByteData.sublistView(bytes).getUint64(8);
    header = 16;
  } else if (size == 0) {
    size = end - at;
  }
  if (size < header || size > end - at) return null;
  return (size: size, header: header, type: latin1.decode(bytes.sublist(4, 8)));
}

Future<bool> _videoTrack(RandomAccessFile file, int at, int end) async {
  while (at < end) {
    final box = await _box(file, at, end);
    if (box == null) return false;
    if (box.type == 'mdia') {
      var child = at + box.header;
      while (child < at + box.size) {
        final entry = await _box(file, child, at + box.size);
        if (entry == null) return false;
        if (entry.type == 'hdlr' && entry.size >= entry.header + 12) {
          await file.setPosition(child + entry.header + 8);
          if (latin1.decode(await file.read(4)) == 'vide') return true;
        }
        child += entry.size;
      }
    }
    at += box.size;
  }
  return false;
}

Future<bool> _validVideo(RandomAccessFile file, MotionPhotoRange range) async {
  var at = range.offset;
  final end = at + range.length;
  var ftyp = false, moov = false, mdat = false, track = false;
  while (at < end) {
    final box = await _box(file, at, end);
    if (box == null) return false;
    if (at == range.offset && box.type != 'ftyp') return false;
    if (box.type == 'ftyp') ftyp = box.size >= box.header + 8;
    if (box.type == 'mdat') mdat = box.size > box.header;
    if (box.type == 'moov') {
      moov = true;
      var child = at + box.header;
      while (child < at + box.size) {
        final inner = await _box(file, child, at + box.size);
        if (inner == null) return false;
        if (inner.type == 'trak' &&
            await _videoTrack(file, child + inner.header, child + inner.size)) {
          track = true;
        }
        child += inner.size;
      }
    }
    at += box.size;
  }
  return ftyp && moov && mdat && track;
}

Future<List<String>> _jpegXmp(RandomAccessFile file, int length) async {
  var at = 2;
  final result = <String>[];
  while (at + 4 <= length && result.length < 8) {
    await file.setPosition(at);
    final header = await file.read(4);
    if (header.length != 4 || header[0] != 0xff) break;
    final marker = header[1];
    if (marker == 0xff) {
      at++;
      continue;
    }
    if (marker == 0xda || marker == 0xd9) break;
    if (marker == 0x01 || marker >= 0xd0 && marker <= 0xd7) {
      at += 2;
      continue;
    }
    final size = (header[2] << 8) | header[3];
    if (size < 2 || at + size + 2 > length) break;
    if (marker == 0xe1) {
      final data = await file.read(size - 2);
      const prefix = 'http://ns.adobe.com/xap/1.0/\u0000';
      if (data.length >= prefix.length &&
          latin1.decode(data.sublist(0, prefix.length)) == prefix) {
        result.add(
          utf8.decode(data.sublist(prefix.length), allowMalformed: true),
        );
      }
    }
    at += size + 2;
  }
  return result;
}

/// HEIF stores XMP in a metadata item, often in mdat. Scan only the primary
/// container, in bounded windows, and validate the final mpvd box separately.
Future<List<String>> _isoXmp(RandomAccessFile file, int end) async {
  final result = <String>[];
  final start = RegExp(r'<(?:[A-Za-z_][\w.-]*:)?xmpmeta(?:\s|>)');
  final close = RegExp(r'</(?:[A-Za-z_][\w.-]*:)?xmpmeta\s*>');
  var buffer = '';
  var at = 0;
  while (at < end && result.length < 8) {
    await file.setPosition(at);
    final data = await file.read((end - at).clamp(0, 65536));
    if (data.isEmpty) break;
    at += data.length;
    // latin1 keeps byte offsets and split UTF-8 sequences intact.
    buffer += latin1.decode(data);
    final opening = start.firstMatch(buffer);
    if (opening == null) {
      buffer = buffer.substring((buffer.length - 256).clamp(0, buffer.length));
      continue;
    }
    buffer = buffer.substring(opening.start);
    final closing = close.firstMatch(buffer);
    if (closing != null) {
      result.add(
        utf8.decode(
          latin1.encode(buffer.substring(0, closing.end)),
          allowMalformed: true,
        ),
      );
      buffer = buffer.substring(closing.end);
    } else if (buffer.length > _maxXmp) {
      buffer = '';
    }
  }
  return result;
}

Future<MotionPhotoRange?> detectMotionPhoto(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = await file.length();
    final header = await file.read(12);
    if (header.length < 12) return null;
    List<String> packets;
    int? videoStart;
    int? primaryEnd;
    if (header[0] == 0xff && header[1] == 0xd8) {
      packets = await _jpegXmp(file, length);
    } else if (latin1.decode(header.sublist(4, 8)) == 'ftyp') {
      var at = 0;
      while (at < length) {
        final box = await _box(file, at, length);
        if (box == null) return null;
        if (box.type == 'mpvd') {
          await file.setPosition(at);
          if (_u32(await file.read(4), 0) == 0) return null;
          if (at + box.size != length || videoStart != null) return null;
          primaryEnd = at;
          videoStart = at + box.header;
        }
        at += box.size;
      }
      if (videoStart == null) return null;
      packets = await _isoXmp(file, primaryEnd!);
    } else {
      return null;
    }
    for (final packet in packets) {
      final range = motionPhotoRangeFromXmp(packet, length);
      if (range == null || videoStart != null && range.offset != videoStart) {
        continue;
      }
      if (await _validVideo(file, range)) return range;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    await file?.close();
  }
}

Future<void> extractMotionPhoto(
  String source,
  MotionPhotoRange range,
  String destination,
) async {
  final output = File(destination);
  try {
    final file = File(source);
    if (await file.length() < range.offset + range.length) {
      throw const FormatException('Truncated motion photo');
    }
    await file
        .openRead(range.offset, range.offset + range.length)
        .pipe(output.openWrite());
    if (await output.length() != range.length) {
      throw const FormatException('Incomplete motion video');
    }
  } catch (_) {
    if (await output.exists()) await output.delete();
    rethrow;
  }
}
