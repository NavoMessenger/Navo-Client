import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/topic_rail.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'topic orientation survives a fresh controller, scoped by account and chat',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      expect(theme.topicRailVertical(0, -8, fallback: false), isFalse);
      await theme.saveTopicRailVertical(0, -8, true);
      await prefs.reload();
      final reopened = ThemeController(prefs);
      expect(reopened.topicRailVertical(0, -8, fallback: false), isTrue);
      expect(reopened.topicRailVertical(1, -8, fallback: false), isFalse);
      expect(reopened.topicRailVertical(0, -9, fallback: false), isFalse);
      await reopened.saveTopicRailVertical(0, -8, false);
      await prefs.reload();
      expect(
        ThemeController(prefs).topicRailVertical(0, -8, fallback: true),
        isFalse,
      );
    },
  );

  testWidgets(
    'toggle remains visible after scrolling and preserves the composer',
    (tester) async {
      final theme = ThemeController(await SharedPreferences.getInstance());
      var vertical = false;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 340,
                height: 500,
                child: StatefulBuilder(
                  builder: (context, update) => TopicRailLayout(
                    vertical: vertical,
                    rail: TopicRail(
                      vertical: vertical,
                      onToggle: () => update(() => vertical = !vertical),
                      itemCount: 100,
                      itemBuilder: (_, index) => SizedBox(
                        width: 100,
                        height: 60,
                        child: Text('topic $index'),
                      ),
                    ),
                    conversation: const TextField(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'draft');
      final original = tester.state(find.byType(TextField));
      final toggle = find.byType(NavoGlassIconButton);
      for (final offset in [const Offset(-650, 0), const Offset(0, -900)]) {
        final position = tester.getCenter(toggle);
        await tester.drag(
          find.byType(ListView),
          offset,
          kind:
              defaultTargetPlatform == TargetPlatform.windows ||
                  defaultTargetPlatform == TargetPlatform.macOS
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(toggle), position);
        expect(find.text('topic 0').hitTestable(), findsNothing);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).scrollDirection,
          offset.dx == 0 ? Axis.horizontal : Axis.vertical,
        );
        expect(tester.state(find.byType(TextField)), same(original));
        expect(find.text('draft'), findsOneWidget);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
