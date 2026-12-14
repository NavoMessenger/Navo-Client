// Run with flutter test --no-pub --enable-vmservice tool/chat_retention_probe_test.dart
// Synthetic account only. Heap deltas include the VM test harness, not native memory.
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/tdlib/td_update_batch.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';
import 'package:vm_service/vm_service_io.dart';

import '../test/chat_state_store_test.dart' show chatSnapshot;

void main() {
  test(
    'measure retained chat heap after synchronization and eviction',
    () async {
      final uri = (await developer.Service.getInfo()).serverWebSocketUri;
      if (uri == null) {
        markTestSkipped('Requires --enable-vmservice');
        return;
      }
      final service = await vmServiceConnectUri(uri.toString());
      addTearDown(service.dispose);
      final isolate = developer.Service.getIsolateId(Isolate.current)!;
      const slot = 987654;
      final store = ChatStateStore.shared;
      final entities = TelegramEntityStore.shared;
      void clear() {
        store.clearSlot(slot);
        entities.clearSlot(slot);
      }

      addTearDown(clear);
      Future<int> heap() async {
        await Future<void>.delayed(Duration.zero);
        return (await service.getAllocationProfile(
          isolate,
          gc: true,
        )).memoryUsage!.heapUsage!;
      }

      void seed(int count) {
        for (var id = 1; id <= count; id++) {
          final batch = TdUpdateBatchBuilder()
            ..addRaw(jsonEncode(chatSnapshot(id: id, unread: id)));
          store.seedChat(
            batch.take().single as Map<String, dynamic>,
            accountSlot: slot,
          );
        }
      }

      seed(1000);
      clear();
      await heap();
      final baseline = await heap();
      seed(20000);
      final warm = await heap();
      entities.clearSlot(slot);
      final cold = await heap();
      expect(store.state(1, accountSlot: slot)!.unreadCount, 1);
      expect(store.state(20000, accountSlot: slot)!.unreadCount, 20000);
      // ignore: avoid_print
      print(
        'CHAT_HEAP count=20000 warm=${warm - baseline} cold=${cold - baseline}',
      );
    },
  );
}
