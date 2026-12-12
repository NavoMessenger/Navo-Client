import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:navo/plus/plus_purchase_service.dart';
import 'package:navo/plus/plus_store_catalog.dart';

Map<String, dynamic> catalog({bool sales = true}) => {
  'catalogVersion': 3,
  'salesEnabled': sales,
  'subscriptionsEnabled': true,
  'platforms': {
    'ios': {
      'available': true,
      'plans': {
        'monthly': {'productId': 'monthly', 'billingPeriod': 'P1M'},
        'annual': {'productId': 'annual', 'billingPeriod': 'P1Y'},
      },
      'restorableProductIds': ['legacy'],
    },
  },
};

void main() {
  String? applePeriod(ProductDetails product) =>
      product.id == 'monthly' ? 'P1M' : 'P1Y';

  ProductDetailsResponse found(Set<String> ids) => ProductDetailsResponse(
    productDetails: [
      for (final id in ids)
        ProductDetails(
          id: id,
          title: 'Plus',
          description: 'Test',
          price: '1',
          rawPrice: 1,
          currencyCode: 'USD',
        ),
    ],
    notFoundIDs: [],
  );

  test('server closure skips store query and reload sees reopening', () async {
    var sales = false;
    var queries = 0;
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.ios,
      appleBillingPeriod: applePeriod,
      catalogQuery: () async => catalog(sales: sales),
      storeAvailability: () async => true,
      productQuery: (ids) async {
        queries++;
        return found(ids);
      },
    );
    await service.loadProduct();
    expect(service.productStatus, 'plusServerSalesClosed');
    expect(queries, 0);
    sales = true;
    await service.loadProduct();
    expect(service.productStatus, 'plusProductReady');
    expect(service.product, isNotNull);
    sales = false;
    await service.loadProduct();
    expect(service.product, isNull);
    expect(service.productStatus, 'plusServerSalesClosed');
    service.dispose();
  });

  test('startup silently enumerates a cached Apple entitlement once', () async {
    var restores = 0;
    final updates = StreamController<List<PurchaseDetails>>.broadcast();
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.ios,
      appleBillingPeriod: applePeriod,
      purchaseUpdates: updates.stream,
      startupStoreRecoveryRequired: () => true,
      signedInForStoreRecovery: () => true,
      restoreQuery: () async => restores++,
      catalogQuery: () async => catalog(),
      storeAvailability: () async => true,
      productQuery: (ids) async => found(ids),
    );
    addTearDown(() async {
      service.dispose();
      await updates.close();
    });

    await service.initialize();
    await service.initialize();

    expect(restores, 1);
    expect(service.busy, isFalse);
    expect(service.error, isNull);
  });

  test('startup recovery failure stays silent and remains retryable', () async {
    var restores = 0;
    final updates = StreamController<List<PurchaseDetails>>.broadcast();
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.ios,
      purchaseUpdates: updates.stream,
      startupStoreRecoveryRequired: () => true,
      signedInForStoreRecovery: () => true,
      restoreQuery: () async {
        restores++;
        throw StateError('store unavailable');
      },
      catalogQuery: () async => catalog(sales: false),
    );
    addTearDown(() async {
      service.dispose();
      await updates.close();
    });

    await service.initialize();

    expect(restores, 1);
    expect(service.busy, isFalse);
    expect(service.error, isNull);
  });

  test('startup skips StoreKit when cached recovery is unnecessary', () async {
    var restores = 0;
    final updates = StreamController<List<PurchaseDetails>>.broadcast();
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.ios,
      purchaseUpdates: updates.stream,
      startupStoreRecoveryRequired: () => false,
      signedInForStoreRecovery: () => true,
      restoreQuery: () async => restores++,
      catalogQuery: () async => catalog(sales: false),
    );
    addTearDown(() async {
      service.dispose();
      await updates.close();
    });

    await service.initialize();

    expect(restores, 0);
    expect(service.error, isNull);
  });

  test('unavailable store and missing product have different states', () async {
    var available = false;
    final service = PlusPurchaseService(
      platformSupported: true,
      storeTarget: PlusStoreTarget.ios,
      catalogQuery: () async => catalog(),
      storeAvailability: () async => available,
      productQuery: (ids) async =>
          ProductDetailsResponse(productDetails: [], notFoundIDs: ids.toList()),
    );
    await service.loadProduct();
    expect(service.productStatus, 'plusStoreUnavailable');
    available = true;
    await service.loadProduct();
    expect(service.productStatus, 'plusProductNotFound');
    service.dispose();
  });

  test(
    'concurrent reloads share a request and network failures are retryable',
    () async {
      var calls = 0;
      final pending = Completer<Map<String, dynamic>>();
      final service = PlusPurchaseService(
        platformSupported: true,
        storeTarget: PlusStoreTarget.ios,
        appleBillingPeriod: applePeriod,
        catalogQuery: () {
          calls++;
          return pending.future;
        },
      );
      final first = service.loadProduct();
      final second = service.loadProduct();
      expect(calls, 1);
      expect(service.productStatus, 'plusProductLoading');
      pending.completeError(Exception('offline'));
      await Future.wait([first, second]);
      expect(service.productStatus, 'plusCatalogLoadFailed');
      expect(service.productDiagnostic, 'catalog / _Exception');
      expect(service.product, isNull);
      service.dispose();
    },
  );

  test('unsupported channel does not query the server', () async {
    final service = PlusPurchaseService(
      platformSupported: false,
      storeTarget: PlusStoreTarget.ios,
      catalogQuery: () async => fail('unexpected query'),
    );
    await service.loadProduct();
    expect(service.productStatus, 'plusStoreUnsupported');
    service.dispose();
  });

  test(
    'empty StoreKit result is unavailable and retry clears diagnostic',
    () async {
      var failing = true;
      final service = PlusPurchaseService(
        platformSupported: true,
        storeTarget: PlusStoreTarget.ios,
        appleBillingPeriod: applePeriod,
        catalogQuery: () async => catalog(),
        storeAvailability: () async => true,
        productQuery: (ids) async => failing
            ? ProductDetailsResponse(
                productDetails: [],
                notFoundIDs: ids.toList(),
                error: IAPError(
                  source: 'app_store',
                  code: 'storekit_no_response',
                  message: 'sensitive account information',
                  details: {'token': 'private'},
                ),
              )
            : found(ids),
      );
      await service.loadProduct();
      expect(service.productStatus, 'plusProductNotFound');
      expect(service.productDiagnostic, 'store_product / storekit_no_response');
      failing = false;
      await service.loadProduct();
      expect(service.productStatus, 'plusProductReady');
      expect(service.productDiagnostic, isNull);
      service.dispose();
    },
  );
}
