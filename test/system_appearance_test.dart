import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/system_appearance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'system accessibility overrides are reversible and preserve saved style',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var values = <String, bool>{'reduceTransparency': true};
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemAppearance.channel,
        (_) async => values,
      );
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(SystemAppearance.channel, null),
      );
      await SystemAppearance.shared.initialize();
      final saved = GlassStyleSnapshot.presetDefaults(GlassPreset.immersive);
      expect(SystemAppearance.shared.resolve(saved).isReduced, isTrue);
      expect(saved.tint, 0);
      values = {'reduceTransparency': false, 'reduceMotion': true};
      await SystemAppearance.shared.refresh();
      expect(SystemAppearance.shared.resolve(saved), saved);
      expect(SystemAppearance.shared.reduceMotion, isTrue);
      values = {};
      await SystemAppearance.shared.refresh();
      expect(SystemAppearance.shared.reduceMotion, isFalse);
    },
  );
}
