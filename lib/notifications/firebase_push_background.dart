import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_bootstrap.dart';
import '../firebase_options.dart';
import '../l10n/app_locale_controller.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/td_bindings.dart';
import '../tdlib/td_client.dart';
import 'android_notification_channels.dart';
import 'android_push_inbox.dart';
import 'notification_accounts.dart';
import 'notification_action_inbox.dart';
import 'notification_controller.dart';
import 'notification_delivery_ledger.dart';
import 'notification_delivery_preferences.dart';
import 'notification_open_intent.dart';
import 'notification_quick_action.dart';
import 'push_device_registrar.dart';
import 'tdlib_runtime_ownership.dart';
import 'telegram_notification_formatter.dart';
import 'telegram_push_envelope.dart';

/// Concurrent FCM callbacks share the headless isolate's TDLib singleton.
/// A second callback persists its ingress and uses generic recovery rather
/// than opening or shutting down a runtime that another callback still owns.
class AndroidTemporaryPushRuntimeGate {
  static const _name = 'im.navo.app.headless-notification-runtime';
  bool _busy = false;
  Future<T?> run<T>(
    Future<T> Function() operation, {
    Future<void> Function()? cleanup,
  }) async {
    if (_busy) return null;
    // FCM and the local notification receiver use separate Flutter engines.
    final owner = Platform.isAndroid ? ReceivePort() : null;
    if (owner != null &&
        !IsolateNameServer.registerPortWithName(owner.sendPort, _name)) {
      owner.close();
      return null;
    }
    _busy = true;
    try {
      return await operation();
    } finally {
      try {
        await cleanup?.call();
      } finally {
        if (owner != null &&
            IsolateNameServer.lookupPortByName(_name) == owner.sendPort) {
          IsolateNameServer.removePortNameMapping(_name);
        }
        owner?.close();
        _busy = false;
      }
    }
  }
}

final _temporaryPushRuntime = AndroidTemporaryPushRuntimeGate();

