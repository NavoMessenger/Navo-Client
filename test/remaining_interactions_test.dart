import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/bounded_branch_navigator.dart';
import 'package:navo/app/branch_motion.dart';
import 'package:navo/app/content_view.dart';
import 'package:navo/chat/chat_initial_surface.dart';
import 'package:navo/chat/conversation_bottom_mode_host.dart';
import 'package:navo/chat/message_delivery_ticks.dart';
import 'package:navo/components/adaptive_anchored_surface.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/monetization/withdraw_sheet.dart';
import 'package:navo/profile/peer_profile/profile_collectible_grid.dart';
import 'package:navo/summary/summary_result.dart';
import 'package:navo/summary/summary_share_card.dart';

Widget _branches(int index, {bool reduced = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Scaffold(
      body: BoundedBranchNavigator(
        index: index,
        protectedBranches: const {},
        maxRetainedRoots: 2,
        children: [
          for (var page = 0; page < 2; page++)
            Column(
              children: [
                for (var i = 0; i < 6; i++)
                  BranchRow(index: i, child: Text('row $page:$i')),
              ],
            ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'moving across the animated row limit retains keyed child state',
    (tester) async {
      Widget render(int index) => MaterialApp(
        home: Scaffold(
          body: BranchMotion(
            active: 0,
            child: BranchRow(
              key: const ValueKey(42),
              index: index,
              child: const TextField(),
            ),
          ),
        ),
      );
      await tester.pumpWidget(render(6));
      await tester.enterText(find.byType(TextField), 'draft');
      await tester.pumpWidget(render(0));
      expect(find.text('draft'), findsOneWidget);
      await tester.pumpWidget(render(4));
      expect(find.text('draft'), findsOneWidget);
    },
  );

  testWidgets(
    'tab change staggers leading rows only and respects reduced motion',
    (tester) async {
      double y(int page, int row) =>
          tester.getTopLeft(find.text('row $page:$row')).dy;
      await tester.pumpWidget(_branches(0));
      final first = y(0, 0), second = y(0, 1), last = y(0, 5);
      await tester.pumpWidget(_branches(1));
      expect(y(1, 0), closeTo(first + 10, .01));
      expect(y(1, 5), last);
      await tester.pump(const Duration(milliseconds: 18));
      expect(y(1, 0), lessThan(first + 10));
      expect(y(1, 1), closeTo(second + 10, .01));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_branches(1));
      expect(y(1, 0), first);
      await tester.pumpWidget(_branches(0));
      await tester.pumpWidget(_branches(1, reduced: true));
      expect(y(1, 0), first);
      expect(y(1, 1), second);
      await tester.pumpWidget(_branches(0, reduced: true));
      expect(y(0, 0), first);
    },
  );

  testWidgets('hidden composer and unrevealed chat reject keyboard focus', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    Widget show(bool visible, int mode) => MaterialApp(
      home: Scaffold(
        body: ChatInitialSurface(
          revealed: visible,
          child: ConversationBottomModeHost(
            index: mode,
            children: [
              TextField(focusNode: field),
              const Text('select'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(show(false, 0));
    expect(field.canRequestFocus, isFalse);
    await tester.pumpWidget(show(true, 0));
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await tester.pumpWidget(show(true, 1));
    await tester.pump();
    expect(field.hasFocus, isFalse);
    expect(field.canRequestFocus, isFalse);
    await tester.pumpWidget(show(true, 0));
    expect(field.canRequestFocus, isTrue);
  });

  testWidgets('edge menus stay within each pane in both reading directions', (
    tester,
  ) async {
    for (final direction in TextDirection.values) {
      final key = GlobalKey();
      final link = LayerLink();
      const panel = ValueKey('popup');
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                height: 380,
                child: Stack(
                  children: [
                    Positioned(
                      top: 180,
                      left: direction == TextDirection.ltr ? 268 : 8,
                      width: 44,
                      height: 44,
                      child: CompositedTransformTarget(
                        link: link,
                        child: SizedBox(key: key),
                      ),
                    ),
                    Positioned.fill(
                      child: AdaptiveAnchoredSurface(
                        link: link,
                        anchorKey: key,
                        desiredSize: const Size(240, 120),
                        builder: (_, _, _) => const SizedBox.expand(key: panel),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byKey(panel));
      expect(bounds.left, greaterThanOrEqualTo(8));
      expect(bounds.right, lessThanOrEqualTo(312));
      expect(bounds.width, 240);
    }
  });

  testWidgets(
    'stalled startup remains scrollable in a short landscape window',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 180));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SplashView())),
      );
      await tester.pump(const Duration(seconds: 13));
      expect(tester.takeException(), isNull);
      final retry = find.byKey(const ValueKey('startup-retry'));
      await tester.ensureVisible(retry);
      await tester.pump();
      expect(retry.hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('delivery status labels follow the active message state', (
    tester,
  ) async {
    for (final status in ['Sending', 'Failed', 'Read', 'Sent']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: MessageDeliveryTicks(
              color: Colors.blue,
              isSending: status == 'Sending',
              isRead: status == 'Read',
              isFailed: status == 'Failed',
            ),
          ),
        ),
      );
      expect(
        find.bySemanticsLabel(AppStrings.t('delivery$status')),
        findsOneWidget,
      );
    }
  });

  test('collectible grid adapts density to large labels', () {
    int count(double w, double scale) =>
        (profileCollectibleGrid(w, labelScale: scale)
                as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount;
    expect(count(382, 1), 3);
    expect(count(382, 1.5), 2);
    expect(count(240, 2), 1);
  });

  testWidgets('summary header wraps in a narrow pane with large text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 260,
                child: SummaryShareCard(
                  result: SummaryResult(
                    title: 'Weekly review',
                    bullets: ['Summary item'],
                    todo: '',
                    raw: '',
                  ),
                  chatTitle: 'Design team',
                  rangeLabel: 'December 1, 2026 – December 15, 2026',
                  brandColor: Colors.indigo,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'withdrawal highlights the invalid field without submitting on Enter',
    (tester) async {
      ({int amount, String password})? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showWithdrawSheet(
                    context: context,
                    title: 'Balance',
                    available: 10,
                    allowAmount: true,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      final submit = find.text(
        AppStrings.t(AppStringKeys.monetizationWithdraw),
      );
      await tester.enterText(fields.first, '11');
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(fields.first).focusNode!.hasFocus,
        isTrue,
      );
      expect(
        tester.widget<TextField>(fields.first).decoration!.errorText,
        isNotNull,
      );
      await tester.enterText(fields.first, '7');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).focusNode!.hasFocus, isTrue);
      expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(fields.last).decoration!.errorText,
        isNotNull,
      );
      await tester.enterText(fields.last, 'sample');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(result, isNull);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(result?.amount, 7);
    },
  );
}
