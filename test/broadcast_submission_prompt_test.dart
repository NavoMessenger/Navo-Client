import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_submission_prompt.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<BuildContext> contextFor(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('non-subscriber can explicitly continue every submission', (
    tester,
  ) async {
    final context = await contextFor(tester);
    var shown = 0;
    final prompt = BroadcastSubmissionPrompt(
      subscribed: () => false,
      choose: (_, intent) async {
        shown++;
        return BroadcastPromptChoice.send;
      },
    );
    expect(await prompt.confirm(context, BroadcastSubmitIntent.start), true);
    expect(await prompt.confirm(context, BroadcastSubmitIntent.retry), true);
    expect(shown, 2);
  });
  testWidgets('cancel and system dismissal never authorize sending', (
    tester,
  ) async {
    final context = await contextFor(tester);
    for (final choice in [BroadcastPromptChoice.cancel, null]) {
      final prompt = BroadcastSubmissionPrompt(
        subscribed: () => false,
        choose: (_, _) async => choice,
      );
      expect(await prompt.confirm(context, BroadcastSubmitIntent.start), false);
    }
  });
  testWidgets('returning from Plus never automatically authorizes a send', (
    tester,
  ) async {
    final context = await contextFor(tester);
    var opened = 0;
    final prompt = BroadcastSubmissionPrompt(
      subscribed: () => false,
      choose: (_, _) async => BroadcastPromptChoice.plus,
      openPlus: (_) async {
        opened++;
      },
    );
    expect(await prompt.confirm(context, BroadcastSubmitIntent.start), false);
    expect(opened, 1);
  });
  testWidgets('subscribers skip invitations', (tester) async {
    final context = await contextFor(tester);
    final prompt = BroadcastSubmissionPrompt(
      subscribed: () => true,
      choose: (_, _) async => throw StateError('must not show'),
    );
    expect(await prompt.confirm(context, BroadcastSubmitIntent.start), true);
  });
  testWidgets('double click cannot stack invitations', (tester) async {
    final context = await contextFor(tester);
    final gate = Completer<BroadcastPromptChoice?>();
    var shown = 0;
    final prompt = BroadcastSubmissionPrompt(
      subscribed: () => false,
      choose: (_, _) {
        shown++;
        return gate.future;
      },
    );
    final first = prompt.confirm(context, BroadcastSubmitIntent.start);
    expect(await prompt.confirm(context, BroadcastSubmitIntent.start), false);
    expect(shown, 1);
    gate.complete(BroadcastPromptChoice.send);
    expect(await first, true);
  });
  testWidgets(
    'shared invitation displays three explicit actions and sends only after continue',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      late BuildContext page;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                page = context;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      );
      final prompt = BroadcastSubmissionPrompt(subscribed: () => false);
      final result = prompt.confirm(page, BroadcastSubmitIntent.start);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Explore Plus'), findsOneWidget);
      expect(find.text('Continue without subscribing'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Continue without subscribing'));
      await tester.pumpAndSettle();
      expect(await result, true);
      final cancelled = prompt.confirm(page, BroadcastSubmitIntent.retry);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await cancelled, false);
      final back = prompt.confirm(page, BroadcastSubmitIntent.start);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await back, false);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
}
