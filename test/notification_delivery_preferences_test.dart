import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('delivery choices default to enabled and persist separately', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final choices = NotificationDeliveryPreferences.shared;
    choices.initialize(prefs);

    expect(choices.localAlertsEnabled, isTrue);
    expect(choices.remotePushEnabled, isTrue);

    await choices.setLocalAlertsEnabled(false);
    expect(choices.localAlertsEnabled, isFalse);
    expect(
      prefs.getBool(NotificationDeliveryPreferences.localAlertsPreferenceKey),
      isFalse,
    );
    expect(choices.remotePushEnabled, isTrue);

    await choices.setRemotePushEnabled(false);
    expect(choices.remotePushEnabled, isFalse);
    expect(choices.remoteUnregisterPending, isTrue);
    expect(
      NotificationDeliveryPreferences.isRemotePushEnabledIn(prefs),
      isFalse,
    );
    final disabledAt = choices.lastRemoteDisabledAt;
    expect(disabledAt, isNotNull);
    expect(
      choices.acceptsRemotePush(
        sentAt: disabledAt!.add(const Duration(seconds: 1)),
      ),
      isFalse,
    );

    await choices.markRemoteUnregistered();
    expect(choices.remoteUnregisterPending, isFalse);

    final retryAt = DateTime.utc(2026, 9, 18, 12, 30);
    await choices.setRemotePushRetryNotBefore(retryAt);
    choices.initialize(await SharedPreferences.getInstance());
    expect(choices.remotePushRetryNotBefore, retryAt);
    await choices.setRemotePushRetryNotBefore(null);
    choices.initialize(await SharedPreferences.getInstance());
    expect(choices.remotePushRetryNotBefore, isNull);

    await choices.setInvalidatedRemotePushTokenFingerprint('hash-only');
    final invalidatedRetryAt = DateTime.utc(2026, 9, 18, 13, 30);
    await choices.setInvalidatedRemotePushRetryNotBefore(invalidatedRetryAt);
    choices.initialize(await SharedPreferences.getInstance());
    expect(choices.invalidatedRemotePushTokenFingerprint, 'hash-only');
    expect(choices.invalidatedRemotePushRetryNotBefore, invalidatedRetryAt);
    await choices.setInvalidatedRemotePushTokenFingerprint(null);
    await choices.setInvalidatedRemotePushRetryNotBefore(null);
    choices.initialize(await SharedPreferences.getInstance());
    expect(choices.invalidatedRemotePushTokenFingerprint, isNull);
    expect(choices.invalidatedRemotePushRetryNotBefore, isNull);

    await choices.setLocalAlertsEnabled(true);
    await choices.setRemotePushEnabled(true);
    expect(
      choices.acceptsRemotePush(
        sentAt: disabledAt.subtract(const Duration(seconds: 1)),
      ),
      isFalse,
    );
    expect(
      choices.acceptsRemotePush(
        sentAt: disabledAt.add(const Duration(seconds: 1)),
      ),
      isTrue,
    );
  });
}
