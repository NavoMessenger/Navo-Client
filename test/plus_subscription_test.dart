import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:navo/plus/plus_entitlement_store.dart';
import 'package:navo/plus/plus_purchase_channel.dart';
import 'package:navo/plus/plus_purchase_service.dart';
import 'package:navo/plus/plus_store_catalog.dart';
import 'package:navo/plus/plus_view.dart';

void main() {
  const googleCatalog = PlusPlatformCatalog(
    monthly: PlusPlan(
      productId: 'subscription',
      basePlanId: 'monthly',
      billingPeriod: 'P1M',
    ),
    annual: PlusPlan(
      productId: 'subscription',
      basePlanId: 'annual',
      billingPeriod: 'P1Y',
    ),
    restorableProductIds: {'legacy'},
  );
  test('permanent grants survive while subscription grants expire', () {
    final now = DateTime.utc(2026, 10, 2);
    expect(
      plusGrantActive(
        verified: true,
        lifetime: true,
        expiresAt: null,
        now: now,
      ),
      isTrue,
    );
    expect(
      plusGrantActive(
        verified: false,
        lifetime: true,
        expiresAt: null,
        now: now,
      ),
      isFalse,
    );
    expect(
      plusGrantActive(
        verified: true,
        lifetime: false,
        expiresAt: now,
        now: now,
      ),
      isFalse,
    );
    expect(
      plusGrantActive(
        verified: true,
        lifetime: false,
        expiresAt: null,
        now: now,
      ),
      isFalse,
    );
    expect(
      plusGrantActive(
        verified: true,
        lifetime: false,
        expiresAt: now.add(const Duration(days: 1)),
        now: now,
      ),
      isTrue,
    );
  });

  test(
    'Google selects regular monthly and annual offers, excluding trial/prepaid',
    () {
      SubscriptionOfferDetailsWrapper offer(
        String plan,
        String period, {
        String? id,
        RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
      }) => SubscriptionOfferDetailsWrapper(
        basePlanId: plan,
        offerId: id,
        offerTags: const [],
        offerIdToken: 'token-$plan-${id ?? 'regular'}',
        pricingPhases: [
          PricingPhaseWrapper(
            billingCycleCount: 0,
            billingPeriod: period,
            formattedPrice: 'USD 6',
            priceAmountMicros: 6000000,
            priceCurrencyCode: 'USD',
            recurrenceMode: mode,
          ),
        ],
      );
      final products = GooglePlayProductDetails.fromProductDetails(
        ProductDetailsWrapper(
          productId: 'subscription',
          productType: ProductType.subs,
          title: 'Plus',
          name: 'Plus',
          description: 'No ads',
          subscriptionOfferDetails: [
            offer('monthly', 'P1M'),
            offer('annual', 'P1Y'),
            offer('annual', 'P1Y', id: 'trial'),
            offer('monthly', 'P1M', mode: RecurrenceMode.nonRecurring),
          ],
        ),
      );
      final plans = selectPlusSubscriptionProducts(
        products,
        catalog: googleCatalog,
        android: true,
      );
      expect(plans.length, 2);
      expect(
        (plans[PlusBillingPeriod.monthly] as GooglePlayProductDetails)
            .offerToken,
        'token-monthly-regular',
      );
      expect(
        (plans[PlusBillingPeriod.annual] as GooglePlayProductDetails)
            .offerToken,
        'token-annual-regular',
      );
    },
  );

  test('Apple products must match catalog IDs and billing periods', () {
    const catalog = PlusPlatformCatalog(
      monthly: PlusPlan(productId: 'monthly', billingPeriod: 'P1M'),
      annual: PlusPlan(productId: 'annual', billingPeriod: 'P1Y'),
      restorableProductIds: {'legacy'},
    );
    ProductDetails product(String id) => ProductDetails(
      id: id,
      title: 'Plus',
      description: 'No ads',
      price: r'$1.00',
      rawPrice: 1,
      currencyCode: 'USD',
    );
    final monthly = product('monthly');
    final annualWithWrongPeriod = product('annual');
    final plans = selectPlusSubscriptionProducts(
      [monthly, annualWithWrongPeriod],
      catalog: catalog,
      android: false,
      appleBillingPeriod: (item) => item.id == 'monthly' ? 'P1M' : 'P1M',
    );
    expect(plans[PlusBillingPeriod.monthly], same(monthly));
    expect(plans.containsKey(PlusBillingPeriod.annual), isFalse);
  });

  test('legacy transactions remain accepted but never offered', () async {
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.android,
      catalogQuery: () async => {
        'catalogVersion': 3,
        'salesEnabled': false,
        'subscriptionsEnabled': true,
        'platforms': {
          'android': {
            'available': true,
            'plans': {
              'monthly': {
                'productId': 'subscription',
                'basePlanId': 'monthly',
                'billingPeriod': 'P1M',
              },
              'annual': {
                'productId': 'subscription',
                'basePlanId': 'annual',
                'billingPeriod': 'P1Y',
              },
            },
            'restorableProductIds': ['legacy'],
          },
        },
      },
    );
    await service.loadProduct();
    expect(service.acceptsProduct('legacy'), isTrue);
    expect(service.subscriptionIds.contains('legacy'), isFalse);
    expect(service.acceptsProduct('unrelated'), isFalse);
    service.dispose();
  });

  test('old server cannot enable lifetime or subscription sales', () async {
    final service = PlusPurchaseService(
      platformSupported: true,
      catalogQuery: () async => {'salesEnabled': true},
      productQuery: (_) async => throw StateError('must not query'),
    );
    await service.loadProduct();
    expect(service.product, isNull);
    expect(service.productStatus, 'plusCatalogLoadFailed');
    service.dispose();
  });

  test(
    'bot checkout loads v4 server prices without querying a store',
    () async {
      final service = PlusPurchaseService(
        purchaseChannel: PlusPurchaseChannel.hisouBot,
        externalChannel: 'windows',
        catalogQuery: () async => {
          'catalogVersion': 4,
          'externalCheckout': {
            'salesEnabled': true,
            'supportedChannels': ['windows'],
            'plans': {
              'monthly': {
                'amountMinor': 600,
                'currency': 'CNY',
                'durationDays': 30,
              },
              'annual': {
                'amountMinor': 4800,
                'currency': 'CNY',
                'durationDays': 365,
              },
            },
            'paymentMethods': ['epay', 'gmpay'],
          },
        },
        productQuery: (_) async =>
            throw StateError('store must not be queried'),
      );
      await service.loadProduct();
      expect(service.productStatus, 'plusProductReady');
      expect(service.monthlyPrice, '¥6');
      expect(service.annualPrice, '¥48');
      expect(service.product, isNull);
      service.dispose();
    },
  );

  testWidgets(
    'annual is recommended, monthly selectable, permanent owner cannot subscribe',
    (tester) async {
      var chosen = PlusBillingPeriod.annual;
      Widget page({bool active = false, bool lifetime = false}) => MaterialApp(
        home: Scaffold(
          body: PlusOffer(
            active: active,
            lifetime: lifetime,
            sandbox: false,
            accountName: 'Owner',
            price: '¥48',
            annualPrice: '¥48',
            monthlyPrice: '¥6',
            supported: true,
            busy: false,
            discloseVerification: false,
            status: null,
            onBuy: () {},
            onRestore: () {},
            onRetry: () {},
            onPeriod: (value) => chosen = value,
          ),
        ),
      );
      await tester.pumpWidget(page());
      expect(find.text(plusText('plusRecommended')), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('plus-plan-monthly')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plus-plan-monthly')));
      expect(chosen, PlusBillingPeriod.monthly);
      expect(find.text(plusText('plusRenewalDisclosure')), findsOneWidget);
      await tester.pumpWidget(page(active: true, lifetime: true));
      expect(find.text(plusText('plusLifetime')), findsOneWidget);
      expect(find.byKey(const ValueKey('plus-plan-annual')), findsNothing);
      expect(find.textContaining(plusText('plusBuy')), findsNothing);
    },
  );
}
