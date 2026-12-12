import 'package:flutter/services.dart';

import 'plus_platform.dart';

enum PlusStoreRuntimeEnvironment { production, sandbox, unknown }

bool shouldRecoverCachedAppleEntitlement({
  required String? cachedScope,
  required bool cachedActive,
  required bool enforceAppleRuntime,
  required PlusStoreRuntimeEnvironment runtime,
}) =>
    enforceAppleRuntime &&
    cachedScope == 'sandbox' &&
    cachedActive &&
    runtime != PlusStoreRuntimeEnvironment.sandbox;

/// Reads the distribution environment from the signed Apple application at
/// runtime. This cannot be a compile-time flag because the same uploaded build
/// can move from TestFlight to the App Store.
class PlusStoreEnvironment {
  static const _channel = MethodChannel('navo/store_environment');

  static Future<PlusStoreRuntimeEnvironment> current() async {
    if (!isAppleStorePlatform) return PlusStoreRuntimeEnvironment.unknown;
    try {
      final value = await _channel.invokeMethod<String>('current');
      return switch (value) {
        'production' => PlusStoreRuntimeEnvironment.production,
        'sandbox' => PlusStoreRuntimeEnvironment.sandbox,
        _ => PlusStoreRuntimeEnvironment.unknown,
      };
    } on PlatformException {
      return PlusStoreRuntimeEnvironment.unknown;
    } on MissingPluginException {
      return PlusStoreRuntimeEnvironment.unknown;
    }
  }
}

String selectPlusEntitlementScope({
  required String configured,
  required String? cached,
  String? verifiedTransactionScope,
  required bool enforceAppleRuntime,
  required PlusStoreRuntimeEnvironment runtime,
}) {
  final fallback = configured == 'sandbox' ? 'sandbox' : 'production';
  final cachedScope = cached == 'sandbox' || cached == 'production'
      ? cached
      : null;
  final verifiedScope =
      verifiedTransactionScope == 'sandbox' ||
          verifiedTransactionScope == 'production'
      ? verifiedTransactionScope
      : null;
  if (!enforceAppleRuntime) return cachedScope ?? fallback;
  // App Review can deliver a signed sandbox transaction while the installed
  // macOS application still exposes a production-shaped receipt URL. Once the
  // transaction has been verified by the server, its environment is the only
  // reliable scope for subsequent entitlement refreshes in this process.
  if (verifiedScope != null) return verifiedScope;
  return switch (runtime) {
    PlusStoreRuntimeEnvironment.production => 'production',
    // A production entitlement is valid in TestFlight too. Keep querying it
    // once the server has established that it exists; otherwise use sandbox.
    PlusStoreRuntimeEnvironment.sandbox =>
      cachedScope == 'production' ? 'production' : 'sandbox',
    // Fail closed when the receipt is temporarily unavailable. A verified
    // transaction can still establish sandbox for the current process.
    PlusStoreRuntimeEnvironment.unknown => 'production',
  };
}

bool canApplyPlusEntitlement({
  required String scope,
  required bool enforceAppleRuntime,
  required PlusStoreRuntimeEnvironment runtime,
  required bool verifiedTransaction,
  String? verifiedTransactionScope,
}) {
  if (scope == 'production' || !enforceAppleRuntime) return true;
  if (scope != 'sandbox') return false;
  // The verification service validates the signed transaction directly with
  // Apple's App Store Server API, including its environment. That result is
  // more authoritative than the local bundle receipt path. App Review can run
  // sandbox IAP on macOS while exposing a production-shaped receipt path.
  return verifiedTransaction ||
      verifiedTransactionScope == scope ||
      runtime == PlusStoreRuntimeEnvironment.sandbox;
}
