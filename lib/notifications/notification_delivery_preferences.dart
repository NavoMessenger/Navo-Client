import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum NotificationOption { reply, read, group, sender, account, media }

/// Device-level delivery choices. Telegram notification scopes stay in TDLib
/// because they are account settings and must keep their per-chat exceptions.
class NotificationDeliveryPreferences extends ChangeNotifier {
  NotificationDeliveryPreferences._();

  static final shared = NotificationDeliveryPreferences._();

  static const _localAlertsKey = 'navo.notifications.local_alerts_enabled';
  static const _remotePushKey = 'navo.notifications.remote_push_enabled';
  static const _remoteUnregisterPendingKey =
      'navo.notifications.remote_unregister_pending';
  static const _remoteDisabledAtKey =
      'navo.notifications.remote_disabled_at_ms';
  static const _remotePushRetryNotBeforeKey =
      'navo.notifications.remote_push_retry_not_before_ms';
  static const _invalidatedRemotePushTokenFingerprintKey =
      'navo.notifications.invalidated_remote_push_token_fingerprint';
  static const _invalidatedRemotePushRetryNotBeforeKey =
      'navo.notifications.invalidated_remote_push_retry_not_before_ms';

  SharedPreferences? _prefs;
  final _disabled = <NotificationOption>{};
  bool allows(NotificationOption option) => !_disabled.contains(option);

  static String _optionKey(NotificationOption option) =>
      'navo.notifications.option.${option.name}';

  Future<void> setOption(NotificationOption option, bool enabled) async {
    if (enabled == allows(option)) return;
    if (enabled) {
      _disabled.remove(option);
    } else {
      _disabled.add(option);
    }
    notifyListeners();
    await _prefs?.setBool(_optionKey(option), enabled);
  }

  var _localAlertsEnabled = true;
  var _remotePushEnabled = true;
  var _remoteUnregisterPending = false;
  DateTime? _lastRemoteDisabledAt;
  DateTime? _remotePushRetryNotBefore;
  String? _invalidatedRemotePushTokenFingerprint;
  DateTime? _invalidatedRemotePushRetryNotBefore;

  bool get localAlertsEnabled => _localAlertsEnabled;
  bool get remotePushEnabled => _remotePushEnabled;
  bool get remoteUnregisterPending => _remoteUnregisterPending;
  DateTime? get lastRemoteDisabledAt => _lastRemoteDisabledAt;
  DateTime? get remotePushRetryNotBefore => _remotePushRetryNotBefore;
  String? get invalidatedRemotePushTokenFingerprint =>
      _invalidatedRemotePushTokenFingerprint;
  DateTime? get invalidatedRemotePushRetryNotBefore =>
      _invalidatedRemotePushRetryNotBefore;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _disabled
      ..clear()
      ..addAll(
        NotificationOption.values.where(
          (o) => prefs.getBool(_optionKey(o)) == false,
        ),
      );
    _localAlertsEnabled = prefs.getBool(_localAlertsKey) ?? true;
    _remotePushEnabled = prefs.getBool(_remotePushKey) ?? true;
    _remoteUnregisterPending =
        prefs.getBool(_remoteUnregisterPendingKey) ?? false;
    final disabledAtMs = prefs.getInt(_remoteDisabledAtKey);
    _lastRemoteDisabledAt = disabledAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(disabledAtMs, isUtc: true);
    final retryAtMs = prefs.getInt(_remotePushRetryNotBeforeKey);
    _remotePushRetryNotBefore = retryAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(retryAtMs, isUtc: true);
    _invalidatedRemotePushTokenFingerprint = prefs.getString(
      _invalidatedRemotePushTokenFingerprintKey,
    );
    final invalidatedRetryAtMs = prefs.getInt(
      _invalidatedRemotePushRetryNotBeforeKey,
    );
    _invalidatedRemotePushRetryNotBefore = invalidatedRetryAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            invalidatedRetryAtMs,
            isUtc: true,
          );
  }

  Future<void> setLocalAlertsEnabled(bool value) async {
    if (_localAlertsEnabled == value) return;
    _localAlertsEnabled = value;
    notifyListeners();
    await _prefs?.setBool(_localAlertsKey, value);
  }

  Future<void> setRemotePushEnabled(bool value) async {
    if (_remotePushEnabled == value) return;
    _remotePushEnabled = value;
    _remoteUnregisterPending = !value;
    if (!value) _lastRemoteDisabledAt = DateTime.now().toUtc();
    notifyListeners();
    if (!value) {
      // Persist pending first. A crash between writes may leave push enabled
      // with a harmless stale pending marker, but can never claim that a
      // requested disable completed before TDLib/native unregistration did.
      await _prefs?.setBool(_remoteUnregisterPendingKey, true);
      await _prefs?.setInt(
        _remoteDisabledAtKey,
        _lastRemoteDisabledAt!.millisecondsSinceEpoch,
      );
      await _prefs?.setBool(_remotePushKey, false);
    } else {
      // Enabling is the new source of truth. Clear a previous unregister task
      // only after the enabled intent is durable.
      await _prefs?.setBool(_remotePushKey, true);
      await _prefs?.setBool(_remoteUnregisterPendingKey, false);
    }
  }

  Future<void> markRemoteUnregistered() async {
    if (!_remoteUnregisterPending) return;
    _remoteUnregisterPending = false;
    await _prefs?.setBool(_remoteUnregisterPendingKey, false);
  }

  Future<void> setRemotePushRetryNotBefore(DateTime? value) async {
    _remotePushRetryNotBefore = value?.toUtc();
    if (value == null) {
      await _prefs?.remove(_remotePushRetryNotBeforeKey);
    } else {
      await _prefs?.setInt(
        _remotePushRetryNotBeforeKey,
        value.toUtc().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> setInvalidatedRemotePushTokenFingerprint(String? value) async {
    _invalidatedRemotePushTokenFingerprint = value;
    if (value == null) {
      await _prefs?.remove(_invalidatedRemotePushTokenFingerprintKey);
    } else {
      await _prefs?.setString(_invalidatedRemotePushTokenFingerprintKey, value);
    }
  }

  Future<void> setInvalidatedRemotePushRetryNotBefore(DateTime? value) async {
    _invalidatedRemotePushRetryNotBefore = value?.toUtc();
    if (value == null) {
      await _prefs?.remove(_invalidatedRemotePushRetryNotBeforeKey);
    } else {
      await _prefs?.setInt(
        _invalidatedRemotePushRetryNotBeforeKey,
        value.toUtc().millisecondsSinceEpoch,
      );
    }
  }

  static bool isRemotePushEnabledIn(SharedPreferences prefs) =>
      prefs.getBool(_remotePushKey) ?? true;

  /// Rejects a delayed delivery created before the most recent explicit
  /// disable, even if the user has since enabled remote push again.
  bool acceptsRemotePush({DateTime? sentAt}) {
    if (!_remotePushEnabled) return false;
    final cutoff = _lastRemoteDisabledAt;
    return cutoff == null || sentAt == null || sentAt.toUtc().isAfter(cutoff);
  }

  @visibleForTesting
  static String get localAlertsPreferenceKey => _localAlertsKey;
}
