import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget host(Widget child) => MaterialApp(
  theme: ThemeData(extensions: [AppColors.light]),
  home: Scaffold(body: Center(child: child)),
);

NavoGlassIconButton action(IconData icon, {VoidCallback? onPressed}) =>
    NavoGlassIconButton(icon: Icon(icon), onPressed: onPressed ?? () {});

List<glass.GlassIconButton> buttons(WidgetTester tester) => tester
    .widgetList<glass.GlassIconButton>(find.byType(glass.GlassIconButton))
    .toList();

void main() {
  testWidgets(
    'action row preserves constrained flex, spacing and RTL geometry',
    (tester) async {
      final children = [
        const SizedBox(key: ValueKey('first'), width: 44, height: 44),
        const Expanded(child: SizedBox(key: ValueKey('flex'), height: 24)),
        const SizedBox(key: ValueKey('last'), width: 30, height: 30),
      ];
      Widget frame(Widget child) =>
          host(SizedBox(width: 300, height: 80, child: child));
      await tester.pumpWidget(
        frame(
          Row(
            spacing: 6,
            textDirection: TextDirection.rtl,
            verticalDirection: VerticalDirection.up,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: children,
          ),
        ),
      );
      final rects = [
        for (final key in ['first', 'flex', 'last'])
          tester.getRect(find.byKey(ValueKey(key))),
      ];
      await tester.pumpWidget(
        frame(
          NavoActionRow(
            spacing: 6,
            textDirection: TextDirection.rtl,
            verticalDirection: VerticalDirection.up,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: children,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect([
        for (final key in ['first', 'flex', 'last'])
          tester.getRect(find.byKey(ValueKey(key))),
      ], rects);
    },
  );

  testWidgets('action wrap preserves narrow layout and run direction', (
    tester,
  ) async {
    final children = [
      for (var i = 0; i < 5; i++)
        SizedBox(key: ValueKey(i), width: 44, height: 44),
    ];
    Widget frame(Widget child) => host(SizedBox(width: 140, child: child));
    await tester.pumpWidget(
      frame(
        Wrap(
          spacing: 4,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          textDirection: TextDirection.rtl,
          verticalDirection: VerticalDirection.up,
          children: children,
        ),
      ),
    );
    final rects = [
      for (var i = 0; i < 5; i++) tester.getRect(find.byKey(ValueKey(i))),
    ];
    await tester.pumpWidget(
      frame(
        NavoActionWrap(
          onMedia: true,
          spacing: 4,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          textDirection: TextDirection.rtl,
          verticalDirection: VerticalDirection.up,
          children: children,
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect([
      for (var i = 0; i < 5; i++) tester.getRect(find.byKey(ValueKey(i))),
    ], rects);
  });

  testWidgets(
    'nested local controls reuse one owner and retain focus on rebuild',
    (tester) async {
      final focus = FocusNode();
      final revision = ValueNotifier(0);
      addTearDown(focus.dispose);
      addTearDown(revision.dispose);
      await tester.pumpWidget(
        host(
          NavoControlBar(
            child: NavoActionRow(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder<int>(
                  valueListenable: revision,
                  builder: (_, value, _) => NavoActionRow(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NavoGlassIconButton(
                        focusNode: focus,
                        icon: Icon(value == 0 ? Icons.add : Icons.close),
                        onPressed: () {},
                      ),
                      action(Icons.search),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
      expect(buttons(tester).map((b) => b.useOwnLayer), [false, false]);
      final owner = tester
          .widget<glass.AdaptiveLiquidGlassLayer>(
            find.byType(glass.AdaptiveLiquidGlassLayer),
          )
          .key;
      focus.requestFocus();
      await tester.pump();
      revision.value++;
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(
        tester
            .widget<glass.AdaptiveLiquidGlassLayer>(
              find.byType(glass.AdaptiveLiquidGlassLayer),
            )
            .key,
        owner,
      );
    },
  );

  testWidgets('media and standard controls keep separate materials', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoControlBar(
          child: NavoActionRow(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(Icons.add),
              NavoActionWrap(
                onMedia: true,
                children: [
                  NavoGlassIconButton.media(
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () {},
                  ),
                  NavoGlassIconButton.media(
                    icon: const Icon(Icons.pause),
                    onPressed: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsNWidgets(2));
    expect(buttons(tester).map((b) => b.useOwnLayer), [false, false, false]);
    final layers = tester
        .widgetList<glass.AdaptiveLiquidGlassLayer>(
          find.byType(glass.AdaptiveLiquidGlassLayer),
        )
        .toList();
    expect(layers[0].settings, isNot(layers[1].settings));
  });

  testWidgets('existing grouped toolbar does not acquire another material', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoGlassControlGroup(
          children: [
            NavoActionRow(
              mainAxisSize: MainAxisSize.min,
              children: [action(Icons.add), action(Icons.search)],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    expect(find.byType(glass.GlassIconButton), findsNothing);
    expect(find.byType(IconButton), findsNWidgets(2));
  });

  testWidgets(
    'app bar groups actions automatically and preserves 8px spacing',
    (tester) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 400,
            height: 56,
            child: NavoGlassAppBar(
              title: const Text('Title'),
              leading: NavoGlassIconButton(
                semantic: GlassSemantic.navigation,
                icon: const Icon(Icons.arrow_back),
                onPressed: () {},
              ),
              actions: [action(Icons.search), action(Icons.more_horiz)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(buttons(tester).map((b) => b.useOwnLayer), [true, false, false]);
      final controls = find.byType(NavoGlassIconButton);
      final first = tester.getRect(controls.at(1));
      final second = tester.getRect(controls.at(2));
      expect(second.left - first.right, 8);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('app bar actions cannot reuse a body material across isolation', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoControlBar(
          child: SizedBox(
            width: 400,
            height: 56,
            child: NavoGlassAppBar(
              title: const Text('Title'),
              actions: [action(Icons.search), action(Icons.more_horiz)],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsNWidgets(2));
    expect(buttons(tester).map((b) => b.useOwnLayer), [false, false]);
  });

  testWidgets('dialog owns a separate material and releases it on close', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => NavoActionRow(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(
                Icons.open_in_new,
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => Dialog(
                    child: NavoActionRow(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        action(
                          Icons.close,
                          onPressed: () => Navigator.of(dialogContext).pop(),
                        ),
                        action(Icons.search),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final owner = tester
        .widget<glass.AdaptiveLiquidGlassLayer>(
          find.byType(glass.AdaptiveLiquidGlassLayer),
        )
        .key;
    await tester.tap(find.byIcon(Icons.open_in_new));
    await tester.pumpAndSettle();
    final layers = tester
        .widgetList<glass.AdaptiveLiquidGlassLayer>(
          find.byType(glass.AdaptiveLiquidGlassLayer),
        )
        .toList();
    expect(layers, hasLength(2));
    expect(layers.map((l) => l.key).toSet(), hasLength(2));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    expect(
      tester
          .widget<glass.AdaptiveLiquidGlassLayer>(
            find.byType(glass.AdaptiveLiquidGlassLayer),
          )
          .key,
      owner,
    );
  });
  testWidgets('material ownership changes retain the focused control', (
    tester,
  ) async {
    final media = ValueNotifier(false);
    final focus = FocusNode();
    addTearDown(media.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      host(
        ValueListenableBuilder<bool>(
          valueListenable: media,
          builder: (_, value, _) => NavoSharedIconGlass(
            semantic: value
                ? GlassSemantic.mediaControl
                : GlassSemantic.control,
            child: NavoActionRow(
              mainAxisSize: MainAxisSize.min,
              children: [
                NavoGlassIconButton(
                  focusNode: focus,
                  icon: const Icon(Icons.add),
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    focus.requestFocus();
    await tester.pump();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    media.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsNWidgets(2));
    expect(focus.hasFocus, isTrue);
    media.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });
  for (final brightness in Brightness.values) {
    testWidgets('common NavHeader shares its actions in $brightness', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      var back = 0;
      var trailing = 0;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(
              brightness: brightness,
              extensions: [
                brightness == Brightness.dark
                    ? AppColors.dark
                    : AppColors.light,
              ],
            ),
            home: Scaffold(
              body: SizedBox(
                width: 400,
                child: NavHeader(
                  title: 'Title',
                  onBack: () => back++,
                  trailingIcon: Icons.search,
                  onTrailing: () => trailing++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(buttons(tester).map((b) => b.useOwnLayer), [false, false]);
      expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
      await tester.tap(find.byType(NavoGlassIconButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(NavoGlassIconButton).last);
      await tester.pumpAndSettle();
      expect(back, 1);
      expect(trailing, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
