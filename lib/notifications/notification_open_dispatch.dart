import 'android_push_inbox.dart';
import 'notification_delivery_ledger.dart';
import 'notification_open_intent.dart';
import 'telegram_push_envelope.dart';

/// Missing identity during bootstrap is not evidence of logout/session reuse.
NotificationOpenResult? notificationAccountIdentityResult({
  required String? expected,
  required String? actual,
  bool removed = false,
}) {
  if (expected == null) return NotificationOpenResult.invalidTarget;
  if (removed) return NotificationOpenResult.permanentlyUnavailable;
  if (actual == null) return NotificationOpenResult.transientFailure;
  return actual == expected
      ? null
      : NotificationOpenResult.permanentlyUnavailable;
}

/// A generic Android alert can outlive its already-processed transport inbox.
/// Its persisted delivery is the only permitted fallback, never active chat.
Future<NotificationOpenResult> dispatchAndroidNotificationOpen({
  required String id,
  required AndroidPushInbox inbox,
  required NotificationDeliveryLedger ledger,
  required bool Function() current,
  required Future<NotificationOpenResult> Function(AndroidPushInboxItem)
  openInbox,
  required Future<NotificationOpenResult> Function(NotificationDeliveryRecord)
  openDelivery,
}) async {
  final item = await inbox.find(id);
  if (!current()) return NotificationOpenResult.cancelled;
  if (item != null) return openInbox(item);
  final delivery = await ledger.find(id);
  if (!current()) return NotificationOpenResult.cancelled;
  if (delivery == null) return NotificationOpenResult.permanentlyUnavailable;
  if (delivery.hasAmbiguousAccount ||
      delivery.hasAmbiguousChat ||
      delivery.hasAmbiguousTarget) {
    return NotificationOpenResult.invalidTarget;
  }
  return openDelivery(delivery);
}

/// Shared by all platform callbacks. Opaque remote messages must reach TDLib
/// before deciding whether they have a navigable target.
Future<NotificationOpenResult> dispatchNotificationOpen({
  required NotificationOpenIntent intent,
  required Future<NotificationOpenResult> Function() openRemote,
  required Future<NotificationOpenResult> Function() openLocal,
}) async {
  final kind = intent.source == NotificationOpenSource.remote
      ? TelegramPushEnvelope.parse(intent.transportPayload ?? '')?.kind ??
            NotificationOpenKind.system
      : intent.kind;
  if (kind == NotificationOpenKind.call) {
    return NotificationOpenResult.landedExactly;
  }
  if (intent.source == NotificationOpenSource.remote &&
      (kind == NotificationOpenKind.message ||
          kind == NotificationOpenKind.unresolved)) {
    return openRemote();
  }
  if (kind != NotificationOpenKind.message) {
    return NotificationOpenResult.invalidTarget;
  }
  return openLocal();
}
