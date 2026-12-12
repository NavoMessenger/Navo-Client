import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/confirm_dialog.dart';
import 'package:navo/plus/plus_ad_prompt.dart';
import 'package:navo/plus/plus_purchase_service.dart';
import 'package:navo/plus/plus_view.dart';

void main() {
  for (final action in ['plusNotNow', 'barrier', 'back']) {
    testWidgets('invitation $action closes without blocking chat', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var shown = 0, completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  await showGlassSheet<void>(
                    context: context,
                    showDragHandle: true,
                    useSafeArea: true,
                    builder: (_) => PlusInvitation(
                      onBuy: (_) async {},
                      onRestore: () async {},
                      onRetry: () async {},
                      annualPrice: r'$39.99',
                      monthlyPrice: r'$4.99',
                      onShown: () => shown++,
                    ),
                  );
                  completed = true;
                },
                child: const Text('chat'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('chat'));
      await tester.pumpAndSettle();
      expect(shown, 1);
      expect(tester.takeException(), isNull);
      if (action == 'barrier') {
        await tester.tapAt(const Offset(8, 8));
      } else if (action == 'back') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.ensureVisible(find.text(plusText(action)));
        await tester.tap(find.text(plusText(action)));
      }
      await tester.pumpAndSettle();
      expect(completed, true);
      expect(find.text('chat'), findsOneWidget);
      expect(shown, 1);
    });
  }
  testWidgets('primary button directly buys the selected store plan', (
    tester,
  ) async {
    PlusBillingPeriod? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlusInvitation(
            onBuy: (period) async => selected = period,
            onRestore: () async {},
            onRetry: () async {},
            annualPrice: r'$39.99',
            monthlyPrice: r'$4.99',
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('plus-quick-buy')));
    await tester.pump();
    expect(selected, PlusBillingPeriod.annual);
    await tester.tap(find.byKey(const ValueKey('plus-quick-plan-monthly')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('plus-quick-buy')));
    await tester.pump();
    expect(selected, PlusBillingPeriod.monthly);
    expect(find.byType(PlusInvitation), findsOneWidget);
    expect(find.byType(PlusView), findsNothing);
  });
  testWidgets(
    'automatic invitation preserves the existing input value and focus',
    (tester) async {
      final focus = FocusNode();
      final controller = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'draft',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      addTearDown(focus.dispose);
      addTearDown(controller.dispose);
      late BuildContext owner;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                owner = context;
                return TextField(
                  controller: controller,
                  focusNode: focus,
                  autofocus: true,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = controller.value;
      expect(focus.hasFocus, true);
      unawaited(
        showGlassSheet<void>(
          context: owner,
          requestFocus: false,
          builder: (_) => PlusInvitation(
            onBuy: (_) async {},
            onRestore: () async {},
            onRetry: () async {},
            annualPrice: r'$39.99',
            monthlyPrice: r'$4.99',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(focus.hasFocus, true);
      expect(controller.value, before);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, true);
      expect(controller.value, before);
    },
  );

  for (final fixture in [
    (const Size(320, 568), 1.35),
    (const Size(1000, 700), 1.0),
  ]) {
    testWidgets(
      'quick purchase remains scrollable at ${fixture.$1} text ${fixture.$2}',
      (tester) async {
        tester.view.physicalSize = fixture.$1;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: fixture.$1,
                textScaler: TextScaler.linear(fixture.$2),
              ),
              child: Scaffold(
                body: PlusInvitation(
                  onBuy: (_) async {},
                  onRestore: () async {},
                  onRetry: () async {},
                  annualPrice: r'$39.99',
                  monthlyPrice: r'$4.99',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('plus-quick-buy')), findsOneWidget);
        await tester.ensureVisible(find.text(plusText('plusRestore')));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
