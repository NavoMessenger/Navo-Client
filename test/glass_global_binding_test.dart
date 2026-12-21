import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/chat_scroll_overlays.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/modern_ui.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/profile_actions_bar.dart';
import 'package:navo/settings/appearance_view.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_theme_bridge.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ThemeController theme;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'glassTint.v1': 0,
      'glassStrength': 83,
    });
    theme = ThemeController(await SharedPreferences.getInstance());
  });
  tearDown(() => theme.dispose());
  Widget host(Widget scene, {Brightness brightness = Brightness.light}) =>
      ChangeNotifierProvider.value(
        value: theme,
        child: AnimatedBuilder(
          animation: theme,
          child: MaterialApp(
            theme: ThemeData(
              brightness: brightness,
              extensions: [
                brightness == Brightness.light
                    ? AppColors.light
                    : AppColors.dark,
              ],
            ),
            home: Scaffold(body: scene),
          ),
          builder: (context, child) => glass.LiquidGlassWidgets.wrap(
            theme: buildGlassThemeData(theme.glassStyle),
            brightnessResolver: Theme.maybeBrightnessOf,
            child: child!,
          ),
        ),
      );
  List<glass.LiquidGlassSettings> controlSettings(WidgetTester tester) => [
    tester.widget<glass.GlassSwitch>(find.byType(glass.GlassSwitch)).settings!,
    tester.widget<glass.GlassSlider>(find.byType(glass.GlassSlider)).settings!,
  ];

  for (final brightness in Brightness.values) {
    testWidgets(
      'mounted search and reading surfaces follow tint in $brightness',
      (tester) async {
        final changes = <String>[];
        late Color canvas;
        late Color elevated;
        late glass.LiquidGlassSettings overlay;
        final scene = Column(
          children: [
            const SearchPill(placeholder: 'Find a conversation'),
            NavoSearchField(
              placeholder: 'Find a contact',
              onChanged: changes.add,
            ),
            Builder(
              builder: (context) {
                elevated = opaqueSurfaceColor(context, elevated: true);
                canvas = opaqueSurfaceColor(context);
                overlay = overlayGlassSettings(context);
                return const SizedBox.shrink();
              },
            ),
          ],
        );
        await tester.pumpWidget(host(scene, brightness: brightness));
        await tester.pumpAndSettle();

        List<Color> fieldFills() =>
            find.byType(NavoSearchSurface).evaluate().map((element) {
              final box = tester.widget<DecoratedBox>(
                find
                    .descendant(
                      of: find.byWidget(element.widget),
                      matching: find.byType(DecoratedBox),
                    )
                    .first,
              );
              return (box.decoration as BoxDecoration).color!;
            }).toList();

        Color fieldHint() => tester
            .widget<TextField>(find.byType(TextField))
            .decoration!
            .hintStyle!
            .color!;
        final before = fieldFills();
        final beforeHint = fieldHint();
        final beforeElevated = elevated;
        final beforeOverlay = overlay.glassColor;
        final beforeCanvas = canvas;
        await tester.enterText(find.byType(TextField), 'Navo');
        theme.glassTint = 100;
        await tester.pumpAndSettle();
        final after = fieldFills();
        expect(before, hasLength(2));
        expect(before.first, before.last);
        expect(after.first, after.last);
        expect(after.first, isNot(before.first));
        expect(before.first.a, closeTo(.86, .001));
        expect(after.first.a, 1);
        final worstCaseWallpaper = brightness == Brightness.light
            ? Colors.black
            : Colors.white;
        expect(
          contrastRatio(
            beforeHint,
            compositeSurfaceColor(before.first, worstCaseWallpaper),
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(elevated, isNot(beforeElevated));
        expect(elevated.a, 1);
        expect(overlay.glassColor, isNot(beforeOverlay));
        expect(overlay.blur, 0);
        expect(canvas, beforeCanvas);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('Navo'), findsOneWidget);
        expect(changes, ['Navo']);
        final fieldState = tester.state(find.byType(EditableText));
        theme.glassTint = 0;
        theme.glassPerformanceMode = GlassPerformanceMode.effects;
        await tester.pumpAndSettle();
        final effectsFill = fieldFills().first;
        final effectsHint = fieldHint();

        theme.glassPerformanceMode = GlassPerformanceMode.powerSave;
        await tester.pumpAndSettle();
        final powerSaveFill = fieldFills().first;

        expect(effectsFill.a, lessThan(before.first.a));
        expect(powerSaveFill.a, greaterThan(before.first.a));
        for (final (fill, hint) in [
          (effectsFill, effectsHint),
          (powerSaveFill, fieldHint()),
        ]) {
          expect(
            contrastRatio(
              hint,
              compositeSurfaceColor(fill, worstCaseWallpaper),
            ),
            greaterThanOrEqualTo(4.5),
          );
        }
        expect(tester.state(find.byType(EditableText)), same(fieldState));
        expect(find.text('Navo'), findsOneWidget);
        expect(changes, ['Navo']);
        theme.flushGlassTint();
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('settings row and upstream slider receive live material settings', (
    tester,
  ) async {
    bool? changed;
    // Keep this exact child mounted, as in the production root AnimatedBuilder.
    final scene = Column(
      children: [
        SettingsCard(
          children: [
            SettingsSwitchRow(
              title: 'Enable notifications',
              value: false,
              onChanged: (v) => changed = v,
            ),
          ],
        ),
        NavoGlassSlider(value: .5, onChanged: (_) {}),
      ],
    );
    await tester.pumpWidget(host(scene));
    await tester.pumpAndSettle();
    for (final settings in controlSettings(tester)) {
      expect(settings.glassColor.a, closeTo(.86, .001));
      expect(settings.blur, 0);
      expect(settings.frost, 0);
    }
    theme.glassTint = 100;
    await tester.pumpAndSettle();
    for (final settings in controlSettings(tester)) {
      expect(settings.glassColor.a, closeTo(1, .001));
      expect(settings.blur, 0);
      expect(settings.frost, 0);
    }
    await tester.tap(find.text('Enable notifications'));
    await tester.pumpAndSettle();
    expect(changed, isTrue);
    expect(theme.glassStrength, 83);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
    theme.flushGlassTint();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Display has 11 switches without folder and search toggles', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(700, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(host(const DisplaySettingsView()));
    await tester.pumpAndSettle();
    final switches = tester.widgetList<NavoGlassSwitch>(
      find.byType(NavoGlassSwitch),
    );
    expect(switches.map((toggle) => toggle.value), [
      false, false, // Circular group avatars and hidden sidebar phone.
      true, true, true, true, true, // Chat.
      true, true, // Chat list.
      true, false, // Count chats, no 99+ cap.
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat jump counts follow the display switch while mounted', (
    tester,
  ) async {
    var jumps = 0;
    await tester.pumpWidget(
      host(
        Stack(
          children: [
            Positioned(
              right: 16,
              bottom: 8,
              child: Column(
                children: [
                  ChatJumpToMentionButton(badgeCount: 99, onTap: () {}),
                  ChatJumpToMentionButton(
                    reaction: true,
                    badgeCount: 100,
                    onTap: () {},
                  ),
                  ChatJumpToBottomButton(
                    badgeCount: 1234567890,
                    onTap: () => jumps++,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final jump = find.byType(ChatJumpToBottomButton);
    final original = tester.getRect(jump);
    expect(find.text('99'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    final exact = find.text('1234567890');
    expect(exact, findsOneWidget);
    expect(
      tester.getTopRight(exact).dx,
      lessThanOrEqualTo(original.right + 16),
    );

    theme.capUnreadBadgeAt99 = true;
    await tester.pump();
    expect(find.text('99'), findsOneWidget);
    expect(find.text('99+'), findsNWidgets(2));
    expect(tester.getRect(jump), original);
    await tester.tap(jump);
    expect(jumps, 1);

    theme.capUnreadBadgeAt99 = false;
    await tester.pump();
    expect(find.text('99+'), findsNothing);
    expect(find.text('100'), findsOneWidget);
    expect(exact, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'actual chat jump controls and profile actions update without reopening',
    (tester) async {
      var jumps = 0;
      ProfileActionKind? action;
      final scene = Column(
        children: [
          Row(
            children: [
              ChatJumpToBottomButton(onTap: () => jumps++),
              ChatJumpToMentionButton(onTap: () => jumps++),
            ],
          ),
          ProfileActionsBar(
            actions: const [
              ProfileActionSpec(
                kind: ProfileActionKind.message,
                labelKey: 'Message',
                icon: HeroAppIcons.comment,
              ),
            ],
            onAction: (v) => action = v,
          ),
        ],
      );
      await tester.pumpWidget(host(scene));
      await tester.pumpAndSettle();
      final before = tester
          .widgetList<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .map((e) => e.settings!.glassColor.a)
          .toList();
      expect(before, hasLength(3));
      expect(before.every((a) => (a - .86).abs() < .001), isTrue);
      theme.glassTint = 100;
      await tester.pumpAndSettle();
      final after = tester
          .widgetList<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .map((e) => e.settings!.glassColor.a)
          .toList();
      expect(after.every((a) => a == 1), isTrue);
      await tester.tap(find.byType(ChatJumpToBottomButton));
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(jumps, 1);
      expect(action, ProfileActionKind.message);
      expect(tester.takeException(), isNull);
      theme.flushGlassTint();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reading ownership does not turn nested controls into fixed Material buttons',
    (tester) async {
      await tester.pumpWidget(
        host(
          OpaqueGlassContent(
            child: Column(
              children: [
                NavoGlassButton(label: 'Action', onPressed: () {}),
                NavoGlassIconButton(
                  icon: const Icon(Icons.more_horiz),
                  onPressed: () {},
                ),
                NavoGlassSwitchTile(
                  title: const Text('Toggle'),
                  value: false,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(glass.GlassButton), findsWidgets);
      final getColor = () => tester
          .widget<glass.GlassIconButton>(find.byType(glass.GlassIconButton))
          .settings!
          .glassColor
          .a;
      expect(getColor(), closeTo(.86, .001));
      theme.glassTint = 100;
      await tester.pumpAndSettle();
      expect(getColor(), closeTo(1, .001));
      expect(tester.takeException(), isNull);
      theme.flushGlassTint();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'disabled shared switch stays disabled while its material updates',
    (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          const Center(
            child: NavoGlassSwitch(
              value: true,
              onChanged: null,
              semanticLabel: 'Disabled toggle',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<glass.GlassSwitch>(find.byType(glass.GlassSwitch))
            .settings!
            .glassColor
            .a,
        closeTo(.86, .001),
      );
      theme.glassTint = 100;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<glass.GlassSwitch>(find.byType(glass.GlassSwitch))
            .settings!
            .glassColor
            .a,
        closeTo(1, .001),
      );
      expect(tester.takeException(), isNull);
      handle.dispose();
      theme.flushGlassTint();
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'independent nested controls retain their lens and full requested density',
    (tester) async {
      await tester.pumpWidget(
        host(
          Center(
            child: glass.GlassContainer(
              useOwnLayer: true,
              quality: glass.GlassQuality.standard,
              settings: const glass.LiquidGlassSettings(
                glassColor: Color(0x44FFFFFF),
              ),
              child: NavoGlassIconButton(
                icon: const Icon(Icons.more_horiz),
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      theme.glassTint = 100;
      await tester.pumpAndSettle();
      final control = find.byType(NavoGlassIconButton);
      final surface = tester.widget<glass.AdaptiveGlass>(
        find
            .descendant(of: control, matching: find.byType(glass.AdaptiveGlass))
            .first,
      );
      expect(surface.settings.glassColor.a, closeTo(1, .001));
      expect(surface.useOwnLayer, isTrue);
      expect(
        find.descendant(
          of: control,
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_VibrancyFill',
          ),
        ),
        findsNothing,
        reason:
            'An independent control must not lose its lens inside a container',
      );
      theme.flushGlassTint();
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'legacy panel helper uses shared optics for floating suggestions',
    (tester) async {
      late glass.LiquidGlassSettings settings;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => glassPanel(
              context,
              semantic: GlassSemantic.overlay,
              child: const Text('Suggestions'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      settings = tester
          .widget<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .settings!;
      expect(settings.blur, 0);
      expect(settings.frost, 0);
      expect(settings.glassColor.a, closeTo(.95, .001));
      theme.glassTint = 100;
      await tester.pumpAndSettle();
      settings = tester
          .widget<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .settings!;
      expect(settings.blur, 0);
      expect(settings.frost, 0);
      expect(settings.glassColor.a, closeTo(1, .001));
      theme.flushGlassTint();
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('legacy compact icon preserves target, tooltip and callback', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      host(
        Center(
          child: NavoGlassIconButton(
            tooltip: 'Edit',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.edit, size: 18),
            onPressed: () => taps++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(NavoGlassIconButton)),
      const Size(44, 44),
    );
    expect(find.byTooltip('Edit'), findsOneWidget);
    await tester.tap(find.byType(NavoGlassIconButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
