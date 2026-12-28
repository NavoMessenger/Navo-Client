import 'dart:io';
import 'package:navo/ai/briefing/briefing_controller.dart';
import 'package:navo/ai/briefing/briefing_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/telegram/sources.dart';
import 'package:navo/ai/telegram/rules.dart';
import 'package:navo/ai/smart_reply/knowledge_base_store.dart';
import 'package:navo/ai/smart_reply/smart_reply_controller.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'briefing cache needs the same unread window, model and language after restart',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final scope = LocalAccountScope.forTesting(prefs, 0);
      final cache = BriefingController(prefs, scope: scope);
      cache.put(
        chatId: 42,
        lastUnreadId: 8,
        fingerprint: 'first',
        result: BriefingResult.parse('Headline: Meeting'),
      );
      cache.dispose();
      final restored = BriefingController(prefs, scope: scope);
      expect(
        restored.cached(chatId: 42, lastUnreadId: 8, fingerprint: 'first'),
        isNotNull,
      );
      expect(
        restored.cached(chatId: 42, lastUnreadId: 8, fingerprint: 'different'),
        isNull,
      );
      expect(restored.cached(chatId: 42, lastUnreadId: 8), isNull);
      restored.forgetResult(42, 8);
      expect(
        restored.cached(chatId: 42, lastUnreadId: 8, fingerprint: 'first'),
        isNull,
      );
      restored.dispose();
      scope.dispose();
    },
  );
  test(
    'manual tools and chat history have no remote authorization dependency',
    () {
      for (final file in [
        'ai/telegram/sources',
        'ai/telegram/records',
        'chat_tools/tools_ui',
        'ai/briefing/briefing_sheet',
        'summary/summary_sheet',
        'chat/chat_view',
        'profile/profile_detail_view',
        'chat/chat_info_view',
      ]) {
        final source = File('lib/$file.dart').readAsStringSync();
        expect(
          source,
          isNot(
            matches(
              RegExp(
                r'ExecutionDevice\.(?:request|permitted|consent)\(|chatConsent\(|confirmTask\(',
              ),
            ),
          ),
          reason: file,
        );
      }
    },
  );
  test(
    'all human speakers are included in order without a cutoff or their names',
    () {
      final lines = chatModelLines(const [
        Evidence(-2, 3, null, 'd', 'PRIVATE GROUP', 'recent', 17, 900000),
        Evidence(-2, 2, null, 'd', 'PRIVATE GROUP', 'other', 18, 800000),
        Evidence(-2, 1, null, 'd', 'PRIVATE GROUP', 'old', 17, 1),
      ]);
      expect(lines[0], endsWith('P1] old'));
      expect(lines[1], endsWith('P2] other'));
      expect(lines[2], endsWith('P1] recent'));
      expect(lines.join(), isNot(contains('PRIVATE GROUP')));
    },
  );
  testWidgets('narrow phone opens the four reply modes directly', (t) async {
    t.view.physicalSize = const Size(375, 667);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final scope = LocalAccountScope.forTesting(prefs, 0);
    final s = SummaryController(prefs, integrated: true, scope: scope);
    final kb = KnowledgeBaseStore(prefs);
    final smart = SmartReplyController(
      prefs: prefs,
      scope: scope,
      summary: s,
      knowledgeBase: kb,
    );
    addTearDown(() {
      smart.dispose();
      kb.dispose();
      s.dispose();
      scope.dispose();
    });
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: smart),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => chooseReplyMode(c, 42),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    for (final mode in SmartReplyBehavior.values) {
      expect(find.text(modeLabel(mode)), findsOneWidget);
    }
    expect(smart.behaviorFor(42), SmartReplyBehavior.off);
    expect(find.byType(CheckboxListTile), findsNothing);
  });
}
