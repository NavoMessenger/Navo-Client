import '../moments/discovery/discovery.dart';
import '../moments/discovery/events.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart';

import '../platform/google_play_services.dart';
import '../tdlib/td_client.dart';
import 'plus_entitlement_store.dart';
import 'plus_identity_service.dart';
import 'plus_platform.dart';
import 'plus_purchase_channel.dart';
import 'plus_purchase_delivery.dart';
import 'plus_store_catalog.dart';
import 'plus_storekit_probe.dart';

enum PlusBillingPeriod { monthly, annual }

enum PlusPurchasePhase {
  idle,
  verifyingAccount,
  waitingStore,
  pendingPayment,
  confirming,
}

class PlusPurchaseService extends ChangeNotifier {
  PlusPurchaseService({
    @visibleForTesting this.catalogQuery,
    @visibleForTesting this.storeAvailability,
    @visibleForTesting this.productQuery,
    @visibleForTesting this.platformSupported,
    @visibleForTesting this.restoreQuery,
    @visibleForTesting this.purchaseUpdates,
    @visibleForTesting this.startupStoreRecoveryRequired,
    @visibleForTesting this.signedInForStoreRecovery,
    @visibleForTesting this.storeTarget,
    @visibleForTesting this.appleBillingPeriod,
    @visibleForTesting this.purchaseChannel,
    @visibleForTesting this.externalChannel,
  });

  final Future<Map<String, dynamic>> Function()? catalogQuery;
  final Future<bool> Function()? storeAvailability;
  final Future<ProductDetailsResponse> Function(Set<String>)? productQuery;
  final bool? platformSupported;
  final Future<void> Function()? restoreQuery;
  final Stream<List<PurchaseDetails>>? purchaseUpdates;
  final bool Function()? startupStoreRecoveryRequired;
  final bool Function()? signedInForStoreRecovery;
  final PlusStoreTarget? storeTarget;
  final String? Function(ProductDetails)? appleBillingPeriod;
  final PlusPurchaseChannel? purchaseChannel;
  final String? externalChannel;
  String productStatus = 'plusProductLoading';
  String? productDiagnostic;
  String? channelNotice;
  final _storeKitProbe = PlusStoreKitProbe();

  void _recordProductFailure(String stage, String code) {
    // Never log native messages/details: they may include account credentials.
    final safeCode = RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(code)
        ? code
        : 'unclassified';
    productDiagnostic = '$stage / $safeCode';
    debugPrint('[Navo][plus] product_query stage=$stage code=$safeCode');
  }

  Future<void>? _loadingProduct;
  Future<void>? _initializing;
  static final shared = PlusPurchaseService();
  static const enabled = bool.fromEnvironment(
    'NAVO_PLUS_SALES_ENABLED',
    defaultValue: true,
  );
  static const androidEnabled = bool.fromEnvironment(
    'NAVO_PLUS_PLAY_BILLING',
    defaultValue: true,
  );
  PlusStoreCatalog? catalog;
  PlusExternalCatalog? externalCatalog;
  PlusPlatformCatalog? get platformCatalog => catalog?.platform;
  PlusStoreTarget? get target => storeTarget ?? currentPlusStoreTarget();
  PlusPurchaseChannel get channel =>
      purchaseChannel ?? currentPlusPurchaseChannel();
  String? get botChannel => externalChannel ?? externalCheckoutChannel(channel);
  bool get usesBotCheckout => channel == PlusPurchaseChannel.hisouBot;
  bool get usesStoreCheckout =>
      channel == PlusPurchaseChannel.appStore ||
      channel == PlusPurchaseChannel.googlePlay;
  PlusBillingPeriod period = PlusBillingPeriod.annual;
  final Map<PlusBillingPeriod, ProductDetails> plans = {};
  String get productId => switch (period) {
    PlusBillingPeriod.monthly => platformCatalog?.monthly.productId ?? '',
    PlusBillingPeriod.annual => platformCatalog?.annual.productId ?? '',
  };
  Set<String> get subscriptionIds =>
      platformCatalog?.subscriptionProductIds ?? const {};
  bool acceptsProduct(String id) =>
      platformCatalog?.acceptedProductIds.contains(id) ?? false;
  String? get googleManageProductId => target == PlusStoreTarget.android
      ? platformCatalog?.monthly.productId
      : null;
  void selectPeriod(PlusBillingPeriod value) {
    if (busy) return;
    period = value;
    product = plans[value];
    notifyListeners();
  }

