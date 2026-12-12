import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/push_device_registrar.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  group('ApplePushRegistration', () {
    test('native APNs registration retry backs off and remains retryable', () {
      expect(appleNativeRegistrationRetryDelay(0), const Duration(seconds: 3));
      expect(appleNativeRegistrationRetryDelay(3), const Duration(minutes: 1));
      expect(
        appleNativeRegistrationRetryDelay(99),
        const Duration(minutes: 15),
      );
    });

    test('uses signed native environment instead of build mode', () {
      final sandbox = ApplePushRegistration.fromNative({
        'deviceToken': 'abc',
        'environment': 'sandbox',
        'entitlementPresent': true,
        'bundleId': 'im.navo.app',
        'authorizationStatus': 'authorized',
      });
      final production = ApplePushRegistration.fromNative({
        'deviceToken': 'def',
        'environment': 'production',
        'entitlementPresent': true,
        'bundleId': 'im.navo.app',
        'authorizationStatus': 'authorized',
      });

      expect(buildApplePushDeviceToken(sandbox), {
        '@type': 'deviceTokenApplePush',
        'device_token': 'abc',
        'is_app_sandbox': true,
      });
      expect(buildApplePushDeviceToken(production), {
        '@type': 'deviceTokenApplePush',
        'device_token': 'def',
        'is_app_sandbox': false,
      });
    });

    test('rejects registration without a signed entitlement or token', () {
      final missingEntitlement = ApplePushRegistration.fromNative({
        'deviceToken': 'abc',
        'environment': 'unavailable',
        'entitlementPresent': false,
      });
      final missingToken = ApplePushRegistration.fromNative({
        'environment': 'production',
        'entitlementPresent': true,
      });

      expect(missingEntitlement.canRegister, isFalse);
      expect(missingToken.canRegister, isFalse);
    });

    test(
      'diagnostic exposes only token presence environment and TDLib result',
      () {
        const diagnostic = ApplePushRegistrationDiagnostic(
          tokenAvailable: true,
          environment: ApplePushEnvironment.sandbox,
          tdlibResult: 'registered',
        );

        expect(
          diagnostic.safeSummary,
          'token=available environment=sandbox tdlib=registered',
        );
        expect(diagnostic.safeSummary, isNot(contains('device_token')));
      },
    );
  });

  test('Android uses encrypted Firebase Cloud Messaging token', () {
    expect(buildFirebasePushDeviceToken('fcm-token'), {
      '@type': 'deviceTokenFirebaseCloudMessaging',
      'token': 'fcm-token',
      'encrypt': true,
    });
  });

  test('TDLib deregistration uses registerDevice-compatible empty tokens', () {
    expect(
      emptyPushDeviceToken({
        '@type': 'deviceTokenApplePush',
        'device_token': 'apns-token',
        'is_app_sandbox': true,
      }),
      {
        '@type': 'deviceTokenApplePush',
        'device_token': '',
        'is_app_sandbox': true,
      },
    );
    expect(
      emptyPushDeviceToken({
        '@type': 'deviceTokenFirebaseCloudMessaging',
        'token': 'fcm-token',
        'encrypt': true,
      }),
      {
        '@type': 'deviceTokenFirebaseCloudMessaging',
        'token': '',
        'encrypt': true,
      },
    );
  });

  test('rejected device tokens are persisted only as fingerprints', () {
    final first = pushDeviceTokenFingerprint({
      '@type': 'deviceTokenApplePush',
      'device_token': 'secret-token',
      'is_app_sandbox': true,
    });
    final same = pushDeviceTokenFingerprint({
      '@type': 'deviceTokenApplePush',
      'device_token': 'secret-token',
      'is_app_sandbox': true,
    });
    final changed = pushDeviceTokenFingerprint({
      '@type': 'deviceTokenApplePush',
      'device_token': 'new-token',
      'is_app_sandbox': true,
    });

    expect(first, same);
    expect(first, isNot(changed));
    expect(first, isNot(contains('secret-token')));
  });

  test('invalidated token cooldown survives restart and expires', () {
    final now = DateTime.utc(2026, 9, 18, 12);
    expect(
      invalidatedPushTokenDisposition(
        currentFingerprint: 'same',
        invalidatedFingerprint: 'same',
        retryNotBefore: now.add(const Duration(hours: 1)),
        now: now,
      ),
      InvalidatedPushTokenDisposition.blocked,
    );
    expect(
      invalidatedPushTokenDisposition(
        currentFingerprint: 'same',
        invalidatedFingerprint: 'same',
        retryNotBefore: now,
        now: now,
      ),
      InvalidatedPushTokenDisposition.expired,
    );
  });

  test('a changed native token bypasses the invalidated-token cooldown', () {
    final now = DateTime.utc(2026, 9, 18, 12);
    expect(
      invalidatedPushTokenDisposition(
        currentFingerprint: 'new',
        invalidatedFingerprint: 'old',
        retryNotBefore: now.add(const Duration(hours: 1)),
        now: now,
      ),
      InvalidatedPushTokenDisposition.tokenChanged,
    );
  });

  test('multi-account invalidated cooldown clears only after all succeed', () {
    expect(
      invalidatedPushCooldownShouldClear(
        tokenWasInvalidated: false,
        applicableStatuses: const [
          PushRegistrationStatus.registered,
          PushRegistrationStatus.retryScheduled,
        ],
      ),
      isFalse,
    );
    expect(
      invalidatedPushCooldownShouldClear(
        tokenWasInvalidated: true,
        applicableStatuses: const [
          PushRegistrationStatus.registered,
          PushRegistrationStatus.registered,
        ],
      ),
      isFalse,
    );
    expect(
      invalidatedPushCooldownShouldClear(
        tokenWasInvalidated: false,
        applicableStatuses: const [
          PushRegistrationStatus.registered,
          PushRegistrationStatus.registered,
        ],
      ),
      isTrue,
    );
  });

  test('Google Play services states map to FCM or local-only availability', () {
    expect(
      androidPushAvailabilityFromNative({'status': 'available'}),
      AndroidPushAvailability.available,
    );
    expect(
      androidPushAvailabilityFromNative({'status': 'missing'}),
      AndroidPushAvailability.missing,
    );
    expect(
      androidPushAvailabilityFromNative({'status': 'update_required'}),
      AndroidPushAvailability.updateRequired,
    );
    expect(
      androidPushAvailabilityFromNative(null),
      AndroidPushAvailability.unknown,
    );
  });

  group('remote push delivery state', () {
    const waitingForToken = PushRegistrationState(
      status: PushRegistrationStatus.waitingForNativeRegistration,
      transport: PushTransport.appleApns,
      diagnostic: 'token_waiting',
    );
    const unregisterTokenWaiting = PushRegistrationState(
      status: PushRegistrationStatus.retryScheduled,
      transport: PushTransport.appleApns,
      diagnostic: 'unregister_token_waiting',
    );
    const temporaryFailure = PushRegistrationState(
      status: PushRegistrationStatus.retryScheduled,
      transport: PushTransport.appleApns,
      diagnostic: 'temporary_failure',
    );
    const nativeRegistrationFailure = PushRegistrationState(
      status: PushRegistrationStatus.retryScheduled,
      transport: PushTransport.appleApns,
      diagnostic: 'native_registration_failed',
    );

    test('waiting for an APNs token is not reported as a network failure', () {
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: true,
          remoteUnregisterPending: false,
          support: RemotePushSupport.supported,
          registrationStates: const [waitingForToken],
        ),
        RemotePushDeliveryState.waitingForSystemRegistration,
      );
    });

    test('missing token while disabling remains in the disabling state', () {
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: false,
          remoteUnregisterPending: true,
          support: RemotePushSupport.supported,
          registrationStates: const [unregisterTokenWaiting],
        ),
        RemotePushDeliveryState.disabling,
      );
    });

    test('a real transient registration failure still requests retry', () {
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: true,
          remoteUnregisterPending: false,
          support: RemotePushSupport.supported,
          registrationStates: const [temporaryFailure],
        ),
        RemotePushDeliveryState.retryRequired,
      );
    });

    test('an APNs registration failure is not shown as token waiting', () {
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: true,
          remoteUnregisterPending: false,
          support: RemotePushSupport.supported,
          registrationStates: const [nativeRegistrationFailure],
        ),
        RemotePushDeliveryState.retryRequired,
      );
    });

    test('rate limiting is distinct from an ordinary network retry', () {
      const rateLimited = PushRegistrationState(
        status: PushRegistrationStatus.retryScheduled,
        transport: PushTransport.appleApns,
        diagnostic: 'rate_limited',
      );
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: true,
          remoteUnregisterPending: false,
          support: RemotePushSupport.supported,
          registrationStates: const [rateLimited],
        ),
        RemotePushDeliveryState.rateLimited,
      );
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: false,
          remoteUnregisterPending: true,
          support: RemotePushSupport.supported,
          registrationStates: const [rateLimited],
        ),
        RemotePushDeliveryState.rateLimited,
      );
    });

    test('a rejected token enters the bounded registration cooldown', () {
      const invalidated = PushRegistrationState(
        status: PushRegistrationStatus.permanentlyUnavailable,
        transport: PushTransport.appleApns,
        diagnostic: 'token_invalidated',
      );
      expect(
        resolveRemotePushDeliveryState(
          remotePushEnabled: true,
          remoteUnregisterPending: false,
          support: RemotePushSupport.supported,
          registrationStates: const [invalidated],
        ),
        RemotePushDeliveryState.registrationRejected,
      );
    });
  });

  test('receiver id selects one client and zero broadcasts', () {
    const receiverIds = {11: 101, 22: 202};
    expect(
      selectPushClientIds(
        receiverId: 202,
        receiverIdsByClient: receiverIds,
        configuredClientIds: const [11, 22, 33],
      ),
      {22},
    );
    expect(
      selectPushClientIds(
        receiverId: 0,
        receiverIdsByClient: receiverIds,
        configuredClientIds: const [11, 22, 33],
      ),
      {11, 22, 33},
    );
    expect(
      selectPushClientIds(
        receiverId: 999,
        receiverIdsByClient: receiverIds,
        configuredClientIds: const [11, 22, 33],
      ),
      isEmpty,
    );
  });

  test('signed negative receiver ids remain valid', () {
    expect(isValidPushReceiverId(-9223372036854775000), isTrue);
    expect(isValidPushReceiverId(1), isTrue);
    expect(isValidPushReceiverId(0), isFalse);
    expect(isValidPushReceiverId(null), isFalse);
  });

  test('official user id is authoritative for multi-account routing', () {
    expect(
      reconcilePushAccountIdentity(
        telegramUserId: 991,
        userSlot: 2,
        receiverSlot: 2,
        receiverSlotUserId: 991,
      ).slot,
      2,
    );
    expect(
      reconcilePushAccountIdentity(
        telegramUserId: 991,
        userSlot: null,
        receiverSlot: null,
        receiverSlotUserId: null,
      ).status,
      PushAccountIdentityStatus.waiting,
    );
    expect(
      reconcilePushAccountIdentity(
        telegramUserId: 991,
        userSlot: 2,
        receiverSlot: 1,
        receiverSlotUserId: 700,
      ).status,
      PushAccountIdentityStatus.conflict,
    );
    expect(
      reconcilePushAccountIdentity(
        telegramUserId: 991,
        userSlot: 2,
        receiverSlot: 1,
        receiverSlotUserId: 991,
      ).status,
      PushAccountIdentityStatus.conflict,
    );
  });

  test('server-sync-required payload stays retryable', () {
    // The registrar keeps TDLib 406 deliveries in durable ingress/inbox until
    // a later connection produces notification updates. This source-level
    // contract protects the platform callback from declaring it delivered.
    final source = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();
    expect(source, contains('needsRetry = true;'));
    expect(source, contains("'server_sync_required'"));
  });

  test('Apple remote tap has one durable processing and exact ack path', () {
    final source = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();
    final openedCase = source.substring(
      source.indexOf("case 'pushOpened':"),
      source.indexOf("case 'pushDismissed':"),
    );
    expect(openedCase, contains('NotificationOpenCoordinator.shared.submit'));
    expect(openedCase, isNot(contains('_processPayload(')));
    expect(source, contains('await _acknowledgeOpenedDelivery('));
    expect(source, contains("'@type': 'removeNotification'"));
    expect(source, contains('final exactTarget = exactPushMessageTarget('));
    expect(source, contains('if (exactTarget == null) {'));
    expect(source, contains('NotificationOpenResult.invalidTarget'));
  });

  test('permanent TDLib configuration failures are classified safely', () {
    final missingApiKey = TdError({
      '@type': 'error',
      'code': 400,
      'message': 'APP_PUSH_APIKEY_MISSING',
    });
    final temporary = TdError({
      '@type': 'error',
      'code': 500,
      'message': 'Request failed',
    });

    expect(isPermanentPushRegistrationError(missingApiKey), isTrue);
    expect(pushRegistrationDiagnostic(missingApiKey), 'api_key_missing');
    expect(isPermanentPushRegistrationError(temporary), isFalse);
    expect(pushTransientDiagnostic(temporary), 'td_500_unknown');

    final invalidated = TdError({
      '@type': 'error',
      'code': 400,
      'message': 'TOKEN_WAS_INVALIDATED',
    });
    expect(isPermanentPushRegistrationError(invalidated), isTrue);
    expect(pushRegistrationDiagnostic(invalidated), 'token_invalidated');
  });

  test('push registration gives 429 a long server-aware backoff', () {
    final rateLimited = TdError({
      '@type': 'error',
      'code': 429,
      'message': 'Too Many Requests: retry after 180',
    });
    final ordinary = TdError({
      '@type': 'error',
      'code': 500,
      'message': 'Request failed',
    });

    expect(
      pushRegistrationRetryDelay(rateLimited, 0),
      const Duration(minutes: 3),
    );
    expect(
      pushRegistrationRetryDelay(rateLimited, 1),
      const Duration(minutes: 3),
    );
    expect(pushRegistrationRetryDelay(ordinary, 0), const Duration(seconds: 3));
    expect(pushRegistrationRetryDelay(ordinary, 3), const Duration(minutes: 2));
  });

  test('system alert suppression matches account chat and message exactly', () {
    final delivery = PushDeliveryCoordinator.shared..reset();
    expect(
      pushPayloadContainsSystemAlert(
        '{"aps":{"alert":{"title":"Navo"}},"custom":"{}"}',
      ),
      isTrue,
    );
    delivery.noteSystemPayload(
      '{"aps":{"alert":"message"},"custom":{"from_id":"88","msg_id":"9"}}',
      accountSlot: 2,
    );
    expect(
      delivery.consumeSystemPresentedAlert(
        accountSlot: 1,
        chatId: 88,
        messageId: 9 << 20,
      ),
      isFalse,
    );
    expect(
      delivery.consumeSystemPresentedAlert(
        accountSlot: 2,
        chatId: 88,
        messageId: 9 << 20,
      ),
      isTrue,
    );
    expect(
      delivery.consumeSystemPresentedAlert(
        accountSlot: 2,
        chatId: 88,
        messageId: 9 << 20,
      ),
      isFalse,
    );
    expect(
      pushPayloadContainsSystemAlert('{"aps":{"content-available":1}}'),
      isFalse,
    );
  });

  test(
    'processing context binds encrypted remote presentation without a target',
    () {
      final delivery = PushDeliveryCoordinator.shared..reset();
      delivery.beginProcessing(
        clientId: 77,
        owner: PushPresentationOwner.remoteSystem,
        deliveryId: 'delivery',
      );
      final claim = delivery.claimProcessingPresentation(77);
      expect(claim?.owner, PushPresentationOwner.remoteSystem);
      expect(claim?.deliveryId, 'delivery');
      // Every synchronously emitted update can capture the immutable parent
      // claim before async formatting starts.
      expect(delivery.claimProcessingPresentation(77)?.deliveryId, 'delivery');
      delivery.finishProcessing(77);
      expect(delivery.claimProcessingPresentation(77), isNull);
      expect(claim?.deliveryId, 'delivery');
    },
  );

  test(
    'Telegram APNs target converts peer and message identifiers to TDLib',
    () {
      final channel = applePushTargetFromPayload(
        '{"custom":"{\\"channel_id\\":\\"123\\",\\"msg_id\\":\\"45\\"}"}',
      );
      final group = applePushTargetFromPayload(
        '{"custom":{"chat_id":"77","msg_id":"9"}}',
      );
      final user = applePushTargetFromPayload(
        '{"custom":{"from_id":"88","msg_id":"3"}}',
      );

      expect(channel?.chatId, -1000000000123);
      expect(channel?.messageId, 45 << 20);
      expect(group?.chatId, -77);
      expect(group?.messageId, 9 << 20);
      expect(user?.chatId, 88);
      expect(user?.messageId, 3 << 20);
    },
  );

  test('official Telegram data envelope produces one exact message target', () {
    const payload =
        '{"aps":{"alert":{"loc-key":"MESSAGE_TEXT"}},'
        '"data":{"user_id":"991","custom":'
        '{"channel_id":"123","msg_id":"45"}}}';
    final target = applePushTargetFromPayload(payload);

    expect(
      notificationOpenKindForPushPayload(payload),
      NotificationOpenKind.message,
    );
    expect(target?.chatId, -1000000000123);
    expect(target?.messageId, 45 << 20);
  });

  test('real Apple flattened Telegram payload produces an exact target', () {
    const privatePayload =
        '{"aps":{"category":"r","thread-id":"1985508121"},'
        '"from_id":"1985508121","msg_id":"65901",'
        '"user_id":"5173726920"}';
    const channelPayload =
        '{"aps":{"category":"m","thread-id":"-4353646716"},'
        '"channel_id":"4353646716","chat_from_id":"5248687166",'
        '"msg_id":"141378","user_id":"1985508121"}';

    final privateTarget = applePushTargetFromPayload(privatePayload);
    final channelTarget = applePushTargetFromPayload(channelPayload);

    expect(
      notificationOpenKindForPushPayload(privatePayload),
      NotificationOpenKind.message,
    );
    expect(privateTarget?.chatId, 1985508121);
    expect(privateTarget?.messageId, 65901 << 20);
    expect(
      notificationOpenKindForPushPayload(channelPayload),
      NotificationOpenKind.message,
    );
    expect(channelTarget?.chatId, -1004353646716);
    expect(channelTarget?.messageId, 141378 << 20);
  });

  test(
    'official custom JSON string is accepted but incomplete targets are not',
    () {
      const valid =
          '{"data":{"user_id":991,"custom":'
          '"{\\"chat_id\\":\\"77\\",\\"msg_id\\":\\"9\\"}"}}';
      const incomplete = '{"data":{"user_id":991,"custom":{"from_id":"88"}}}';

      expect(applePushTargetFromPayload(valid)?.chatId, -77);
      expect(applePushTargetFromPayload(valid)?.messageId, 9 << 20);
      expect(applePushTargetFromPayload(incomplete), isNull);
      expect(
        notificationOpenKindForPushPayload(incomplete),
        NotificationOpenKind.unresolved,
      );
    },
  );

  test('control notifications never fabricate a message destination', () {
    const deleted =
        '{"data":{"loc_key":"MESSAGE_DELETED","custom":'
        '{"channel_id":"123","msg_id":"45"}}}';
    const call =
        '{"aps":{"category":"PHONE_CALL_REQUEST"},'
        '"data":{"custom":{"from_id":"88","msg_id":"3"}}}';

    expect(applePushTargetFromPayload(deleted), isNull);
    expect(
      notificationOpenKindForPushPayload(deleted),
      NotificationOpenKind.system,
    );
    expect(notificationOpenKindForPushPayload(call), NotificationOpenKind.call);
  });

  test('malformed Telegram identifiers are rejected', () {
    expect(
      applePushTargetFromPayload(
        '{"data":{"custom":{"channel_id":-3,"msg_id":9}}}',
      ),
      isNull,
    );
    expect(
      applePushTargetFromPayload(
        '{"data":{"custom":{"from_id":88,"msg_id":1.5}}}',
      ),
      isNull,
    );
    expect(
      applePushTargetFromPayload(
        '{"data":{"custom":{"chat_id":"7","msg_id":"nope"}}}',
      ),
      isNull,
    );
  });

  test('remote taps require one exact and non-conflicting message target', () {
    NotificationDeliveryRecord delivery({
      int? chatId = -1001,
      int? messageId = 42,
      bool ambiguousChat = false,
      bool ambiguousTarget = false,
    }) => NotificationDeliveryRecord(
      id: NotificationDeliveryLedger.idForPayload('exact-target'),
      receiverId: 9,
      accountSlot: 2,
      accountKey: 'account-2',
      owner: NotificationPresentationOwner.remoteSystem,
      status: NotificationDeliveryStatus.presented,
      receivedAt: DateTime.utc(2026, 9, 19),
      chatId: chatId,
      messageId: messageId,
      hasAmbiguousChat: ambiguousChat,
      hasAmbiguousTarget: ambiguousTarget,
    );

    expect(
      exactPushMessageTarget(
        payloadTarget: null,
        delivery: delivery(),
      )?.messageId,
      42,
    );
    expect(
      exactPushMessageTarget(
        payloadTarget: const ApplePushTarget(chatId: -1001, messageId: 42),
        delivery: null,
      )?.chatId,
      -1001,
    );
    expect(
      exactPushMessageTarget(
        payloadTarget: null,
        delivery: delivery(messageId: null),
      ),
      isNull,
    );
    expect(
      exactPushMessageTarget(
        payloadTarget: null,
        delivery: delivery(ambiguousTarget: true),
      ),
      isNull,
    );
    expect(
      exactPushMessageTarget(
        payloadTarget: const ApplePushTarget(chatId: -1001, messageId: 43),
        delivery: delivery(),
      ),
      isNull,
    );
  });

  test('remote call and system payloads never masquerade as messages', () {
    expect(
      notificationOpenKindForPushPayload(
        '{"aps":{"category":"INCOMING_CALL"},"call_id":"7"}',
      ),
      NotificationOpenKind.call,
    );
    expect(
      notificationOpenKindForPushPayload('{"aps":{"alert":"Account update"}}'),
      NotificationOpenKind.system,
    );
    expect(
      notificationOpenKindForPushPayload(
        '{"chat_id":"-1001","message_id":"42"}',
      ),
      NotificationOpenKind.message,
    );
  });

  test(
    'trigger during an active registration always queues another pass',
    () async {
      final firstPassStarted = Completer<void>();
      final finishFirstPass = Completer<void>();
      var passes = 0;
      final runner = CoalescingAsyncRunner(() async {
        passes++;
        if (passes == 1) {
          firstPassStarted.complete();
          await finishFirstPass.future;
        }
      });

      final first = runner.schedule();
      await firstPassStarted.future;
      await runner.schedule();
      finishFirstPass.complete();
      await first;

      expect(passes, 2);
    },
  );

  group('remote unregister transaction', () {
    test('account inspection keeps query failures pending', () async {
      final inspection = await inspectPushAccounts(
        clientIds: const [11, 22, 33],
        query: (clientId, request) async {
          if (clientId == 22) throw TimeoutException('offline');
          if (clientId == 33) {
            return const {'@type': 'authorizationStateWaitPhoneNumber'};
          }
          if (request['@type'] == 'getAuthorizationState') {
            return const {'@type': 'authorizationStateReady'};
          }
          return const {'@type': 'user', 'id': 101};
        },
      );

      expect(inspection.usersByClient, {11: 101});
      expect(inspection.unresolvedClientIds, {22});
    });

    test(
      'unregisters every ready account without requiring receiver ids',
      () async {
        final calls = <int>[];
        final result = await unregisterRemoteDevices(
          clientIds: const [11, 22],
          deviceToken: const {
            '@type': 'deviceTokenApplePush',
            'device_token': 'x',
          },
          unregister: (clientId, _) async {
            calls.add(clientId);
            return const {'@type': 'ok'};
          },
        );

        expect(calls, [11, 22]);
        expect(result.succeeded, {11, 22});
        expect(result.pending, isEmpty);
      },
    );

    test('missing token keeps all accounts pending', () async {
      var calls = 0;
      final result = await unregisterRemoteDevices(
        clientIds: const [11, 22],
        deviceToken: null,
        unregister: (_, _) async {
          calls++;
          return null;
        },
      );

      expect(calls, 0);
      expect(result.succeeded, isEmpty);
      expect(result.pending, {11, 22});
    });

    test(
      'partial failure remains retryable without repeating success',
      () async {
        final result = await unregisterRemoteDevices(
          clientIds: const [11, 22],
          deviceToken: const {'@type': 'deviceTokenFirebaseCloudMessaging'},
          unregister: (clientId, _) async {
            if (clientId == 22) throw StateError('offline');
            return null;
          },
        );

        expect(result.succeeded, {11});
        expect(result.pending, {22});
        expect(result.failures[22], isA<StateError>());
      },
    );

    test('no ready account completes without a token', () async {
      final result = await unregisterRemoteDevices(
        clientIds: const [],
        deviceToken: null,
        unregister: (_, _) async => null,
      );
      expect(result.succeeded, isEmpty);
      expect(result.pending, isEmpty);
    });
  });
}
