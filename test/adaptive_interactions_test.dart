import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/page_transitions.dart';
import 'package:navo/chats/chat_list_view.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/overlay_frame.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/theme/app_theme.dart';

Widget host(Widget child, {TargetPlatform platform = TargetPlatform.android}) =>
    MaterialApp(
      theme: ThemeData(platform: platform, extensions: [AppColors.light]),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets(
    'interrupting an opening sheet preserves its position and result',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(const Text('Open')));
      final future = showOverlayRoute<int>(
        context: tester.element(find.text('Open')),
        builder: (_) =>
            const SizedBox(height: 220, child: Center(child: Text('Inside'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final inside = find.text('Inside');
      final y = tester.getCenter(inside).dy;
      Navigator.of(tester.element(inside)).pop(42);
      await tester.pump();
      expect(tester.getCenter(inside).dy, closeTo(y, 1));
      await tester.pumpAndSettle();
      expect(await future, 42);
      expect(inside, findsNothing);
    },
  );

  testWidgets(
    'touch swipe can cancel, close through updates and dispatch once',
    (tester) async {
      int? open;
      var actions = 0;
      var taps = 0;
      late StateSetter update;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return SizedBox(
                width: 320,
                height: 82,
                child: ChatSwipeRow(
                  rowId: 1,
                  openRowId: open,
                  onOpenChanged: (id) => setState(() => open = id),
                  onTap: () => taps++,
                  actions: [
                    SwipeActionItem(
                      title: 'Pin',
                      color: Colors.blue,
                      onTap: () => actions++,
                    ),
                  ],
                  child: const ColoredBox(
                    color: Colors.white,
                    child: Center(child: Text('Chat')),
                  ),
                ),
              );
            },
          ),
        ),
      );
      final row = find.text('Chat');
      final start = tester.getCenter(row);
      Future<TestGesture> swipe() async {
        final drag = await tester.startGesture(start);
        await drag.moveBy(const Offset(-25, 0));
        await tester.pump();
        await drag.moveBy(const Offset(-52, 0));
        await tester.pump();
        return drag;
      }

      final cancelled = await swipe();
      expect(find.text('Pin'), findsOneWidget);
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(open, isNull);
      expect(tester.getCenter(row), start);
      await (await swipe()).up();
      await tester.pumpAndSettle();
      expect(open, 1);
      expect(tester.getCenter(row).dx, start.dx - 80);
      await tester.tap(row);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        update(() {});
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Pin'), findsNothing);
      expect(tester.getCenter(row), start);
      expect(taps, 0);
      await (await swipe()).up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      expect(actions, 1);
      expect(open, isNull);
      expect(tester.getCenter(row), start);
      await tester.tap(row);
      expect(taps, 1);
    },
  );

  test(
    'keyboard navigation scrolls only enough to reveal the highlighted chat',
    () {
      double? reveal(double top) => chatRevealOffset(
        rowTop: top,
        rowHeight: 64,
        bottomInset: 20,
        metrics: FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 800,
          pixels: 100,
          viewportDimension: 300,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 2,
        ),
      );
      expect(reveal(110), isNull);
      expect(reveal(316), isNull);
      expect(reveal(322.5), 106.5);
      expect(reveal(64.5), 64.5);
      expect(reveal(1100), 800);
    },
  );

  testWidgets(
    'desktop keeps one thumb per controller and reduced motion scrolls immediately',
    (tester) async {
      final outer = ScrollController();
      final inner = ScrollController();
      await tester.pumpWidget(
        host(
          ScrollConfiguration(
            behavior: const DesktopScrollBehavior(),
            child: Scrollbar(
              controller: outer,
              child: ListView(
                controller: outer,
                children: [
                  SizedBox(
                    height: 140,
                    child: ListView.builder(
                      controller: inner,
                      itemCount: 30,
                      itemBuilder: (_, i) => Text('Item $i'),
                    ),
                  ),
                  const SizedBox(height: 1000),
                ],
              ),
            ),
          ),
          platform: TargetPlatform.windows,
        ),
      );
      if (isDesktopPlatform) {
        expect(find.byType(Scrollbar), findsNWidgets(2));
        expect(
          tester
              .widgetList<Scrollbar>(find.byType(Scrollbar))
              .map((s) => s.controller),
          unorderedEquals([outer, inner]),
        );
      }
      await tester.pumpWidget(
        host(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: ListView(
              controller: outer,
              children: const [SizedBox(height: 1500)],
            ),
          ),
        ),
      );
      AppMotion.scrollTo(
        tester.element(find.byType(ListView)),
        outer,
        350,
        duration: AppDuration.fast,
      );
      expect(outer.offset, 350);
      await tester.pumpWidget(const SizedBox());
      outer.dispose();
      inner.dispose();
    },
  );

  testWidgets('wide rows keep their geometry and accept keypad activation', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        DesktopClickable.row(
          onTap: () => calls++,
          child: const SizedBox(width: 600, height: 48, child: Text('Row')),
        ),
        platform: TargetPlatform.windows,
      ),
    );
    final row = find.text('Row');
    final before = tester.getTopLeft(row);
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getTopLeft(row), before);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    expect(calls, 1);
  });
  testWidgets(
    'dragging releases glass press before lift and secondary clicks do not press',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        host(NavoGlassButton(label: 'Go', onPressed: () => calls++)),
      );
      await tester.pumpAndSettle();
      bool pressed() => tester
          .widgetList<AnimatedScale>(find.byType(AnimatedScale))
          .any((s) => s.scale < 1);
      final pos = tester.getCenter(find.text('Go'));
      final touch = await tester.startGesture(pos);
      await tester.pump();
      expect(pressed(), isTrue);
      await touch.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(pressed(), isFalse);
      await touch.cancel();
      final mouse = await tester.startGesture(
        pos,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(pressed(), isFalse);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(calls, 0);
    },
  );
  testWidgets(
    'search keeps editor focused and ignores caret-only changes across controller swaps',
    (tester) async {
      final first = TextEditingController(text: 'alpha');
      final second = TextEditingController();
      final focus = FocusNode();
      final changes = <String>[];
      Widget search(TextEditingController c) => host(
        NavoSearchField(
          placeholder: 'Search',
          controller: c,
          focusNode: focus,
          onChanged: changes.add,
        ),
        platform: TargetPlatform.macOS,
      );
      await tester.pumpWidget(search(first));
      focus.requestFocus();
      await tester.pumpAndSettle();
      final initial = tester.widget<NavoSearchSurface>(
        find.byType(NavoSearchSurface),
      );
      first.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();
      expect(
        tester.widget<NavoSearchSurface>(find.byType(NavoSearchSurface)),
        same(initial),
      );
      await tester.tap(
        find.byType(DesktopClickable),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(changes, ['']);
      expect(focus.hasFocus, isTrue);
      await tester.pumpWidget(search(second));
      first.text = 'unused';
      await tester.pump();
      expect(find.byType(DesktopClickable), findsNothing);
      second.text = 'new';
      await tester.pump();
      expect(find.byType(DesktopClickable), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      focus.dispose();
      first.dispose();
      second.dispose();
    },
  );
  testWidgets('RTL horizontal route enters from leading edge', (tester) async {
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (ctx) => const NavoSlidePageTransitionsBuilder()
                  .buildTransitions<void>(
                    MaterialPageRoute<void>(builder: (_) => const SizedBox()),
                    ctx,
                    const AlwaysStoppedAnimation(.1),
                    kAlwaysDismissedAnimation,
                    const SizedBox(key: Key('page'), width: 200, height: 50),
                  ),
            ),
          ),
        ),
        platform: TargetPlatform.windows,
      ),
    );
    expect(tester.getCenter(find.byKey(const Key('page'))).dx, lessThan(400));
  });
  for (final up in [false, true]) {
    testWidgets(
      'menu starts on enabled edge using arrow up=$up and fits above keyboard',
      (tester) async {
        tester.view.viewInsets = FakeViewPadding(
          bottom: 260 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          host(const Text('Open'), platform: TargetPlatform.windows),
        );
        final selection = showGlassPopupMenu<int>(
          context: tester.element(find.text('Open')),
          position: const RelativeRect.fromLTRB(100, 560, 600, 20),
          items: [
            const NavoMenuItem(title: 'Disabled', value: -1, enabled: false),
            for (var i = 0; i < 10; i++)
              NavoMenuItem(title: 'Item $i', value: i),
          ],
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(
          up ? LogicalKeyboardKey.arrowUp : LogicalKeyboardKey.arrowDown,
        );
        await tester.pumpAndSettle();
        final target = find.text(up ? 'Item 9' : 'Item 0');
        expect(tester.getTopLeft(target).dy, greaterThanOrEqualTo(8));
        expect(tester.getBottomLeft(target).dy, lessThanOrEqualTo(332));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Item 0'), findsNothing);
        expect(await selection, up ? 9 : 0);
      },
    );
  }
}
