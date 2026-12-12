import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/tgs_decode_pool.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fixed TGS worker pool decodes repeated files', () async {
    final directory = await Directory.systemTemp.createTemp('navo-tgs-test-');
    addTearDown(() => directory.delete(recursive: true));
    final source = List<int>.generate(4096, (index) => index & 0xff);
    final file = File('${directory.path}/animation.tgs');
    await file.writeAsBytes(GZipEncoder().encode(source)!);

    final decoded = await Future.wait([
      TgsDecodePool.shared.decodePath(file.path),
      TgsDecodePool.shared.decodePath(file.path),
      TgsDecodePool.shared.decodePath(file.path),
    ]);

    for (final value in decoded) {
      expect(value, source);
    }
  });
}