  bool get supported =>
      platformSupported ??
      (channel != PlusPurchaseChannel.unavailable &&
          (channel != PlusPurchaseChannel.googlePlay || androidEnabled));
  String? get annualPrice => usesBotCheckout
      ? externalCatalog?.annual.displayPrice
      : plans[PlusBillingPeriod.annual]?.price;
  String? get monthlyPrice => usesBotCheckout
      ? externalCatalog?.monthly.displayPrice
      : plans[PlusBillingPeriod.monthly]?.price;
  String? get selectedPrice =>
      period == PlusBillingPeriod.annual ? annualPrice : monthlyPrice;
  ProductDetails? product;
  bool _busy = false;
  bool _pendingPayment = false;
  int _confirmations = 0;
  bool _silentStoreRecovery = false;
  bool get busy => _busy || _pendingPayment || _confirmations > 0;
  set busy(bool value) {
    _busy = value;
    if (!value) phase = PlusPurchasePhase.idle;
  }

  PlusPurchasePhase _phase = PlusPurchasePhase.idle;
  PlusPurchasePhase get phase => _confirmations > 0
      ? PlusPurchasePhase.confirming
      : _pendingPayment
      ? PlusPurchasePhase.pendingPayment
      : _phase;
  set phase(PlusPurchasePhase value) => _phase = value;
  bool get needsVerification => _unfinished.isNotEmpty;
  String? error;
  // The service owns this subscription and cancels it in dispose().
  // ignore: cancel_subscriptions
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  Future<void> _queue = Future.value();
  final Map<String, PurchaseDetails> _unfinished = {};
  final List<PurchaseDetails> _deferredPurchases = [];
  final _delivery = PlusPurchaseDelivery();

  @override
  void dispose() {
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    if (!supported) return;
    if (usesBotCheckout) {
      await loadProduct();
      return;
    }
    _subscription ??= (purchaseUpdates ?? InAppPurchase.instance.purchaseStream)
        .listen(
          (items) {
            _queue = _queue.then((_) => _process(items)).catchError((Object e) {
              if (!_silentStoreRecovery) {
                error = 'plusRequestFailed';
                busy = false;
                notifyListeners();
              }
            });
          },
          onError: (Object e) {
            if (!_silentStoreRecovery) {
              error = 'plusRequestFailed';
              busy = false;
              notifyListeners();
            }
          },
        );
    await loadProduct();
    await _recoverCurrentStoreEntitlement();
  }

  Future<void> _recoverCurrentStoreEntitlement() async {
    final needsRecovery =
        startupStoreRecoveryRequired?.call() ??
        PlusEntitlementStore.shared.requiresStoreRecovery;
    final signedIn =
        signedInForStoreRecovery?.call() ?? PlusIdentityService.shared.signedIn;
    if (!isAppleStorePlatform || !needsRecovery || !signedIn) return;
    _silentStoreRecovery = true;
    try {
      await (restoreQuery?.call() ?? InAppPurchase.instance.restorePurchases());
      // StoreKit 2 publishes Transaction.currentEntitlements before the
      // restore method completes. Drain the event queue after the platform
      // reply so verification finishes before the ordinary startup refresh.
      for (var turn = 0; turn < 3; turn++) {
        await Future<void>.delayed(Duration.zero);
        final pending = _queue;
        await pending;
        await Future<void>.delayed(Duration.zero);
        if (identical(pending, _queue)) break;
      }
      await _queue;
    } catch (_) {
      // Startup recovery is best effort. Manual restore remains available and
      // the server ledger is never revoked because StoreKit is temporarily
      // unavailable.
    } finally {
      _silentStoreRecovery = false;
    }
  }

  Future<void> loadProduct() =>
      _loadingProduct ??= _loadProduct().whenComplete(() {
        _loadingProduct = null;
      });

