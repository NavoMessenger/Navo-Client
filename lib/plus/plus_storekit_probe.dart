import 'dart:async';

import 'package:flutter/services.dart';
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart';

/// Read-only comparison with SKProductsRequest. Never starts a transaction or
/// changes the StoreKit implementation used by the purchase stream.
class PlusStoreKitProbe {
  PlusStoreKitProbe({
    Future<SkProductResponseWrapper> Function(List<String>)? query,
  }) : _query = query ?? SKRequestMaker().startProductRequest;

  final Future<SkProductResponseWrapper> Function(List<String>) _query;
  final Map<String, Future<String>> _requests = {};

  bool hasRequested(String productId) => _requests.containsKey(productId);

  Future<String> once(String productId) =>
      _requests.putIfAbsent(productId, () => _run(productId));

  Future<String> _run(String productId) async {
    try {
      final result = await _query([
        productId,
      ]).timeout(const Duration(seconds: 20));
      final matched = result.products.any(
        (p) => p.productIdentifier == productId,
      );
      final invalid = result.invalidProductIdentifiers.contains(productId);
      return 'sk1 matched=$matched invalid=$invalid count=${result.products.length}';
    } catch (e) {
      final code = e is PlatformException ? e.code : e.runtimeType.toString();
      final safe = RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(code)
          ? code
          : 'unclassified';
      return 'sk1 error=$safe';
    }
  }
}
