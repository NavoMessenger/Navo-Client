import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app/navo_router.dart';
import '../firebase_bootstrap.dart';
import '../platform/google_play_services.dart';
import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'android_push_inbox.dart';
import 'apple_alert_verifier.dart';
import 'firebase_push_background.dart';
import 'notification_accounts.dart';
import 'notification_controller.dart';
import 'notification_delivery_ledger.dart';
import 'notification_delivery_preferences.dart';
import 'notification_message_target.dart';
import 'notification_open_coordinator.dart';
import 'notification_open_dispatch.dart';
import 'notification_open_intent.dart';
import 'notification_quick_action.dart';
import 'telegram_push_envelope.dart';

enum ApplePushEnvironment { sandbox, production, unavailable }

@immutable
class ApplePushRegistrationDiagnostic {
  const ApplePushRegistrationDiagnostic({
    required this.tokenAvailable,
    required this.environment,
    required this.tdlibResult,
  });

  const ApplePushRegistrationDiagnostic.initial()
    : tokenAvailable = false,
      environment = ApplePushEnvironment.unavailable,
      tdlibResult = 'not_started';

  final bool tokenAvailable;
  final ApplePushEnvironment environment;
  final String tdlibResult;

  ApplePushRegistrationDiagnostic copyWith({
    bool? tokenAvailable,
    ApplePushEnvironment? environment,
    String? tdlibResult,
  }) => ApplePushRegistrationDiagnostic(
    tokenAvailable: tokenAvailable ?? this.tokenAvailable,
    environment: environment ?? this.environment,
    tdlibResult: tdlibResult ?? this.tdlibResult,
  );

  /// Safe for diagnostics: intentionally contains no token or account value.
  String get safeSummary =>
      'token=${tokenAvailable ? 'available' : 'missing'} '
      'environment=${environment.name} tdlib=$tdlibResult';
}

@immutable
class ApplePushRegistration {
  const ApplePushRegistration({
    required this.deviceToken,
    required this.environment,
    required this.entitlementPresent,
    required this.bundleId,
    required this.authorizationStatus,
  });

  factory ApplePushRegistration.fromNative(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    final environment = switch (map['environment']?.toString()) {
      'sandbox' || 'development' => ApplePushEnvironment.sandbox,
      'production' => ApplePushEnvironment.production,
      _ => ApplePushEnvironment.unavailable,
    };
    final rawToken = map['deviceToken']?.toString().trim();
    return ApplePushRegistration(
      deviceToken: rawToken == null || rawToken.isEmpty ? null : rawToken,
      environment: environment,
      entitlementPresent: map['entitlementPresent'] == true,
      bundleId: map['bundleId']?.toString() ?? '',
      authorizationStatus: map['authorizationStatus']?.toString() ?? 'unknown',
    );
  }

  final String? deviceToken;
  final ApplePushEnvironment environment;
  final bool entitlementPresent;
  final String bundleId;
  final String authorizationStatus;

  bool get canRegister =>
      entitlementPresent &&
      environment != ApplePushEnvironment.unavailable &&
      deviceToken != null;
}

enum PushRegistrationStatus {
  waitingForNativeRegistration,
  registering,
  registered,
  retryScheduled,
  permanentlyUnavailable,
  localOnly,
}

enum PushTransport { appleApns, androidFcm, localOnly }

@immutable
class _PushAccountResolution {
  const _PushAccountResolution({this.slot, this.key, this.conflict = false});

  final int? slot;
  final String? key;
  final bool conflict;
}

enum PushAccountIdentityStatus { resolved, waiting, conflict }

@immutable
class PushAccountIdentityDecision {
  const PushAccountIdentityDecision(this.status, {this.slot});

  final PushAccountIdentityStatus status;
  final int? slot;
}

@visibleForTesting
PushAccountIdentityDecision reconcilePushAccountIdentity({
  required int? telegramUserId,
  required int? userSlot,
  required int? receiverSlot,
  required int? receiverSlotUserId,
  int? legacySingleSlot,
}) {
  if (telegramUserId != null) {
    if (receiverSlot != null && receiverSlotUserId != telegramUserId) {
      return const PushAccountIdentityDecision(
        PushAccountIdentityStatus.conflict,
      );
    }
    if (userSlot != null && receiverSlot != null && userSlot != receiverSlot) {
      return const PushAccountIdentityDecision(
        PushAccountIdentityStatus.conflict,
      );
    }
    final slot = userSlot ?? receiverSlot;
    return slot == null
        ? const PushAccountIdentityDecision(PushAccountIdentityStatus.waiting)
        : PushAccountIdentityDecision(
            PushAccountIdentityStatus.resolved,
            slot: slot,
          );
  }
  final slot = receiverSlot ?? legacySingleSlot;
  return slot == null
      ? const PushAccountIdentityDecision(PushAccountIdentityStatus.waiting)
      : PushAccountIdentityDecision(
          PushAccountIdentityStatus.resolved,
          slot: slot,
        );
}

const _appleNativeRegistrationRetryDelays = <Duration>[
  Duration(seconds: 3),
  Duration(seconds: 10),
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 2),
  Duration(minutes: 5),
  Duration(minutes: 10),
  Duration(minutes: 15),
];

@visibleForTesting
Duration appleNativeRegistrationRetryDelay(int attempt) {
  final index = attempt.clamp(
    0,
    _appleNativeRegistrationRetryDelays.length - 1,
  );
  return _appleNativeRegistrationRetryDelays[index];
}

/// Whether this build and device can subscribe to a remote push transport.
/// `unknown` is deliberately not shown as a settings choice: the registrar is
/// still discovering the platform capability.
enum RemotePushSupport { unknown, supported, unavailable }

/// User-facing lifecycle state for remote delivery. It intentionally exposes
/// no token, account identifier, APNs environment or TDLib error text.
enum RemotePushDeliveryState {
  enabling,
  waitingForSystemRegistration,
  registrationRejected,
  enabled,
  disabling,
  disabled,
  rateLimited,
  retryRequired,
  unavailable,
}

enum InvalidatedPushTokenDisposition { none, blocked, tokenChanged, expired }

@immutable
class PushAccountInspection {
  const PushAccountInspection({
    required this.usersByClient,
    required this.unresolvedClientIds,
  });

  final Map<int, int> usersByClient;
  final Set<int> unresolvedClientIds;
}

@visibleForTesting
Future<PushAccountInspection> inspectPushAccounts({
  required Iterable<int> clientIds,
  required Future<Map<String, dynamic>> Function(
    int clientId,
    Map<String, dynamic> request,
  )
  query,
}) async {
  final usersByClient = <int, int>{};
  final unresolvedClientIds = <int>{};
  for (final clientId in clientIds) {
    try {
      final state = await query(clientId, const {
        '@type': 'getAuthorizationState',
      });
      if (state.type != 'authorizationStateReady') continue;
      final me = await query(clientId, const {'@type': 'getMe'});
      final userId = me.int64('id');
      if (userId != null) {
        usersByClient[clientId] = userId;
      } else {
        unresolvedClientIds.add(clientId);
      }
    } catch (_) {
      unresolvedClientIds.add(clientId);
    }
  }
  return PushAccountInspection(
    usersByClient: usersByClient,
    unresolvedClientIds: unresolvedClientIds,
  );
}

@visibleForTesting
InvalidatedPushTokenDisposition invalidatedPushTokenDisposition({
  required String currentFingerprint,
  required String? invalidatedFingerprint,
  required DateTime? retryNotBefore,
  required DateTime now,
}) {
  if (invalidatedFingerprint == null) {
    return InvalidatedPushTokenDisposition.none;
  }
  if (invalidatedFingerprint != currentFingerprint) {
    return InvalidatedPushTokenDisposition.tokenChanged;
  }
  if (retryNotBefore != null && now.toUtc().isBefore(retryNotBefore.toUtc())) {
    return InvalidatedPushTokenDisposition.blocked;
  }
  return InvalidatedPushTokenDisposition.expired;
}

@visibleForTesting
bool invalidatedPushCooldownShouldClear({
  required bool tokenWasInvalidated,
  required Iterable<PushRegistrationStatus> applicableStatuses,
}) {
  final statuses = applicableStatuses.toList(growable: false);
  return !tokenWasInvalidated &&
      statuses.isNotEmpty &&
      statuses.every((status) => status == PushRegistrationStatus.registered);
}

RemotePushDeliveryState resolveRemotePushDeliveryState({
  required bool remotePushEnabled,
  required bool remoteUnregisterPending,
  required RemotePushSupport support,
  required Iterable<PushRegistrationState> registrationStates,
}) {
  final states = registrationStates.toList(growable: false);
  if (!remotePushEnabled) {
    if (!remoteUnregisterPending) return RemotePushDeliveryState.disabled;
    if (states.any((state) => state.diagnostic == 'rate_limited')) {
      return RemotePushDeliveryState.rateLimited;
    }
    return states.any((state) => state.diagnostic == 'unregister_failed')
        ? RemotePushDeliveryState.retryRequired
        : RemotePushDeliveryState.disabling;
  }
  if (states.any((state) => state.diagnostic == 'token_invalidated')) {
    return RemotePushDeliveryState.registrationRejected;
  }
  if (support == RemotePushSupport.unavailable ||
      states.any(
        (state) =>
            state.status == PushRegistrationStatus.permanentlyUnavailable,
      )) {
    return RemotePushDeliveryState.unavailable;
  }
  if (states.isNotEmpty &&
      states.every(
        (state) => state.status == PushRegistrationStatus.registered,
      )) {
    return RemotePushDeliveryState.enabled;
  }
  if (states.any(
    (state) =>
        state.status == PushRegistrationStatus.waitingForNativeRegistration,
  )) {
    return RemotePushDeliveryState.waitingForSystemRegistration;
  }
  if (states.any(
    (state) =>
        state.status == PushRegistrationStatus.retryScheduled &&
        state.diagnostic == 'rate_limited',
  )) {
    return RemotePushDeliveryState.rateLimited;
  }
  if (states.any(
    (state) =>
        state.status == PushRegistrationStatus.retryScheduled &&
        state.diagnostic != 'token_waiting' &&
        state.diagnostic != 'unregister_token_waiting',
  )) {
    return RemotePushDeliveryState.retryRequired;
  }
  return RemotePushDeliveryState.enabling;
}

enum AndroidPushAvailability {
  unknown,
  available,
  missing,
  disabled,
  updateRequired,
  updating,
  invalid,
  unavailable,
}

enum _PushPayloadOutcome {
  processed,
  waitingForClient,
  transientFailure,
  invalid,
}

@immutable
class _NativePushEvent {
  const _NativePushEvent({
    required this.payload,
    required this.systemPresented,
    required this.deliveryId,
    required this.requestId,
  });

  factory _NativePushEvent.fromArguments(Object? value) {
    if (value is String) {
      return _NativePushEvent(
        payload: value,
        systemPresented: null,
        deliveryId: null,
        requestId: null,
      );
    }
    if (value is Map) {
      final rawId = value['payloadDigest']?.toString();
      return _NativePushEvent(
        payload: value['payload']?.toString(),
        systemPresented: value['systemPresented'] is bool
            ? value['systemPresented'] as bool
            : null,
        deliveryId: rawId != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(rawId)
            ? rawId
            : null,
        requestId: value['requestIdentifier']?.toString(),
      );
    }
    return const _NativePushEvent(
      payload: null,
      systemPresented: null,
      deliveryId: null,
      requestId: null,
    );
  }

  final String? payload;
  final bool? systemPresented;
  final String? deliveryId;
  final String? requestId;
}

@immutable
class _QueuedPushPayload {
  const _QueuedPushPayload({
    required this.payload,
    required this.presentationOwner,
    required this.deliveryId,
    required this.remoteRequestId,
  });

  final String payload;
  final PushPresentationOwner? presentationOwner;
  final String? deliveryId;
  final String? remoteRequestId;
}

@immutable
class PushRegistrationState {
  const PushRegistrationState({
    required this.status,
    this.transport = PushTransport.localOnly,
    this.availability,
    this.pushReceiverId,
    this.diagnostic,
  });

  final PushRegistrationStatus status;
  final PushTransport transport;
  final AndroidPushAvailability? availability;
  final int? pushReceiverId;
  final String? diagnostic;
}

/// Apple APNs and Android FCM registration and delivery bridge for TDLib.
///
/// APNs alerts are displayed by the operating system. Incoming payloads are
/// passed to TDLib only, so this class never creates a duplicate local alert.
class PushDeviceRegistrar with WidgetsBindingObserver {
  PushDeviceRegistrar._();
  static final PushDeviceRegistrar shared = PushDeviceRegistrar._();

