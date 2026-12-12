import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/startup_splash_coordinator.dart';

void main() {
  testWidgets('main splash is preserved and released exactly once', (
    tester,
  ) async {
    var preserved = 0;
    var removed = 0;
    final coordinator = StartupSplashCoordinator(
      preserveNative: (_) => preserved += 1,
      removeNative: () => removed += 1,
    );

    expect(coordinator.preserve(tester.binding), isTrue);
    expect(coordinator.preserve(tester.binding), isFalse);
    expect(preserved, 1);

    await tester.pumpWidget(
      StartupSplashReleaseGate(
        coordinator: coordinator,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.expand(),
        ),
      ),
    );
    expect(coordinator.state, StartupSplashState.released);
    expect(removed, 1);

    expect(
      coordinator.release(StartupSplashReleaseReason.rootTreeReady),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.expand());
    expect(removed, 1);
  });

  testWidgets('every terminal startup tree uses the same release gate', (
    tester,
  ) async {
    for (final route in [
      'onboarding',
      'terms',
      'splash',
      'login',
      'messages',
      'missing-credentials',
      'error',
    ]) {
      var removed = 0;
      final coordinator = StartupSplashCoordinator(
        preserveNative: (_) {},
        removeNative: () => removed += 1,
      );
      coordinator.preserve(tester.binding);
      await tester.pumpWidget(
        StartupSplashReleaseGate(
          key: ValueKey(route),
          coordinator: coordinator,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Text(route),
          ),
        ),
      );
      expect(removed, 1, reason: route);
    }
  });

  test('route widgets do not call flutter_native_splash directly', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('startup_splash_coordinator.dart')) continue;
      if (entity.readAsStringSync().contains('FlutterNativeSplash.')) {
        offenders.add(entity.path);
      }
    }
    expect(offenders, isEmpty);
  });

  test('bootstrap failure is rendered behind the shared release gate', () {
    final source = File('lib/main.dart').readAsStringSync();
    expect(source, contains('StartupSplashReleaseGate(child: app)'));
    expect(source, contains('StartupSplashReleaseReason.bootstrapError'));
    expect(source, contains("StartupTrace.shared.record('bootstrap_error'"));
  });
}