  Future<void> _loadProduct() async {
    product = null;
    plans.clear();
    productStatus = 'plusProductLoading';
    productDiagnostic = null;
    channelNotice = null;
    catalog = null;
    externalCatalog = null;
    var stage = 'catalog';
    notifyListeners();
    try {
      if (!supported) {
        productStatus = 'plusStoreUnsupported';
        return;
      }
      if (Platform.isAndroid) {
        final services = await GooglePlayServices.availability();
        if (channel == PlusPurchaseChannel.googlePlay && !services.available) {
          productStatus = switch (services.status) {
            GooglePlayServicesStatus.updateRequired ||
            GooglePlayServicesStatus.updating => 'plusGmsRepairRequired',
            _ => 'plusGmsUnavailable',
          };
          return;
        }
        if (usesBotCheckout && !services.available) {
          channelNotice = switch (services.status) {
            GooglePlayServicesStatus.updateRequired ||
            GooglePlayServicesStatus.updating => 'plusGmsRepairBotAvailable',
            _ => 'plusNoGmsBotCheckout',
          };
        }
      }
      if (usesBotCheckout) {
        final checkoutChannel = botChannel;
        if (checkoutChannel == null) {
          productStatus = 'plusStoreUnsupported';
          return;
        }
        final rawCatalog =
            await (catalogQuery?.call() ??
                PlusIdentityService.shared.request('plus/catalog', {
                  'catalogVersion': 4,
                }, authenticated: false));
        externalCatalog = PlusExternalCatalog.parse(
          rawCatalog,
          channel: checkoutChannel,
        );
        if (!enabled) {
          productStatus = 'plusBuildPurchaseDisabled';
        } else if (!externalCatalog!.salesEnabled) {
          productStatus = 'plusServerSalesClosed';
        } else {
          productStatus = 'plusProductReady';
        }
        return;
      }
      final rawCatalog =
          await (catalogQuery?.call() ??
              PlusIdentityService.shared.request('plus/catalog', {
                'catalogVersion': 3,
              }, authenticated: false));
      final requestedTarget = target;
      if (requestedTarget == null) {
        productStatus = 'plusStoreUnsupported';
        return;
      }
      catalog = PlusStoreCatalog.parse(rawCatalog, requestedTarget);
      if (productId.isEmpty) {
        productStatus = 'plusProductNotConfigured';
        return;
      }
      await _drainDeferredPurchases();
      if (!enabled) {
        productStatus = 'plusBuildPurchaseDisabled';
        return;
      }
      if (catalog!.salesEnabled != true ||
          catalog!.subscriptionsEnabled != true) {
        productStatus = 'plusServerSalesClosed';
        return;
      }
      stage = 'store_availability';
      if (!await (storeAvailability?.call() ??
          InAppPurchase.instance.isAvailable())) {
        productStatus = 'plusStoreUnavailable';
        return;
      }
      stage = 'store_product';
      final result =
          await (productQuery?.call(subscriptionIds) ??
              InAppPurchase.instance.queryProductDetails(subscriptionIds));
      if (result.error != null) {
        // StoreKit 2's wrapper converts a successful empty product array into
        // this error. Do not misreport it as a connection failure.
        final emptyStoreKitResult =
            result.error!.source == 'app_store' &&
            result.error!.code == 'storekit_no_response' &&
            result.productDetails.isEmpty &&
            result.notFoundIDs.contains(productId);
        productStatus = emptyStoreKitResult
            ? 'plusProductNotFound'
            : 'plusProductLoadFailed';
        _recordProductFailure(stage, result.error!.code);
        if (emptyStoreKitResult && kDebugMode && Platform.isIOS) {
          // Keep this separate from purchase state: SK1 results are diagnostic
          // only, and cannot enable a purchase through the SK2 transaction flow.
          debugPrint(
            '[Navo][plus] storekit_probe requested_product=$productId '
            'reused=${_storeKitProbe.hasRequested(productId)}',
          );
          final comparison = await _storeKitProbe.once(productId);
          debugPrint('[Navo][plus] storekit_probe $comparison');
          productDiagnostic = '$productDiagnostic; $comparison';
        }
        return;
      }
      plans.addAll(
        selectPlusSubscriptionProducts(
          result.productDetails,
          catalog: platformCatalog!,
          android: requestedTarget == PlusStoreTarget.android,
          appleBillingPeriod: appleBillingPeriod,
        ),
      );
      product = plans[period];
      productStatus = product == null
          ? 'plusProductNotFound'
          : 'plusProductReady';
      debugPrint(
        '[Navo][plus] product_query stage=store_product '
        'code=${product == null ? 'not_found' : 'ready'}',
      );
    } catch (e) {
      productStatus = stage == 'catalog'
          ? 'plusCatalogLoadFailed'
          : 'plusProductLoadFailed';
      _recordProductFailure(
        stage,
        e is PlatformException ? e.code : e.runtimeType.toString(),
      );
    } finally {
      notifyListeners();
    }
  }

