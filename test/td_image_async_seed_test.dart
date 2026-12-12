import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_image_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'async path seeding rejects missing, empty and non-file inputs',
    () async {
      final dir = await Directory.systemTemp.createTemp('navo-seed-');
      addTearDown(() => dir.delete(recursive: true));
      final center = TdFileCenter.shared;
      const slot = 98765;
      addTearDown(() => center.clearAllCachedPaths(slot: slot));
      final file = File('${dir.path}/image')..writeAsStringSync('content');
      expect(
        await center.rememberCompletedPathAsync(
          1,
          file.path,
          accountSlot: slot,
        ),
        true,
      );
      expect(center.peekCompletedPath(1, accountSlot: slot), file.path);
      expect(
        await center.rememberCompletedPathAsync(
          2,
          '${dir.path}/missing',
          accountSlot: slot,
        ),
        false,
      );
      final empty = File('${dir.path}/empty')..writeAsStringSync('');
      expect(
        await center.rememberCompletedPathAsync(
          3,
          empty.path,
          accountSlot: slot,
        ),
        false,
      );
      expect(
        await center.rememberCompletedPathAsync(4, dir.path, accountSlot: slot),
        false,
      );
    },
  );
  test(
    'eviction and invalidated owner cannot be undone by late stat',
    () async {
      final dir = await Directory.systemTemp.createTemp('navo-seed-');
      addTearDown(() => dir.delete(recursive: true));
      final center = TdFileCenter.shared;
      const slot = 98765;
      addTearDown(() => center.clearAllCachedPaths(slot: slot));
      final file = File('${dir.path}/image')..writeAsStringSync('content');
      final pending = center.rememberCompletedPathAsync(
        1,
        file.path,
        accountSlot: slot,
      );
      center.clearCachedPath(1, accountSlot: slot);
      expect(await pending, false);
      expect(center.peekCompletedPath(1, accountSlot: slot), isNull);
      expect(
        await center.rememberCompletedPathAsync(
          2,
          file.path,
          accountSlot: slot,
          canCommit: () => false,
        ),
        false,
      );
      final next = center.rememberCompletedPathAsync(
        3,
        file.path,
        accountSlot: slot,
      );
      center.clearAllCachedPaths(slot: slot);
      expect(await next, false);
    },
  );
}
