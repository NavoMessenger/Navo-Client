// Run each mode in a fresh process against the same pre-generated gzip file:
// dart run tool/tgs_memory_probe.dart before /tmp/fixture.tgs
// dart run tool/tgs_memory_probe.dart after /tmp/fixture.tgs
// This isolates the decode/transfer path from input generation and UI caches.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:navo/chat/tgs_decode_bytes.dart';

void main(List<String> arguments) {
  if (arguments.length != 2 || !['before', 'after'].contains(arguments.first)) {
    throw ArgumentError('Expected before|after and a gzip fixture path');
  }
  const limit = 16 << 20;
  final compressed = File(arguments[1]).readAsBytesSync();
  final initialRss = ProcessInfo.currentRss;
  final stopwatch = Stopwatch()..start();
  Uint8List? decoded;
  if (arguments.first == 'before') {
    // Exact prior production allocation order, including its post-inflate cap.
    final bytes = Uint8List.fromList(GZipDecoder().decodeBytes(compressed));
    if (bytes.isNotEmpty && bytes.length <= limit) {
      decoded = TransferableTypedData.fromList([
        bytes,
      ]).materialize().asUint8List();
    }
  } else {
    try {
      decoded = inflateTgsForTransfer(
        compressed,
        maximumBytes: limit,
      ).materialize().asUint8List();
    } on FormatException {
      // Oversized/corrupt fixtures are expected to be rejected by both paths.
    }
  }
  stopwatch.stop();
  stdout.writeln(
    jsonEncode({
      'mode': arguments.first,
      'compressedBytes': compressed.length,
      'decodedBytes': decoded?.length ?? 0,
      'initialRss': initialRss,
      'peakRss': ProcessInfo.maxRss,
      'elapsedMicros': stopwatch.elapsedMicroseconds,
    }),
  );
}
