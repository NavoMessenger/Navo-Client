import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'notification_store.dart';

class NotificationActionInbox {
  const NotificationActionInbox({this.directoryOverride});
  final Directory? directoryOverride;
  NotificationStore get store =>
      NotificationStore(directoryOverride: directoryOverride);

  Future<void> enqueue(NotificationResponse response) async {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    final dismissed =
        response.notificationResponseType ==
        NotificationResponseType.notificationDismissed;
    final id = sha256
        .convert(utf8.encode('${dismissed ? 'dismiss' : 'open'}:$payload'))
        .toString();
    await store.transaction((tx) {
      if (tx.read('actions', id) != null) return;
      tx.write('actions', id, {
        'id': id,
        'payload': payload,
        'dismissed': dismissed,
        'received_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<List<({String id, String payload, bool dismissed})>> pending() async {
    await store.migrate('actions', 'notification-actions');
    return store.transaction(
      (tx) =>
          (tx.all('actions')..sort(
                (a, b) => (a['received_at']?.toString() ?? '').compareTo(
                  b['received_at']?.toString() ?? '',
                ),
              ))
              .map(
                (e) => (
                  id: e['id'] as String,
                  payload: e['payload'] as String,
                  dismissed: e['dismissed'] == true,
                ),
              )
              .toList(),
    );
  }

  Future<void> remove(String id) =>
      store.transaction((tx) => tx.remove('actions', id));
}

@pragma('vm:entry-point')
Future<void> notificationBackgroundResponseHandler(
  NotificationResponse response,
) => const NotificationActionInbox().enqueue(response);
