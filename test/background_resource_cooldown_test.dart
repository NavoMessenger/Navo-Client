import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/background_resource_cooldown.dart';

void main() {
  testWidgets(
    'quick return cancels both hidden stages without touching resources',
    (tester) async {
      var released = 0, trimmed = 0;
      final cooldown = BackgroundResourceCooldown(
        releaseIdleResources: () async {
          released++;
        },
        trimColdCaches: () {
          trimmed++;
        },
        onError: (error, stack) => fail('$error'),
      );
      cooldown.hide();
      await tester.pump(const Duration(seconds: 44));
      expect(released, 0);
      cooldown.cancel();
      await tester.pump(const Duration(minutes: 6));
      expect(released, 0);
      expect(trimmed, 0);
    },
  );

  testWidgets(
    'duplicate hidden events do not postpone cooldown; stages run once',
    (tester) async {
      var released = 0, trimmed = 0;
      final cooldown = BackgroundResourceCooldown(
        releaseIdleResources: () async {
          released++;
        },
        trimColdCaches: () {
          trimmed++;
        },
        onError: (error, stack) => fail('$error'),
      );
      addTearDown(cooldown.cancel);
      cooldown.hide();
      await tester.pump(const Duration(seconds: 30));
      cooldown.hide();
      await tester.pump(const Duration(seconds: 15));
      expect(released, 1);
      expect(trimmed, 0);
      await tester.pump(const Duration(minutes: 5));
      expect(trimmed, 1);
      await tester.pump(const Duration(minutes: 5));
      expect(released, 1);
      expect(trimmed, 1);
    },
  );

  testWidgets(
    'resume during native retirement cancels cache trim and allows a fresh grace',
    (tester) async {
      final drain = Completer<void>();
      var released = 0, trimmed = 0;
      final cooldown = BackgroundResourceCooldown(
        releaseIdleResources: () {
          released++;
          return drain.future;
        },
        trimColdCaches: () {
          trimmed++;
        },
        onError: (error, stack) => fail('$error'),
      );
      addTearDown(cooldown.cancel);
      cooldown.hide();
      await tester.pump(const Duration(seconds: 45));
      cooldown.cancel();
      drain.complete();
      await tester.pump(const Duration(minutes: 6));
      expect(trimmed, 0);
      cooldown.hide();
      await tester.pump(const Duration(seconds: 45));
      expect(released, 2);
      cooldown.cancel();
    },
  );
}
