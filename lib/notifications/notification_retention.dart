import '../tdlib/json_helpers.dart';
import 'notification_delivery_ledger.dart';
import 'notification_message_target.dart';

int? notificationMessageId(TdObject notification) {
  final type = notification.obj('type');
  return type?.type == 'notificationTypeNewMessage'
      ? type?.obj('message')?.int64('id')
      : type?.int64('message_id');
}

/// TDLib reports both withdrawals and evictions from its bounded active list
/// as removed IDs. Push placeholders are also removed during getDifference,
/// sometimes in a separate update before their real message arrives.
bool keepDeliveredMessage({
  required int removedId,
  required TdObject? removed,
  required int totalCount,
  required Map<int, TdObject> remaining,
}) {
  if (remaining.containsKey(removedId)) return true;
  if (totalCount > remaining.length &&
      remaining.keys.every((id) => id > removedId)) {
    return true;
  }
  if (removed == null) return false;
  final messageId = notificationMessageId(removed);
  if (messageId == null || messageId <= 0) return false;
  return removed.obj('type')?.type == 'notificationTypeNewPushMessage' ||
      remaining.values.any((item) => notificationMessageId(item) == messageId);
}

/// Match the same receipts against live TDLib objects and saved delivery
/// routes. A chat-level read is insufficient evidence for a topic.
class NotificationRetirement {
  NotificationRetirement.read(this.through) : _deleted = null;
  NotificationRetirement._delete(this._deleted) : through = 0;

  static NotificationRetirement? fromUpdate(TdObject update) {
    if (update.type == 'updateDeleteMessages' &&
        update.boolean('is_permanent') == true &&
        update.boolean('from_cache') != true) {
      final ids = update['message_ids'];
      if (ids is! List) return null;
      return NotificationRetirement._delete({
        for (final id in ids)
          if (int.tryParse('$id') case final int parsed) parsed,
      });
    }
    if (update.type != 'updateChatReadInbox') return null;
    final lastRead = update.int64('last_read_inbox_message_id') ?? 0;
    return lastRead > 0 ? NotificationRetirement.read(lastRead) : null;
  }

  final int through;
  final Set<int>? _deleted;

  bool _matches(int? id, bool topic) =>
      id != null &&
      id > 0 &&
      (_deleted?.contains(id) ?? (!topic && id <= through));

  bool matchesNotification(TdObject item) {
    final type = item.obj('type');
    final topic = notificationMessageTopic(type?.obj('message') ?? type);
    return _matches(notificationMessageId(item), topic.$1 != null);
  }

  bool matchesDelivery(NotificationDeliveryRecord record) => _matches(
    record.messageId,
    record.threadId != null || record.directMessagesTopic,
  );
}

/// Only routing metadata, never a copy of message content. Keep a way to
/// retract a posted alert even after TDLib stops listing its notification ID.
class DeliveredMessageIndex {
  final _byId = <int, NotificationDeliveryRecord>{};
  final _byChat = <(int, int), Map<int, NotificationDeliveryRecord>>{};

  void remember(int systemId, NotificationDeliveryRecord record) {
    if (!record.hasExactMessageRoute || record.isTerminal) return;
    forget(systemId);
    _byId[systemId] = record;
    final key = (record.accountSlot!, record.chatId!);
    (_byChat[key] ??= {})[systemId] = record;
  }

  Iterable<MapEntry<int, NotificationDeliveryRecord>> forChat(
    int slot,
    int chatId,
  ) => _byChat[(slot, chatId)]?.entries ?? const [];

  Iterable<MapEntry<int, NotificationDeliveryRecord>> forAccount(
    int slot,
    String key,
  ) sync* {
    for (final chat in _byChat.entries) {
      if (chat.key.$1 == slot) {
        yield* chat.value.entries.where((e) => e.value.accountKey == key);
      }
    }
  }

  bool contains(int systemId, NotificationDeliveryRecord record) =>
      identical(_byId[systemId], record);

  void forget(int systemId) {
    final record = _byId.remove(systemId);
    if (record == null) return;
    final key = (record.accountSlot!, record.chatId!);
    final chat = _byChat[key]!..remove(systemId);
    if (chat.isEmpty) _byChat.remove(key);
  }

  void clearSlot(int slot) {
    _byChat.removeWhere((key, _) => key.$1 == slot);
    _byId.removeWhere((_, record) => record.accountSlot == slot);
  }

  void clear() {
    _byChat.clear();
    _byId.clear();
  }
}
