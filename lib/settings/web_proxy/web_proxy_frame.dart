import 'dart:typed_data';

class WebProxyFrame {
  const WebProxyFrame(this.type, this.stream, this.payload);
  static const open = 1,
      data = 2,
      close = 3,
      window = 4,
      ping = 5,
      pong = 6,
      hello = 0x10,
      welcome = 0x11,
      bye = 0x1f;
  static const maxPayload = 1024 * 1024;
  static const chunkSize = 64 * 1024;
  static const initialWindow = 4 * 1024 * 1024;
  final int type;
  final int stream;
  final Uint8List payload;

  void validate() {
    if (stream < 0 || stream > 0xffffff || payload.length > maxPayload) {
      throw const FormatException('Invalid WEB frame');
    }
    final valid = switch (type) {
      open || close => stream != 0 && payload.isEmpty,
      data => stream != 0 && payload.isNotEmpty,
      window =>
        stream != 0 &&
            payload.length == 4 &&
            ByteData.sublistView(payload).getUint32(0) != 0,
      ping || pong => stream == 0,
      hello => stream == 0 && payload.length == 1 && payload[0] == 1,
      welcome => stream == 0 && payload.isEmpty,
      bye => stream == 0 && payload.length <= 1024,
      _ => false,
    };
    if (!valid) throw const FormatException('Invalid WEB frame');
  }

  Uint8List encode() {
    validate();
    final bytes = Uint8List(8 + payload.length);
    bytes[0] = type;
    bytes[1] = stream >> 16;
    bytes[2] = stream >> 8;
    bytes[3] = stream;
    ByteData.sublistView(bytes).setUint32(4, payload.length);
    bytes.setRange(8, bytes.length, payload);
    return bytes;
  }
}

/// Incremental bounded decoder for TCP-like test carriers and native batches.
class WebProxyFrameDecoder {
  Uint8List _pending = Uint8List(0);
  List<WebProxyFrame> add(Uint8List bytes) {
    if (_pending.length + bytes.length > 2 * WebProxyFrame.maxPayload + 16) {
      throw const FormatException('WEB batch too large');
    }
    final input = Uint8List(_pending.length + bytes.length)
      ..setAll(0, _pending)
      ..setAll(_pending.length, bytes);
    final frames = <WebProxyFrame>[];
    var offset = 0;
    while (input.length - offset >= 8) {
      final view = ByteData.sublistView(input, offset);
      final size = view.getUint32(4);
      if (size > WebProxyFrame.maxPayload) {
        throw const FormatException('WEB payload too large');
      }
      if (input.length - offset < size + 8) break;
      final stream =
          (input[offset + 1] << 16) |
          (input[offset + 2] << 8) |
          input[offset + 3];
      final frame = WebProxyFrame(
        input[offset],
        stream,
        Uint8List.fromList(input.sublist(offset + 8, offset + 8 + size)),
      )..validate();
      frames.add(frame);
      if (frames.length > 4096) {
        throw const FormatException('Too many WEB frames');
      }
      offset += size + 8;
    }
    _pending = Uint8List.fromList(input.sublist(offset));
    return frames;
  }

  bool get hasPending => _pending.isNotEmpty;
}
