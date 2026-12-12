import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/transition_coordinator.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/wallpaper_source.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/sensors/method'), (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/sensors/accelerometer'), (_) async => null);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  const colors = [
    Color(0xFF8DC0EB),
    Color(0xFFB9D1EA),
    Color(0xFFC6B1EF),
    Color(0xFFEBD7EF),
  ];

  group('useBuiltinWallpaper isMoving', () {
    test('persists motion and resets other wallpaper fields', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);

      theme.useBuiltinWallpaper('gradient', isMoving: true);

      expect(theme.wallpaperSource, WallpaperSource.builtin);
      expect(theme.chatWallpaperId, 'gradient');
      expect(theme.wallpaperIsMoving, isTrue);
      expect(theme.wallpaperIsPattern, isFalse);
      expect(theme.wallpaperBlur, isFalse);
      expect(theme.wallpaperIsInverted, isFalse);
      expect(theme.wallpaperIntensity, 50);
      expect(theme.wallpaperRotationAngle, 0);
      expect(theme.tdBackgroundId, 0);
      expect(theme.customWallpaperPath, isEmpty);

      // Round-trip: a fresh controller reads the persisted flag.
      final reloaded = ThemeController(prefs);
      expect(reloaded.wallpaperIsMoving, isTrue);
      expect(reloaded.chatWallpaperId, 'gradient');
    });

    test('defaults motion off', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      theme.useBuiltinWallpaper('aurora');
      expect(theme.wallpaperIsMoving, isFalse);
      expect(theme.chatWallpaperId, 'aurora');
    });

    test('invalid id falls back to default', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      theme.useBuiltinWallpaper('nope', isMoving: true);
      expect(theme.chatWallpaperId, ChatWallpapers.officialDefault);
      expect(theme.wallpaperIsMoving, isTrue);
    });
  });

  group('FreeformGradientFill motion', () {
    testWidgets('starts a ticker when isMoving is enabled', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const FreeformGradientFill(
            colors: colors,
            width: FreeformGradientCodec.freeformWidth,
            height: FreeformGradientCodec.freeformHeight,
            isMoving: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      });
    });

    testWidgets('no ticker with reduce-motion', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: FreeformGradientFill(colors: colors, isMoving: true),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, 0);
      });
    });

    testWidgets('stopping isMoving stops the retained ticker', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const FreeformGradientFill(colors: colors, isMoving: true),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, greaterThan(0));

        await tester.pumpWidget(const FreeformGradientFill(colors: colors));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, 0);
      });
    });

    testWidgets('isMoving can be stopped and restarted on the same State', (
      tester,
    ) async {
      await tester.runAsync(() async {
        const key = ValueKey('moving-gradient');
        await tester.pumpWidget(
          const FreeformGradientFill(key: key, colors: colors, isMoving: true),
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.pumpWidget(
          const FreeformGradientFill(key: key, colors: colors),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, 0);

        await tester.pumpWidget(
          const FreeformGradientFill(key: key, colors: colors, isMoving: true),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      });
    });
  });

  testWidgets('pattern motion can restart and replace assets safely', (
    tester,
  ) async {
    const firstSvg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
        '<circle cx="16" cy="16" r="8" fill="#ffffff"/></svg>';
    const secondSvg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
        '<rect x="8" y="8" width="16" height="16" fill="#ffffff"/></svg>';

    Widget pattern({required bool moving, required String svg}) {
      return MaterialApp(
        home: SizedBox.expand(
          child: TelegramPatternWallpaper(
            key: const ValueKey('moving-pattern'),
            fills: colors,
            inverted: false,
            intensity: 50,
            brightness: Brightness.light,
            svg: svg,
            isMoving: moving,
          ),
        ),
      );
    }

    await tester.runAsync(() async {
      await tester.pumpWidget(pattern(moving: true, svg: firstSvg));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpWidget(pattern(moving: false, svg: firstSvg));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpWidget(pattern(moving: true, svg: secondSvg));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    });

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'route quality changes preserve the moving wallpaper renderer state',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs)
        ..useBuiltinWallpaper('gradient', isMoving: true);
      Object? transitionToken;

      await tester.runAsync(() async {
        await tester.pumpWidget(
          ChangeNotifierProvider<ThemeController>.value(
            value: theme,
            child: const MaterialApp(
              home: ChatWallpaperLayer(
                forceBackdrop: true,
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pump();
        final initialState = tester.state(find.byType(BuiltinWallpaperFill));

        transitionToken = TransitionCoordinator.shared.begin(
          TransitionKind.page,
        );
        await tester.pump();
        expect(
          tester.state(find.byType(BuiltinWallpaperFill)),
          same(initialState),
        );

        TransitionCoordinator.shared.end(transitionToken);
        transitionToken = null;
        await tester.pump();
        expect(
          tester.state(find.byType(BuiltinWallpaperFill)),
          same(initialState),
        );
      });

      TransitionCoordinator.shared.end(transitionToken);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
