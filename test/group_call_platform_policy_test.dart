import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/group/group_call_media_engine.dart';
import 'package:navo/call/group/group_call_platform_policy.dart';
import 'package:navo/call/group/group_call_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('explicit build flags disable all four entries even in Debug', () {
    final previous = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = previous);
    for (final platform in groupCallBuildFlags.keys) {
      debugDefaultTargetPlatformOverride = platform;
      expect(GroupCallManager.releaseEnabled, false);
    }
  }, skip: !const bool.fromEnvironment('NAVO_TEST_DISABLE_ALL'));
  test('all supported platforms default on and honor explicit off', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.windows,
    ]) {
      expect(
        groupCallsEnabledForPlatform(platform),
        !const bool.fromEnvironment('NAVO_TEST_DISABLE_ALL'),
      );
      expect(
        groupCallsEnabledForPlatform(
          platform,
          flags: {...groupCallBuildFlags, platform: false},
        ),
        false,
      );
    }
    expect(groupCallsEnabledForPlatform(TargetPlatform.linux), false);
  });
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(
    () => messenger.setMockMethodCallHandler(
      NativeGroupCallMediaEngine.methods,
      null,
    ),
  );
  for (final kind in [
    'missing',
    'unsupported',
    'initialization',
    'available',
  ]) {
    test(
      'availability distinguishes $kind from disabled configuration',
      () async {
        messenger.setMockMethodCallHandler(NativeGroupCallMediaEngine.methods, (
          _,
        ) async {
          if (kind == 'missing') throw MissingPluginException();
          if (kind == 'initialization')
            throw PlatformException(code: 'initialization');
          return kind == 'available';
        });
        final operation = requireGroupCallMedia(NativeGroupCallMediaEngine());
        if (kind == 'available')
          await operation;
        else
          await expectLater(
            operation,
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'reason',
                kind == 'initialization'
                    ? 'media_initialization_failed'
                    : 'media_component_missing',
              ),
            ),
          );
      },
    );
  }
}