/// Android delivers inline actions on a separate Flutter engine. Never use the
/// currently selected account as a fallback or persist reply text on disk.
Future<void> runAndroidNotificationAction(NotificationResponse response) async {
  final payload = response.payload;
  final action = NotificationQuickAction.parse(
    response.actionId,
    response.input,
  );
  if (payload == null || action == null) return;
  try {
    final target = await localActionTarget(payload);
    final slot = target?.accountSlot;
    final key = target?.accountKey;
    if (target == null ||
        key == null ||
        slot == null ||
        response.id == null ||
        target.systemNotificationId != response.id) {
      return;
    }
    Future<bool?> delegate() =>
        TdlibRuntimeOwnership.shared.delegateToForeground(
          payload,
          target.id,
          action: action.id,
          input: action.text,
        );
    if (await delegate() != null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    AppLockController.shared.initialize(prefs);
    NotificationDeliveryPreferences.shared.initialize(prefs);
    if (!action.enabled ||
        !notificationActionsUnlocked ||
        !await NotificationAccounts.shared.canRestore(slot, key)) {
      return;
    }
    final client = TdClient.shared;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    do {
      var started = false;
      final handled = await _temporaryPushRuntime.run(
        () async {
          if (await delegate() != null) return true;
          started = true;
          await client
              .start(initialSlots: {slot})
              .timeout(const Duration(seconds: 8));
          if (await action.runBound(target)) {
            if (target.owner == NotificationPresentationOwner.genericLocal) {
              await finishAndroidFallbackAction(target);
            } else {
              await FlutterLocalNotificationsPlugin().cancel(
                id: target.systemNotificationId!,
              );
            }
          }
          return true;
        },
        cleanup: () async {
          if (started) {
            await client.shutdownAndroidPushRuntime().timeout(
              const Duration(seconds: 8),
            );
          }
        },
      );
      if (handled != null) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } while (DateTime.now().isBefore(deadline));
  } catch (_) {
    // Leave the notification actionable. Never log user input or retry an
    // uncertain send automatically.
  }
}

@visibleForTesting
Map<String, dynamic> firebaseMessageDataToTdPayload({
  required Map<String, dynamic> data,
  DateTime? sentTime,
}) {
  final payload = Map<String, dynamic>.from(data);
  // FCM data values arrive as strings; TDLib expects these Telegram fields
  // as JSON containers. Keep the encrypted p field opaque.
  for (final field in ['custom', 'loc_args']) {
    final value = payload[field];
    if (value is! String) continue;
    try {
      final decoded = jsonDecode(value);
      if (field == 'loc_args' ? decoded is List : decoded is Map) {
        payload[field] = decoded;
      }
    } on FormatException {
      // TDLib remains responsible for rejecting malformed payloads.
    }
  }
  if (!payload.containsKey('google.sent_time') && sentTime != null) {
    payload['google.sent_time'] = sentTime.millisecondsSinceEpoch;
  }
  return payload;
}

String tdPayloadForRemoteMessage(RemoteMessage message) => jsonEncode(
  firebaseMessageDataToTdPayload(
    data: message.data,
    sentTime: message.sentTime,
  ),
);

DateTime? remoteMessageSentAt(RemoteMessage message) {
  if (message.sentTime != null) return message.sentTime!.toUtc();
  final raw = message.data['google.sent_time'];
  final milliseconds = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
  return milliseconds == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
}

String normalizedRemotePayloadDigest(Map<String, dynamic> data) {
  final encrypted = data['p']?.toString();
  final canonical = encrypted != null && encrypted.isNotEmpty
      ? 'p:$encrypted'
      : (data.keys.toList()..sort())
            .map((key) => '$key=${data[key]}')
            .join('&');
  return NotificationDeliveryLedger.idForPayload(canonical);
}

int backgroundNotificationIdForReceiver(int receiverId) {
  final receiverHash = receiverId == 0
      ? 0
      : receiverId.toUnsigned(64) ^ (receiverId.toUnsigned(64) >> 32);
  return 0x4e410000 | (receiverHash & 0xffff);
}

@visibleForTesting
bool shouldShowGenericFcmNotification(RemoteMessage message) {
  if (message.notification != null || message.data.isEmpty) return false;
  final envelope = TelegramPushEnvelope.parse(
    tdPayloadForRemoteMessage(message),
  );
  return envelope != null &&
      !envelope.isControl &&
      envelope.kind != NotificationOpenKind.call;
}

int pushReceiverIdForPayload(String payload) {
  try {
    final raw = TdBindings.open().execute(
      jsonEncode({'@type': 'getPushReceiverId', 'payload': payload}),
    );
    if (raw == null) return 0;
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['@type'] != 'pushReceiverId') return 0;
    final id = decoded['id'];
    return id is int ? id : int.tryParse(id?.toString() ?? '') ?? 0;
  } on Object {
    return 0;
  }
}

Future<void> _showGenericBackgroundNotification(
  AndroidPushInboxItem item,
) async {
  final notifications = FlutterLocalNotificationsPlugin();
  await notifications.initialize(
    onDidReceiveBackgroundNotificationResponse:
        notificationBackgroundResponseHandler,
    settings: const InitializationSettings(
      android: AndroidInitializationSettings(androidNotificationIcon),
    ),
  );
  const channel = androidBackgroundMessageChannel;
  await notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(channel);
  final systemId = backgroundNotificationIdForReceiver(item.receiverId);
  final record = await const NotificationDeliveryLedger().find(item.id);
  final actionable =
      record != null &&
      record.status == NotificationDeliveryStatus.presenting &&
      record.receiverId == item.receiverId &&
      record.systemNotificationId == systemId &&
      hasRoutedAndroidFallback(record) &&
      notificationActionsUnlocked;
  await notifications.show(
    id: systemId,
    title: TelegramNotificationFormatter.appName,
    body: TelegramNotificationFormatter.genericMessageBody(),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        importance: channel.importance,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        actions: actionable
            ? androidMessageActions(canReply: record.replyAllowed)
            : null,
        groupKey: androidGenericNotificationGroup(item.id),
        visibility: NotificationVisibility.private,
        when: item.receivedAt.millisecondsSinceEpoch,
      ),
    ),
    payload: jsonEncode({
      'push_inbox_id': item.id,
      if (actionable) 'action_delivery_id': item.id,
    }),
  );
}

