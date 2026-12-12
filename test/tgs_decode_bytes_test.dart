import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/tgs_decode_bytes.dart';

void main() {
  test(
    'chunked transfer preserves bytes across zlib output chunk boundaries',
    () {
      final original = Uint8List.fromList(
        List.generate(1024 * 1024 + 13, (index) => (index * 37) & 255),
      );
      final compressed = Uint8List.fromList(gzip.encode(original));
      final result = inflateTgsForTransfer(
        compressed,
        maximumBytes: original.length,
      ).materialize().asUint8List();
      expect(result, original);
    },
  );

  test('rejects high expansion input at the output budget', () {
    final compressed = Uint8List.fromList(gzip.encode(Uint8List(8 << 20)));
    expect(compressed.length, lessThan(16 << 10));
    expect(
      () => inflateTgsForTransfer(compressed, maximumBytes: 64 << 10),
      throwsFormatException,
    );
  });

  test('rejects empty and corrupt streams', () {
    for (final bytes in [
      gzip.encode([]),
      [1, 2, 3],
    ]) {
      expect(
        () =>
            inflateTgsForTransfer(Uint8List.fromList(bytes), maximumBytes: 100),
        throwsFormatException,
      );
    }
  });
}
