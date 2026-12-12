import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_entitlement_store.dart';

void main() {
  testWidgets(
    'identical entitlement refreshes do not notify; actual changes do',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = PlusEntitlementStore();
      addTearDown(store.dispose);
      var changes = 0;
      store.addListener(() => changes++);
      final free = <String, dynamic>{
        'environment': 'production',
        'active': false,
        'lifetime': false,
      };
      await tester.runAsync(() => store.apply(free));
      expect(changes, 1);
      await tester.runAsync(() => store.apply(free));
      expect(changes, 1);
      final active = {...free, 'active': true, 'lifetime': true};
      await tester.runAsync(() => store.apply(active));
      expect(changes, 2);
      expect(store.active, isTrue);
      await tester.runAsync(() => store.apply(active));
      expect(changes, 2);
      await tester.runAsync(() => store.apply(free));
      expect(changes, 3);
      expect(store.active, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
