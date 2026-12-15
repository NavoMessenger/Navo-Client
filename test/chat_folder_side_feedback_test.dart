import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/chats/chat_folder_tabs.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'saved folder placement follows window split, not sidebar width',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      Axis? axis;
      Future<void> render(double width, {bool split = true}) async {
        await tester.pumpWidget(
          AppChromeLayoutScope(
            split: split,
            child: MediaQuery(
              data: MediaQueryData(size: Size(width, 700)),
              child: ListenableBuilder(
                listenable: theme,
                builder: (context, _) {
                  axis = chatFolderAxis(context, theme);
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
      }

      for (final width in [280.0, 320.0, 380.0, 440.0]) {
        await render(width);
        expect(axis, Axis.vertical);
        theme.chatFolderTabsPlacement = ChatFolderTabsPlacement.top;
        await tester.pump();
        expect(axis, Axis.horizontal);
        final restored = ThemeController(prefs);
        expect(restored.chatFolderTabsPlacement, ChatFolderTabsPlacement.top);
        restored.dispose();
        theme.chatFolderTabsPlacement = ChatFolderTabsPlacement.side;
        await tester.pump();
        expect(axis, Axis.vertical);
      }
      await render(390, split: false);
      expect(axis, Axis.horizontal);
      await render(320);
      expect(axis, Axis.vertical);
      theme.showChatFolderFilter = false;
      await tester.pump();
      expect(axis, isNull);
    },
  );

  testWidgets('side folder editor stays above desktop dock inset', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    const dockInset = 76.0;
    const folders = [ChatFilterOption(title: 'All')];

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 600),
              padding: EdgeInsets.only(bottom: dockInset),
            ),
            child: Scaffold(
              body: Align(
                alignment: Alignment.centerLeft,
                child: ChatFolderTabs(
                  axis: Axis.vertical,
                  filters: folders,
                  selected: folders.first,
                  onSelect: (_) {},
                  onEditFolders: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final railBottom = tester.getBottomLeft(find.byType(ChatFolderTabs)).dy;
    final editorBottom = tester
        .getBottomLeft(find.byKey(const ValueKey('chat-folder-edit-button')))
        .dy;
    expect(railBottom - editorBottom, greaterThanOrEqualTo(dockInset + 6));
  });

  testWidgets('rapid side-folder changes leave no trailing selection fills', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    const folders = [
      ChatFilterOption(title: 'All'),
      ChatFilterOption(title: 'Private', folderId: 1),
      ChatFilterOption(title: 'Groups', folderId: 2),
    ];
    var selected = folders.first;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => ChatFolderTabs(
                axis: Axis.vertical,
                filters: folders,
                selected: selected,
                onSelect: (value) => update(() => selected = value),
              ),
            ),
          ),
        ),
      ),
    );
    Color fill(String title) {
      final chip = find
          .ancestor(
            of: find.text(title),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      return (tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: chip,
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration)
          .color!;
    }

    expect(fill('All').a, 1);
    await tester.tap(find.text('Private'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      fill('All').a,
      0,
      reason:
          'Old selection must disappear on the first frame, not fade beside the new one.',
    );
    expect(fill('Private').a, greaterThan(0));
    await tester.tap(find.text('Groups'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(fill('All').a, 0);
    expect(fill('Private').a, 0);
    expect(fill('Groups').a, greaterThan(0));
    await tester.pumpAndSettle();
    expect(selected.folderId, 2);
  });
}
