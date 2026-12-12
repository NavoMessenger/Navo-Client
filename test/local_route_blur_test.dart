import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassContainer;
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ThemeController> themeController() async {
    SharedPreferences.setMockInitialValues({'glassTint.v1': 50});
    return ThemeController(await SharedPreferences.getInstance());
  }

  Widget host(ThemeController theme, Widget home) {
    return ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: home,
      ),
    );
  }

  testWidgets('navigation uses package glass while reading cards stay opaque', (
    tester,
  ) async {
    final theme = await themeController();
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      host(
        theme,
        Scaffold(
          body: glassSurface(
            semantic: GlassSemantic.navigation,
            child: const SizedBox(width: 120, height: 48),
          ),
        ),
      ),
    );

    expect(find.byType(GlassContainer), findsWidgets);
    await tester.pumpWidget(
      host(
        theme,
        Scaffold(body: glassSurface(child: const Text('opaque reading card'))),
      ),
    );
    expect(find.byType(GlassContainer), findsNothing);
    expect(find.text('opaque reading card'), findsOneWidget);
    // The legacy route-wide BackdropFilter suppression path is gone; the
    // package may still install its own glass sampling layers.
  });
}