/// Processes a data-only FCM wake through TDLib before falling back to the
/// privacy-safe generic alert. A live root isolate owns existing databases; a
/// killed process gets a temporary TDLib runtime which closes before the FCM
/// callback returns. This is deliberately not a foreground/long-lived service.
Future<void> _processAndroidPushImmediately({
  required String payload,
  required String deliveryId,
  required int receiverId,
  required Future<void> Function(bool handled) completeDelivery,
}) async {
  final delegated = await TdlibRuntimeOwnership.shared.delegateToForeground(
    payload,
    deliveryId,
  );
  if (delegated != null || receiverId == 0) {
    // A live runtime retains database ownership even when it declines a push.
    await completeDelivery(delegated == true);
    return;
  }
  final usedRuntime = await _temporaryPushRuntime.run(
    () async {
      final handled = await _processTemporaryAndroidPush(
        payload: payload,
        deliveryId: deliveryId,
        receiverId: receiverId,
      );
      await completeDelivery(handled);
      return true;
    },
    cleanup: () async {
      try {
        await NotificationController.shared.stop();
      } finally {
        try {
          await TdClient.shared.shutdownAndroidPushRuntime().timeout(
            const Duration(seconds: 8),
          );
        } catch (_) {
          // TDLib keeps its shutdown barrier until native close completes.
        }
      }
    },
  );
  if (usedRuntime == null) await completeDelivery(false);
}

Future<bool> _processTemporaryAndroidPush({
  required String payload,
  required String deliveryId,
  required int receiverId,
}) async {
  final client = TdClient.shared;
  try {
    final candidateSlot = receiverId == 0
        ? null
        : await NotificationAccounts.shared.candidateSlotForReceiver(
            receiverId,
          );
    if (receiverId != 0 && candidateSlot == null) return false;
    await NotificationController.shared.start(backgroundPush: true);
    await client
        .start(initialSlots: candidateSlot == null ? null : {candidateSlot})
        .timeout(const Duration(seconds: 6));
    final slots = receiverId == 0
        ? client.configuredSlots.toList(growable: false)
        : [
            if (await NotificationAccounts.shared.slotForReceiver(receiverId)
                case final int slot)
              slot,
          ];
    if (slots.isEmpty) return false;

    var handled = false;
    for (final slot in slots) {
      final clientId = client.clientId(slot);
      if (clientId == null) continue;
      final state = await client
          .queryTo({'@type': 'getAuthorizationState'}, clientId)
          .timeout(const Duration(seconds: 2));
      if (state['@type'] != 'authorizationStateReady') continue;
      try {
        final delivered = await PushDeliveryCoordinator.shared.runProcessing(
          clientId: clientId,
          owner: PushPresentationOwner.noVisual,
          deliveryId: deliveryId,
          operation: () async {
            final failureRevision = NotificationController.shared.deliveryWork
                .failureRevision(clientId);
            await client
                .queryTo({
                  '@type': 'processPushNotification',
                  'payload': payload,
                }, clientId)
                .timeout(const Duration(seconds: 6));
            return NotificationController.shared.deliveryWork.drain(
              clientId,
              sinceFailureRevision: failureRevision,
              timeout: const Duration(seconds: 2),
            );
          },
        );
        if (!delivered) continue;
        handled = true;
      } on TdError catch (error) {
        // 406 means TDLib needs a connection before it can deliver updates.
        // Preserve the inbox and let the generic fallback retain a clickable
        // recovery target instead of calling this a completed delivery.
        if (error.code != 406) rethrow;
      }
    }
    return handled;
  } catch (_) {
    return false;
  }
}

@visibleForTesting
bool mayPresentGenericNotificationForTesting({
  required AndroidPushInboxItem item,
  required NotificationDeliveryRecord? delivery,
}) {
  if (item.systemPresented ||
      item.genericPresentation != AndroidGenericPresentation.none ||
      delivery?.alertAlreadyEmitted == true) {
    return false;
  }
  return switch (delivery?.status) {
    NotificationDeliveryStatus.presenting ||
    NotificationDeliveryStatus.presented ||
    NotificationDeliveryStatus.opened ||
    NotificationDeliveryStatus.removed => false,
    _ => true,
  };
}

