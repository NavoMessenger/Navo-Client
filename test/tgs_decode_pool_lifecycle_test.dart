import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/tgs_decode_pool.dart';

void main() {
  test(
    'TGS decode workers terminate and restart after engine shutdown',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-tgs-pool-');
      final input = File('${directory.path}/sample.tgs');
      try {
        await input.writeAsBytes(GZipEncoder().encode(<int>[1, 2, 3, 4])!);
        expect(await TgsDecodePool.shared.decodePath(input.path), isNotNull);
        expect(TgsDecodePool.shared.debugSnapshot['workers'], greaterThan(0));

        await TgsDecodePool.shared.shutdown();
        expect(TgsDecodePool.shared.debugSnapshot['workers'], 0);
        expect(TgsDecodePool.shared.debugSnapshot['pending'], 0);

        expect(await TgsDecodePool.shared.decodePath(input.path), isNotNull);
        expect(TgsDecodePool.shared.debugSnapshot['workers'], greaterThan(0));
      } finally {
        await TgsDecodePool.shared.shutdown();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'idle workers retire after a burst and a later decode restarts them',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-tgs-idle-');
      final input = File('${directory.path}/sample.tgs');
      final pool = TgsDecodePool.forTesting(
        idleGrace: const Duration(milliseconds: 25),
      );
      addTearDown(() async {
        await pool.shutdown();
        await directory.delete(recursive: true);
      });
      // An empty shutdown must not pin the completion of every future shutdown.
      await pool.shutdown();
      final bytes = [1, 2, 3, 4];
      await input.writeAsBytes(GZipEncoder().encode(bytes)!);
      final decoded = await Future.wait([
        pool.decodePath(input.path),
        pool.decodePath(input.path),
      ]);
      expect(decoded, [bytes, bytes]);
      expect(pool.debugSnapshot['workers'], greaterThan(0));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (pool.debugSnapshot['workers'] != 0 &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(pool.debugSnapshot['workers'], 0);
      expect(await pool.decodePath(input.path), bytes);
    },
  );
}
