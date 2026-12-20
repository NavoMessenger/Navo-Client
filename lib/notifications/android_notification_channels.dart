import 'package:flutter_local_notifications/flutter_local_notifications.dart';

const androidNotificationIcon = '@mipmap/ic_launcher_monochrome';

const androidMessageChannel = AndroidNotificationChannel(
  'messages',
  'Messages',
  description: 'Incoming Navo messages',
  importance: Importance.high,
);

const androidSilentMessageChannel = AndroidNotificationChannel(
  'messages_silent',
  'Message updates',
  description: 'Silent messages and notification updates',
  importance: Importance.high,
  playSound: false,
  enableVibration: false,
);

const androidBackgroundMessageChannel = AndroidNotificationChannel(
  'push_generic',
  'Background message alerts',
  description: 'Private alerts when message details are unavailable',
  importance: Importance.high,
);

/// Null means the OS has no channel information (for example, before Android 8).
bool? androidChannelSoundEnabled(
  List<AndroidNotificationChannel>? channels,
  String id,
) {
  for (final channel in channels ?? const <AndroidNotificationChannel>[]) {
    if (channel.id == id) {
      return channel.playSound &&
          channel.importance.value >= Importance.defaultImportance.value;
    }
  }
  return null;
}

String androidDetailedNotificationGroup(
  int slot,
  int groupId, {
  int? threadId,
  int? notificationId,
}) =>
    'navo.$slot.$groupId${threadId == null ? '' : '.t$threadId'}${notificationId == null ? '' : '.n$notificationId'}';

bool androidDetailedGroupMatches(String? key, int slot, int groupId) {
  final match = _detailedGroup.firstMatch(key ?? '');
  return match != null && match[1] == '$slot' && match[2] == '$groupId';
}

final _detailedGroup = RegExp(r'^navo\.(\d+)\.(\d+)(?:\.t\d+)?(?:\.n\d+)?$');

int? androidDetailedNotificationSlot(String? groupKey) =>
    int.tryParse(_detailedGroup.firstMatch(groupKey ?? '')?.group(1) ?? '');

String androidGenericNotificationGroup(String deliveryId) =>
    'navo.push.$deliveryId';

/// NotificationManager may publish a post asynchronously. Only the exact
/// untagged local notification can take over from this delivery's fallback.
Future<bool> androidDetailIsVisible({
  required Future<List<ActiveNotification>> Function() active,
  required int systemId,
  required int slot,
  required int groupId,
}) async {
  // Stay within the headless delivery deadline. The first check is immediate.
  for (final delay in const [0, 80, 160, 320, 480]) {
    if (delay > 0) {
      await Future<void>.delayed(Duration(milliseconds: delay));
    }
    try {
      if ((await active()).any(
        (item) =>
            item.tag == null &&
            item.id == systemId &&
            androidDetailedGroupMatches(item.groupKey, slot, groupId),
      )) {
        return true;
      }
    } catch (_) {
      return false;
    }
  }
  return false;
}
