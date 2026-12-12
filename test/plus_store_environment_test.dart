import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_store_environment.dart';

void main() {
  group('iOS entitlement environment', () {
    test('production-shaped receipt recovers a verified sandbox cache', () {
      expect(
        shouldRecoverCachedAppleEntitlement(
          cachedScope: 'sandbox',
          cachedActive: true,
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
        ),
        isTrue,
      );
      expect(
        shouldRecoverCachedAppleEntitlement(
          cachedScope: 'sandbox',
          cachedActive: true,
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.unknown,
        ),
        isTrue,
      );
    });

    test('matching sandbox runtime needs no StoreKit recovery', () {
      expect(
        shouldRecoverCachedAppleEntitlement(
          cachedScope: 'sandbox',
          cachedActive: true,
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.sandbox,
        ),
        isFalse,
      );
      expect(
        shouldRecoverCachedAppleEntitlement(
          cachedScope: 'sandbox',
          cachedActive: false,
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
        ),
        isFalse,
      );
    });
    test('production receipt ignores a persisted TestFlight scope', () {
      expect(
        selectPlusEntitlementScope(
          configured: 'production',
          cached: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
        ),
        'production',
      );
    });

    test('TestFlight receipt starts in sandbox without a prior cache', () {
      expect(
        selectPlusEntitlementScope(
          configured: 'production',
          cached: null,
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.sandbox,
        ),
        'sandbox',
      );
    });

    test('a verified production purchase remains valid in TestFlight', () {
      expect(
        selectPlusEntitlementScope(
          configured: 'production',
          cached: 'production',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.sandbox,
        ),
        'production',
      );
    });

    test('unknown runtime fails closed for cached sandbox rights', () {
      expect(
        selectPlusEntitlementScope(
          configured: 'production',
          cached: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.unknown,
        ),
        'production',
      );
    });

    test('server-verified sandbox grant overrides a stale receipt path', () {
      expect(
        canApplyPlusEntitlement(
          scope: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
          verifiedTransaction: true,
        ),
        isTrue,
      );
    });

    test('verified review transaction pins subsequent refresh to sandbox', () {
      expect(
        selectPlusEntitlementScope(
          configured: 'production',
          cached: null,
          verifiedTransactionScope: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
        ),
        'sandbox',
      );
      expect(
        canApplyPlusEntitlement(
          scope: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.production,
          verifiedTransaction: false,
          verifiedTransactionScope: 'sandbox',
        ),
        isTrue,
      );
    });

    test('verified sandbox purchase works before receipt refresh', () {
      expect(
        canApplyPlusEntitlement(
          scope: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.unknown,
          verifiedTransaction: true,
        ),
        isTrue,
      );
      expect(
        canApplyPlusEntitlement(
          scope: 'sandbox',
          enforceAppleRuntime: true,
          runtime: PlusStoreRuntimeEnvironment.unknown,
          verifiedTransaction: false,
        ),
        isFalse,
      );
    });
  });

  test('non-Apple platforms preserve their existing cached scope', () {
    expect(
      selectPlusEntitlementScope(
        configured: 'production',
        cached: 'sandbox',
        enforceAppleRuntime: false,
        runtime: PlusStoreRuntimeEnvironment.unknown,
      ),
      'sandbox',
    );
  });
}
