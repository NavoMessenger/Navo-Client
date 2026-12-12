import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_row_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ChatSummary chat(int id) => ChatSummary(
    id: id,
    title: 'Chat $id',
    lastMessage: 'Message $id',
    lastMessageId: id,
    date: 1,
    unreadCount: 0,
    order: 100 - id,
    isMuted: false,
  );

  Widget host(int selectedChatId, {bool reversed = false}) {
    final chats = reversed ? [chat(2), chat(1)] : [chat(1), chat(2)];
    return ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController(prefs),
      child: MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Column(
            children: [
              for (final item in chats)
                ChatRowView(
                  key: ValueKey(item.id),
                  chat: item,
                  selected: item.id == selectedChatId,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color? rowColor(WidgetTester tester, int chatId) {
    final row = find.byKey(ValueKey(chatId));
    final container = find
        .descendant(of: row, matching: find.byType(AnimatedContainer))
        .first;
    return (tester.widget<AnimatedContainer>(container).decoration!
            as BoxDecoration)
        .color;
  }

  testWidgets('selection follows chat id across switches and reordering', (
    tester,
  ) async {
    await tester.pumpWidget(host(1));
    final chat1Selected = rowColor(tester, 1);
    final chat2Idle = rowColor(tester, 2);
    expect(chat1Selected, isNot(chat2Idle));

    await tester.pumpWidget(host(2));
    expect(rowColor(tester, 1), chat2Idle);
    expect(rowColor(tester, 2), chat1Selected);

    await tester.pumpWidget(host(2, reversed: true));
    expect(rowColor(tester, 1), chat2Idle);
    expect(rowColor(tester, 2), chat1Selected);
  });
}