  static const _channel = MethodChannel('navo/push');
  static const _androidNotificationsChannel = MethodChannel(
    'navo/android_notifications',
  );
  final TdClient _client = TdClient.shared;
  final ConnectionStatus _connection = ConnectionStatus.shared;
  final NotificationDeliveryLedger _deliveryLedger =
      const NotificationDeliveryLedger();
  StreamSubscription? _sub;
  StreamSubscription<int>? _clientCreatedSub;
  StreamSubscription<int>? _authorizationReadySub;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _foregroundMessageSub;
  StreamSubscription<RemoteMessage>? _messageOpenedSub;
  ApplePushRegistration? _nativeRegistration;
  ApplePushRegistrationDiagnostic _appleDiagnostic =
      const ApplePushRegistrationDiagnostic.initial();
  String? _firebaseToken;
  AndroidPushAvailability _androidAvailability =
      AndroidPushAvailability.unknown;
  final AndroidPushInbox _androidInbox = const AndroidPushInbox();
  final Map<int, String> _registrationSignatureByClient = {};
  final Map<int, int> _receiverIdByClient = {};
  final Map<int, PushRegistrationState> _stateByClient = {};
  final Map<int, DateTime> _retryNotBeforeByClient = {};
  final Map<int, int> _retryAttemptByClient = {};
  final List<_QueuedPushPayload> _pendingPayloads = [];
  late final CoalescingAsyncRunner _registrationRunner = CoalescingAsyncRunner(
    () async {
      await _restoreAccountReceivers();
      await _registerReadyClients();
      if (Platform.isIOS || Platform.isMacOS) {
        for (final record in await _deliveryLedger.records()) {
          if (record.owner != NotificationPresentationOwner.remoteSystem ||
              record.accountKey != null ||
              record.hasAmbiguousAccount) {
            continue;
          }
          final account = await _resolvePushAccount(
            telegramUserId: record.telegramUserId,
            receiverId: record.receiverId,
          );
          final slot = account.slot;
          final key = account.key;
          if (slot == null ||
              key == null ||
              account.conflict ||
              (record.accountSlot != null && record.accountSlot != slot)) {
            continue;
          }
          await _deliveryLedger.update(
            record.id,
            (r) =>
                r.accountKey == null &&
                    !r.hasAmbiguousAccount &&
                    (r.accountSlot == null || r.accountSlot == slot)
                ? r.copyWith(accountSlot: slot, accountKey: key)
                : r,
          );
          if (record.isDeliveredAppleAlert) {
            await NotificationController.shared
                .reconcileAppleDeliveredNotification(
                  record.copyWith(accountSlot: slot, accountKey: key),
                );
          }
        }
        await NotificationController.shared.finishRemoteRestore();
      }
      await _drainNativePayloads();
      await _drainPendingPayloads();
      if (Platform.isAndroid) await _drainAndroidInbox();
    },
  );
  bool _running = false;
  bool _appleNativeRegistrationFailed = false;
  Future<void> _remoteToggleTail = Future<void>.value();
  int _nativeRetryAttempt = 0;
  Timer? _retryTimer;
  Timer? _nativeRetryTimer;
  Timer? _androidResumeTimer;
  Timer? _registrationRefreshTimer;
  bool _androidMessagingStarted = false;
  bool _androidInitialMessageRead = false;
  Future<void>? _androidMessagingStart;
  final ValueNotifier<int> remotePushCapabilityRevision = ValueNotifier(0);
  final ValueNotifier<RemotePushDeliveryState> remotePushDeliveryState =
      ValueNotifier(RemotePushDeliveryState.enabling);

  Map<int, PushRegistrationState> get states =>
      Map.unmodifiable(_stateByClient);

  AndroidPushAvailability get androidAvailability => _androidAvailability;

  ApplePushRegistrationDiagnostic get appleDiagnostic => _appleDiagnostic;

  PushTransport get transport {
    if (Platform.isIOS || Platform.isMacOS) return PushTransport.appleApns;
    if (Platform.isAndroid &&
        _androidAvailability == AndroidPushAvailability.available) {
      return PushTransport.androidFcm;
    }
    return PushTransport.localOnly;
  }

  RemotePushSupport get remotePushSupport {
    if (Platform.isAndroid) {
      return switch (_androidAvailability) {
        AndroidPushAvailability.available => RemotePushSupport.supported,
        AndroidPushAvailability.unknown ||
        AndroidPushAvailability.updating => RemotePushSupport.unknown,
        _ => RemotePushSupport.unavailable,
      };
    }
    if (Platform.isIOS || Platform.isMacOS) {
      final registration = _nativeRegistration;
      if (registration == null) return RemotePushSupport.unknown;
      return registration.entitlementPresent &&
              registration.environment != ApplePushEnvironment.unavailable
          ? RemotePushSupport.supported
          : RemotePushSupport.unavailable;
    }
    return RemotePushSupport.unavailable;
  }

  Future<void> setRemotePushEnabled(bool enabled) {
    final operation = _remoteToggleTail.then(
      (_) => _applyRemotePushEnabled(enabled),
    );
    _remoteToggleTail = operation.catchError((_) {});
    return operation;
  }

  Future<void> _applyRemotePushEnabled(bool enabled) async {
    final preferences = NotificationDeliveryPreferences.shared;
    if (preferences.remotePushEnabled == enabled &&
        !(preferences.remoteUnregisterPending && !enabled)) {
      return;
    }
    remotePushDeliveryState.value = enabled
        ? RemotePushDeliveryState.enabling
        : RemotePushDeliveryState.disabling;
    await preferences.setRemotePushEnabled(enabled);
    _retryTimer?.cancel();
    _retryNotBeforeByClient.clear();
    _retryAttemptByClient.clear();
    if (enabled) {
      if (Platform.isAndroid) {
        await _refreshAndroidAvailability();
      } else if (Platform.isIOS || Platform.isMacOS) {
        await _setAppleRemoteTransportEnabled(true);
        await _requestNativeRegistration();
      }
      unawaited(NotificationController.shared.requestPermissionsAfterLogin());
    }
    await _registrationRunner.schedule();
    _publishRemoteDeliveryState();
  }

