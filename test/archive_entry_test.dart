import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_list_view.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ThemeController theme;
  late SharedPreferences prefs;
  late int opens;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    theme = ThemeController(prefs);
    opens = 0;
  });

  final entry = find.byType(ArchiveListEntry);
  final titles = find.text('Alpha, Beta');
  Future<void> mount(WidgetTester tester) async {
    int? open;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: StatefulBuilder(
                builder: (context, update) => ArchiveListEntry(
                  archived: [
                    for (final name in ['Alpha', 'Beta'])
                      ChatSummary(
                        id: name.length,
                        title: name,
                        lastMessage: 'private',
                        lastMessageId: 1,
                        date: 1,
                        unreadCount: 2,
                        order: 0,
                        isMuted: false,
                      ),
                  ],
                  openRowId: open,
                  onOpenChanged: (id) => update(() => open = id),
                  onTap: () => opens++,
                  onClearUnread: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'secondary click expands and collapses without navigating',
    (tester) async {
      await mount(tester);
      expect(titles, findsNothing);
      await tester.tap(entry);
      final compact = tester.getSize(entry).height;
      expect(compact, 36);
      for (final key in [
        AppStringKeys.archiveExpand,
        AppStringKeys.archiveCollapse,
      ]) {
        await tester.tap(
          entry,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.t(key)));
        await tester.pumpAndSettle();
        expect(
          ThemeController(prefs).archiveCollapsed,
          key == AppStringKeys.archiveCollapse,
        );
        expect(theme.hideArchivedChats, isFalse);
        if (key == AppStringKeys.archiveExpand) {
          expect(tester.getSize(entry).height, greaterThan(compact));
          expect(titles, findsOneWidget);
          expect(find.text('private'), findsNothing);
          await tester.tap(entry);
        }
      }
      expect(opens, 2);
      expect(titles, findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'touch swipe exposes action and long press restores compact row',
    (tester) async {
      await mount(tester);
      expect(tester.getSize(entry).height, 48);
      await tester.drag(entry, const Offset(-110, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.t(AppStringKeys.archiveExpand)));
      await tester.pumpAndSettle();
      expect(titles, findsOneWidget);
      await tester.longPress(entry);
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.t(AppStringKeys.archiveCollapse)));
      await tester.pumpAndSettle();
      expect(titles, findsNothing);
      expect(opens, 0);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test(
    'archive unread changes refresh the summary without rebuilding the list',
    () {
      final model = ChatListViewModel();
      addTearDown(model.dispose);
      model.seedSummaryForTesting(
        ChatSummary(
          id: 42,
          title: 'Alpha',
          lastMessage: 'text',
          lastMessageId: 1,
          date: 1,
          unreadCount: 2,
          order: 0,
          archiveOrder: 42,
          isMuted: false,
        ),
      );
      model.publishProjectionForTesting();
      expect(model.archived.single.id, 42);
      final structure = model.structuralGeneration.value;
      final revision = model.archiveRevision;
      model.mutateSummaryForTesting(42, (chat) => chat.unreadCount = 0);
      model.publishProjectionForTesting();
      expect(model.archiveRevision, greaterThan(revision));
      expect(model.structuralGeneration.value, structure);
    },
  );
}
