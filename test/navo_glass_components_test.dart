import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/child_engine_glass.dart';
import 'package:navo/theme/glass_motion_coordinator.dart';
import 'package:navo/theme/glass_profile.dart';

void main() {
  testWidgets('Navo glass controls preserve ordinary interaction semantics', (
    tester,
  ) async {
    var tapped = false;
    var switched = false;
    double slider = 0.5;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Column(
            children: [
              NavoGlassButton(
                label: 'Continue',
                onPressed: () => tapped = true,
              ),
              NavoGlassSwitch(value: false, onChanged: (_) => switched = true),
              NavoGlassSlider(
                value: slider,
                onChanged: (value) => slider = value,
              ),
              const NavoGlassTextField(placeholder: 'Name'),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Continue'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(tapped, isTrue);

    await tester.tap(find.byType(NavoGlassSwitch));
    await tester.pump();
    expect(switched, isTrue);

    final field = find.byType(NavoGlassTextField);
    await tester.tap(field);
    await tester.enterText(field, 'Navo');
    expect(find.text('Navo'), findsOneWidget);
  });

  testWidgets('settings sections use the package grouped-list pattern', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: NavoGlassSection(
            title: 'Account',
            children: [
              NavoGlassListTile(title: Text('Profile')),
              NavoGlassListTile(title: Text('Privacy')),
            ],
          ),
        ),
      ),
    );

    final section = tester.widget<glass.GlassGroupedSection>(
      find.byType(glass.GlassGroupedSection),
    );
    expect(section.quality, glass.GlassQuality.minimal);
    expect(section.useOwnLayer, isTrue);
    expect(find.byType(glass.GlassListTile), findsNWidgets(2));
  });

  testWidgets('wide action buttons keep bounded corners and AA contrast', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: Center(
            child: SizedBox(
              width: 640,
              child: NavoGlassButton(
                prominent: true,
                onPressed: null,
                child: Text('Continue'),
              ),
            ),
          ),
        ),
      ),
    );

    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    expect(button.shape, isA<glass.LiquidRoundedSuperellipse>());
    expect(
      (button.shape as glass.LiquidRoundedSuperellipse).borderRadius,
      AppRadius.button,
    );
    expect(button.shape, isNot(isA<glass.LiquidOval>()));
    expect(tester.getSize(find.byType(glass.GlassButton)).width, 640);
    expect(
      tester.getSize(find.byKey(const ValueKey('navo-glass-button-backplate'))),
      tester.getSize(find.byType(glass.GlassButton)),
    );
    final foreground = DefaultTextStyle.of(
      tester.element(find.text('Continue')),
    ).style.color!;
    final disabledFill = button.settings!.backerColor!;
    expect(disabledFill, isNot(AppTheme.brand));
    expect(foreground, readableForeground(disabledFill));
    expect(
      contrastRatio(foreground, disabledFill),
      greaterThanOrEqualTo(4.5),
    );
    // Prominent disabled actions use an explicit readable palette instead of
    // liquid_glass_widgets' whole-control 50% opacity.
    expect(button.enabled, isTrue);
    expect(find.byType(IgnorePointer), findsWidgets);
  });

  testWidgets('invalid server foreground is replaced for a light CTA', (
    tester,
  ) async {
    const lightFill = Color(0xFFF7F7FA);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: NavoGlassButton(
            prominent: true,
            tint: lightFill,
            foregroundColor: Colors.white,
            onPressed: () {},
            child: const Text('Open'),
          ),
        ),
      ),
    );

    final foreground = DefaultTextStyle.of(
      tester.element(find.text('Open')),
    ).style.color!;
    expect(foreground, Colors.black);
    expect(contrastRatio(foreground, lightFill), greaterThanOrEqualTo(4.5));
    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    expect(button.style, glass.GlassButtonStyle.filled);
    expect(button.settings?.backerColor, lightFill);
    expect(button.settings?.platformViewFallbackColor, lightFill);
  });

  testWidgets('ordinary buttons retain glass instead of an opaque backplate', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: NavoGlassButton(onPressed: () {}, label: 'Readable'),
        ),
      ),
    );
    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    expect(button.settings!.backerColor, isNull);
    expect(button.settings!.glassColor.a, inExclusiveRange(0, 1));
    expect(
      find.byKey(const ValueKey('navo-glass-button-backplate')),
      findsNothing,
    );
  });

  testWidgets('grouped glass cannot suppress the button contrast backplate', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: glass.AdaptiveLiquidGlassLayer(
            child: Center(
              child: NavoGlassButton(
                prominent: true,
                onPressed: () {},
                child: const Text('Grouped action'),
              ),
            ),
          ),
        ),
      ),
    );

    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    final backplate = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('navo-glass-button-backplate')),
    );
    final foreground = DefaultTextStyle.of(
      tester.element(find.text('Grouped action')),
    ).style.color!;
    expect(backplate.color, button.settings!.backerColor);
    expect(backplate.color.a, 1);
    expect(
      contrastRatio(foreground, backplate.color),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('disabled ordinary buttons do not lose contrast to opacity', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: NavoGlassButton(onPressed: null, child: Text('Unavailable')),
        ),
      ),
    );

    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    final backer = button.settings!.platformViewFallbackColor!;
    final foreground = DefaultTextStyle.of(
      tester.element(find.text('Unavailable')),
    ).style.color!;
    expect(button.enabled, isTrue);
    expect(contrastRatio(foreground, backer), greaterThanOrEqualTo(4.5));
  });

  test('preferred CTA foreground is retained only when readable', () {
    const darkFill = Color(0xFF12345A);
    expect(readableForeground(darkFill, preferred: Colors.white), Colors.white);
    expect(
      readableForeground(Colors.white, preferred: Colors.white),
      Colors.black,
    );
  });

  testWidgets('dark action buttons retain subtle static edges without glow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: [AppColors.dark]),
        home: Material(
          child: Center(
            child: NavoGlassButton(
              prominent: true,
              onPressed: () {},
              child: const Text('Continue'),
            ),
          ),
        ),
      ),
    );

    final button = tester.widget<glass.GlassButton>(
      find.byType(glass.GlassButton),
    );
    expect(button.shape.side, BorderSide.none);
    expect(button.quality, glass.GlassQuality.standard);
    expect(button.settings?.lensModel, glass.GlassLensModel.paraxial);
    expect(button.settings?.rimLight, greaterThan(0));
    expect(button.settings?.glowIntensity, 0);
    expect(button.settings?.rimShade, 1);
    expect(
      button.settings?.specularSharpness,
      glass.GlassSpecularSharpness.medium,
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(glass.GlassButton)),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<glass.GlassButton>(find.byType(glass.GlassButton))
          .shape
          .side,
      button.shape.side,
    );
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('navigation wrapper uses the official transparent GlassAppBar', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(appBar: NavoGlassAppBar(title: Text('Messages'))),
      ),
    );

    final bar = tester.widget<glass.GlassAppBar>(
      find.byType(glass.GlassAppBar),
    );
    expect(bar.backgroundColor, Colors.transparent);
    expect(bar.title, isA<Text>());
  });

  testWidgets('glass tabs keep taps and TabBarView swipes synchronized', (
    tester,
  ) async {
    TabController? controller;
    await tester.pumpWidget(
      MaterialApp(
        home: ChildGlassStyleScope(
          style: GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
          child: DefaultTabController(
            length: 2,
            child: Builder(
              builder: (context) {
                controller = DefaultTabController.of(context);
                return Scaffold(
                  body: Column(
                    children: [
                      NavoGlassTabBar(
                        controller: controller!,
                        tabs: const [
                          NavoGlassTab(label: 'Profile'),
                          NavoGlassTab(label: 'Name'),
                        ],
                      ),
                      const Expanded(
                        child: TabBarView(
                          children: [Text('Profile page'), Text('Name page')],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(controller!.index, 1);
    await tester.drag(find.byType(TabBarView), const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(controller!.index, 0);
  });

  testWidgets('all material densities have no idle edge painting or frames', (
    tester,
  ) async {
    for (final tint in [0, 37, 50, 100]) {
      await tester.pumpWidget(
        ChildGlassStyleScope(
          style: GlassStyleSnapshot.forTint(tint),
          child: MaterialApp(
            home: Material(
              child: Center(
                child: NavoGlassFlowSurface(
                  borderRadius: BorderRadius.circular(14),
                  child: const SizedBox(
                    width: 120,
                    height: 44,
                    child: Text('Stable'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.getRect(find.text('Stable'));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(
        find.descendant(
          of: find.byType(GlassMotionFocus),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 10));
      expect(tester.getRect(find.text('Stable')), before);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
