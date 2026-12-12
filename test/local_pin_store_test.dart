import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/local_pin_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('keeps local pins isolated by account slot', () async {
    final store = LocalPinStore.testing();

    await Future.wait(<Future<void>>[
      store.setPinned(LocalPinStore.mainKey, 101, true, slot: 1),
      store.setPinned(LocalPinStore.archiveKey, 202, true, slot: 2),
    ]);

    expect(store.pinnedIds(LocalPinStore.mainKey, slot: 1), <int>{101});
    expect(store.pinnedIds(LocalPinStore.mainKey, slot: 2), isEmpty);
    expect(store.pinnedIds(LocalPinStore.archiveKey, slot: 1), isEmpty);
    expect(store.pinnedIds(LocalPinStore.archiveKey, slot: 2), <int>{202});
  });

  test('slot reuse cannot reload the discarded account pins', () async {
    const key = 'drachma.localPins.v1.s7';
    SharedPreferences.setMockInitialValues(<String, Object>{
      key: jsonEncode(<String, List<int>>{
        LocalPinStore.mainKey: <int>[7001],
      }),
    });
    final store = LocalPinStore.testing();
    await store.ensureSlotLoaded(slot: 7);
    expect(store.isPinned(LocalPinStore.mainKey, 7001, slot: 7), isTrue);

    final clearing = store.clearSlot(7);
    // Model an immediately-created new account reusing slot 7. Its load is
    // queued behind the removal and must not resurrect the old JSON value.
    final reloading = store.ensureSlotLoaded(slot: 7);
    await Future.wait(<Future<void>>[clearing, reloading]);

    expect(store.pinnedIds(LocalPinStore.mainKey, slot: 7), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(key), isFalse);
  });
}
