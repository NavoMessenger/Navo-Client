// Regression probe: both cache layers must obey the same eviction boundary.
// Uses synthetic objects only and never initializes TDLib or reads accounts.
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/snapshot_retention.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('entity pressure also releases full payloads in TD read cache', () {
    const slot = 654321;
    const client = 654321;
    final td = TdClient.forTesting(
      clients: {slot: client},
      activeSlot: slot,
      query: (_, _) async => {'@type': 'ok'},
    );
    final entities = TelegramEntityStore.forTesting(
      activeSlot: () => slot,
      query: (_) async => {'@type': 'ok'},
      onEvict: (slot, type, id) => td.evictReadEntity(slot, type.name, id),
    );
    addTearDown(() => entities.clearSlot(slot));
    for (var id = 1; id <= 9000; id++) {
      final chat = <String, dynamic>{
        '@type': 'chat',
        'id': id,
        'title': 'synthetic-$id',
        'unread_count': id,
        'last_message': {
          'id': id,
          'content': {
            '@type': 'messageText',
            'text': {'text': 'synthetic payload $id'},
          },
        },
      };
      // TdClient routes native updates into reads before notifying stores.
      td.applyUpdateForTesting({
        '@type': 'updateNewChat',
        '@client_id': client,
        'chat': chat,
      });
      entities.putForSlot(slot, TelegramEntityType.chat, id, chat);
    }
    entities.trimForMemoryPressure();
    var fullReads = 0;
    var readOnly = 0;
    for (var id = 1; id <= 9000; id++) {
      final full = td.cachedRead({
        '@type': 'getChat',
        'chat_id': id,
      }, clientId: client);
      if (full?['last_message'] == null) continue;
      fullReads++;
      if (entities.cachedForSlot(slot, TelegramEntityType.chat, id) == null) {
        readOnly++;
      }
    }
    expect(entities.entryCount, 4096);
    expect(fullReads, 4096);
    expect(readOnly, 0);
    // ignore: avoid_print
    print(
      'AUDIT entities=4096 full_read_payloads=$fullReads '
      'payloads_outside_entity_budget=$readOnly',
    );
  });

  test('entity budget stays compact under continuing background updates', () {
    final entities = TelegramEntityStore.forTesting(
      activeSlot: () => 1,
      query: (_) async => {'@type': 'ok'},
    );
    addTearDown(entities.dispose);
    void ingestChats() {
      for (var id = 1; id <= 1300; id++) {
        entities.put(TelegramEntityType.chat, id, {'id': id});
      }
    }

    entities.trimForMemoryPressure(background: true);
    ingestChats();
    expect(entities.entryCount, SnapshotRetention.backgroundEntries);
    expect(entities.cached(TelegramEntityType.chat, 1), isNull);
    expect(entities.cached(TelegramEntityType.chat, 1300), isNotNull);
    entities.setRetentionMode(SnapshotRetentionMode.foreground);
    ingestChats();
    expect(entities.entryCount, 1300);
  });
}
