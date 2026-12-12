import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_duration_text.dart';

void main() {
  testWidgets(
    'elapsed ticks rebuild the label, not its parent; hidden labels stop',
    (tester) async {
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      var parentBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, enabled, _) {
              parentBuilds++;
              return TickerMode(
                enabled: enabled,
                child: CallDurationText(
                  startedAt: DateTime.now().subtract(
                    const Duration(seconds: 65),
                  ),
                ),
              );
            },
          ),
        ),
      );
      final original = tester.widget<Text>(find.byType(Text));
      await tester.pump(const Duration(seconds: 1));
      expect(parentBuilds, 1);
      expect(
        identical(tester.widget<Text>(find.byType(Text)), original),
        isFalse,
      );
      visible.value = false;
      await tester.pump();
      final hidden = tester.widget<Text>(find.byType(Text));
      await tester.pump(const Duration(seconds: 10));
      expect(identical(tester.widget<Text>(find.byType(Text)), hidden), isTrue);
      visible.value = true;
      await tester.pump();
      final restored = tester.widget<Text>(find.byType(Text));
      await tester.pump(const Duration(seconds: 1));
      expect(
        identical(tester.widget<Text>(find.byType(Text)), restored),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('background labels stop and resume without restarting the call', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(home: CallDurationText(startedAt: DateTime.now())),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    final hidden = tester.widget<Text>(find.byType(Text));
    await tester.pump(const Duration(seconds: 10));
    expect(identical(tester.widget<Text>(find.byType(Text)), hidden), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final resumed = tester.widget<Text>(find.byType(Text));
    await tester.pump(const Duration(seconds: 1));
    expect(identical(tester.widget<Text>(find.byType(Text)), resumed), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('missing start time stays static', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CallDurationText(startedAt: null)),
    );
    final initial = tester.widget<Text>(find.text('00:00'));
    await tester.pump(const Duration(seconds: 10));
    expect(tester.widget<Text>(find.text('00:00')), same(initial));
  });
}