  Future<void> start() async {
    if (_running ||
        !(Platform.isIOS || Platform.isMacOS || Platform.isAndroid)) {
      return;
    }
    _running = true;
    final preferences = NotificationDeliveryPreferences.shared;
    if (preferences.remotePushEnabled && preferences.remoteUnregisterPending) {
      // A previous enable may have been interrupted after its intent became
      // durable but before the obsolete unregister marker was cleared.
      await preferences.markRemoteUnregistered();
    }
    remotePushDeliveryState.value = preferences.remotePushEnabled
        ? RemotePushDeliveryState.enabling
        : preferences.remoteUnregisterPending
        ? RemotePushDeliveryState.disabling
        : RemotePushDeliveryState.disabled;
    NotificationDeliveryPreferences.shared.addListener(
      _handleDeliveryPreferenceChanged,
    );
    if (Platform.isIOS || Platform.isMacOS) {
      // A cold main-isolate start must always issue registerDevice again. These
      // caches are process-local, but clearing them explicitly also protects a
      // recreated root isolate from treating an earlier result as current.
      _clearRegistrationCaches();
      _updateAppleDiagnostic(tdlibResult: 'waiting_for_native');
    }
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isIOS || Platform.isMacOS) {
      _channel.setMethodCallHandler(_handleNativeMethod);
      await _channel.invokeMethod<void>('notificationBridgeReady');
    }
    _sub = _client
        .subscribeAll(types: const {'updateAuthorizationState'})
        .listen(_handleTdUpdate);
    _clientCreatedSub = _client.onClientCreated.listen((_) => _scheduleRun());
    _authorizationReadySub = _client.onAuthorizationReady.listen(
      (_) => _scheduleRun(),
    );
    _connection.addListener(_handleConnectionChanged);
    // TDLib recommends refreshing registration at least daily. Cold starts,
    // token changes and environment changes already clear the signature; this
    // covers the long-running desktop/mobile process too.
    _registrationRefreshTimer = Timer.periodic(const Duration(hours: 24), (_) {
      _registrationSignatureByClient.clear();
      _scheduleRun();
    });
    if (Platform.isAndroid) {
      await _restoreAndroidRemoteNotifications();
      await _refreshAndroidAvailability();
    } else {
      await _restoreAppleDeliveredNotifications();
      final preferences = NotificationDeliveryPreferences.shared;
      if (preferences.remotePushEnabled ||
          preferences.remoteUnregisterPending) {
        await _requestNativeRegistration();
      }
    }
    _scheduleRun();
  }

  Future<void> _restoreAndroidRemoteNotifications() async {
    try {
      final active = await _androidNotificationsChannel
          .invokeListMethod<Object?>('activeRemoteNotifications');
      final byMessageId = <String, int>{};
      final byTag = <String, int>{};
      final byPayloadDigest = <String, int>{};
      for (final value in active ?? const <Object?>[]) {
        if (value is! Map) continue;
        final map = Map<Object?, Object?>.from(value);
        final messageId = map['remoteMessageId']?.toString();
        final systemId = switch (map['systemNotificationId']) {
          final int id => id,
          final Object id => int.tryParse(id.toString()),
          _ => null,
        };
        if (messageId != null && messageId.isNotEmpty && systemId != null) {
          byMessageId[messageId] = systemId;
        }
        final digest = map['payloadDigest']?.toString();
        if (digest != null && digest.isNotEmpty && systemId != null) {
          byPayloadDigest[digest] = systemId;
        }
        final tag = map['tag']?.toString();
        if (tag != null && tag.isNotEmpty && systemId != null) {
          byTag[tag] = systemId;
        }
      }
      if (byMessageId.isEmpty && byTag.isEmpty && byPayloadDigest.isEmpty) {
        return;
      }
      for (final record in await _deliveryLedger.records()) {
        final messageId = record.remoteMessageId;
        final systemId =
            (messageId == null ? null : byMessageId[messageId]) ??
            (record.remoteTag == null ? null : byTag[record.remoteTag]) ??
            (record.remotePayloadDigest == null
                ? null
                : byPayloadDigest[record.remotePayloadDigest]);
        if (systemId == null) continue;
        await _deliveryLedger.upsert(
          record.copyWith(
            owner: NotificationPresentationOwner.remoteSystem,
            status: NotificationDeliveryStatus.presented,
            systemNotificationId: systemId,
            channel: NotificationDeliveryChannel.remoteSystem,
            alertAlreadyEmitted: true,
          ),
        );
      }
    } catch (_) {
      // Android versions before the inventory bridge still use live delivery.
    }
  }

  final _appleAlerts = AppleAlertVerifier(
    () async =>
        await _channel.invokeListMethod<Object?>('deliveredNotifications') ??
        const [],
  );

  bool get hasPendingAppleAlerts => _appleAlerts.hasPending;

  Future<void> waitForAppleAlert(int slot, int chatId, int? messageId) async {
    if (messageId == null || messageId <= 0) return;
    final user = await NotificationAccounts.shared.telegramUserIdForSlot(slot);
    if (user == null) return;
    final lateAlert = await _appleAlerts.waitFor(user, chatId, messageId);
    if (lateAlert == null ||
        !NotificationDeliveryPreferences.shared.remotePushEnabled) {
      return;
    }
    await _recordAppleIngress(
      payload: lateAlert.payload,
      deliveryId: NotificationDeliveryLedger.idForPayload(lateAlert.payload),
      requestId: lateAlert.id,
      presented: true,
    );
  }

  Future<void> _restoreAppleDeliveredNotifications() async {
    try {
      final raw = await _channel.invokeListMethod<Object?>(
        'deliveredNotifications',
      );
      final requests = <String, String>{};
      final redundant = <String>{};
      for (final value in raw ?? const <Object?>[]) {
        final event = _NativePushEvent.fromArguments(value);
        final payload = event.payload;
        if (payload == null || payload.isEmpty) continue;
        final id =
            event.deliveryId ??
            NotificationDeliveryLedger.idForPayload(payload);
        // Multiple requests can carry byte-identical payloads. They share
        // one ledger row, so keep only one request for an exact message.
        final request = event.requestId;
        if (request != null && request.isNotEmpty) {
          final prior = requests[id];
          if (prior != null && prior != request) {
            final envelope = TelegramPushEnvelope.parse(payload);
            if (envelope?.kind == NotificationOpenKind.message &&
                envelope?.userId != null &&
                envelope?.target?.messageId != null) {
              redundant.add(request);
              continue;
            }
          }
          requests[id] = request;
        }
        await _recordAppleIngress(
          payload: payload,
          deliveryId: id,
          requestId: event.requestId,
          presented: true,
        );
        await _deliveryLedger.store.transaction(
          (tx) => tx.write('ingress', id, {
            'id': id,
            'payload': payload,
            'presented': true,
            'request_id': event.requestId,
          }),
        );
      }
      if (redundant.isNotEmpty) await removeAppleRequests(redundant);
    } catch (_) {
      // Older native shells don't expose inventory; live callbacks still work.
    }
  }

  Future<void> _requestNativeRegistration() async {
    if (!_running) return;
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'registerForRemoteNotifications',
      );
      _setNativeRegistration(ApplePushRegistration.fromNative(raw));
    } on PlatformException catch (error) {
      if (Platform.isIOS || Platform.isMacOS) {
        _appleNativeRegistrationFailed = true;
        _updateAppleDiagnostic(tdlibResult: 'native_registration_failed');
        _markAllConfiguredWaitingForToken();
        _publishRemoteDeliveryState();
      } else {
        _log('native_request_failed', error.code);
      }
      _scheduleNativeRetry();
    }
  }

  Future<void> _setAppleRemoteTransportEnabled(bool enabled) async {
    if (!(Platform.isIOS || Platform.isMacOS)) return;
    try {
      await _channel.invokeMethod<void>(
        'setRemoteNotificationsEnabled',
        enabled,
      );
      if (!enabled) {
        _nativeRegistration = null;
        _notifyRemotePushCapabilityChanged();
      }
    } on PlatformException catch (error) {
      _log('native_transport_toggle_failed', error.code);
      if (!enabled) rethrow;
    }
  }

  Future<void> _refreshAndroidAvailability() async {
    if (!_running || !Platform.isAndroid) return;
    final services = await GooglePlayServices.availability();
    _androidAvailability = switch (services.status) {
      GooglePlayServicesStatus.available => AndroidPushAvailability.available,
      GooglePlayServicesStatus.missing => AndroidPushAvailability.missing,
      GooglePlayServicesStatus.disabled => AndroidPushAvailability.disabled,
      GooglePlayServicesStatus.updateRequired =>
        AndroidPushAvailability.updateRequired,
      GooglePlayServicesStatus.updating => AndroidPushAvailability.updating,
      GooglePlayServicesStatus.invalid => AndroidPushAvailability.invalid,
      GooglePlayServicesStatus.unavailable =>
        AndroidPushAvailability.unavailable,
      GooglePlayServicesStatus.unknown => AndroidPushAvailability.unknown,
    };
    _notifyRemotePushCapabilityChanged();
    if (_androidAvailability != AndroidPushAvailability.available) {
      _firebaseToken = null;
      _markAllConfiguredLocalOnly(_androidAvailability.name);
      _log('android_transport', 'local_only_${_androidAvailability.name}');
      return;
    }
    if (!NotificationDeliveryPreferences.shared.remotePushEnabled) {
      if (NotificationDeliveryPreferences.shared.remoteUnregisterPending) {
        await _ensureAndroidMessagingStarted();
      } else {
        _markAllConfiguredLocalOnly('disabled_by_user');
      }
      return;
    }
    await _ensureAndroidMessagingStarted();
  }

  Future<void> _ensureAndroidMessagingStarted() {
    final preferences = NotificationDeliveryPreferences.shared;
    if (!_running ||
        !Platform.isAndroid ||
        _androidAvailability != AndroidPushAvailability.available ||
        (!preferences.remotePushEnabled &&
            !preferences.remoteUnregisterPending)) {
      return Future.value();
    }
    return _androidMessagingStart ??= _startAndroidMessaging().whenComplete(() {
      _androidMessagingStart = null;
    });
  }

  Future<void> _startAndroidMessaging() async {
    try {
      await FirebaseBootstrap.ensureInitialized();
      if (!_running) return;
      final messaging = FirebaseMessaging.instance;
      if (!_androidMessagingStarted) {
        await messaging.setAutoInitEnabled(true);
        if (!_running) return;
        _tokenRefreshSub = messaging.onTokenRefresh.listen(
          _setFirebaseToken,
          onError: (Object error) {
            _log('fcm_token_refresh_failed', error.runtimeType.toString());
          },
        );
        _foregroundMessageSub = FirebaseMessaging.onMessage.listen(
          (message) => unawaited(_acceptFirebaseMessage(message)),
        );
        _messageOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen(
          (message) => unawaited(_acceptFirebaseMessage(message, opened: true)),
        );
        _androidMessagingStarted = true;
      }
      if (!_androidInitialMessageRead) {
        try {
          final initial = await messaging.getInitialMessage();
          if (!_running) return;
          if (initial != null) {
            await _acceptFirebaseMessage(initial, opened: true);
          }
          _androidInitialMessageRead = true;
        } on Object catch (error) {
          _log('fcm_initial_message_failed', error.runtimeType.toString());
        }
      }
      final token = await messaging.getToken();
      if (!_running) return;
      if (token != null && token.trim().isNotEmpty) {
        _setFirebaseToken(token);
      }
      if (token == null ||
          token.trim().isEmpty ||
          !_androidInitialMessageRead) {
        _scheduleNativeRetry();
      }
    } on Object catch (error) {
      _log('fcm_start_failed', error.runtimeType.toString());
      if (_running) _scheduleNativeRetry();
    }
  }

  void _setFirebaseToken(String token) {
    final normalized = token.trim();
    if (normalized.isEmpty || normalized == _firebaseToken) return;
    _firebaseToken = normalized;
    _nativeRetryAttempt = 0;
    _nativeRetryTimer?.cancel();
    _clearRegistrationCaches();
    _scheduleRun();
    _log('fcm_token', 'available');
  }

  Future<void> _acceptFirebaseMessage(
    RemoteMessage message, {
    bool opened = false,
  }) async {
    if (!NotificationDeliveryPreferences.shared.acceptsRemotePush(
      sentAt: remoteMessageSentAt(message),
    )) {
      return;
    }
    if (message.data.isEmpty) return;
    final payload = tdPayloadForRemoteMessage(message);
    final receiverId = _pushReceiverId(payload) ?? 0;
    final item = await _androidInbox.enqueue(
      payload,
      receiverId: receiverId,
      opened: opened,
      systemPresented: opened && message.notification != null,
      remoteMessageId: message.messageId,
      receivedAt: message.sentTime,
    );
    if (opened) await _androidInbox.markOpened(item.id);
    _scheduleRun();
  }

  Future<void> openAndroidInboxItem(String id) async {
    if (!Platform.isAndroid) return;
    await _androidInbox.markOpened(id);
    _scheduleRun();
  }

  void retryPendingNotificationOpens() {
    NotificationOpenCoordinator.shared.retry();
  }

  /// Entry used by a live root isolate when Android's FCM background isolate
  /// transfers a data push. It deliberately uses the already-open TDLib
  /// clients instead of creating another client for the same account database.
  Future<bool> processForegroundPush(String payload, String deliveryId) {
    if (!_running) return Future.value(false);
    return _processPayload(
      payload,
      allowQueue: true,
      presentationOwner: PushPresentationOwner.noVisual,
      deliveryId: deliveryId,
    );
  }

  Future<void> cancelAndroidFallback(int receiverId, String deliveryId) async {
    if (!Platform.isAndroid) return;
    try {
      await cancelMatchingAndroidFallback(
        backgroundNotificationIdForReceiver(receiverId),
        deliveryId,
      );
    } catch (_) {
      _log('android_fallback_cleanup', 'platform_unavailable');
    }
  }

  Future<void> clearAccountNotifications(int accountSlot) async {
    final records = (await _deliveryLedger.records())
        .where((r) => r.accountSlot == accountSlot)
        .toList();
    try {
      if (Platform.isIOS || Platform.isMacOS) {
        await _channel.invokeMethod<void>('removeDeliveredNotification', {
          'accountSlot': accountSlot,
          'requestIdentifiers': records
              .map((r) => r.remoteRequestId)
              .whereType<String>()
              .toSet()
              .toList(),
        });
      } else if (Platform.isAndroid) {
        await _androidNotificationsChannel
            .invokeMethod<void>('cancelRemoteNotifications', {
              'messageIds': records
                  .map((r) => r.remoteMessageId)
                  .whereType<String>()
                  .toSet()
                  .toList(),
            });
        for (final record in records) {
          if (record.owner == NotificationPresentationOwner.genericLocal) {
            await cancelAndroidFallback(record.receiverId, record.id);
          }
        }
      }
    } catch (_) {
      _log('account_notification_cleanup', 'platform_unavailable');
    }
  }

  Future<void> removeRemoteDeliveredNotification({
    required int accountSlot,
    String? accountKey,
    required int chatId,
    int? messageId,
    bool Function()? stillValid,
  }) async {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) return;
    try {
      final matches = await _deliveryLedger.forTarget(
        accountSlot: accountSlot,
        accountKey: accountKey,
        chatId: chatId,
        messageId: messageId,
      );
      if (matches.isEmpty || !(stillValid?.call() ?? true)) return;
      if (Platform.isIOS || Platform.isMacOS) {
        final requestIdentifiers = <String>{
          for (final record in matches)
            if (record.remoteRequestId != null &&
                record.remoteRequestId!.isNotEmpty)
              record.remoteRequestId!,
        };
        await _channel.invokeMethod<void>('removeDeliveredNotification', {
          'accountSlot': accountSlot,
          'requestIdentifiers': requestIdentifiers.toList(growable: false),
        });
      } else if (Platform.isAndroid) {
        for (final record in matches) {
          if (record.owner == NotificationPresentationOwner.genericLocal ||
              record.receiverId != 0 &&
                  record.owner == NotificationPresentationOwner.detailedLocal) {
            if (!(stillValid?.call() ?? true)) return;
            await cancelAndroidFallback(record.receiverId, record.id);
          }
        }
        if (!(stillValid?.call() ?? true)) return;
        final messageIds = <String>{
          for (final record in matches)
            if (record.remoteMessageId != null &&
                record.remoteMessageId!.isNotEmpty)
              record.remoteMessageId!,
        };
        if (messageIds.isNotEmpty) {
          await _androidNotificationsChannel.invokeMethod<void>(
            'cancelRemoteNotifications',
            {'messageIds': messageIds.toList(growable: false)},
          );
        }
      }
    } catch (_) {}
  }

  Future<bool> removeAppleRequests(Set<String> ids) async {
    if (!(Platform.isIOS || Platform.isMacOS) || ids.isEmpty) return false;
    try {
      await _channel.invokeMethod<int>('removeDeliveredNotification', {
        'requestIdentifiers': ids.toList(growable: false),
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> removeAppleDeliveredNotification({
    required int accountSlot,
    required int chatId,
    int? messageId,
  }) => removeRemoteDeliveredNotification(
    accountSlot: accountSlot,
    chatId: chatId,
    messageId: messageId,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_running &&
        (Platform.isIOS || Platform.isMacOS) &&
        state == AppLifecycleState.resumed) {
      unawaited(_channel.invokeMethod<void>('notificationBridgeReady'));
      final preferences = NotificationDeliveryPreferences.shared;
      if (preferences.remotePushEnabled ||
          preferences.remoteUnregisterPending) {
        unawaited(_requestNativeRegistration());
      }
      _scheduleRun();
      return;
    }
    if (!_running ||
        !Platform.isAndroid ||
        state != AppLifecycleState.resumed) {
      return;
    }
    unawaited(_refreshAndroidAvailability());
    // The local-notification tap callback arrives just after lifecycle resume.
    // Let it mark the inbox item before the normal resume drain consumes it.
    _androidResumeTimer?.cancel();
    _androidResumeTimer = Timer(const Duration(seconds: 1), _scheduleRun);
  }

  Future<bool> _handleAppleAction(Object? args) async {
    if (!(Platform.isIOS || Platform.isMacOS) ||
        args is! Map ||
        !notificationActionsUnlocked) {
      return false;
    }
    final event = _NativePushEvent.fromArguments(args);
    final payload = event.payload;
    final action = NotificationQuickAction.parse(
      args['action'] as String?,
      args['input'] as String?,
    );
    if (payload == null || action == null || !action.enabled) return false;
    if (args['local'] == true) {
      return NotificationController.shared.handleLocalQuickAction(
        payload,
        action.id,
        action.text,
      );
    }
    if (!NotificationDeliveryPreferences.shared.remotePushEnabled) return false;
    final envelope = TelegramPushEnvelope.parse(payload);
    if (envelope == null ||
        envelope.kind == NotificationOpenKind.call ||
        envelope.kind == NotificationOpenKind.system) {
      return false;
    }
    final id =
        event.deliveryId ?? NotificationDeliveryLedger.idForPayload(payload);
    final receiverId = _pushReceiverId(payload) ?? 0;
    if (envelope.userId == null && receiverId == 0) return false;
    // On cold launch the native bridge can be ready before TDLib getMe.
    // Wait only for the named account and never use the visible conversation.
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (true) {
      final candidate = await _resolvePushAccount(
        telegramUserId: envelope.userId,
        receiverId: receiverId,
      );
      if (candidate.conflict ||
          !notificationActionsUnlocked ||
          !NotificationDeliveryPreferences.shared.remotePushEnabled) {
        return false;
      }
      if (candidate.key != null) break;
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    await _recordAppleIngress(
      payload: payload,
      deliveryId: id,
      requestId: event.requestId,
      presented: true,
    );
    if (envelope.target?.messageId == null) {
      await _processPayload(
        payload,
        allowQueue: false,
        presentationOwner: PushPresentationOwner.remoteSystem,
        deliveryId: id,
        remoteRequestId: event.requestId,
      );
    }
    final delivery = await _deliveryLedger.waitForRoute(id);
    if (delivery == null ||
        delivery.status != NotificationDeliveryStatus.presented ||
        delivery.owner != NotificationPresentationOwner.remoteSystem) {
      return false;
    }
    final account = await _resolvePushAccount(
      telegramUserId: envelope.userId ?? delivery.telegramUserId,
      receiverId: receiverId,
    );
    final target = exactPushMessageTarget(
      payloadTarget: applePushTargetFromPayload(payload),
      delivery: delivery,
    );
    if (target == null ||
        account.conflict ||
        account.key == null ||
        account.key != delivery.accountKey ||
        account.slot != delivery.accountSlot) {
      return false;
    }
    final done = await action.runBound(
      delivery.copyWith(chatId: target.chatId, messageId: target.messageId),
    );
    if (done) {
      await removeRemoteDeliveredNotification(
        accountSlot: account.slot!,
        accountKey: account.key,
        chatId: target.chatId,
        messageId: target.messageId,
      );
    }
    return done;
  }

  Future<dynamic> _handleNativeMethod(MethodCall call) async {
    switch (call.method) {
      case 'registration':
        _setNativeRegistration(
          ApplePushRegistration.fromNative(call.arguments),
        );
        _scheduleRun();
        return true;
      case 'registrationError':
        _appleNativeRegistrationFailed = true;
        _updateAppleDiagnostic(tdlibResult: 'native_registration_failed');
        _markAllConfiguredWaitingForToken();
        _publishRemoteDeliveryState();
        _scheduleNativeRetry();
        return false;
      case 'notificationAction':
        try {
          return await _handleAppleAction(call.arguments);
        } catch (_) {
          // Do not include any inline text in platform exceptions or logs.
          return false;
        }
      case 'pushPayload':
        if (!NotificationDeliveryPreferences.shared.remotePushEnabled) {
          // A native event file returning false is retained and would otherwise
          // be replayed after the user enables push again.
          return true;
        }
        final event = _NativePushEvent.fromArguments(call.arguments);
        final payload = event.payload;
        if (payload == null || payload.isEmpty) return false;
        final id =
            event.deliveryId ??
            NotificationDeliveryLedger.idForPayload(payload);
        await _appleAlerts.record(
          payload: payload,
          presented:
              event.systemPresented ??
              (pushPayloadContainsSystemAlert(payload) ? null : false),
          requestId: event.requestId,
          persist: (presented, requestId) async {
            if (!NotificationDeliveryPreferences.shared.remotePushEnabled) {
              return;
            }
            // macOS can run TDLib even when hidden. Keep its local fallback
            // when the OS did not display a banner. iOS retains unknown.
            final shown = presented ?? (Platform.isMacOS ? false : null);
            await _recordAppleIngress(
              payload: payload,
              deliveryId: id,
              requestId: requestId,
              presented: shown == true,
            );
            await _deliveryLedger.store.transaction((tx) {
              final previous = tx.read('ingress', id);
              if (previous?['dismissed'] == true ||
                  (previous?['presented'] == true && shown != true)) {
                return;
              }
              tx.write('ingress', id, {
                'id': id,
                'payload': payload,
                'presented': shown,
                'request_id': requestId,
              });
            });
          },
        );
        _scheduleRun();
        return true;
      case 'pushOpened':
        final event = _NativePushEvent.fromArguments(call.arguments);
        final payload = event.payload;
        if (payload == null || payload.isEmpty) return false;
        final id =
            event.deliveryId ??
            NotificationDeliveryLedger.idForPayload(payload);
        final envelope = TelegramPushEnvelope.parse(payload);
        final target = applePushTargetFromPayload(payload);
        await _recordAppleIngress(
          payload: payload,
          deliveryId: id,
          requestId: event.requestId,
          presented: true,
        );
        await NotificationOpenCoordinator.shared.submit(
          id,
          NotificationOpenIntent(
            source: NotificationOpenSource.remote,
            kind: notificationOpenKindForPushPayload(payload),
            transportPayload: payload,
            deliveryId: id,
            platformRequestId: event.requestId,
            receiverId: _pushReceiverId(payload),
            telegramUserId: envelope?.userId,
            chatId: target?.chatId,
            messageId: target?.messageId,
          ),
        );
        // The durable open handler processes the payload before resolving its
        // target. Starting another processPushNotification here races the same
        // delivery and can produce duplicate TDLib updates during cold start.
        return true;
      case 'pushDismissed':
        final event = _NativePushEvent.fromArguments(call.arguments);
        final payload = event.payload;
        if (payload == null || payload.isEmpty) return false;
        final id =
            event.deliveryId ??
            NotificationDeliveryLedger.idForPayload(payload);
        // Do not acknowledge a remote dismissal until TDLib has associated the
        // encrypted push with one exact notification. In particular, a stale
        // receiver mapping must never remove a notification in the active
        // account just because it happens to be selected on screen.
        await _deliveryLedger.store.transaction((tx) {
          tx.write('ingress', id, {
            'id': id,
            'payload': payload,
            'presented': true,
            'dismissed': true,
            'request_id': event.requestId,
          });
        });
        _scheduleRun();
        return true;
      default:
        return null;
    }
  }

  Future<void> _recordAppleIngress({
    required String payload,
    required String deliveryId,
    required String? requestId,
    required bool presented,
  }) async {
    final envelope = TelegramPushEnvelope.parse(payload);
    final receiverId = _pushReceiverId(payload) ?? 0;
    final account = await _resolvePushAccount(
      telegramUserId: envelope?.userId,
      receiverId: receiverId,
    );
    await _deliveryLedger.upsert(
      NotificationDeliveryRecord(
        id: deliveryId,
        receiverId: receiverId,
        telegramUserId: envelope?.userId,
        accountSlot: account.slot,
        accountKey: account.key,
        owner: presented
            ? NotificationPresentationOwner.remoteSystem
            : NotificationPresentationOwner.noVisual,
        status: presented
            ? NotificationDeliveryStatus.presented
            : NotificationDeliveryStatus.received,
        receivedAt: DateTime.now().toUtc(),
        chatId: envelope?.target?.chatId,
        messageId: envelope?.target?.messageId,
        remoteRequestId: requestId,
        remotePayloadDigest: deliveryId,
        channel: presented
            ? NotificationDeliveryChannel.remoteSystem
            : NotificationDeliveryChannel.none,
        alertAlreadyEmitted: presented,
        hasAmbiguousAccount: account.conflict,
      ),
    );
    if (presented && requestId != null) {
      try {
        final record = await _deliveryLedger.find(deliveryId);
        if (record != null) {
          await NotificationController.shared
              .reconcileAppleDeliveredNotification(record);
        }
      } catch (_) {
        _log('apple_alert_reconciliation', 'deferred');
      }
    }
  }

  Future<void> _drainNativePayloads() async {
    final events = await _deliveryLedger.store.transaction(
      (tx) => tx.all('ingress'),
    );
    for (final event in events) {
      if (!NotificationDeliveryPreferences.shared.remotePushEnabled) {
        await _deliveryLedger.store.transaction(
          (tx) => tx.remove('ingress', event['id'] as String),
        );
        continue;
      }
      final payload = event['payload'] as String;
      final receiver = _pushReceiverId(payload);
      final outcome = receiver == null
          ? _PushPayloadOutcome.invalid
          : await _processPayloadForReceiver(
              payload,
              receiver,
              presentationOwner: event['presented'] == null
                  ? null
                  : event['presented'] == true
                  ? PushPresentationOwner.remoteSystem
                  : PushPresentationOwner.noVisual,
              deliveryId: event['id'] as String,
              remoteRequestId: event['request_id'] as String?,
            );
      final dismissed = event['dismissed'] == true;
      final dismissalHandled =
          !dismissed ||
          (outcome == _PushPayloadOutcome.processed &&
              await _dismissRemoteDelivery(event['id'] as String));
      if ((outcome == _PushPayloadOutcome.processed ||
              outcome == _PushPayloadOutcome.invalid) &&
          dismissalHandled) {
        await _deliveryLedger.store.transaction(
          (tx) => tx.remove('ingress', event['id'] as String),
        );
      }
    }
  }

  /// Returns true only after a system dismissal has been tied to the exact
  /// TDLib notification and the same stable account session still owns it.
  /// Ambiguous or not-yet-hydrated deliveries stay in ingress for retry.
  Future<bool> _dismissRemoteDelivery(String deliveryId) async {
    final delivery = await _deliveryLedger.waitForRoute(deliveryId);
    final slot = delivery?.accountSlot;
    final groupId = delivery?.notificationGroupId;
    final notificationId = delivery?.notificationId;
    final accountKey = delivery?.accountKey;
    if (slot == null ||
        groupId == null ||
        notificationId == null ||
        accountKey == null ||
        delivery!.hasAmbiguousAccount ||
        delivery.hasAmbiguousTarget) {
      return false;
    }
    final currentKey = await NotificationAccounts.shared.validate(slot);
    if (currentKey != accountKey) return false;
    final clientId = _client.clientId(slot);
    if (clientId == null ||
        !NotificationAccounts.shared.isCurrent(slot, accountKey)) {
      return false;
    }
    _client.sendTo({
      '@type': 'removeNotification',
      'notification_group_id': groupId,
      'notification_id': notificationId,
    }, clientId);
    await _deliveryLedger.markNotification(
      accountSlot: slot,
      accountKey: accountKey,
      notificationGroupId: groupId,
      notificationId: notificationId,
      status: NotificationDeliveryStatus.removed,
    );
    return true;
  }

  void _handleTdUpdate(TdScopedUpdate event) {
    final update = event.update;
    if (update.type != 'updateAuthorizationState') return;
    final state = update.obj('authorization_state');
    if (state?.type == 'authorizationStateReady') {
      _scheduleRun();
      return;
    }
    if (state?.type == 'authorizationStateLoggingOut' ||
        state?.type == 'authorizationStateClosed') {
      final clientId = event.clientId;
      _stateByClient.remove(clientId);
      _registrationSignatureByClient.remove(clientId);
      _receiverIdByClient.remove(clientId);
      _retryNotBeforeByClient.remove(clientId);
      _retryAttemptByClient.remove(clientId);
      _publishRemoteDeliveryState();
    }
  }

  void _handleConnectionChanged() {
    if (_connection.isReady) _scheduleRun();
  }

  void _setNativeRegistration(ApplePushRegistration registration) {
    final previous = _nativeRegistration;
    _nativeRegistration = registration;
    _updateAppleDiagnostic(
      tokenAvailable: registration.deviceToken != null,
      environment: registration.environment,
      tdlibResult: registration.canRegister
          ? 'waiting_for_tdlib'
          : 'not_registered',
    );
    if (previous?.deviceToken != registration.deviceToken ||
        previous?.environment != registration.environment ||
        previous?.entitlementPresent != registration.entitlementPresent) {
      _clearRegistrationCaches();
    }
    if (registration.deviceToken != null) {
      _appleNativeRegistrationFailed = false;
      _nativeRetryAttempt = 0;
      _nativeRetryTimer?.cancel();
    }
    if (!registration.entitlementPresent) {
      _markAllConfiguredPermanentlyUnavailable('entitlement_missing');
      _updateAppleDiagnostic(tdlibResult: 'entitlement_missing');
    }
    _notifyRemotePushCapabilityChanged();
  }

  void _notifyRemotePushCapabilityChanged() {
    remotePushCapabilityRevision.value++;
    _publishRemoteDeliveryState();
  }

  void _handleDeliveryPreferenceChanged() {
    if (!_running) return;
    if (NotificationDeliveryPreferences.shared.remotePushEnabled) {
      if (Platform.isAndroid &&
          _androidAvailability == AndroidPushAvailability.available) {
        unawaited(_ensureAndroidMessagingStarted());
      } else if (Platform.isIOS || Platform.isMacOS) {
        unawaited(_requestNativeRegistration());
      }
    }
    _scheduleRun();
  }

  void _publishRemoteDeliveryState() {
    final preferences = NotificationDeliveryPreferences.shared;
    final next = resolveRemotePushDeliveryState(
      remotePushEnabled: preferences.remotePushEnabled,
      remoteUnregisterPending: preferences.remoteUnregisterPending,
      support: remotePushSupport,
      registrationStates: _stateByClient.values,
    );
    if (remotePushDeliveryState.value != next) {
      remotePushDeliveryState.value = next;
    }
  }

  void _scheduleRun() {
    if (!_running) return;
    unawaited(_registrationRunner.schedule());
  }

  void _clearRegistrationCaches() {
    _registrationSignatureByClient.clear();
    _receiverIdByClient.clear();
    _stateByClient.clear();
    _retryNotBeforeByClient.clear();
    _retryAttemptByClient.clear();
    _retryTimer?.cancel();
  }

  Map<String, dynamic>? _currentDeviceToken() {
    if (Platform.isAndroid) {
      final token = _firebaseToken;
      if (_androidAvailability != AndroidPushAvailability.available ||
          token == null ||
          token.isEmpty) {
        return null;
      }
      return buildFirebasePushDeviceToken(token);
    }
    final registration = _nativeRegistration;
    if (registration == null || !registration.canRegister) return null;
    return buildApplePushDeviceToken(registration);
  }

  Future<void> _restoreAccountReceivers() async {
    final rows = await NotificationAccounts.shared.store.transaction(
      (tx) => tx.all('receivers'),
    );
    for (final row in rows) {
      final receiver = int.tryParse(row['id']?.toString() ?? '');
      if (receiver == null) continue;
      final slot = await NotificationAccounts.shared.slotForReceiver(receiver);
      final clientId = slot == null ? null : _client.clientId(slot);
      if (clientId != null) _receiverIdByClient[clientId] = receiver;
    }
    NotificationOpenCoordinator.shared.retry();
  }

  Future<bool> _deferForPersistedRateLimit(Iterable<int> clientIds) async {
    final clients = clientIds.toList(growable: false);
    if (clients.isEmpty) return false;
    final deadline =
        NotificationDeliveryPreferences.shared.remotePushRetryNotBefore;
    if (deadline == null) return false;
    final now = DateTime.now().toUtc();
    if (!now.isBefore(deadline)) {
      await NotificationDeliveryPreferences.shared.setRemotePushRetryNotBefore(
        null,
      );
      return false;
    }
    for (final clientId in clients) {
      _retryNotBeforeByClient[clientId] = deadline;
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.retryScheduled,
        transport: transport,
        availability: Platform.isAndroid ? _androidAvailability : null,
        diagnostic: 'rate_limited',
      );
    }
    _scheduleRetry();
    _publishRemoteDeliveryState();
    return true;
  }

  Future<void> _rememberRateLimit(Duration delay) async {
    final deadline = DateTime.now().toUtc().add(delay);
    final current =
        NotificationDeliveryPreferences.shared.remotePushRetryNotBefore;
    if (current == null || deadline.isAfter(current)) {
      await NotificationDeliveryPreferences.shared.setRemotePushRetryNotBefore(
        deadline,
      );
    }
  }

  Future<void> _registerReadyClients() async {
    if (!NotificationDeliveryPreferences.shared.remotePushEnabled) {
      if (!NotificationDeliveryPreferences.shared.remoteUnregisterPending) {
        _markAllConfiguredLocalOnly('disabled_by_user');
        _publishRemoteDeliveryState();
        return;
      }
      await _unregisterReadyClients();
      return;
    }
    final deviceToken = _currentDeviceToken();
    if (deviceToken == null) {
      if (Platform.isAndroid) {
        if (_androidAvailability == AndroidPushAvailability.available) {
          _markAllConfiguredWaitingForToken();
        } else {
          _markAllConfiguredLocalOnly(_androidAvailability.name);
        }
      } else if (Platform.isIOS || Platform.isMacOS) {
        _markAllConfiguredWaitingForToken();
      }
      _publishRemoteDeliveryState();
      return;
    }
    final tokenFingerprint = pushDeviceTokenFingerprint(deviceToken);
    final preferences = NotificationDeliveryPreferences.shared;
    var invalidatedFingerprint =
        preferences.invalidatedRemotePushTokenFingerprint;
    var invalidatedRetryAt = preferences.invalidatedRemotePushRetryNotBefore;
    final invalidatedDisposition = invalidatedPushTokenDisposition(
      currentFingerprint: tokenFingerprint,
      invalidatedFingerprint: invalidatedFingerprint,
      retryNotBefore: invalidatedRetryAt,
      now: DateTime.now().toUtc(),
    );
    if (invalidatedDisposition ==
        InvalidatedPushTokenDisposition.tokenChanged) {
      await preferences.setInvalidatedRemotePushTokenFingerprint(null);
      await preferences.setInvalidatedRemotePushRetryNotBefore(null);
      invalidatedFingerprint = null;
      invalidatedRetryAt = null;
    }
    final accounts = await _inspectPushAccounts();
    if (accounts.unresolvedClientIds.isNotEmpty) {
      final retryAt = DateTime.now().add(const Duration(seconds: 10));
      for (final clientId in accounts.unresolvedClientIds) {
        _retryNotBeforeByClient[clientId] = retryAt;
        _stateByClient[clientId] = PushRegistrationState(
          status: PushRegistrationStatus.retryScheduled,
          transport: transport,
          availability: Platform.isAndroid ? _androidAvailability : null,
          diagnostic: 'temporary_failure',
        );
      }
      _scheduleRetry();
      _publishRemoteDeliveryState();
      return;
    }
    final usersByClient = accounts.usersByClient;
    if (usersByClient.isEmpty) {
      _publishRemoteDeliveryState();
      return;
    }
    if (invalidatedDisposition == InvalidatedPushTokenDisposition.blocked &&
        invalidatedRetryAt != null) {
      for (final clientId in usersByClient.keys) {
        _retryNotBeforeByClient[clientId] = invalidatedRetryAt;
        _stateByClient[clientId] = PushRegistrationState(
          status: PushRegistrationStatus.retryScheduled,
          transport: transport,
          availability: Platform.isAndroid ? _androidAvailability : null,
          diagnostic: 'token_invalidated',
        );
      }
      _scheduleRetry();
      _publishRemoteDeliveryState();
      return;
    }
    if (await _deferForPersistedRateLimit(usersByClient.keys)) return;
    final userIds = usersByClient.values.toSet().toList()..sort();
    var sawTransientFailure = false;
    var hasPendingRetry = false;
    var tokenWasInvalidated = false;

    for (final entry in usersByClient.entries) {
      final clientId = entry.key;
      if (_stateByClient[clientId]?.status ==
          PushRegistrationStatus.permanentlyUnavailable) {
        continue;
      }
      final retryNotBefore = _retryNotBeforeByClient[clientId];
      if (retryNotBefore != null && DateTime.now().isBefore(retryNotBefore)) {
        hasPendingRetry = true;
        continue;
      }
      final signature = [
        transport.name,
        jsonEncode(deviceToken),
        ...userIds.map((id) => id.toString()),
      ].join('|');
      if (_registrationSignatureByClient[clientId] == signature &&
          (_receiverIdByClient[clientId] ?? 0) != 0) {
        continue;
      }
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.registering,
        transport: transport,
        availability: Platform.isAndroid ? _androidAvailability : null,
      );
      if (Platform.isIOS || Platform.isMacOS) {
        _updateAppleDiagnostic(tdlibResult: 'registering');
      }
      try {
        final response = await _client.queryTo(
          {
            '@type': 'registerDevice',
            'device_token': deviceToken,
            'other_user_ids': userIds
                .where((userId) => userId != entry.value)
                .toList(growable: false),
          },
          clientId,
          timeout: const Duration(seconds: 10),
        );
        final receiverId = response.int64('id');
        if (response.type != 'pushReceiverId' ||
            !isValidPushReceiverId(receiverId)) {
          throw StateError('TDLib returned no push receiver ID');
        }
        final validReceiverId = receiverId!;
        _receiverIdByClient[clientId] = validReceiverId;
        final slot = _slotForClient(clientId);
        if (slot != null)
          await NotificationAccounts.shared.bindReceiver(slot, validReceiverId);
        _registrationSignatureByClient[clientId] = signature;
        _retryNotBeforeByClient.remove(clientId);
        _retryAttemptByClient.remove(clientId);
        _stateByClient[clientId] = PushRegistrationState(
          status: PushRegistrationStatus.registered,
          transport: transport,
          availability: Platform.isAndroid ? _androidAvailability : null,
          pushReceiverId: validReceiverId,
        );
        if (Platform.isIOS || Platform.isMacOS) {
          _updateAppleDiagnostic(tdlibResult: 'registered');
        } else {
          _log('tdlib_registered', 'client_ready');
        }
      } catch (error) {
        if (isPermanentPushRegistrationError(error)) {
          final diagnostic = pushRegistrationDiagnostic(error);
          if (diagnostic == 'token_invalidated') {
            tokenWasInvalidated = true;
            final retryAt = DateTime.now().toUtc().add(
              const Duration(hours: 1),
            );
            await preferences.setInvalidatedRemotePushTokenFingerprint(
              tokenFingerprint,
            );
            await preferences.setInvalidatedRemotePushRetryNotBefore(retryAt);
            for (final affectedClientId in usersByClient.keys) {
              // TDLib rejected the shared transport token. Every account must
              // issue registerDevice again after the global cooldown; keeping
              // an old signature here would incorrectly skip that retry.
              _registrationSignatureByClient.remove(affectedClientId);
              _retryAttemptByClient.remove(affectedClientId);
              _retryNotBeforeByClient[affectedClientId] = retryAt;
              _stateByClient[affectedClientId] = PushRegistrationState(
                status: PushRegistrationStatus.retryScheduled,
                transport: transport,
                availability: Platform.isAndroid ? _androidAvailability : null,
                diagnostic: diagnostic,
              );
            }
            if (Platform.isIOS || Platform.isMacOS) {
              _updateAppleDiagnostic(tdlibResult: diagnostic);
            } else {
              _log('tdlib_registration_retry', diagnostic);
            }
            _scheduleRetry();
            break;
          }
          _stateByClient[clientId] = PushRegistrationState(
            status: PushRegistrationStatus.permanentlyUnavailable,
            transport: transport,
            availability: Platform.isAndroid ? _androidAvailability : null,
            diagnostic: diagnostic,
          );
          if (Platform.isIOS || Platform.isMacOS) {
            _updateAppleDiagnostic(tdlibResult: diagnostic);
          } else {
            _log('tdlib_registration_permanent', diagnostic);
          }
        } else {
          sawTransientFailure = true;
          final retryAttempt = _retryAttemptByClient[clientId] ?? 0;
          _retryAttemptByClient[clientId] = (retryAttempt + 1).clamp(0, 8);
          final retryDelay = pushRegistrationRetryDelay(error, retryAttempt);
          _retryNotBeforeByClient[clientId] = DateTime.now().add(retryDelay);
          if (isPushRateLimited(error)) await _rememberRateLimit(retryDelay);
          _stateByClient[clientId] = PushRegistrationState(
            status: PushRegistrationStatus.retryScheduled,
            transport: transport,
            availability: Platform.isAndroid ? _androidAvailability : null,
            diagnostic: isPushRateLimited(error)
                ? 'rate_limited'
                : 'temporary_failure',
          );
          final diagnostic = pushTransientDiagnostic(error);
          if (Platform.isIOS || Platform.isMacOS) {
            _updateAppleDiagnostic(tdlibResult: 'retry_$diagnostic');
          } else {
            _log('tdlib_registration_retry', diagnostic);
          }
        }
      }
    }
    if (invalidatedPushCooldownShouldClear(
      tokenWasInvalidated: tokenWasInvalidated,
      applicableStatuses: usersByClient.keys.map(
        (clientId) =>
            _stateByClient[clientId]?.status ??
            PushRegistrationStatus.waitingForNativeRegistration,
      ),
    )) {
      await preferences.setInvalidatedRemotePushTokenFingerprint(null);
      await preferences.setInvalidatedRemotePushRetryNotBefore(null);
    }
    if (sawTransientFailure || hasPendingRetry) _scheduleRetry();
    _publishRemoteDeliveryState();
  }

  Future<void> _unregisterReadyClients() async {
    final accounts = await _inspectPushAccounts();
    final usersByClient = accounts.usersByClient;
    final unresolvedClientIds = accounts.unresolvedClientIds;
    if (unresolvedClientIds.isNotEmpty) {
      final retryAt = DateTime.now().add(const Duration(seconds: 10));
      for (final clientId in unresolvedClientIds) {
        _retryNotBeforeByClient[clientId] = retryAt;
        _stateByClient[clientId] = PushRegistrationState(
          status: PushRegistrationStatus.retryScheduled,
          transport: transport,
          availability: Platform.isAndroid ? _androidAvailability : null,
          diagnostic: 'unregister_failed',
        );
      }
    }
    final deviceToken = _currentDeviceToken();
    final pendingClientIds = usersByClient.keys
        .where((clientId) {
          final current = _stateByClient[clientId];
          return current?.status != PushRegistrationStatus.localOnly ||
              current?.diagnostic != 'disabled_by_user';
        })
        .toList(growable: false);
    if (await _deferForPersistedRateLimit(pendingClientIds)) return;
    final now = DateTime.now();
    final clientIds = pendingClientIds
        .where((clientId) {
          final retryNotBefore = _retryNotBeforeByClient[clientId];
          return retryNotBefore == null || !now.isBefore(retryNotBefore);
        })
        .toList(growable: false);
    final deferredClientIds = pendingClientIds.toSet()..removeAll(clientIds);
    if (clientIds.isEmpty && deferredClientIds.isNotEmpty) {
      _scheduleRetry();
      _publishRemoteDeliveryState();
      return;
    }
    final result = await unregisterRemoteDevices(
      clientIds: clientIds,
      deviceToken: deviceToken,
      unregister: (clientId, token) => _client.queryTo(
        {
          '@type': 'registerDevice',
          'device_token': emptyPushDeviceToken(token),
          'other_user_ids': const <int>[],
        },
        clientId,
        timeout: const Duration(seconds: 10),
      ),
    );
    for (final clientId in result.succeeded) {
      _registrationSignatureByClient.remove(clientId);
      _retryNotBeforeByClient.remove(clientId);
      _retryAttemptByClient.remove(clientId);
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.localOnly,
        transport: PushTransport.localOnly,
        availability: Platform.isAndroid ? _androidAvailability : null,
        diagnostic: 'disabled_by_user',
      );
    }
    for (final clientId in result.pending) {
      final error = result.failures[clientId];
      final retryAttempt = _retryAttemptByClient[clientId] ?? 0;
      if (error != null) {
        _retryAttemptByClient[clientId] = (retryAttempt + 1).clamp(0, 8);
      }
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.retryScheduled,
        transport: transport,
        availability: Platform.isAndroid ? _androidAvailability : null,
        diagnostic: deviceToken == null
            ? 'unregister_token_waiting'
            : isPushRateLimited(error)
            ? 'rate_limited'
            : 'unregister_failed',
      );
      _retryNotBeforeByClient[clientId] = DateTime.now().add(
        deviceToken == null
            ? const Duration(seconds: 10)
            : pushRegistrationRetryDelay(error!, retryAttempt),
      );
      if (isPushRateLimited(error)) {
        await _rememberRateLimit(
          pushRegistrationRetryDelay(error!, retryAttempt),
        );
      }
    }
    final stillPending = {
      ...deferredClientIds,
      ...result.pending,
      ...unresolvedClientIds,
    };
    if (stillPending.isNotEmpty) {
      final firstFailure = result.failures.isEmpty
          ? null
          : result.failures.values.first;
      _log(
        'tdlib_unregister_retry',
        deviceToken == null
            ? 'token_waiting'
            : firstFailure == null
            ? 'deferred'
            : pushTransientDiagnostic(firstFailure),
      );
      _scheduleRetry();
    } else {
      if (Platform.isAndroid && _androidMessagingStarted) {
        try {
          await FirebaseMessaging.instance.setAutoInitEnabled(false);
          await FirebaseMessaging.instance.deleteToken();
          _firebaseToken = null;
        } catch (error) {
          _log('fcm_transport_disable_failed', error.runtimeType.toString());
          for (final clientId in clientIds) {
            _stateByClient[clientId] = PushRegistrationState(
              status: PushRegistrationStatus.retryScheduled,
              transport: transport,
              availability: _androidAvailability,
              diagnostic: 'unregister_failed',
            );
            _retryNotBeforeByClient[clientId] = DateTime.now().add(
              const Duration(seconds: 10),
            );
          }
          _retryNotBeforeByClient[-1] = DateTime.now().add(
            const Duration(seconds: 10),
          );
          _scheduleRetry();
          _publishRemoteDeliveryState();
          return;
        }
      } else if (Platform.isIOS || Platform.isMacOS) {
        try {
          await _setAppleRemoteTransportEnabled(false);
        } catch (_) {
          for (final clientId in clientIds) {
            _stateByClient[clientId] = PushRegistrationState(
              status: PushRegistrationStatus.retryScheduled,
              transport: transport,
              diagnostic: 'unregister_failed',
            );
            _retryNotBeforeByClient[clientId] = DateTime.now().add(
              const Duration(seconds: 10),
            );
          }
          _retryNotBeforeByClient[-1] = DateTime.now().add(
            const Duration(seconds: 10),
          );
          _scheduleRetry();
          _publishRemoteDeliveryState();
          return;
        }
      }
      _retryNotBeforeByClient.remove(-1);
      await NotificationDeliveryPreferences.shared.markRemoteUnregistered();
    }
    _publishRemoteDeliveryState();
  }

  void _scheduleRetry() {
    if (!_running || _retryNotBeforeByClient.isEmpty) return;
    final next = _retryNotBeforeByClient.values.reduce(
      (a, b) => a.isBefore(b) ? a : b,
    );
    final remaining = next.difference(DateTime.now());
    _retryTimer?.cancel();
    _retryTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _scheduleRun,
    );
  }

  void _scheduleNativeRetry() {
    if (!_running || (_nativeRetryTimer?.isActive ?? false)) return;
    final delay = appleNativeRegistrationRetryDelay(_nativeRetryAttempt);
    _nativeRetryAttempt = (_nativeRetryAttempt + 1).clamp(
      0,
      _appleNativeRegistrationRetryDelays.length,
    );
    _nativeRetryTimer = Timer(
      delay,
      () => unawaited(
        Platform.isAndroid
            ? _ensureAndroidMessagingStarted()
            : _requestNativeRegistration(),
      ),
    );
  }

  Future<bool> _processPayload(
    String payload, {
    required bool allowQueue,
    PushPresentationOwner? presentationOwner,
    String? deliveryId,
    String? remoteRequestId,
  }) async {
    final receiverId = _pushReceiverId(payload);
    if (receiverId == null) return false;
    final outcome = await _processPayloadForReceiver(
      payload,
      receiverId,
      presentationOwner: presentationOwner,
      deliveryId: deliveryId,
      remoteRequestId: remoteRequestId,
    );
    if (outcome == _PushPayloadOutcome.waitingForClient &&
        allowQueue &&
        _pendingPayloads.length < 32) {
      _pendingPayloads.add(
        _QueuedPushPayload(
          payload: payload,
          presentationOwner: presentationOwner,
          deliveryId: deliveryId,
          remoteRequestId: remoteRequestId,
        ),
      );
      _scheduleRun();
    }
    return outcome == _PushPayloadOutcome.processed;
  }

  int? _pushReceiverId(String payload) {
    final result = _client.execute({
      '@type': 'getPushReceiverId',
      'payload': payload,
    });
    final receiverId = result?.int64('id');
    if (result?.type == 'pushReceiverId' && receiverId != null) {
      return receiverId;
    }
    _log('payload_receiver_failed', result?.type ?? 'no_result');
    return null;
  }

  Future<_PushPayloadOutcome> _processPayloadForReceiver(
    String payload,
    int receiverId, {
    PushPresentationOwner? presentationOwner,
    String? deliveryId,
    String? remoteMessageId,
    String? remoteRequestId,
    String? remoteTag,
    String? remotePayloadDigest,
  }) async {
    final resolvedDeliveryId =
        deliveryId ?? NotificationDeliveryLedger.idForPayload(payload);
    final existing = Platform.isIOS || Platform.isMacOS
        ? await _deliveryLedger.find(resolvedDeliveryId)
        : null;
    final resolvedOwner = existing?.isDeliveredAppleAlert == true
        ? PushPresentationOwner.remoteSystem
        : presentationOwner ??
              (pushPayloadContainsSystemAlert(payload)
                  ? PushPresentationOwner.remoteSystem
                  : PushPresentationOwner.noVisual);
    final envelope = TelegramPushEnvelope.parse(payload);
    final payloadTarget = applePushTargetFromPayload(payload);
    final account = await _resolvePushAccount(
      telegramUserId: envelope?.userId,
      receiverId: receiverId,
    );
    final resolvedSlot = account.slot;
    await _deliveryLedger.upsert(
      NotificationDeliveryRecord(
        id: resolvedDeliveryId,
        receiverId: receiverId,
        accountSlot: resolvedSlot,
        accountKey: account.key,
        telegramUserId: envelope?.userId,
        chatId: payloadTarget?.chatId,
        messageId: payloadTarget?.messageId,
        owner: switch (resolvedOwner) {
          PushPresentationOwner.remoteSystem =>
            NotificationPresentationOwner.remoteSystem,
          PushPresentationOwner.genericLocal =>
            NotificationPresentationOwner.genericLocal,
          PushPresentationOwner.noVisual =>
            NotificationPresentationOwner.noVisual,
        },
        status:
            Platform.isAndroid &&
                resolvedOwner == PushPresentationOwner.remoteSystem
            ? NotificationDeliveryStatus.presented
            : NotificationDeliveryStatus.processing,
        receivedAt: DateTime.now().toUtc(),
        remoteMessageId: remoteMessageId,
        remoteRequestId: remoteRequestId,
        remoteTag: remoteTag,
        remotePayloadDigest:
            remotePayloadDigest ??
            (remoteRequestId == null ? null : resolvedDeliveryId),
        channel: resolvedOwner == PushPresentationOwner.remoteSystem
            ? NotificationDeliveryChannel.remoteSystem
            : resolvedOwner == PushPresentationOwner.genericLocal
            ? NotificationDeliveryChannel.pushGeneric
            : NotificationDeliveryChannel.none,
        alertAlreadyEmitted:
            resolvedOwner == PushPresentationOwner.remoteSystem,
        hasAmbiguousAccount: account.conflict,
      ),
    );
    if (account.conflict) {
      _log('payload_account_conflict', 'rejected');
      return _PushPayloadOutcome.invalid;
    }
    final resolvedClientId = resolvedSlot == null
        ? null
        : _client.clientId(resolvedSlot);
    final clients = resolvedClientId == null
        ? selectPushClientIds(
            receiverId: receiverId,
            receiverIdsByClient: _receiverIdByClient,
            configuredClientIds: _configuredClientIds(),
          )
        : <int>{resolvedClientId};
    if (clients.isEmpty) {
      _log(
        'payload_receiver_waiting',
        receiverId == 0 ? 'broadcast' : 'unknown',
      );
      return _PushPayloadOutcome.waitingForClient;
    }
    if (presentationOwner == null) {
      PushDeliveryCoordinator.shared.noteSystemPayload(
        payload,
        accountSlot: resolvedSlot,
      );
    }
    var handled = false;
    var needsRetry = false;
    for (final clientId in clients) {
      try {
        final delivered = await PushDeliveryCoordinator.shared.runProcessing(
          clientId: clientId,
          owner: resolvedOwner,
          deliveryId: resolvedDeliveryId,
          operation: () async {
            final failureRevision = NotificationController.shared.deliveryWork
                .failureRevision(clientId);
            await _client.queryTo(
              {'@type': 'processPushNotification', 'payload': payload},
              clientId,
              timeout: const Duration(seconds: 25),
            );
            return NotificationController.shared.deliveryWork.drain(
              clientId,
              sinceFailureRevision: failureRevision,
            );
          },
        );
        if (!delivered) {
          needsRetry = true;
          continue;
        }
        handled = true;
      } on TdError catch (error) {
        if (error.code == 406) {
          // TDLib has recognized the wake-up but still needs a server
          // connection to fetch notification updates. Keep the durable event:
          // treating this as completed used to delete the only clickable
          // fallback before the corresponding update was delivered.
          needsRetry = true;
          _log('payload_processed', 'server_sync_required');
        } else {
          _log('payload_rejected', pushTransientDiagnostic(error));
        }
      } catch (error) {
        needsRetry = true;
        _log('payload_process_failed', error.runtimeType.toString());
      }
    }
    if (needsRetry) return _PushPayloadOutcome.transientFailure;
    if (handled) {
      _log('payload_processed', 'ok');
      return _PushPayloadOutcome.processed;
    }
    return _PushPayloadOutcome.invalid;
  }

  Future<NotificationOpenResult> _openPushTarget(
    String payload, {
    int? receiverId,
    required String deliveryId,
    required bool Function() current,
    DateTime? openedAt,
  }) async {
    final delivery = await _deliveryLedger.waitForRoute(deliveryId);
    final envelope = TelegramPushEnvelope.parse(payload);
    final target = applePushTargetFromPayload(payload);
    final receiver =
        receiverId ?? _pushReceiverId(payload) ?? delivery?.receiverId;
    final account = await _resolvePushAccount(
      telegramUserId: envelope?.userId ?? delivery?.telegramUserId,
      receiverId: receiver,
    );
    if (account.conflict ||
        delivery?.hasAmbiguousAccount == true ||
        (account.slot != null &&
            delivery?.accountSlot != null &&
            account.slot != delivery!.accountSlot)) {
      await _markRemoteOpenFailure(
        deliveryId,
        NotificationOpenResult.invalidTarget,
      );
      return NotificationOpenResult.invalidTarget;
    }
    final mappedSlot = account.slot;
    final accountSlot = mappedSlot ?? delivery?.accountSlot;
    // Never route a remote tap through the currently active account merely
    // because receiver registration has not been restored yet.
    if (!current()) return NotificationOpenResult.cancelled;
    if (accountSlot == null) {
      return receiver == null
          ? NotificationOpenResult.invalidTarget
          : NotificationOpenResult.transientFailure;
    }
    final accountKey =
        account.key ?? await NotificationAccounts.shared.validate(accountSlot);
    if (accountKey == null) {
      return NotificationOpenResult.transientFailure;
    }
    if (!current()) {
      return NotificationOpenResult.cancelled;
    }
    if (delivery?.accountKey != null &&
        delivery!.hasAmbiguousAccount == false &&
        delivery.accountKey != accountKey) {
      await _markRemoteOpenFailure(
        deliveryId,
        NotificationOpenResult.permanentlyUnavailable,
      );
      return NotificationOpenResult.permanentlyUnavailable;
    }
    // A legacy record's slot alone cannot prove identity for an unmapped receiver.
    if (mappedSlot == null &&
        delivery?.accountKey == null &&
        envelope?.userId == null &&
        receiver != 0) {
      return NotificationOpenResult.transientFailure;
    }
    final resolvedSlot = accountSlot;
    bool ownsTarget() =>
        current() &&
        NotificationAccounts.shared.isCurrent(resolvedSlot, accountKey);
    if (!ownsTarget()) return NotificationOpenResult.cancelled;
    final userId = envelope?.userId ?? delivery?.telegramUserId;
    if (userId != null &&
        await NotificationAccounts.shared.telegramUserIdForSlot(accountSlot) !=
            userId) {
      return NotificationOpenResult.invalidTarget;
    }
    if (!ownsTarget()) return NotificationOpenResult.cancelled;

    final exactTarget = exactPushMessageTarget(
      payloadTarget: target,
      delivery: delivery,
    );
    if (exactTarget == null) {
      final terminal =
          delivery?.hasAmbiguousChat == true ||
          delivery?.hasAmbiguousTarget == true ||
          _pushTargetsConflict(target, delivery);
      final result = terminal
          ? NotificationOpenResult.invalidTarget
          : NotificationOpenResult.transientFailure;
      await _markRemoteOpenFailure(deliveryId, result);
      return result;
    }
    final chatId = exactTarget.chatId;
    final messageId = exactTarget.messageId!;
    final resolution = await _messageThreadTarget(
      accountSlot: accountSlot,
      chatId: chatId,
      messageId: messageId,
      openedAt: openedAt,
    );
    final preflight = switch (resolution.status) {
      NotificationMessageTargetStatus.available => null,
      NotificationMessageTargetStatus.transientFailure =>
        NotificationOpenResult.transientFailure,
      NotificationMessageTargetStatus.permanentlyUnavailable =>
        NotificationOpenResult.permanentlyUnavailable,
      NotificationMessageTargetStatus.invalid =>
        NotificationOpenResult.invalidTarget,
    };
    if (preflight != null) {
      await _markRemoteOpenFailure(
        deliveryId,
        preflight,
        stage: 'message_preflight',
      );
      return preflight;
    }
    final threadId = resolution.threadId;
    final directMessagesTopic = resolution.directMessagesTopic;
    await _deliveryLedger.update(
      deliveryId,
      (record) => record.copyWith(
        threadId: threadId,
        clearThread: threadId == null,
        directMessagesTopic: directMessagesTopic,
      ),
    );
    if (!ownsTarget()) return NotificationOpenResult.cancelled;
    final result = await NavoRouter.openNotificationTarget(
      NavoChatTarget(
        chatId: chatId,
        title: 'Navo',
        messageId: messageId,
        threadId: threadId,
        directMessagesTopic: directMessagesTopic,
      ),
      accountSlot: accountSlot,
      current: ownsTarget,
    );
    if (result != NotificationOpenResult.landedExactly || !ownsTarget()) {
      await _markRemoteOpenFailure(deliveryId, result, stage: 'viewport');
      return ownsTarget() ? result : NotificationOpenResult.cancelled;
    }
    await _acknowledgeOpenedDelivery(
      deliveryId,
      accountSlot: accountSlot,
      accountKey: accountKey,
    );
    return ownsTarget()
        ? NotificationOpenResult.landedExactly
        : NotificationOpenResult.cancelled;
  }

  Future<void> _markRemoteOpenFailure(
    String deliveryId,
    NotificationOpenResult result, {
    String? stage,
  }) async {
    if (!result.isTerminal) return;
    await _deliveryLedger.update(
      deliveryId,
      (record) => record.copyWith(
        status: result == NotificationOpenResult.permanentlyUnavailable
            ? NotificationDeliveryStatus.unavailable
            : NotificationDeliveryStatus.invalid,
        lastFailureStage: stage == null ? result.name : '$stage.${result.name}',
      ),
    );
  }

  Future<void> _acknowledgeOpenedDelivery(
    String deliveryId, {
    required int accountSlot,
    required String accountKey,
  }) async {
    final latest = await _deliveryLedger.find(deliveryId);
    if (latest == null ||
        latest.accountSlot != accountSlot ||
        latest.accountKey != accountKey ||
        latest.hasAmbiguousAccount ||
        latest.hasAmbiguousTarget) {
      return;
    }
    final groupId = latest.notificationGroupId;
    final notificationId = latest.notificationId;
    final clientId = _client.clientId(accountSlot);
    if (clientId == null ||
        groupId == null ||
        notificationId == null ||
        !NotificationAccounts.shared.isCurrent(accountSlot, accountKey)) {
      return;
    }
    _client.sendTo({
      '@type': 'removeNotification',
      'notification_group_id': groupId,
      'notification_id': notificationId,
    }, clientId);
  }

  Future<NotificationMessageTargetResolution> _messageThreadTarget({
    required int accountSlot,
    required int chatId,
    required int messageId,
    DateTime? openedAt,
  }) async {
    final clientId = _client.clientId(accountSlot);
    if (clientId == null) {
      return const NotificationMessageTargetResolution(
        status: NotificationMessageTargetStatus.transientFailure,
      );
    }
    return resolveExactNotificationMessageTarget(
      chatId: chatId,
      messageId: messageId,
      recoverPushMessage: notificationPushRecoveryAllowed(
        openedAt,
        synchronized:
            _client.latestConnectionStateType(clientId) ==
            'connectionStateReady',
      ),
      query: (request) => _client.queryTo(
        request,
        clientId,
        timeout: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _enqueueRemoteOpen(
    String payload, {
    int? receiverId,
    required String deliveryId,
  }) async {
    final envelope = TelegramPushEnvelope.parse(payload);
    final target = applePushTargetFromPayload(payload);
    await NotificationOpenCoordinator.shared.submit(
      deliveryId,
      NotificationOpenIntent(
        source: NotificationOpenSource.remote,
        kind: notificationOpenKindForPushPayload(payload),
        transportPayload: payload,
        deliveryId: deliveryId,
        receiverId: receiverId,
        telegramUserId: envelope?.userId,
        chatId: target?.chatId,
        messageId: target?.messageId,
      ),
    );
  }

  Future<NotificationOpenResult> openDurableTarget(
    NotificationOpenIntent intent,
    bool Function() current,
  ) async {
    final payload = intent.transportPayload;
    final id = intent.deliveryId;
    if (payload == null || id == null)
      return NotificationOpenResult.invalidTarget;
    await _restoreAccountReceivers();
    if (!current()) return NotificationOpenResult.cancelled;
    await _processPayload(
      payload,
      allowQueue: true,
      presentationOwner: PushPresentationOwner.remoteSystem,
      deliveryId: id,
      remoteRequestId: intent.platformRequestId,
    );
    final opened = await _openPushTarget(
      payload,
      deliveryId: id,
      receiverId: intent.receiverId,
      current: current,
      openedAt: intent.openedAt,
    );
    if (opened == NotificationOpenResult.landedExactly && current()) {
      await _deliveryLedger.update(
        id,
        (r) => r.copyWith(status: NotificationDeliveryStatus.opened),
      );
    }
    return current() ? opened : NotificationOpenResult.cancelled;
  }

  Future<NotificationOpenResult> openDurableAndroidTarget(
    String inboxId,
    bool Function() current, {
    DateTime? openedAt,
  }) => dispatchAndroidNotificationOpen(
    id: inboxId,
    inbox: _androidInbox,
    ledger: _deliveryLedger,
    current: current,
    openDelivery: (record) async {
      await _restoreAccountReceivers();
      if (!current()) return NotificationOpenResult.cancelled;
      return _openPushTarget(
        '{}',
        receiverId: record.receiverId,
        deliveryId: inboxId,
        current: current,
        openedAt: openedAt,
      );
    },
    openInbox: (item) =>
        _openDurableAndroidInboxItem(item, current, openedAt: openedAt),
  );

  Future<NotificationOpenResult> _openDurableAndroidInboxItem(
    AndroidPushInboxItem item,
    bool Function() current, {
    DateTime? openedAt,
  }) async {
    final envelope = TelegramPushEnvelope.parse(item.payload);
    final target = applePushTargetFromPayload(item.payload);
    final opened = await openDurableTarget(
      NotificationOpenIntent(
        source: NotificationOpenSource.remote,
        kind: notificationOpenKindForPushPayload(item.payload),
        transportPayload: item.payload,
        deliveryId: item.id,
        receiverId: item.receiverId,
        telegramUserId: envelope?.userId,
        chatId: target?.chatId,
        messageId: target?.messageId,
        openedAt: openedAt,
      ),
      current,
    );
    if (opened == NotificationOpenResult.landedExactly || opened.isTerminal) {
      await _androidInbox.remove(item.id);
    }
    return opened;
  }

  Future<_PushAccountResolution> _resolvePushAccount({
    required int? telegramUserId,
    required int? receiverId,
  }) async {
    final receiverSlot = receiverId == null || receiverId == 0
        ? null
        : await NotificationAccounts.shared.slotForReceiver(receiverId);
    final userSlot = telegramUserId == null
        ? null
        : await NotificationAccounts.shared.slotForTelegramUserId(
            telegramUserId,
          );
    final receiverUserId = receiverSlot == null
        ? null
        : await NotificationAccounts.shared.telegramUserIdForSlot(receiverSlot);
    final decision = reconcilePushAccountIdentity(
      telegramUserId: telegramUserId,
      userSlot: userSlot,
      receiverSlot: receiverSlot,
      receiverSlotUserId: receiverUserId,
      legacySingleSlot: receiverId == 0 && _client.configuredSlots.length == 1
          ? _client.configuredSlots.single
          : null,
    );
    if (decision.status == PushAccountIdentityStatus.conflict) {
      return const _PushAccountResolution(conflict: true);
    }
    final slot = decision.slot;
    if (slot == null) return const _PushAccountResolution();
    return _PushAccountResolution(
      slot: slot,
      key: await NotificationAccounts.shared.validate(slot),
    );
  }

  int? _slotForClient(int clientId) {
    for (final slot in _client.configuredSlots) {
      if (_client.clientId(slot) == clientId) return slot;
    }
    return null;
  }

  Future<void> _drainPendingPayloads() async {
    if (_pendingPayloads.isEmpty || !_running) return;
    final pending = List<_QueuedPushPayload>.of(_pendingPayloads);
    _pendingPayloads.clear();
    for (final item in pending) {
      final handled = await _processPayload(
        item.payload,
        allowQueue: false,
        presentationOwner: item.presentationOwner,
        deliveryId: item.deliveryId,
        remoteRequestId: item.remoteRequestId,
      );
      if (!handled && _pendingPayloads.length < 32) {
        _pendingPayloads.add(item);
      }
    }
  }

  Future<void> _drainAndroidInbox() async {
    if (!_running || !Platform.isAndroid) return;
    final pending = await _androidInbox.pending();
    for (final item in pending) {
      final receiverId = _pushReceiverId(item.payload);
      if (receiverId == null) {
        if (item.genericMayBeShown && !item.opened) {
          // Receiver lookup can fail transiently during bootstrap.
          continue;
        }
        await _androidInbox.remove(item.id);
        continue;
      }
      final outcome = await _processPayloadForReceiver(
        item.payload,
        receiverId,
        presentationOwner: item.systemPresented
            ? PushPresentationOwner.remoteSystem
            : item.genericMayBeShown
            ? PushPresentationOwner.genericLocal
            : PushPresentationOwner.noVisual,
        deliveryId: item.id,
        remoteMessageId: item.remoteMessageId,
        remotePayloadDigest: normalizedRemotePayloadDigest(
          Map<String, dynamic>.from(jsonDecode(item.payload) as Map),
        ),
      );
      switch (outcome) {
        case _PushPayloadOutcome.processed || _PushPayloadOutcome.invalid:
          if (item.genericMayBeShown &&
              (item.opened ||
                  androidFallbackCanRetire(
                    await _deliveryLedger.find(item.id),
                  ))) {
            await cancelAndroidFallback(item.receiverId, item.id);
          }
          if (item.opened) {
            final delivery = await _deliveryLedger.find(item.id);
            if (delivery?.status != NotificationDeliveryStatus.opened) {
              await _enqueueRemoteOpen(
                item.payload,
                receiverId: receiverId,
                deliveryId: item.id,
              );
            }
          }
          await _androidInbox.remove(item.id);
        case _PushPayloadOutcome.waitingForClient ||
            _PushPayloadOutcome.transientFailure:
          continue;
      }
    }
  }

  List<int> _configuredClientIds() => [
    for (final slot in _client.configuredSlots)
      if (_client.clientId(slot) case final int clientId) clientId,
  ];

  Future<PushAccountInspection> _inspectPushAccounts() {
    return inspectPushAccounts(
      clientIds: _configuredClientIds(),
      query: (clientId, request) => _client.queryTo(
        request,
        clientId,
        timeout: request['@type'] == 'getMe'
            ? const Duration(seconds: 3)
            : const Duration(seconds: 2),
      ),
    );
  }

  void _markAllConfiguredPermanentlyUnavailable(String diagnostic) {
    for (final clientId in _configuredClientIds()) {
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.permanentlyUnavailable,
        transport: transport,
        availability: Platform.isAndroid ? _androidAvailability : null,
        diagnostic: diagnostic,
      );
    }
  }

  void _markAllConfiguredWaitingForToken() {
    for (final clientId in _configuredClientIds()) {
      _stateByClient[clientId] = PushRegistrationState(
        status: _appleNativeRegistrationFailed
            ? PushRegistrationStatus.retryScheduled
            : PushRegistrationStatus.waitingForNativeRegistration,
        transport: transport,
        availability: _androidAvailability,
        diagnostic: _appleNativeRegistrationFailed
            ? 'native_registration_failed'
            : 'token_waiting',
      );
    }
  }

  void _markAllConfiguredLocalOnly(String diagnostic) {
    for (final clientId in _configuredClientIds()) {
      _stateByClient[clientId] = PushRegistrationState(
        status: PushRegistrationStatus.localOnly,
        availability: _androidAvailability,
        diagnostic: diagnostic,
      );
    }
  }

  void _log(String stage, String result) {
    if (!kDebugMode && !kProfileMode) return;
    // Never log tokens, payloads, account ids, user ids or message contents.
    debugPrint('[push] stage=$stage result=$result');
  }

  void _updateAppleDiagnostic({
    bool? tokenAvailable,
    ApplePushEnvironment? environment,
    String? tdlibResult,
  }) {
    if (!(Platform.isIOS || Platform.isMacOS)) return;
    final next = _appleDiagnostic.copyWith(
      tokenAvailable: tokenAvailable,
      environment: environment,
      tdlibResult: tdlibResult,
    );
    if (next.safeSummary == _appleDiagnostic.safeSummary) return;
    _appleDiagnostic = next;
    _log('apple_registration', next.safeSummary);
  }

  Future<void> stop() async {
    _running = false;
    NotificationDeliveryPreferences.shared.removeListener(
      _handleDeliveryPreferenceChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _registrationRunner.dispose();
    _retryTimer?.cancel();
    _retryTimer = null;
    _nativeRetryTimer?.cancel();
    _nativeRetryTimer = null;
    _androidResumeTimer?.cancel();
    _androidResumeTimer = null;
    _registrationRefreshTimer?.cancel();
    _registrationRefreshTimer = null;
    _connection.removeListener(_handleConnectionChanged);
    await _sub?.cancel();
    _sub = null;
    await _clientCreatedSub?.cancel();
    _clientCreatedSub = null;
    await _authorizationReadySub?.cancel();
    _authorizationReadySub = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    await _foregroundMessageSub?.cancel();
    _foregroundMessageSub = null;
    await _messageOpenedSub?.cancel();
    _messageOpenedSub = null;
    _pendingPayloads.clear();
    _channel.setMethodCallHandler(null);
  }
}

/// Coordinates the presentation side of a remote delivery. APNs has already
/// shown alert payloads, so the TDLib update produced by processing that same
/// payload must not create a second local notification.
enum PushPresentationOwner { remoteSystem, genericLocal, noVisual }

@immutable
class PushPresentationClaim {
  const PushPresentationClaim({required this.owner, this.deliveryId});

  final PushPresentationOwner owner;
  final String? deliveryId;
}

class PushDeliveryCoordinator {
  PushDeliveryCoordinator._();
  static final PushDeliveryCoordinator shared = PushDeliveryCoordinator._();

  final List<_SystemAlertMarker> _markers = [];
  final Map<int, _PushProcessingMarker> _processingByClient = {};

  final _processingTails = <int, Future<void>>{};

  Future<T> runProcessing<T>({
    required int clientId,
    required PushPresentationOwner owner,
    String? deliveryId,
    required Future<T> Function() operation,
  }) {
    final previous = _processingTails[clientId] ?? Future<void>.value();
    final work = previous.then((_) async {
      beginProcessing(clientId: clientId, owner: owner, deliveryId: deliveryId);
      try {
        return await operation();
      } finally {
        finishProcessing(clientId);
      }
    });
    final tail = work.then<void>((_) {}, onError: (Object _) {});
    _processingTails[clientId] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_processingTails[clientId], tail))
          _processingTails.remove(clientId);
      }),
    );
    return work;
  }

  void beginProcessing({
    required int clientId,
    required PushPresentationOwner owner,
    String? deliveryId,
  }) {
    _prune();
    _processingByClient[clientId] = _PushProcessingMarker(
      owner: owner,
      deliveryId: deliveryId,
      expiresAt: DateTime.now().add(const Duration(seconds: 45)),
    );
  }

  void finishProcessing(int clientId) {
    _processingByClient.remove(clientId);
  }

  PushPresentationClaim? claimProcessingPresentation(int clientId) {
    _prune();
    final marker = _processingByClient[clientId];
    if (marker == null) return null;
    return PushPresentationClaim(
      owner: marker.owner,
      deliveryId: marker.deliveryId,
    );
  }

  @visibleForTesting
  void noteSystemPayload(String payload, {int? accountSlot}) {
    if (!pushPayloadContainsSystemAlert(payload)) return;
    final target = applePushTargetFromPayload(payload);
    if (target == null) return;
    _prune();
    _markers.add(
      _SystemAlertMarker(
        accountSlot: accountSlot,
        chatId: target.chatId,
        messageId: target.messageId,
        expiresAt: DateTime.now().add(const Duration(seconds: 30)),
      ),
    );
  }

  bool consumeSystemPresentedAlert({
    required int accountSlot,
    required int chatId,
    int? messageId,
  }) {
    _prune();
    for (var i = 0; i < _markers.length; i++) {
      final marker = _markers[i];
      final accountMatches =
          marker.accountSlot == null || marker.accountSlot == accountSlot;
      final messageMatches =
          marker.messageId == null || marker.messageId == messageId;
      if (accountMatches && marker.chatId == chatId && messageMatches) {
        _markers.removeAt(i);
        return true;
      }
    }
    return false;
  }

  void _prune() {
    final now = DateTime.now();
    _markers.removeWhere((marker) => now.isAfter(marker.expiresAt));
    _processingByClient.removeWhere((_, entry) => now.isAfter(entry.expiresAt));
  }

  @visibleForTesting
  void reset() {
    _markers.clear();
    _processingByClient.clear();
  }
}

