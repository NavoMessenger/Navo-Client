import 'package:flutter/rendering.dart' show BackdropFilterLayer;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chats/chat_list_context_menu.dart';
import 'package:navo/components/confirm_dialog.dart';
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_motion_coordinator.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

void main() {
  testWidgets('scrolling under pinned chrome produces no backdrop layers', (
    tester,
  ) async {
    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(GlassStyleSnapshot.forTint(100)),
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          builder: (_, child) => glass.GlassNavigationShell(child: child!),
          home: NavoGlassScaffold(
            appBar: NavoGlassAppBar(
              title: const Text('Mini App'),
              pinnedActions: [
                glass.GlassBarItem.icon(
                  id: 'close',
                  icon: const Icon(Icons.close),
                  label: 'Close',
                  onTap: _noop,
                ),
              ],
            ),
            bottomBar: NavoGlassBottomBar(
              tabs: const [
                glass.GlassTab(icon: Icon(Icons.home), label: 'Home'),
                glass.GlassTab(icon: Icon(Icons.settings), label: 'Settings'),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
              embedded: true,
            ),
            body: Material(
              child: ListView.builder(
                itemCount: 50,
                itemBuilder: (_, index) => ListTile(title: Text('Item $index')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('glassSurface uses defaults without ThemeController', (
    tester,
  ) async {
    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Column(
              children: [
                glassBar(child: const Text('isolated title bar')),
                glassSurface(child: const Text('isolated window')),
                glassCard(child: const Text('isolated card')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('isolated window'), findsOneWidget);
    expect(find.text('isolated title bar'), findsOneWidget);
    expect(find.text('isolated card'), findsOneWidget);
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsWidgets);
    expect(find.byType(glass.AdaptiveGlass), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('glass control groups use a shared adaptive layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: glassControlGroup(
              child: glass.GlassIconButton(
                icon: const Icon(Icons.add),
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    // One grouped platter plus the interactive button, both sharing the same
    // AdaptiveLiquidGlassLayer rather than allocating nested own layers.
    expect(find.byType(glass.AdaptiveGlass), findsNWidgets(2));
    expect(find.byType(glass.GlassIconButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('platform view surfaces use local tint', (tester) async {
    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: glassSurface(
              semantic: GlassSemantic.control,
              child: const Text('web view chrome'),
            ),
          ),
        ),
      ),
    );

    final container = tester.widget<glass.GlassContainer>(
      find.byType(glass.GlassContainer),
    );
    expect(container.platformViewBackdrop, isFalse);
    expect(container.settings?.blur, 0);
    expect(
      container.settings?.platformViewMode,
      glass.PlatformViewGlassMode.fallbackColor,
    );
  });

  testWidgets('menus use local tint and still dispatch selected actions', (
    tester,
  ) async {
    int? selected;
    glass.GlassMenuController? controller;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlassPopupMenu<int>(
            onSelected: (value) {
              expect(
                controller!.isOpen,
                isFalse,
                reason: 'Business actions wait for overlay removal',
              );
              selected = value;
            },
            trigger: const Icon(Icons.more_horiz),
            items: const <Widget>[
              NavoMenuItem(
                title: 'Entry',
                subtitle: 'Free promotion',
                value: 1,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    final menu = tester.widget<glass.GlassMenu>(find.byType(glass.GlassMenu));
    controller = menu.controller;
    expect(menu.platformViewBackdrop, isFalse);
    expect(menu.settings?.blur, 0);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(GlassLightArbiter.shared.value, isNotNull);
    expect(find.text('Free promotion'), findsOneWidget);
    await tester.tap(find.text('Entry'));
    expect(selected, isNull);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 32));
    expect(selected, 1);
    expect(GlassLightArbiter.shared.value, isNull);
  });

  testWidgets('reduced-motion popup keeps text styles and typed subtitles', (
    tester,
  ) async {
    const styled = TextStyle(
      fontSize: AppTextSize.body,
      fontWeight: AppTextWeight.medium,
      color: Color(0xFF123456),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: GlassPopupMenu<void>(
              trigger: Text('Open'),
              items: [
                NavoMenuItem<void>(
                  title: 'Create badge',
                  subtitle: 'Free promotion',
                  value: null,
                ),
                glass.GlassMenuItem(
                  title: 'Styled entry',
                  titleStyle: styled,
                  onTap: _noop,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('Styled entry')).style, styled);
    expect(find.text('Free promotion'), findsOneWidget);
  });

  testWidgets('chat submenu uses flat material and dispatches its action', (
    tester,
  ) async {
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: ChatListContextMenuOverlay(
            position: const Offset(40, 40),
            entries: const [
              ChatContextMenuEntry.action(
                title: 'Test submenu',
                icon: null,
                hasSubmenu: true,
              ),
            ],
            onDismiss: () => events.add('dismiss'),
            submenuBuilder: (_) => [
              ChatContextMenuEntry.action(
                title: 'Test action',
                icon: null,
                onTap: () => events.add('action'),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Test submenu'));
    await tester.pumpAndSettle();
    final submenu = find
        .ancestor(
          of: find.text('Test action'),
          matching: find.byType(glass.GlassContainer),
        )
        .first;
    expect(
      tester.widget<glass.GlassContainer>(submenu).quality,
      glass.GlassQuality.minimal,
    );
    await tester.tap(find.text('Test action'));
    expect(events, ['dismiss', 'action']);
  });

  testWidgets('blur-disabled repeated cards are opaque content', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: glassCard(enableBlur: false, child: const Text('transaction')),
        ),
      ),
    );

    expect(find.byType(glass.GlassContainer), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('scrolling compatibility cards default to opaque content', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(body: glassCard(child: const Text('list card'))),
      ),
    );

    expect(find.byType(glass.GlassContainer), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('desktop preserves calibrated lens rims instead of legacy glow', (
    tester,
  ) async {
    final originalPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = originalPlatform);
    glass.LiquidGlassSettings? settings;
    const style = GlassStyleSnapshot(
      preset: GlassPreset.immersive,
      quality: glass.GlassQuality.standard,
      opacityScale: 1,
      blurScale: 1,
      thicknessScale: 1,
      refractiveIndex: 1.2,
      chromaticAberration: 0.01,
      lightIntensity: 1.5,
      ambientStrength: 0.2,
      saturation: 1.2,
      shadowElevation: 1,
      isReduced: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Builder(
          builder: (context) {
            settings = glassSettingsFor(
              context,
              blur: GlassBlur.regular,
              factor: 1,
              enableBlur: true,
              semantic: GlassSemantic.control,
              style: style,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    expect(settings!.lensModel, glass.GlassLensModel.paraxial);
    expect(settings!.rimLight, greaterThan(0));
    expect(settings!.glowIntensity, 0);
    expect(settings!.rimShade, 1);
    debugDefaultTargetPlatformOverride = originalPlatform;
  });

  testWidgets('showGlassDialog returns the selected action', (tester) async {
    bool? result;

    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showGlassDialog<bool>(
                  context: context,
                  title: 'Confirm',
                  actions: (dialogContext) => [
                    glassDialogAction(
                      label: 'OK',
                      emphasized: true,
                      onTap: () => Navigator.of(dialogContext).pop(true),
                    ),
                  ],
                );
              },
              child: const Text('open dialog'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open dialog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(result, isTrue);
  });

  testWidgets('typed glass action sheet returns the selected value', (
    tester,
  ) async {
    String? result;

    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showNavoGlassActionSheet<String>(
                  context: context,
                  title: 'Choose',
                  actions: const [
                    NavoGlassAction(label: 'First', value: 'first'),
                    NavoGlassAction(
                      label: 'Remove',
                      value: 'remove',
                      destructive: true,
                    ),
                  ],
                );
              },
              child: const Text('open action sheet'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open action sheet'));
    await tester.pumpAndSettle();
    expect(find.text('Choose'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(result, 'remove');
  });

  testWidgets('showGlassDialog hosts interactive Material content', (
    tester,
  ) async {
    var enabled = false;
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showGlassDialog<void>(
                  context: context,
                  title: 'Material content',
                  content: StatefulBuilder(
                    builder: (context, setDialogState) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SwitchListTile(
                          title: const Text('Enable permission'),
                          value: enabled,
                          onChanged: (value) =>
                              setDialogState(() => enabled = value),
                        ),
                        TextField(
                          controller: controller,
                          decoration: const InputDecoration(labelText: 'Name'),
                        ),
                      ],
                    ),
                  ),
                  actions: (dialogContext) => [
                    glassDialogAction(
                      label: 'Close',
                      onTap: () => Navigator.of(dialogContext).pop(),
                    ),
                  ],
                );
              },
              child: const Text('open material dialog'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open material dialog'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(enabled, isTrue);

    await tester.enterText(find.byType(TextField), 'bot');
    await tester.pump();
    expect(controller.text, 'bot');
    expect(tester.takeException(), isNull);
  });

  testWidgets('showGlassDialog pops its own route in a nested navigator', (
    tester,
  ) async {
    bool? result;
    final nestedNavigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          home: Navigator(
            key: nestedNavigatorKey,
            onGenerateRoute: (settings) => MaterialPageRoute(
              builder: (_) => Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showGlassDialog<bool>(
                      context: context,
                      title: 'Confirm nested',
                      actions: (dialogContext) => [
                        glassDialogAction(
                          label: 'Yes',
                          emphasized: true,
                          onTap: () => Navigator.of(dialogContext).pop(true),
                        ),
                      ],
                    );
                  },
                  child: const Text('open nested dialog'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open nested dialog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();

    expect(result, isTrue);
    expect(find.text('open nested dialog'), findsOneWidget);
  });

  testWidgets('showGlassSheet pops with the builder value', (tester) async {
    String? result;

    await tester.pumpWidget(
      glass.LiquidGlassWidgets.wrap(
        theme: buildGlassThemeData(
          GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showGlassSheet<String>(
                  context: context,
                  builder: (sheetContext) => ListTile(
                    title: const Text('close sheet'),
                    onTap: () => Navigator.of(sheetContext).pop('done'),
                  ),
                );
              },
              child: const Text('open sheet'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open sheet'));
    await tester.pumpAndSettle();
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    await tester.tap(find.text('close sheet'));
    await tester.pumpAndSettle();

    expect(result, 'done');
  });
}

void _noop() {}
