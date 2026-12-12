import 'dart:async';

import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ads/owner_ad_card.dart';
import 'package:navo/chat/document_file_row.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/components/modern_ui.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/pill_input_field.dart';
import 'package:navo/components/proxy_connection_button.dart';
import 'package:navo/components/toast.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Widget> host(
  Widget child, {
  bool reduced = false,
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
  Brightness brightness = Brightness.light,
}) async {
  SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
  final prefs = await SharedPreferences.getInstance();
  return ChangeNotifierProvider(
    create: (_) => ThemeController(prefs),
    child: MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      darkTheme: ThemeData.dark().copyWith(extensions: [AppColors.dark]),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduced,
          textScaler: TextScaler.linear(scale),
        ),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets(
    'desktop row keeps one rounded boundary for hover press focus and disabled',
    (tester) async {
      const hover = Color(0x33445566);
      await tester.pumpWidget(
        await host(
          Center(
            child: SizedBox(
              width: 280,
              child: DesktopClickable.row(
                hoverColor: hover,
                onTap: () {},
                child: const SizedBox(height: 52, child: Text('Row')),
              ),
            ),
          ),
          reduced: true,
        ),
      );

      BoxDecoration decoration() =>
          tester
                  .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                  .decoration!
              as BoxDecoration;
      BoxDecoration? foreground() =>
          tester
                  .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                  .foregroundDecoration
              as BoxDecoration?;

      expect(decoration().borderRadius, DesktopRowStyle.borderRadius);
      expect(decoration().color, isNull);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Row')));
      await tester.pump();
      expect(decoration().color, hover);
      expect(decoration().borderRadius, DesktopRowStyle.borderRadius);

      await mouse.down(tester.getCenter(find.text('Row')));
      await tester.pump();
      expect(decoration().borderRadius, DesktopRowStyle.borderRadius);
      await mouse.up();

      await mouse.moveTo(const Offset(799, 599));
      await tester.pump();
      expect(decoration().color, isNull);

      tester
          .widget<FocusableActionDetector>(find.byType(FocusableActionDetector))
          .onShowFocusHighlight!(true);
      await tester.pump();
      expect(foreground()?.borderRadius, DesktopRowStyle.borderRadius);

      await tester.pumpWidget(
        await host(
          DesktopClickable.row(
            enabled: false,
            hoverColor: hover,
            onTap: () {},
            child: const SizedBox(height: 52, child: Text('Disabled row')),
          ),
          reduced: true,
        ),
      );
      await mouse.moveTo(tester.getCenter(find.text('Disabled row')));
      await tester.pump();
      expect(decoration().borderRadius, DesktopRowStyle.borderRadius);
      expect(decoration().color, isNull);
      await mouse.removePointer();
    },
  );
  testWidgets('shared settings rows cannot omit the desktop row shape', (
    tester,
  ) async {
    await tester.pumpWidget(
      await host(
        Column(
          children: [
            NavigationRow(title: const Text('Navigate'), onTap: () {}),
            SettingsSwitchRow(title: 'Switch', value: false, onChanged: (_) {}),
          ],
        ),
        reduced: true,
        direction: TextDirection.rtl,
        brightness: Brightness.dark,
      ),
    );
    final clickables = tester.widgetList<DesktopClickable>(
      find.byType(DesktopClickable),
    );
    expect(clickables, hasLength(2));
    for (final clickable in clickables) {
      expect(clickable.borderRadius, DesktopRowStyle.borderRadius);
    }
  });
  testWidgets('shared clickable supports keyboard and disabled state', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      await host(
        DesktopClickable(onTap: () => taps++, child: const Text('Action')),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 2);
    await tester.pumpWidget(
      await host(
        DesktopClickable(
          enabled: false,
          onTap: () => taps++,
          child: const Text('Action'),
        ),
      ),
    );
    await tester.tap(find.text('Action'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 2);
  });
  testWidgets('settings toggle has one keyboard stop and changes once', (
    tester,
  ) async {
    var changes = 0;
    var value = false;
    await tester.pumpWidget(
      await host(
        StatefulBuilder(
          builder: (context, update) => Column(
            children: [
              SettingsSwitchRow(
                title: 'Toggle',
                value: value,
                onChanged: (next) => update(() {
                  value = next;
                  changes++;
                }),
              ),
              TextButton(onPressed: () {}, child: const Text('Next')),
            ],
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(value, isTrue);
    expect(changes, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(changes, 1);
  });
  testWidgets('legacy action wrappers keep callbacks through shared controls', (
    tester,
  ) async {
    var primary = 0;
    var ghost = 0;
    var ad = 0;
    await tester.pumpWidget(
      await host(
        Column(
          children: [
            PrimaryButton(label: 'Continue', onPressed: () => primary++),
            GhostButton(label: 'Cancel', onPressed: () => ghost++),
            OwnerAdBreathingLight(onTap: () => ad++),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Continue'));
    await tester.tap(find.text('Cancel'));
    await tester.tap(find.byType(OwnerAdBreathingLight));
    await tester.pumpAndSettle();
    expect([primary, ghost, ad], [1, 1, 1]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
  testWidgets('nested text input keeps typing and submit behavior', (
    tester,
  ) async {
    var taps = 0;
    var submits = 0;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      await host(
        DesktopClickable(
          onTap: () => taps++,
          child: TextField(
            controller: controller,
            onSubmitted: (_) => submits++,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'two words');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(controller.text, 'two words');
    expect(submits, 1);
    expect(taps, 0);
  });
  testWidgets('settings rows grow for long RTL text and large font', (
    tester,
  ) async {
    await tester.pumpWidget(
      await host(
        Center(
          child: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsRow(
                  title: 'A very long setting title that must remain readable',
                  value: 'Long value',
                  onTap: () {},
                ),
                SettingsSwitchRow(
                  title: 'A very long switch title that must remain readable',
                  value: false,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
        scale: 1.4,
        direction: TextDirection.rtl,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(SettingsRow)).height,
      greaterThan(AppMetric.settingsRowHeight),
    );
    expect(
      tester.getSize(find.byType(SettingsSwitchRow)).height,
      greaterThan(AppMetric.settingsRowHeight),
    );
  });
  testWidgets('navigation rows fill settings cards and align chevrons', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      await host(
        Center(
          child: SizedBox(
            width: 600,
            child: SettingsCard(
              children: [
                SettingsRow(title: 'Plain', onTap: () => taps++),
                NavigationRow(
                  leading: const Icon(Icons.settings),
                  title: const Text('Detailed'),
                  subtitle: const Text('Supporting text'),
                  trailing: const Text('Value'),
                  onTap: () => taps++,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final cardRect = tester.getRect(find.byType(SettingsCard));
    final clickables = find.byType(DesktopClickable);
    expect(clickables, findsNWidgets(2));
    expect(tester.getSize(clickables.at(0)).width, 568);
    expect(tester.getSize(clickables.at(1)).width, 568);

    final chevrons = find.byKey(const ValueKey('navigation-row-chevron'));
    expect(chevrons, findsNWidgets(2));
    final chevronRects = [
      tester.getRect(chevrons.at(0)),
      tester.getRect(chevrons.at(1)),
    ];
    expect(chevronRects[0].right, chevronRects[1].right);
    expect(
      cardRect.right - chevronRects[0].right,
      16 + AppMetric.settingsTrailingInset,
    );

    await tester.tapAt(Offset(cardRect.right - 24, chevronRects[0].center.dy));
    expect(taps, 1);
  });
  testWidgets('navigation row supports disabled, hidden and RTL disclosures', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      await host(
        SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NavigationRow(
                title: const Text('Disabled'),
                enabled: false,
                onTap: () => taps++,
              ),
              NavigationRow(
                title: const Text('No disclosure'),
                showChevron: false,
                onTap: () => taps++,
              ),
            ],
          ),
        ),
        direction: TextDirection.rtl,
      ),
    );

    final rows = find.byType(NavigationRow);
    expect(rows, findsNWidgets(2));
    expect(tester.getSize(rows.first).width, 320);
    final chevrons = find.byKey(const ValueKey('navigation-row-chevron'));
    expect(chevrons, findsOneWidget);
    expect(
      tester.widget<AppIcon>(chevrons).icon,
      same(HeroAppIcons.chevronLeft),
    );
    await tester.tap(find.text('Disabled'));
    expect(taps, 0);
    await tester.tap(find.text('No disclosure'));
    expect(taps, 1);
  });
  testWidgets('search clear tracks programmatic controller changes', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var clears = 0;
    await tester.pumpWidget(
      await host(
        SearchPill(
          placeholder: 'Search',
          filled: true,
          controller: controller,
          onClear: () {
            clears++;
            controller.clear();
          },
        ),
      ),
    );
    expect(find.byTooltip('Delete'), findsNothing);
    controller.text = 'query';
    await tester.pump();
    expect(find.byTooltip('Delete'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(controller.text, '');
    expect(clears, 1);
  });
  testWidgets('password reveal preserves original controller value', (
    tester,
  ) async {
    final controller = ObscuringController()..text = 'aB 123';
    addTearDown(controller.dispose);
    final original = controller.value;
    await tester.pumpWidget(
      await host(
        PillInputField(
          systemImage: Icons.lock,
          placeholder: 'Password',
          controller: controller,
          secure: true,
        ),
        scale: 1.4,
      ),
    );
    expect(controller.reveal, isFalse);
    expect(
      tester.getSize(find.byType(NavoGlassIconButton)).shortestSide,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.byType(NavoGlassIconButton));
    await tester.pump();
    expect(controller.reveal, isTrue);
    expect(controller.value, original);
    expect(tester.takeException(), isNull);
  });
  testWidgets('disabled glass switch exposes a real disabled control', (
    tester,
  ) async {
    await tester.pumpWidget(
      await host(
        const NavoGlassSwitch(
          value: true,
          onChanged: null,
          semanticLabel: 'Disabled',
        ),
      ),
    );
    final handle = tester.ensureSemantics();
    final data = tester
        .getSemantics(find.byType(NavoGlassSwitch))
        .getSemanticsData();
    expect(data.hasFlag(ui.SemanticsFlag.hasEnabledState), isTrue);
    expect(data.hasFlag(ui.SemanticsFlag.isEnabled), isFalse);
    expect(data.hasAction(ui.SemanticsAction.tap), isFalse);
    await tester.tap(find.byType(NavoGlassSwitch), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavoGlassSwitch>(find.byType(NavoGlassSwitch)).value,
      isTrue,
    );
    handle.dispose();
  });
  testWidgets('proxy reduced motion leaves no continuous frames', (
    tester,
  ) async {
    await tester.pumpWidget(
      await host(
        ProxyConnectionButton(proxyEnabled: true, onTap: () {}),
        reduced: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
  testWidgets('toast reduced motion expires and early disposal is safe', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      await host(
        Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
        reduced: true,
      ),
    );
    showToast(ctx, 'Saved', visibleFor: const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 101));
    await tester.pump();
    expect(find.text('Saved'), findsNothing);
    showToast(ctx, 'Another');
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
  testWidgets('file progress dismisses its own route below a newer overlay', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      await host(
        Builder(
          builder: (context) {
            ctx = context;
            return const Text('Home');
          },
        ),
        reduced: true,
      ),
    );
    final finish = Completer<int>();
    final pending = runWithOpenFileFeedback(ctx, () => finish.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final navigator = Navigator.of(ctx);
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('New route')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    finish.complete(7);
    await tester.pumpAndSettle();
    expect(await pending, 7);
    expect(find.text('New route'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });
}
