import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/platform/permission_settings_guide.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

void main() {
  Future<void> pumpGuide(
    WidgetTester tester, {
    required Future<bool> Function() openSettings,
  }) async {
    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => PermissionSettingsGuide.show(
                  context,
                  DevicePermission.microphone,
                  openSettings: openSettings,
                ),
                child: const Text('Use microphone'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Use microphone'));
    await tester.pumpAndSettle();
  }

  testWidgets('cancelling denied-permission guide never opens settings', (
    tester,
  ) async {
    var opens = 0;
    await pumpGuide(
      tester,
      openSettings: () async {
        opens++;
        return true;
      },
    );

    expect(find.text('Permission needed'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(opens, 0);
    expect(find.text('Permission needed'), findsNothing);
  });

  testWidgets('only explicit Open Settings action invokes the opener', (
    tester,
  ) async {
    var opens = 0;
    await pumpGuide(
      tester,
      openSettings: () async {
        opens++;
        return true;
      },
    );

    expect(opens, 0);
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();

    expect(opens, 1);
    expect(find.text('Permission needed'), findsNothing);
  });

  for (final explicitSettingsTap in [false, true]) {
    testWidgets(
      'authorized notifications open settings only on an explicit settings tap: $explicitSettingsTap',
      (tester) async {
        var opens = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => PermissionSettingsGuide.openSystemSettings(
                    context,
                    DevicePermission.notifications,
                    openSettings: () async {
                      opens++;
                      return true;
                    },
                    notificationsEnabled: () async => true,
                    allowWhenNotificationsEnabled: explicitSettingsTap,
                  ),
                  child: const Text('System notification permission'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('System notification permission'));
        await tester.pumpAndSettle();

        expect(opens, explicitSettingsTap ? 1 : 0);
        expect(find.text('Permission needed'), findsNothing);
      },
    );
  }
}
