import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Inflate directly into transferable chunks. The cap applies while zlib is
/// producing output, before a complete oversized animation can be allocated.
TransferableTypedData inflateTgsForTransfer(
  Uint8List compressed, {
  required int maximumBytes,
}) {
  final output = _TgsInflatedChunks(maximumBytes);
  final decoder = gzip.decoder.startChunkedConversion(output);
  decoder.add(compressed);
  decoder.close();
  if (output.length == 0) throw const FormatException('Empty TGS');
  return TransferableTypedData.fromList(output.chunks);
}

class _TgsInflatedChunks implements Sink<List<int>> {
  _TgsInflatedChunks(this.maximumBytes);

  final int maximumBytes;
  final chunks = <TypedData>[];
  int length = 0;

  @override
  void add(List<int> bytes) {
    if (bytes.length > maximumBytes - length) {
      throw const FormatException('TGS exceeds inflated byte budget');
    }
    length += bytes.length;
    chunks.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  }

  @override
  void close() {}
}