class _PushProcessingMarker {
  _PushProcessingMarker({
    required this.owner,
    required this.deliveryId,
    required this.expiresAt,
  });

  final PushPresentationOwner owner;
  final String? deliveryId;
  DateTime expiresAt;
}

@immutable
class _SystemAlertMarker {
  const _SystemAlertMarker({
    required this.accountSlot,
    required this.chatId,
    required this.messageId,
    required this.expiresAt,
  });

  final int? accountSlot;
  final int chatId;
  final int? messageId;
  final DateTime expiresAt;
}

/// Coalesces concurrent triggers but guarantees one follow-up pass when a new
/// trigger arrives while the current pass is still running.
@visibleForTesting
class CoalescingAsyncRunner {
  CoalescingAsyncRunner(this._task);

  final Future<void> Function() _task;
  bool _running = false;
  bool _queued = false;
  bool _disposed = false;

  Future<void> schedule() async {
    if (_disposed) return;
    _queued = true;
    if (_running) return;
    _running = true;
    try {
      while (_queued && !_disposed) {
        _queued = false;
        await _task();
      }
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _disposed = true;
    _queued = false;
  }
}

@immutable
class RemoteUnregistrationResult {
  const RemoteUnregistrationResult({
    required this.succeeded,
    required this.pending,
    this.failures = const {},
  });

