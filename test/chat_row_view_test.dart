//
//  chat_row_view_test.dart
//
//  Guards ChatRowView's provider contract: it must render from the chat
//  snapshot when no ChatListViewModel is provided (global search / archived
//  list), and still attach the row-level listener when one is provided.
//

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_list_view_model.dart';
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

  ChatSummary chat(int id) {
    return ChatSummary(
      id: id,
      title: 'Chat $id',
      lastMessage: 'hello',
      lastMessageId: 1,
      date: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      unreadCount: 2,
      order: 100 - id,
      isMuted: false,
    );
  }

  Widget host(Widget child) {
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
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('renders without a ChatListViewModel provider (search/archive)', (
    tester,
  ) async {
    await tester.pumpWidget(host(ChatRowView(chat: chat(1))));
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatRowView), findsOneWidget);
  });

  testWidgets('pinned hover ignores fly-by and clears without a fading trail', (tester) async {
    await tester.pumpWidget(host(Column(children: [
      ChatRowView(chat: chat(1), listPinned: true),
      ChatRowView(chat: chat(2), listPinned: true),
    ])));
    final first = find.descendant(of: find.byType(ChatRowView).first,
        matching: find.byType(AnimatedContainer)).first;
    Color? color() => (tester.widget<AnimatedContainer>(first).decoration as BoxDecoration).color;
    final baseline = color();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(first));
    await tester.pump(const Duration(milliseconds: 80));
    expect(color(), baseline);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 200));
    expect(color(), baseline);
    await mouse.moveTo(tester.getCenter(first));
    await tester.pump(const Duration(milliseconds: 150));
    expect(color(), isNot(baseline));
    await mouse.moveTo(tester.getCenter(find.byType(ChatRowView).last));
    await tester.pump();
    expect(color(), baseline);
    expect(tester.widget<AnimatedContainer>(first).duration, Duration.zero);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('attaches the row-level listener when the provider exists', (
    tester,
  ) async {
    final model = ChatListViewModel();
    addTearDown(model.dispose);
    await tester.pumpWidget(
      host(
        ChangeNotifierProvider<ChatListViewModel>.value(
          value: model,
          child: ChatRowView(chat: chat(1)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatRowView), findsOneWidget);
    // notify（结构/本行变化）不会抛异常。
    model.notifyListeners();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
