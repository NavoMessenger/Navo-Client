import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/plus/plus_purchase_service.dart';
import 'package:navo/plus/plus_view.dart';

void main() {
  Widget page({
    bool active = false,
    bool shared = false,
    String? sharedSource,
    bool supported = true,
    bool busy = false,
    bool pending = false,
    PlusPurchasePhase phase = PlusPurchasePhase.idle,
    double scale = 1,
    Brightness brightness = Brightness.light,
    VoidCallback? onRetry,
    bool pricesAvailable = true,
    String? planStatus,
  }) => MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Scaffold(
      appBar: AppBar(title: const Text('Navo Plus')),
      body: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: PlusOffer(
          active: active,
          shared: shared,
          sharedSource: sharedSource,
          sandbox: false,
          accountName: 'Example account',
          price: pricesAvailable ? r'$4.99' : null,
          annualPrice: pricesAvailable ? r'$4.99' : null,
          monthlyPrice: pricesAvailable ? r'$0.99' : null,
          planStatus: planStatus,
          onPeriod: (_) {},
          supported: supported,
          busy: busy,
          discloseVerification: true,
          status: null,
          onBuy: () {},
          onRestore: () {},
          onRetry: onRetry ?? () {},
          phase: phase,
          needsVerification: pending,
        ),
      ),
    ),
  );
  testWidgets('missing prices show the actual query stage', (tester) async {
    for (final key in [
      'plusProductLoading',
      'plusCatalogLoadFailed',
      'plusServerSalesClosed',
      'plusProductNotFound',
    ]) {
      await tester.pumpWidget(
        page(pricesAvailable: false, planStatus: plusText(key)),
      );
      expect(find.text(plusText(key)), findsNWidgets(2));
      if (key != 'plusProductNotFound') {
        expect(find.text(plusText('plusProductNotFound')), findsNothing);
      }
      expect(
        tester
            .widget<NavoGlassButton>(
              find.byKey(const ValueKey('plus-buy-button')),
            )
            .onPressed,
        isNull,
      );
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(320, 568),
    const Size(844, 390),
    const Size(1024, 768),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('purchase actions reachable at $size text $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(page(scale: scale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (find.byType(NavoGlassButton).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            find.byType(NavoGlassButton),
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(find.byType(NavoGlassButton));
        expect(find.textContaining(r'$4.99'), findsWidgets);
        expect(
          tester
              .widget<NavoGlassButton>(find.byType(NavoGlassButton))
              .onPressed,
          isNotNull,
        );
        expect(find.byIcon(Icons.more_horiz), findsNothing);
      });
    }
  }
  testWidgets('purchased and desktop pages never show a pay button', (
    tester,
  ) async {
    await tester.pumpWidget(page(active: true));
    expect(find.byType(NavoGlassButton), findsNothing);
    expect(find.text(plusText('plusPreviewBefore')), findsNothing);
    await tester.pumpWidget(page(supported: false));
    expect(find.byType(NavoGlassButton), findsNothing);
    expect(find.text(plusText('plusRestoreEntitlement')), findsOneWidget);
  });
  testWidgets(
    'device-shared access names its source and hides purchase actions',
    (tester) async {
      await tester.pumpWidget(
        page(active: true, shared: true, sharedSource: 'Account A'),
      );
      expect(find.textContaining('Account A'), findsOneWidget);
      expect(find.byType(NavoGlassButton), findsNothing);
      expect(find.text(plusText('plusRestore')), findsNothing);
      expect(
        find.textContaining(plusText('plusPurchaseAccount')),
        findsNothing,
      );
    },
  );
  testWidgets('content and purchase actions share one scroll surface', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 768);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(page());
    expect(find.byKey(const ValueKey('plus-content-scroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('plus-purchase-panel')), findsOneWidget);
    expect(find.byType(Scrollable), findsOneWidget);
  });
  testWidgets('scope includes AdMob and owner ads but excludes Telegram ads', (
    tester,
  ) async {
    await tester.pumpWidget(page());
    expect(find.textContaining('AdMob'), findsOneWidget);
    expect(find.textContaining('Telegram'), findsOneWidget);
  });
  testWidgets(
    'pending and verification are not purchase success and cannot buy again',
    (tester) async {
      await tester.pumpWidget(
        page(busy: true, phase: PlusPurchasePhase.pendingPayment),
      );
      expect(find.text(plusText('plusPhasePending')), findsOneWidget);
      expect(find.text(plusText('plusActive')), findsNothing);
      expect(
        tester
            .widget<NavoGlassButton>(
              find.byKey(const ValueKey('plus-buy-button')),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(page(pending: true));
      expect(
        find.byKey(const ValueKey('plus-complete-purchase')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<NavoGlassButton>(
              find.byKey(const ValueKey('plus-buy-button')),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('unfinished StoreKit payment exposes an activation retry', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(page(pending: true, onRetry: () => retries++));
    final retry = find.byKey(const ValueKey('plus-complete-purchase'));
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    expect(retries, 1);
  });
}