  final Set<int> succeeded;
  final Set<int> pending;
  final Map<int, Object> failures;
}

/// Testable all-account unregister transaction. A missing token leaves every
/// applicable account pending; receiver IDs are deliberately not an input.
@visibleForTesting
Future<RemoteUnregistrationResult> unregisterRemoteDevices({
  required Iterable<int> clientIds,
  required Map<String, dynamic>? deviceToken,
  required Future<Object?> Function(
    int clientId,
    Map<String, dynamic> deviceToken,
  )
  unregister,
}) async {
  final clients = clientIds.toSet();
  if (clients.isEmpty) {
    return const RemoteUnregistrationResult(succeeded: {}, pending: {});
  }
  if (deviceToken == null) {
    return RemoteUnregistrationResult(succeeded: const {}, pending: clients);
  }
  final succeeded = <int>{};
  final pending = <int>{};
  final failures = <int, Object>{};
  for (final clientId in clients) {
    try {
      await unregister(clientId, deviceToken);
      succeeded.add(clientId);
    } catch (error) {
      pending.add(clientId);
      failures[clientId] = error;
    }
  }
  return RemoteUnregistrationResult(
    succeeded: succeeded,
    pending: pending,
    failures: failures,
  );
}

/// TDLib deregisters a push transport through registerDevice with an empty
/// token of the same type. There is no public TDLib `unregisterDevice` method.
@visibleForTesting
Map<String, dynamic> emptyPushDeviceToken(Map<String, dynamic> deviceToken) {
  return switch (deviceToken['@type']) {
    'deviceTokenApplePush' => {
      '@type': 'deviceTokenApplePush',
      'device_token': '',
      'is_app_sandbox': deviceToken['is_app_sandbox'] == true,
    },
    'deviceTokenFirebaseCloudMessaging' => {
      '@type': 'deviceTokenFirebaseCloudMessaging',
      'token': '',
      'encrypt': deviceToken['encrypt'] == true,
    },
    _ => throw ArgumentError.value(
      deviceToken['@type'],
      'deviceToken',
      'Unsupported push device token type',
    ),
  };
}

/// Stable, non-reversible marker for suppressing retries of a token explicitly
/// rejected by TDLib. The APNs/FCM token itself is never persisted.
@visibleForTesting
String pushDeviceTokenFingerprint(Map<String, dynamic> deviceToken) =>
    sha256.convert(utf8.encode(jsonEncode(deviceToken))).toString();

@visibleForTesting
Map<String, dynamic> buildApplePushDeviceToken(
  ApplePushRegistration registration,
) => {
  '@type': 'deviceTokenApplePush',
  'device_token': registration.deviceToken,
  'is_app_sandbox': registration.environment == ApplePushEnvironment.sandbox,
};

@visibleForTesting
Map<String, dynamic> buildFirebasePushDeviceToken(String token) => {
  '@type': 'deviceTokenFirebaseCloudMessaging',
  'token': token,
  'encrypt': true,
};

@visibleForTesting
AndroidPushAvailability androidPushAvailabilityFromNative(Object? value) {
  final map = value is Map ? value : const <Object?, Object?>{};
  return switch (map['status']?.toString()) {
    'available' => AndroidPushAvailability.available,
    'missing' => AndroidPushAvailability.missing,
    'disabled' => AndroidPushAvailability.disabled,
    'update_required' => AndroidPushAvailability.updateRequired,
    'updating' => AndroidPushAvailability.updating,
    'invalid' => AndroidPushAvailability.invalid,
    'unavailable' => AndroidPushAvailability.unavailable,
    _ => AndroidPushAvailability.unknown,
  };
}

@visibleForTesting
Set<int> selectPushClientIds({
  required int receiverId,
  required Map<int, int> receiverIdsByClient,
  required Iterable<int> configuredClientIds,
}) {
  if (receiverId == 0) return configuredClientIds.toSet();
  return {
    for (final entry in receiverIdsByClient.entries)
      if (entry.value == receiverId) entry.key,
  };
}

@visibleForTesting
bool isValidPushReceiverId(int? receiverId) =>
    receiverId != null && receiverId != 0;

@visibleForTesting
bool isPermanentPushRegistrationError(Object error) {
  final message = error is TdError ? error.message : error.toString();
  return message.contains('APP_PUSH_APIKEY_MISSING') ||
      message.contains('TOKEN_WAS_INVALIDATED') ||
      message.contains('PUSH_DEVICE_TOKEN_INVALID') ||
      message.contains('DEVICE_TOKEN_INVALID') ||
      message.contains('TOKEN_INVALID') ||
      message.contains('TOKEN_TYPE_INVALID') ||
      message.contains('TOKEN_EMPTY');
}

@visibleForTesting
String pushRegistrationDiagnostic(Object error) {
  final message = error is TdError ? error.message : error.toString();
  if (message.contains('APP_PUSH_APIKEY_MISSING')) return 'api_key_missing';
  if (message.contains('TOKEN_WAS_INVALIDATED')) return 'token_invalidated';
  if (message.contains('TOKEN_TYPE_INVALID')) return 'token_type_invalid';
  if (message.contains('TOKEN_EMPTY')) return 'token_empty';
  if (message.contains('TOKEN_INVALID') ||
      message.contains('PUSH_DEVICE_TOKEN_INVALID') ||
      message.contains('DEVICE_TOKEN_INVALID')) {
    return 'token_invalid';
  }
  return 'permanent_failure';
}

@visibleForTesting
String pushTransientDiagnostic(Object error) {
  if (error is! TdError) return error.runtimeType.toString();
  final symbol = RegExp(
    r'[A-Z][A-Z0-9_]{2,}',
  ).firstMatch(error.message)?.group(0);
  return 'td_${error.code}_${symbol ?? 'unknown'}';
}

@visibleForTesting
bool isPushRateLimited(Object? error) => error is TdError && error.code == 429;

/// Push registration is installation-scoped and should never hammer TDLib.
/// A 429 gets a substantially longer floor than ordinary transport failures;
/// any server-provided wait in the error text is honored up to 15 minutes.
@visibleForTesting
Duration pushRegistrationRetryDelay(Object error, int attempt) {
  const ordinarySeconds = [3, 10, 30, 120];
  const rateLimitSeconds = [30, 60, 120, 300, 600, 900];
  if (!isPushRateLimited(error)) {
    return Duration(
      seconds: ordinarySeconds[attempt.clamp(0, ordinarySeconds.length - 1)],
    );
  }
  final match = RegExp(r'\d+').firstMatch((error as TdError).message);
  final serverSeconds = int.tryParse(match?.group(0) ?? '') ?? 0;
  final floor = rateLimitSeconds[attempt.clamp(0, rateLimitSeconds.length - 1)];
  return Duration(seconds: serverSeconds.clamp(floor, 900));
}

@visibleForTesting
bool pushPayloadContainsSystemAlert(String payload) {
  try {
    final root = jsonDecode(payload);
    if (root is! Map) return false;
    final aps = root['aps'];
    return aps is Map && aps['alert'] != null;
  } catch (_) {
    return false;
  }
}

@immutable
class ApplePushTarget {
  const ApplePushTarget({required this.chatId, this.messageId});

