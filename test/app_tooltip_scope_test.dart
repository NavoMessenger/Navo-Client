import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/app_tooltip_scope.dart';

void main() {
  testWidgets(
    'explicit and framework tooltips cannot open on hover, long press or manually',
    (tester) async {
      final key = GlobalKey<TooltipState>();
      var presses = 0;
      await tester.pumpWidget(
        AppTooltipScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Tooltip(
                    key: key,
                    message: 'explicit hint',
                    child: TextButton(
                      onPressed: () => presses++,
                      child: const Text('action'),
                    ),
                  ),
                  IconButton(
                    tooltip: 'framework hint',
                    onPressed: () => presses++,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('action')));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('explicit hint'), findsNothing);
      expect(key.currentState!.ensureTooltipVisible(), isFalse);
      await tester.longPress(find.text('action'));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('explicit hint'), findsNothing);
      await mouse.moveTo(tester.getCenter(find.byIcon(Icons.add)));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('framework hint'), findsNothing);
      await tester.longPress(find.byIcon(Icons.add));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('framework hint'), findsNothing);
      final beforeTap = presses;
      await tester.tap(find.byIcon(Icons.add));
      expect(presses, beforeTap + 1);
    },
  );

  testWidgets(
    'Navigator overlays inherit the policy and independent semantic labels remain',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        AppTooltipScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      content: Semantics(
                        label: 'accessible action',
                        button: true,
                        child: const Tooltip(
                          message: 'dialog hint',
                          child: Icon(Icons.add),
                        ),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        TooltipVisibility.of(tester.element(find.byType(Tooltip))),
        isFalse,
      );
      expect(find.bySemanticsLabel('accessible action'), findsOneWidget);
      await tester.longPress(find.byIcon(Icons.add));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('dialog hint'), findsNothing);
      semantics.dispose();
    },
  );
}
