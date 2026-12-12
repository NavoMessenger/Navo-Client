import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/modern_ui.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/settings/feature_settings_view.dart';
import 'package:navo/settings/repeat_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Widget> host(
  Widget child, {
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
}) async {
  SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
  final prefs = await SharedPreferences.getInstance();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => ThemeController(prefs)),
      ChangeNotifierProvider.value(value: RepeatController.shared),
    ],
    child: MaterialApp(
      theme: ThemeData(
        fontFamily: 'NavoTestFont',
        extensions: [AppColors.light],
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets(
    'shared search preserves editing, submission, and one clear callback',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final changes = <String>[];
      final submissions = <String>[];
      var clears = 0;
      await tester.pumpWidget(
        await host(
          NavoSearchField(
            placeholder: 'Search',
            controller: controller,
            onChanged: changes.add,
            onSubmitted: submissions.add,
            onClear: () {
              clears++;
              controller.clear();
            },
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'Navo');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      expect(changes, ['Navo']);
      expect(submissions, ['Navo']);
      await tester.pump();
      await tester.tap(find.byTooltip('Delete'));
      expect(controller.text, '');
      expect(clears, 1);
      expect(changes, [
        'Navo',
      ], reason: 'An explicit clear callback owns its feature behavior');
    },
  );

  testWidgets(
    'uncontrolled search can clear and remains disabled when requested',
    (tester) async {
      final changes = <String>[];
      await tester.pumpWidget(
        await host(
          NavoSearchField(placeholder: 'Search', onChanged: changes.add),
        ),
      );
      await tester.enterText(find.byType(TextField), 'query');
      await tester.pump();
      await tester.tap(find.byTooltip('Delete'));
      expect(changes, ['query', '']);
      await tester.pumpWidget(
        await host(
          NavoSearchField(
            placeholder: 'Disabled',
            controller: TextEditingController(text: 'locked'),
            enabled: false,
          ),
        ),
      );
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(find.byTooltip('Delete'), findsNothing);
    },
  );

  testWidgets(
    'legacy search cancel clears, unfocuses, and preserves callback order',
    (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      final events = <String>[];
      await tester.pumpWidget(
        await host(
          NavoGlassSearchBar(
            controller: controller,
            focusNode: focus,
            showsCancelButton: true,
            onCancel: () => events.add('cancel'),
            onChanged: (value) => events.add('changed:$value'),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'query');
      expect(focus.hasFocus, isTrue);
      events.clear();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(controller.text, '');
      expect(focus.hasFocus, isFalse);
      expect(events, ['cancel', 'changed:']);
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      'scaled narrow header and search keep actions available in $direction',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var back = 0, filter = 0;
        await tester.pumpWidget(
          await host(
            Column(
              children: [
                NavoPageHeader(
                  title: const Text('A deliberately long page title'),
                  subtitle: const Text('A long secondary line'),
                  leading: NavoGlassIconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => back++,
                  ),
                  trailing: NavoGlassIconButton(
                    icon: const Icon(Icons.filter_list),
                    onPressed: () => filter++,
                  ),
                ),
                const SearchToolbar(
                  field: NavoSearchField(placeholder: 'Search all messages'),
                ),
              ],
            ),
            scale: 2,
            direction: direction,
          ),
        );
        await tester.tap(find.byType(NavoGlassIconButton).first);
        await tester.tap(find.byType(NavoGlassIconButton).last);
        expect(back, 1);
        expect(filter, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'form content is centered and capped without losing scroll position',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      Widget content() => NavoPageContent(
        child: ListView.builder(
          key: const ValueKey('content-list'),
          controller: scroll,
          itemCount: 100,
          itemExtent: 56,
          itemBuilder: (_, i) => Text('Row $i'),
        ),
      );
      await tester.pumpWidget(await host(content()));
      expect(
        tester.getSize(find.byKey(const ValueKey('content-list'))).width,
        760,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('content-list'))).dx,
        220,
      );
      scroll.jumpTo(200);
      await tester.pump();
      expect(scroll.offset, 200);
      await tester.pumpWidget(await host(content()));
      expect(scroll.offset, 200);
    },
  );

  testWidgets('small empty surface keeps large text and its action reachable', (
    tester,
  ) async {
    var actions = 0;
    await tester.pumpWidget(
      await host(
        SizedBox(
          width: 240,
          height: 140,
          child: EmptyState(
            title: 'Nothing here yet',
            subtitle: 'Try another search or create your first item.',
            actionLabel: 'Create',
            onAction: () => actions++,
          ),
        ),
        scale: 2,
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Create'));
    await tester.tap(find.text('Create'));
    expect(actions, 1);
  });

  testWidgets('header and section label inherit the selected app font', (
    tester,
  ) async {
    String? headerFont, sectionFont;
    await tester.pumpWidget(
      await host(
        Column(
          children: [
            NavoPageHeader(
              title: Builder(
                builder: (context) {
                  headerFont = DefaultTextStyle.of(context).style.fontFamily;
                  return const Text('Header');
                },
              ),
            ),
            NavoSectionLabel(
              title: Builder(
                builder: (context) {
                  sectionFont = DefaultTextStyle.of(context).style.fontFamily;
                  return const Text('Section');
                },
              ),
            ),
          ],
        ),
      ),
    );
    expect(headerFont, 'NavoTestFont');
    expect(sectionFont, 'NavoTestFont');
  });

  testWidgets('settings rows without a value give the title its full width', (
    tester,
  ) async {
    await tester.pumpWidget(
      await host(
        Center(
          child: SizedBox(
            width: 320,
            child: SettingsCard.rows(
              children: [
                SettingsRow(
                  title: 'A long title',
                  leading: const SizedBox(width: 30, height: 30),
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.text('A long title')).height, lessThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'feature settings retain their switch behavior after layout migration',
    (tester) async {
      await tester.pumpWidget(await host(const FeatureSettingsView()));
      final context = tester.element(find.byType(FeatureSettingsView));
      final theme = context.read<ThemeController>();
      final before = theme.hideArchivedChats;
      await tester.tap(find.byType(SettingsSwitchRow).first);
      await tester.pump();
      expect(theme.hideArchivedChats, !before);
      expect(tester.takeException(), isNull);
    },
  );
}