/// Entrypoint used by the Android Firebase Messaging headless isolate.
///
/// Reuses the running TDLib owner, or briefly opens the receiver's account.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  _logAndroidPush('received');
  try {
    await FirebaseBootstrap.ensureInitialized(
      options: DefaultFirebaseOptions.android,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    AppLockController.shared.initialize(prefs);
    final preferences = NotificationDeliveryPreferences.shared;
    preferences.initialize(prefs);
    final sentAt = remoteMessageSentAt(message);
    if (!preferences.acceptsRemotePush(sentAt: sentAt)) {
      return;
    }
    final payload = tdPayloadForRemoteMessage(message);
    if (message.data.isEmpty) return;
    final locale =
        AppLocaleController.readSavedLocale(prefs) ??
        PlatformDispatcher.instance.locale;
    Intl.defaultLocale = AppLocalizations.resolve(locale).toLanguageTag();
    final receiverId = pushReceiverIdForPayload(payload);
    const inbox = AndroidPushInbox();
    final systemPresented = message.notification != null;
    final item = await inbox.enqueue(
      payload,
      receiverId: receiverId,
      systemPresented: systemPresented,
      remoteMessageId: message.messageId,
      receivedAt: sentAt,
    );
    const deliveryLedger = NotificationDeliveryLedger();
    final envelope = TelegramPushEnvelope.parse(payload);
    final target = envelope?.kind == NotificationOpenKind.message
        ? envelope?.target
        : null;
    await deliveryLedger.upsertAndroidWake(
      NotificationDeliveryRecord(
        id: item.id,
        receiverId: receiverId,
        accountSlot: null,
        telegramUserId: envelope?.userId,
        chatId: target?.chatId,
        messageId: target?.messageId,
        owner: item.systemPresented
            ? NotificationPresentationOwner.remoteSystem
            : NotificationPresentationOwner.noVisual,
        status: item.systemPresented
            ? NotificationDeliveryStatus.presented
            : NotificationDeliveryStatus.received,
        channel: item.systemPresented
            ? NotificationDeliveryChannel.remoteSystem
            : NotificationDeliveryChannel.none,
        alertAlreadyEmitted: item.systemPresented,
        receivedAt: item.receivedAt,
        remoteMessageId: message.messageId,
        remoteTag: message.notification?.android?.tag,
        remotePayloadDigest: normalizedRemotePayloadDigest(message.data),
      ),
    );
    // Android presents notification messages itself. Data-only Telegram pushes
    // need TDLib or a generic local alert before the headless work ends.
    if (item.systemPresented) return;
    await _processAndroidPushImmediately(
      payload: payload,
      deliveryId: item.id,
      receiverId: receiverId,
      completeDelivery: (handled) async {
        if (handled) {
          await inbox.remove(item.id);
          _logAndroidPush('tdlib_handled');
          return;
        }
        if (!shouldShowGenericFcmNotification(message)) return;
        // TDLib work can outlive a change to the remote-push switch.
        await prefs.reload();
        preferences.initialize(prefs);
        final delivery = await deliveryLedger.find(item.id);
        if (!preferences.acceptsRemotePush(sentAt: sentAt) ||
            !mayPresentGenericNotificationForTesting(
              item: item,
              delivery: delivery,
            )) {
          return;
        }
        final context = PushProcessingContext(
          ledger: deliveryLedger,
          deliveryId: item.id,
        );
        final claimed = await deliveryLedger.claimPresentation(
          item.id,
          owner: NotificationPresentationOwner.genericLocal,
          channel: NotificationDeliveryChannel.pushGeneric,
          systemId: backgroundNotificationIdForReceiver(receiverId),
        );
        if (!claimed) return;
        await inbox.markGenericPresenting(item.id);
        try {
          await _showGenericBackgroundNotification(item);
          await inbox.markGenericShown(item.id);
          await context.commitPresentation(alertEmitted: true);
          _logAndroidPush('fallback_submitted');
        } on Object {
          await context.fail('show_generic');
          rethrow;
        }
      },
    );
  } on Object catch (error) {
    _logAndroidPush('failed_${error.runtimeType}');
    // A background callback must never crash the host process. The main
    // isolate will still synchronize Telegram state when it next starts.
  }
}

void _logAndroidPush(String stage) {
  if (kDebugMode || kProfileMode) {
    debugPrint('[push] android_background=$stage');
  }
}

void registerAndroidFirebaseBackgroundHandler() {
  if (!kIsWeb && Platform.isAndroid) {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }
}
