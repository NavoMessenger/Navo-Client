import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/edit_admin_rights_view.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> open(WidgetTester tester, {required bool channel}) async {
    await tester.binding.setSurfaceSize(const Size(840, 1320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: EditAdminRightsView(
            chatId: -1001,
            userId: 2,
            userName: 'Alice',
            isChannel: channel,
            isNewAdmin: false,
            readOnly: false,
            initialCustomTitle: '',
            initialRights: const {'can_post_messages': true},
            myRights: const {},
            amCreator: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('channel groups message and story rights', (tester) async {
    await open(tester, channel: true);
    expect(find.text('Manage Messages 1/3'), findsOneWidget);
    expect(find.text('Pin messages'), findsNothing);
    expect(find.text('Member Tag'), findsNothing);
    expect(find.text('Manage Welcome Messages'), findsOneWidget);
    final edit = find.widgetWithText(CheckboxListTile, 'Edit Messages');
    expect(tester.widget<CheckboxListTile>(edit).value, isFalse);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('Manage Messages 2/3'), findsOneWidget);
    expect(find.text('Manage stories 0/3'), findsOneWidget);
    final messages = find.widgetWithText(ListTile, 'Manage Messages 2/3');
    final toggle = find.descendant(
      of: messages,
      matching: find.byType(NavoGlassSwitch),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('Manage Messages 3/3'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Manage Messages 3/3'),
        matching: find.byType(NavoGlassSwitch),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Manage Messages 0/3'), findsOneWidget);
  });

  testWidgets('group stories can expand without changing permissions', (
    tester,
  ) async {
    await open(tester, channel: false);
    expect(find.text('Member Tag'), findsOneWidget);
    expect(find.text('Manage Messages 1/3'), findsNothing);
    expect(find.text('Manage Welcome Messages'), findsOneWidget);
    expect(find.text('Post Stories'), findsNothing);
    await tester.tap(find.text('Manage stories 0/3'));
    await tester.pumpAndSettle();
    expect(find.text('Post Stories'), findsOneWidget);
    expect(find.text('Manage stories 0/3'), findsOneWidget);
  });
}