  Future<void> buy({
    PlusBillingPeriod? period,
    bool Function()? isCurrent,
    Future<void> Function(String url)? openBotLink,
  }) async {
    final requestedPeriod = period ?? this.period;
    if (usesBotCheckout) {
      await _buyThroughBot(requestedPeriod, openBotLink: openBotLink);
      return;
    }
    final requestedProduct = plans[requestedPeriod];
    if (busy ||
        requestedProduct == null ||
        !enabled ||
        PlusEntitlementStore.shared.active) {
      return;
    }
    if (needsVerification) {
      error = 'plusPurchaseRetry';
      notifyListeners();
      return;
    }
    busy = true;
    this.period = requestedPeriod;
    product = requestedProduct;
    phase = PlusPurchasePhase.verifyingAccount;
    error = null;
    if (kDebugMode) {
      debugPrint(
        '[Navo][plus] purchase_start period=${requestedPeriod.name} '
        'phase=${phase.name}',
      );
    }
    notifyListeners();
    final client = TdClient.shared.requestClientId;
    try {
      await PlusIdentityService.shared.ensureCurrentAccount(
        isCurrent: isCurrent,
      );
      await PlusEntitlementStore.shared.refresh();
      if (PlusEntitlementStore.shared.active) {
        busy = false;
        notifyListeners();
        return;
      }
      if (PlusEntitlementStore.shared.status == PlusStatus.unavailable ||
          PlusEntitlementStore.shared.status == PlusStatus.unknown) {
        throw StateError('plusUnavailable');
      }
      final rawCatalog = await PlusIdentityService.shared.request(
        'plus/catalog',
        {'catalogVersion': 3},
        authenticated: false,
      );
      final requestedTarget = target;
      if (requestedTarget == null) throw StateError('plusUnavailable');
      final freshCatalog = PlusStoreCatalog.parse(rawCatalog, requestedTarget);
      if (!freshCatalog.salesEnabled || !freshCatalog.subscriptionsEnabled) {
        productStatus = 'plusServerSalesClosed';
        product = null;
        busy = false;
        notifyListeners();
        return;
      }
      final selectedProduct = requestedProduct;
      final validated = selectPlusSubscriptionProducts(
        [selectedProduct],
        catalog: freshCatalog.platform,
        android: requestedTarget == PlusStoreTarget.android,
        appleBillingPeriod: appleBillingPeriod,
      )[requestedPeriod];
      if (!identical(validated, selectedProduct)) {
        product = null;
        productStatus = 'plusCatalogLoadFailed';
        throw StateError('plusUnavailable');
      }
      catalog = freshCatalog;
      if (TdClient.shared.requestClientId != client ||
          !(isCurrent?.call() ?? true)) {
        throw StateError('plusVerificationCancelled');
      }
      phase = PlusPurchasePhase.waitingStore;
      notifyListeners();
      final started = await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: selectedProduct is GooglePlayProductDetails
            ? GooglePlayPurchaseParam(
                productDetails: selectedProduct,
                applicationUserName: PlusIdentityService.shared.owner,
                offerToken: selectedProduct.offerToken,
              )
            : PurchaseParam(
                productDetails: selectedProduct,
                applicationUserName: PlusIdentityService.shared.owner,
              ),
      );
      if (!started) busy = false;
    } catch (e) {
      busy = false;
      error = e is StateError ? e.message.toString() : 'plusVerificationFailed';
    }
    notifyListeners();
  }

  Future<void> _buyThroughBot(
    PlusBillingPeriod requestedPeriod, {
    required Future<void> Function(String url)? openBotLink,
  }) async {
    final checkout = externalCatalog;
    final checkoutChannel = botChannel;
    if (busy || !enabled || PlusEntitlementStore.shared.active) return;
    if (checkout == null ||
        !checkout.salesEnabled ||
        checkoutChannel == null ||
        openBotLink == null) {
      error = 'plusUnavailable';
      notifyListeners();
      return;
    }
    busy = true;
    period = requestedPeriod;
    phase = PlusPurchasePhase.verifyingAccount;
    error = null;
    notifyListeners();
    try {
      final binding = await PlusIdentityService.shared.beginExternalPurchase(
        plan: requestedPeriod.name,
        channel: checkoutChannel,
      );
      phase = PlusPurchasePhase.waitingStore;
      notifyListeners();
      unawaited(openBotLink(binding.url));
      await PlusIdentityService.shared.completeExternalBinding(binding);
      await PlusEntitlementStore.shared.refresh();
    } catch (e) {
      error = e is StateError ? e.message.toString() : 'plusRequestFailed';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> retryPending() => _process(_unfinished.values.toList());
  Future<void> restore({bool Function()? isCurrent}) async {
    if (busy) return;
    busy = true;
    phase = PlusPurchasePhase.verifyingAccount;
    error = null;
    notifyListeners();
    final client = TdClient.shared.requestClientId;
    try {
      await PlusIdentityService.shared.ensureCurrentAccount(
        isCurrent: isCurrent,
      );
      if (TdClient.shared.requestClientId != client ||
          !(isCurrent?.call() ?? true)) {
        throw StateError('plusVerificationCancelled');
      }
      if (usesBotCheckout) {
        await PlusEntitlementStore.shared.refresh();
        return;
      }
      phase = PlusPurchasePhase.waitingStore;
      notifyListeners();
      if (supported) await InAppPurchase.instance.restorePurchases();
      await _process(_unfinished.values.toList());
      await PlusEntitlementStore.shared.refresh();
    } catch (e) {
      error = e is StateError ? e.message.toString() : 'plusRequestFailed';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _process(List<PurchaseDetails> items) async {
    if (platformCatalog == null) {
      _deferredPurchases.addAll(items);
      return;
    }
    final silent = _silentStoreRecovery;
    for (final p in items) {
      if (!acceptsProduct(p.productID)) continue;
      if (p.status == PurchaseStatus.pending) {
        if (!silent) {
          _pendingPayment = true;
          busy = true;
          phase = PlusPurchasePhase.pendingPayment;
          notifyListeners();
        }
        continue;
      }
      if (!silent) _pendingPayment = false;
      if (p.status == PurchaseStatus.purchased ||
          p.status == PurchaseStatus.restored) {
        final key = p.purchaseID ?? p.verificationData.serverVerificationData;
        _unfinished[key] = p;
        if (!silent) {
          busy = true;
          phase = PlusPurchasePhase.confirming;
          notifyListeners();
        }
        final identity = PlusIdentityService.shared,
            g = PlusIdentityService.shared.generation;
        if (!identity.signedIn) {
          if (!silent) {
            error = 'plusPurchaseRetry';
            busy = false;
            notifyListeners();
          }
          continue;
        }
        if (!silent) _confirmations++;
        try {
          await _delivery.run(
            key,
            verify: () => identity.request('plus/verify', {
              'store': isAppleStorePlatform ? 'apple' : 'google',
              'product': p.productID,
              'transaction': isAppleStorePlatform
                  ? p.purchaseID
                  : p.verificationData.serverVerificationData,
            }),
            grant: (result) async {
              if (g != identity.generation) throw StateError('plusBind');
              await PlusEntitlementStore.shared.apply(
                result,
                verifiedTransaction: true,
              );
              final session = Discovery.shared.current;
              if (p.status == PurchaseStatus.purchased &&
                  !silent &&
                  result['active'] == true &&
                  result['environment'] == 'production' &&
                  session != null &&
                  session.cloudAllowed) {
                session.eventOnce(DiscoveryEvent.purchase);
              }
            },
            complete: () async {
              if (g != identity.generation) throw StateError('plusBind');
              if (p.pendingCompletePurchase) {
                await InAppPurchase.instance.completePurchase(p);
              }
            },
          );
          _unfinished.remove(key);
        } catch (e) {
          if (!silent) {
            error = e is StateError && e.message == 'plusPurchaseOwned'
                ? 'plusPurchaseOwned'
                : 'plusPurchaseRetry';
          }
        } finally {
          if (!silent) _confirmations--;
        }
      } else if (p.status == PurchaseStatus.error) {
        if (!silent) error = 'plusRequestFailed';
      } else if (p.status == PurchaseStatus.canceled) {
        if (!silent) error = null;
      }
      if (!silent) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _drainDeferredPurchases() async {
    if (_deferredPurchases.isEmpty || platformCatalog == null) return;
    final pending = List<PurchaseDetails>.from(_deferredPurchases);
    _deferredPurchases.clear();
    await _process(pending);
  }
}

/// Google returns one ProductDetails per eligible base plan/offer. Only regular
/// auto-renewing base plans are offered; introductory and prepaid offers are excluded.
Map<PlusBillingPeriod, ProductDetails> selectPlusSubscriptionProducts(
  List<ProductDetails> products, {
  required PlusPlatformCatalog catalog,
  required bool android,
  String? Function(ProductDetails)? appleBillingPeriod,
}) {
  final result = <PlusBillingPeriod, ProductDetails>{};
  for (final p in products) {
    if (!android) {
      final storePeriod =
          appleBillingPeriod?.call(p) ?? appleStoreBillingPeriod(p);
      if (p.id == catalog.monthly.productId &&
          storePeriod == catalog.monthly.billingPeriod) {
        result[PlusBillingPeriod.monthly] = p;
      }
      if (p.id == catalog.annual.productId &&
          storePeriod == catalog.annual.billingPeriod) {
        result[PlusBillingPeriod.annual] = p;
      }
    } else if (p is GooglePlayProductDetails &&
        catalog.subscriptionProductIds.contains(p.id) &&
        p.subscriptionIndex != null) {
      final offer =
          p.productDetails.subscriptionOfferDetails![p.subscriptionIndex!];
      if (offer.offerId != null ||
          offer.pricingPhases.length != 1 ||
          offer.installmentPlanDetails != null) {
        continue;
      }
      final phase = offer.pricingPhases.single;
      // Billing period and recurrence must match the advertised plan.
      if (phase.recurrenceMode != RecurrenceMode.infiniteRecurring) continue;
      if (offer.basePlanId == catalog.monthly.basePlanId &&
          phase.billingPeriod == catalog.monthly.billingPeriod) {
        result[PlusBillingPeriod.monthly] = p;
      }
      if (offer.basePlanId == catalog.annual.basePlanId &&
          phase.billingPeriod == catalog.annual.billingPeriod) {
        result[PlusBillingPeriod.annual] = p;
      }
    }
  }
  return result;
}

String? appleStoreBillingPeriod(ProductDetails product) {
  if (product is AppStoreProductDetails) {
    final period = product.skProduct.subscriptionPeriod;
    if (period == null || period.numberOfUnits != 1) return null;
    return switch (period.unit) {
      SKSubscriptionPeriodUnit.month => 'P1M',
      SKSubscriptionPeriodUnit.year => 'P1Y',
      _ => null,
    };
  }
  if (product is AppStoreProduct2Details) {
    final period = product.sk2Product.subscription?.subscriptionPeriod;
    if (period == null || period.value != 1) return null;
    return switch (period.unit) {
      SK2SubscriptionPeriodUnit.month => 'P1M',
      SK2SubscriptionPeriodUnit.year => 'P1Y',
      _ => null,
    };
  }
  return null;
}
