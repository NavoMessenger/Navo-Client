import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/desktop.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/profile/bot_permission_sheet.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

void main() {
  ChatSummary chat(ChatKind kind) => ChatSummary(
    id: -1001,
    title: 'Chat',
    lastMessage: '',
    lastMessageId: 0,
    date: 0,
    unreadCount: 0,
    order: 0,
    isMuted: false,
    kind: kind,
  );

  Widget host(ChatKind kind) => MaterialApp(
    theme: ThemeData(extensions: [AppColors.light]),
    home: Scaffold(
      body: SingleChildScrollView(
        child: BotPermissionSheet(
          botUserId: 1,
          botTitle: 'Bot',
          chat: chat(kind),
        ),
      ),
    ),
  );

  Widget dialogHost(ChatKind kind) => glass.LiquidGlassWidgets.wrap(
    theme: buildGlassThemeData(
      GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
    ),
    child: MaterialApp(
      scrollBehavior: const DesktopScrollBehavior(),
      theme: ThemeData(extensions: [AppColors.light]),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showBotPermissionSheet(
                context,
                botUserId: 1,
                botTitle: 'Bot',
                chat: chat(kind),
              ),
              child: const Text('open permissions'),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('group bot permissions mirror group admin controls', (
    tester,
  ) async {
    await tester.pumpWidget(host(ChatKind.group));

    // Administrator selector + the nine controls shown by group admin setup.
    expect(find.byType(NavoGlassSwitchTile), findsNWidgets(10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('channel bot permissions mirror channel admin controls', (
    tester,
  ) async {
    await tester.pumpWidget(host(ChatKind.channel));

    // Eight shared controls (anonymous excluded) plus three channel controls.
    expect(find.byType(NavoGlassSwitchTile), findsNWidgets(11));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog has one scroll owner and accepts trackpad scrolling', (
    tester,
  ) async {
    await tester.pumpWidget(dialogHost(ChatKind.channel));
    await tester.tap(find.text('open permissions'));
    await tester.pumpAndSettle();

    final scrollView = find.byType(SingleChildScrollView);
    expect(scrollView, findsOneWidget);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scrollView, matching: find.byType(Scrollable)),
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, 0);

    await tester.trackpadFling(scrollView, const Offset(0, -260), 1000);
    await tester.pumpAndSettle();

    expect(position.pixels, greaterThan(0));
    final downPixels = position.pixels;

    await tester.trackpadFling(scrollView, const Offset(0, 180), 1000);
    await tester.pumpAndSettle();

    expect(position.pixels, lessThan(downPixels));
    expect(tester.takeException(), isNull);
  });
}
