import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/confirm_dialog.dart';
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/components/navo_glass_dialog.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_motion_coordinator.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<Widget> host(
    Widget child, {
    bool reduced = false,
    double keyboard = 0,
  }) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    return ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            highContrast: true,
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: child!,
        ),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('keyboard inset is consumed once and content owns its list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(380, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    double? childInset;
    await tester.pumpWidget(
      await host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showGlassSheet<void>(
              context: context,
              scrollMode: OverlayScrollMode.content,
              builder: (ctx) {
                childInset = MediaQuery.viewInsetsOf(ctx).bottom;
                return SizedBox(
                  height: 600,
                  child: Column(
                    children: [
                      const Expanded(
                        child: SingleChildScrollView(
                          child: Text('Editable body'),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                );
              },
            ),
            child: const Text('Open'),
          ),
        ),
        keyboard: 300,
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(childInset, 0);
    expect(tester.getRect(find.text('Save')).bottom, lessThan(500));
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'twenty overlay cycles release the light lease and schedule no idle frames',
    (tester) async {
      await tester.pumpWidget(
        await host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showNavoGlassActionSheet<int>(
                context: context,
                actions: const [NavoGlassAction(label: 'Pick', value: 1)],
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(GlassLightArbiter.shared.value, isNotNull);
        await tester.tap(find.text('Pick'));
        await tester.pumpAndSettle();
        expect(GlassLightArbiter.shared.value, isNull);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'power-save dialog is plain, long body scrolls, actions stay reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool? result;
      await tester.pumpWidget(
        await host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await confirmDialog(
                  context,
                  title: 'Delete?',
                  message: List.filled(100, 'Long explanation').join('\n'),
                  confirmText: 'Delete permanently',
                  cancelText: 'Keep this item',
                  destructive: true,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(glass.GlassContainer), findsNothing);
      expect(find.byType(glass.GlassContainer), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        tester.getRect(find.text('Delete permanently')).bottom,
        lessThan(600),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Keep this item'));
      await tester.pumpAndSettle();
      expect(result, false);
      expect(GlassLightArbiter.shared.value, isNull);
    },
  );

  testWidgets(
    'typed menu result and legacy callbacks execute only after route close',
    (tester) async {
      var callback = 0;
      int? selection;
      await tester.pumpWidget(
        await host(
          GlassPopupMenu<int>(
            trigger: const Text('Menu'),
            onSelected: (value) => selection = value,
            items: [
              const NavoMenuItem(title: 'Choose', value: 7),
              glass.GlassMenuItem(
                title: 'Callback',
                onTap: () {
                  expect(GlassLightArbiter.shared.value, isNull);
                  callback++;
                },
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      expect(selection, 7);
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Callback'));
      await tester.pumpAndSettle();
      expect(callback, 1);
      expect(find.byType(glass.GlassContainer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'non-dismissible sheet blocks Escape; explicit result still closes',
    (tester) async {
      int? result;
      await tester.pumpWidget(
        await host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showGlassSheet<int>(
                  context: context,
                  isDismissible: false,
                  scrollMode: OverlayScrollMode.content,
                  builder: (ctx) => SizedBox(
                    height: 150,
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(3),
                      child: const Text('Done'),
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
          reduced: true,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(result, 3);
      expect(GlassLightArbiter.shared.value, isNull);
    },
  );
  testWidgets(
    'builder dialogs return typed results without a nested Dialog shell',
    (tester) async {
      int? result;
      await tester.pumpWidget(
        await host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showNavoGlassDialog<int>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Shared dialog'),
                    content: const Text('Readable body'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(7),
                        child: const Text('Confirm result'),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('Show builder dialog'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show builder dialog'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.text('Confirm result'));
      await tester.pumpAndSettle();
      expect(result, 7);
      expect(GlassLightArbiter.shared.value, isNull);
    },
  );
}