  final int chatId;
  final int? messageId;
}

bool _pushTargetsConflict(
  ApplePushTarget? payload,
  NotificationDeliveryRecord? delivery,
) =>
    payload != null &&
    delivery != null &&
    ((delivery.chatId != null && delivery.chatId != payload.chatId) ||
        (delivery.messageId != null &&
            payload.messageId != null &&
            delivery.messageId != payload.messageId));

/// Selects a notification destination only when both chat and TDLib message
/// identifiers are exact. If the decrypted payload and hydrated TDLib update
/// disagree, navigation is withheld and the caller records an invalid target.
@visibleForTesting
ApplePushTarget? exactPushMessageTarget({
  required ApplePushTarget? payloadTarget,
  required NotificationDeliveryRecord? delivery,
}) {
  if (delivery?.hasAmbiguousAccount == true ||
      delivery?.hasAmbiguousChat == true ||
      delivery?.hasAmbiguousTarget == true ||
      _pushTargetsConflict(payloadTarget, delivery)) {
    return null;
  }
  final payloadExact = hasExactNotificationMessageTarget(
    chatId: payloadTarget?.chatId,
    messageId: payloadTarget?.messageId,
  );
  final deliveryExact = hasExactNotificationMessageTarget(
    chatId: delivery?.chatId,
    messageId: delivery?.messageId,
  );
  if (payloadExact) return payloadTarget;
  if (!deliveryExact) return null;
  return ApplePushTarget(
    chatId: delivery!.chatId!,
    messageId: delivery.messageId,
  );
}

@visibleForTesting
ApplePushTarget? applePushTargetFromPayload(String payload) {
  final target = TelegramPushEnvelope.parse(payload)?.target;
  return target == null
      ? null
      : ApplePushTarget(chatId: target.chatId, messageId: target.messageId);
}

@visibleForTesting
NotificationOpenKind notificationOpenKindForPushPayload(String payload) {
  return TelegramPushEnvelope.parse(payload)?.kind ??
      NotificationOpenKind.system;
}
