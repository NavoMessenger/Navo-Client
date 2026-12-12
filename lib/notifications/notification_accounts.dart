import '../tdlib/td_client.dart';
import '../tdlib/json_helpers.dart';
import 'notification_store.dart';

/// Session identity survives process restarts, but never survives logout or
/// reuse of a numeric slot. Receiver registration is an independent concern.
class NotificationAccounts {
  NotificationAccounts._();
  static final shared = NotificationAccounts._();
  final store = const NotificationStore();
  final Map<int, ({int clientId, String key, int userId})> _validated = {};
  final Map<int, int> _epochs = {};
  bool isCurrent(int slot, String key) =>
      _validated[slot]?.key == key &&
      _validated[slot]?.clientId == TdClient.shared.clientId(slot);

  /// Determines whether a durable action can wait for the account to start.
  /// Persisted identity alone never authorizes sending a TDLib request.
  Future<bool> canRestore(int slot, String key) => store.transaction((tx) {
    final account = tx.read('accounts', '$slot');
    return account?['key'] == key && account?['revoked'] != true;
  });

  Future<String?> validate(int slot) async {
    final epoch = _epochs[slot] ?? 0;
    final client = TdClient.shared;
    final clientId = client.clientId(slot);
    if (clientId == null) return null;
    final cached = _validated[slot];
    if (cached?.clientId == clientId) return cached!.key;
    try {
      final me = await client.queryTo(
        {'@type': 'getMe'},
        clientId,
        timeout: const Duration(seconds: 3),
      );
      final userId = me.type == 'user' ? me.int64('id') : null;
      if (userId == null || client.clientId(slot) != clientId) return null;
      final key = await store.transaction((tx) {
        if ((_epochs[slot] ?? 0) != epoch) return null;
        final old = tx.read('accounts', '$slot');
        if (old?['user_id'] == userId && old?['revoked'] != true) {
          return old!['key'] as String;
        }
        final key = '$userId:${DateTime.now().microsecondsSinceEpoch}';
        tx.write('accounts', '$slot', {
          'id': '$slot',
          'slot': slot,
          'user_id': userId,
          'key': key,
          'revoked': false,
        });
        return key;
      });
      if (client.clientId(slot) != clientId ||
          (_epochs[slot] ?? 0) != epoch ||
          key == null)
        return null;
      _validated[slot] = (clientId: clientId, key: key, userId: userId);
      return key;
    } catch (_) {
      return null;
    }
  }

  Future<void> bindReceiver(int slot, int receiver) async {
    final key = await validate(slot);
    if (key == null) return;
    await store.transaction(
      (tx) => tx.write('receivers', '$receiver', {
        'id': '$receiver',
        'slot': slot,
        'key': key,
      }),
    );
  }

  Future<int?> slotForReceiver(int receiver) async {
    if (receiver == 0) return null;
    final row = await store.transaction(
      (tx) => tx.read('receivers', '$receiver'),
    );
    final slot = row?['slot'] as int?;
    if (slot == null || !TdClient.shared.configuredSlots.contains(slot))
      return null;
    return await validate(slot) == row?['key'] ? slot : null;
  }

  Future<int?> slotForTelegramUserId(int userId) async {
    if (userId == 0) return null;
    for (final slot in TdClient.shared.configuredSlots) {
      if (await validate(slot) == null) continue;
      if (_validated[slot]?.userId == userId) return slot;
    }
    return null;
  }

  Future<int?> telegramUserIdForSlot(int slot) async {
    if (await validate(slot) == null) return null;
    return _validated[slot]?.userId;
  }

  /// A background push runtime needs to choose the one database to open
  /// before a TDLib client exists. It must call [validate] after startup; this
  /// lookup is deliberately only a candidate and never authorizes routing.
  Future<int?> candidateSlotForReceiver(int receiver) async {
    if (receiver == 0) return null;
    final row = await store.transaction(
      (tx) => tx.read('receivers', '$receiver'),
    );
    return row?['slot'] as int?;
  }

  Future<void> revoke(int slot) async {
    _epochs[slot] = (_epochs[slot] ?? 0) + 1;
    _validated.remove(slot);
    await store.transaction((tx) {
      final row = tx.read('accounts', '$slot');
      if (row != null) tx.write('accounts', '$slot', {...row, 'revoked': true});
      for (final receiver in tx.all('receivers')) {
        if (receiver['slot'] == slot)
          tx.remove('receivers', receiver['id'] as String);
      }
    });
  }
}
