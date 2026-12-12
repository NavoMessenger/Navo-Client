import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/settings/app_icon_controller.dart';
import 'package:navo/settings/appearance_view.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/app_icon');
  late SharedPreferences prefs;
  late AppIconController controller;
  late List<MethodCall> calls;
  var supported = true;
  String? current = 'default';
  PlatformException? changeError;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'selected_app_icon': 'purple'});
    prefs = await SharedPreferences.getInstance();
    controller = AppIconController(prefs);
    calls = [];
    supported = true;
    current = 'default';
    changeError = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'isSupported':
              return supported;
            case 'currentIcon':
              return current;
            case 'setIcon':
              if (changeError != null) throw changeError!;
              current = (call.arguments as Map)['name'] as String;
              return null;
          }
          throw MissingPluginException();
        });
  });
  tearDown(() {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'cold start adopts native default without toggling launcher aliases',
    () async {
      await controller.initialize();
      expect(controller.supported, isTrue);
      expect(controller.variant, AppIconVariant.defaultIcon);
      expect(prefs.getString('selected_app_icon'), 'default');
      expect(calls.map((call) => call.method), ['isSupported', 'currentIcon']);
    },
  );

  test('cold start adopts durable native alternate selection', () async {
    current = 'white';
    await controller.initialize();
    expect(controller.variant, AppIconVariant.white);
    expect(prefs.getString('selected_app_icon'), 'white');
    expect(calls.where((call) => call.method == 'setIcon'), isEmpty);
  });

  test(
    'unsupported platforms cannot save or apply a misleading selection',
    () async {
      supported = false;
      await controller.initialize();
      expect(controller.supported, isFalse);
      expect(controller.variant, AppIconVariant.defaultIcon);
      expect(await controller.setVariant(AppIconVariant.blue), isFalse);
      expect(calls.map((call) => call.method), ['isSupported']);
      expect(prefs.getString('selected_app_icon'), 'purple');
    },
  );

  test(
    'switch persists only after native success and survives controller restart',
    () async {
      await controller.initialize();
      expect(await controller.setVariant(AppIconVariant.pixel), isTrue);
      expect(controller.loading, isFalse);
      expect(prefs.getString('selected_app_icon'), 'pixel');
      final relaunched = AppIconController(prefs);
      addTearDown(relaunched.dispose);
      calls.clear();
      await relaunched.initialize();
      expect(relaunched.variant, AppIconVariant.pixel);
      expect(calls.map((call) => call.method), ['isSupported', 'currentIcon']);
    },
  );

  test(
    'native failure restores selection and leaves saved choice intact',
    () async {
      await controller.initialize();
      changeError = PlatformException(code: 'app_icon_failed');
      expect(await controller.setVariant(AppIconVariant.blue), isFalse);
      expect(controller.variant, AppIconVariant.defaultIcon);
      expect(controller.loading, isFalse);
      expect(prefs.getString('selected_app_icon'), 'default');
    },
  );
  test(
    'cancelling Finder permission keeps the previous icon and saved choice',
    () async {
      await controller.initialize();
      changeError = PlatformException(code: 'app_icon_cancelled');
      expect(await controller.setVariant(AppIconVariant.purple), isFalse);
      expect(controller.changeCancelled, isTrue);
      expect(controller.variant, AppIconVariant.defaultIcon);
      expect(prefs.getString('selected_app_icon'), 'default');
    },
  );

  test(
    'macOS can reselect a legacy Dock-only icon to obtain Finder permission',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      current = 'purple';
      await controller.initialize();
      expect(await controller.setVariant(AppIconVariant.purple), isTrue);
      final change = calls.singleWhere((call) => call.method == 'setIcon');
      expect((change.arguments as Map)['permissionMessage'], isNotEmpty);
    },
  );

  testWidgets(
    'unsupported icon picker shows a clear message and disables choices',
    (tester) async {
      supported = false;
      await controller.initialize();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: controller),
            ChangeNotifierProvider.value(value: theme),
          ],
          child: const MaterialApp(home: AppIconSettingsView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.appIconUnsupported)),
        findsOneWidget,
      );
      await tester.tap(find.text(AppStrings.t(AppStringKeys.appIconWhite)));
      await tester.pumpAndSettle();
      expect(calls.where((call) => call.method == 'setIcon'), isEmpty);
      expect(controller.variant, AppIconVariant.defaultIcon);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('macOS explains Finder icon permissions and persistence', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await controller.initialize();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: controller),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: const MaterialApp(home: AppIconSettingsView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.t(AppStringKeys.appIconMacOSHint)),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.appIconUnsupported)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
