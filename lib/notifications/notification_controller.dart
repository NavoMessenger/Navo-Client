import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:window_manager/window_manager.dart';

import '../ads/ads_bootstrap.dart';
import '../ai/client/notification_inbox.dart';
import '../app/navo_router.dart';
import '../app/resource_recovery_coordinator.dart';
import '../settings/app_lock_controller.dart';
import '../settings/keyword_blocker.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'android_notification_channels.dart';
import 'notification_accounts.dart';
import 'notification_action_inbox.dart';
import 'notification_alert_filter.dart';
import 'notification_announcement_history.dart';
import 'notification_artwork.dart';
import 'notification_delivery_ledger.dart';
import 'notification_delivery_preferences.dart';
import 'notification_delivery_work.dart';
import 'notification_message_target.dart';
import 'notification_open_coordinator.dart';
import 'notification_open_dispatch.dart';
import 'notification_open_intent.dart';
import 'notification_presentation_work.dart';
import 'notification_quick_action.dart';
import 'notification_retention.dart';
import 'notification_viewport.dart';
import 'notification_work_lease.dart';
import 'push_device_registrar.dart';
import 'telegram_notification_formatter.dart';

class _NotificationGroupState {
  _NotificationGroupState({
    required this.id,
    required this.chatId,
    required this.settingsChatId,
    required this.soundId,
    required this.totalCount,
    required this.type,
    Map<int, Map<String, dynamic>>? notifications,
  }) : notifications = notifications ?? {};

  final int id;
  int chatId;
  int settingsChatId;
  int soundId;
  int totalCount;
  Map<String, dynamic> type;
  final Map<int, Map<String, dynamic>> notifications;
}

/// Maps TDLib Notification API groups to native notifications on all four
/// supported platforms. It intentionally doesn't listen to updateNewMessage.
class NotificationController with WidgetsBindingObserver {
  NotificationController._();
  static final NotificationController shared = NotificationController._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Map<int, String> accountNames = const {};
  final TdClient _client = TdClient.shared;
  final Map<String, _NotificationGroupState> _groups = {};
  final Set<int> _shownSystemIds = {};
  final _nativeShows = <int, Future<void>>{};
  final _announcementHistory = NotificationAnnouncementHistory();
  final _presentationWork =
      NotificationPresentationWork<(_NotificationGroupState, int)>();
  final _awaitingRemoteInventory =
      <
        (int, int, int),
        (TdScopedUpdate, _NotificationGroupState, PushPresentationClaim?)
      >{};
  final _deliveredMessages = DeliveredMessageIndex();
  final _missingLocalDeliveries = <String>{};
  bool _loadedSystemInventory = false;
  final Map<int, PushPresentationOwner> _presentationOwnerBySystemId = {};
  final Map<int, String> _deliveryIdBySystemId = {};
  final Set<int> _activeSystemIdsAtStartup = {};
  final NotificationDeliveryLedger _deliveryLedger =
      const NotificationDeliveryLedger();
  final NotificationActionInbox _actionInbox = const NotificationActionInbox();
  final Map<int, bool> _hasPendingByClient = {};
  final deliveryWork = NotificationDeliveryWork(
    onPendingChanged: NotificationWorkLease.shared.setPresentationPending,
  );
  final Map<String, Map<String, dynamic>> _scopeSettings = {};
  bool get notificationsAvailable => _notificationsAvailable;
  bool? get systemMessageSoundEnabled => _systemMessageSoundEnabled;
  bool? get systemBackgroundSoundEnabled => _systemBackgroundSoundEnabled;
  StreamSubscription<TdScopedUpdate>? _sub;
  StreamSubscription<int>? _authReadySub;
  StreamSubscription<int>? _clientCreatedSub;
  AppLifecycleState _state = AppLifecycleState.resumed;
  bool _ready = false;
  bool _backgroundPushMode = false;
  bool _remoteInventoryReady = !(Platform.isIOS || Platform.isMacOS);
  bool _notificationsAvailable = false;
  bool? _systemMessageSoundEnabled;
  bool? _systemBackgroundSoundEnabled;
  bool _permissionRequestedThisSession = false;
  bool _requestingPermissions = false;

  final ValueNotifier<bool> showPermissionBanner = ValueNotifier(false);
  final ValueNotifier<int> permissionStateRevision = ValueNotifier(0);

  bool get _bannerPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  bool? _registeredUnlocked;

  Future<void> _syncApplePreferences() async {
    final unlocked = notificationActionsUnlocked;
    if (_registeredUnlocked != unlocked) {
      _registeredUnlocked = unlocked;
      if (_ready) await _initializePlugin();
    }
    if (!Platform.isIOS) return;
    final preferences = NotificationDeliveryPreferences.shared;
    try {
      await const MethodChannel(
        'navo/push',
      ).invokeMethod<bool>('notificationPresentationSettings', {
        'reply': unlocked && preferences.allows(NotificationOption.reply),
        'read': unlocked && preferences.allows(NotificationOption.read),
        'preview': unlocked && preferences.allows(NotificationOption.sender),
        'media': preferences.allows(NotificationOption.media),
        'group': preferences.allows(NotificationOption.group),
      });
    } on MissingPluginException {
      // Older hosts do not have the extension settings bridge.
    } on PlatformException {
      // The host may not have a provisioned app group.
    }
  }

  Future<void> setOption(NotificationOption option, bool enabled) async {
    await NotificationDeliveryPreferences.shared.setOption(option, enabled);
    await _syncApplePreferences();
    if (_ready &&
        (Platform.isIOS || Platform.isMacOS) &&
        (option == NotificationOption.read ||
            option == NotificationOption.reply)) {
      // APNs reuses its own fixed category identifiers across deliveries.
      await _initializePlugin();
    }
  }

  Future<void> _initializePlugin() async {
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings(androidNotificationIcon),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          defaultPresentBanner: false,
          defaultPresentList: false,
          defaultPresentSound: false,
          defaultPresentBadge: false,
          notificationCategories: iosMessageCategories(),
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: iosMessageCategories(),
        ),
        windows: const WindowsInitializationSettings(
          appName: TelegramNotificationFormatter.appName,
          appUserModelId: 'im.navo.app',
          guid: 'a3f6c2d1-8b4e-4f19-9c7a-2e5d1b0a6f84',
        ),
      ),
      onDidReceiveNotificationResponse: _openNotification,
      onDidReceiveBackgroundNotificationResponse:
          notificationBackgroundResponseHandler,
    );
  }

  Future<void> start({bool backgroundPush = false}) async {
    if (_ready) return;
    _backgroundPushMode = backgroundPush;
    if (!backgroundPush) {
      NotificationOpenCoordinator.shared.handler = _handleDurableOpen;
      NotificationOpenCoordinator.shared.start();
    }
    WidgetsBinding.instance.addObserver(this);
    _state = backgroundPush
        ? AppLifecycleState.paused
        : WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    if (Platform.isIOS || Platform.isMacOS) {
      AppLockController.shared.addListener(_syncApplePreferences);
      await _syncApplePreferences();
    }
    await _initializePlugin();
    _notificationsAvailable = await areNotificationsEnabled();
    await _loadActiveSystemNotifications();
    await _restoreDeliveryLedger();
    await _deliveryLedger.prune();
    final launch = backgroundPush
        ? null
        : await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openNotification(launch?.notificationResponse);
      });
    }
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.createNotificationChannel(androidMessageChannel);
    await android?.createNotificationChannel(androidBackgroundMessageChannel);
    await android?.createNotificationChannel(androidSilentMessageChannel);

    _sub = _client
        .subscribeAll(
          types: const {
            'updateScopeNotificationSettings',
            'updateAuthorizationState',
            'updateActiveNotifications',
            'updateChatReadInbox',
            'updateDeleteMessages',
            'updateNotificationGroup',
            'updateNotification',
            'updateHavePendingNotifications',
          },
        )
        .listen((event) {
          if (event.update.type == 'updateChatReadInbox' ||
              event.update.type == 'updateDeleteMessages') {
            final work = _retireMessages(event);
            if (work != null) deliveryWork.track(event.clientId, work);
            return;
          }
          final work = _handleScopedUpdate(event);
          if (const {
            'updateActiveNotifications',
            'updateNotificationGroup',
            'updateNotification',
            'updateAuthorizationState',
          }.contains(event.update.type)) {
            deliveryWork.track(event.clientId, work);
          }
        });
    _clientCreatedSub = _client.onClientCreated.listen(_configureClient);
    _authReadySub = _client.onAuthorizationReady.listen((slot) {
      final clientId = _client.clientId(slot);
      if (clientId != null) _configureClient(clientId);
      unawaited(NotificationAccounts.shared.validate(slot));
      if (!backgroundPush) {
        NotificationOpenCoordinator.shared.retry();
        unawaited(_drainNotificationActions());
        unawaited(requestPermissionsAfterLogin());
      }
    });
    for (final slot in _client.configuredSlots) {
      final clientId = _client.clientId(slot);
      if (clientId != null) _configureClient(clientId);
    }
    _ready = true;
    if (!backgroundPush) unawaited(_drainNotificationActions());
    if (!backgroundPush && (Platform.isIOS || Platform.isMacOS)) {
      // A fresh install must present notification permission first and ATT
      // immediately afterwards, even before a Telegram account is signed in.
      // Waiting for a frame keeps both system prompts on an active UI scene.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(requestPermissionsAfterLogin());
      });
    }
    if (!backgroundPush) unawaited(_requestIfAlreadyAuthorized());
  }

  void _configureClient(int clientId) {
    _client.sendTo({
      '@type': 'setOption',
      'name': 'notification_group_count_max',
      'value': {'@type': 'optionValueInteger', 'value': 25},
    }, clientId);
    _client.sendTo({
      '@type': 'setOption',
      'name': 'notification_group_size_max',
      'value': {'@type': 'optionValueInteger', 'value': 10},
    }, clientId);
  }

  Future<void> _loadActiveSystemNotifications() async {
    try {
      for (final notification in await _plugin.getActiveNotifications()) {
        final id = notification.id;
        if (id == null) continue;
        _activeSystemIdsAtStartup.add(id);
        final payload = _decodePayload(notification.payload ?? '');
        final androidSlot = Platform.isAndroid && notification.tag == null
            ? androidDetailedNotificationSlot(notification.groupKey)
            : null;
        if (payload?['td_notification'] == true || androidSlot != null) {
          _shownSystemIds.add(id);
        }
      }
      _loadedSystemInventory = !Platform.isWindows;
    } catch (_) {}
  }

  Future<void> _restoreDeliveryLedger() async {
    try {
      for (var record in await _deliveryLedger.records()) {
        if (record.status == NotificationDeliveryStatus.presenting) {
          if (record.systemNotificationId != null &&
              _activeSystemIdsAtStartup.contains(record.systemNotificationId)) {
            await PushProcessingContext(
              ledger: _deliveryLedger,
              deliveryId: record.id,
            ).commitPresentation();
            record = record.copyWith(
              status: NotificationDeliveryStatus.presented,
            );
          } else {
            await PushProcessingContext(
              ledger: _deliveryLedger,
              deliveryId: record.id,
            ).fail('startup_reconcile_missing');
          }
        }
        final slot = record.accountSlot;
        final groupId = record.notificationGroupId;
        final notificationId = record.notificationId;
        final accountKey = record.accountKey;
        if (slot != null &&
            groupId != null &&
            notificationId != null &&
            accountKey != null &&
            !record.hasAmbiguousAccount &&
            !record.hasAmbiguousTarget &&
            (record.alertAlreadyEmitted ||
                record.status == NotificationDeliveryStatus.presented ||
                record.status == NotificationDeliveryStatus.opened ||
                record.status == NotificationDeliveryStatus.removed)) {
          _announcementHistory.restore(
            slot,
            accountKey,
            groupId,
            notificationId,
          );
        }
        if (slot == null ||
            groupId == null ||
            notificationId == null ||
            record.isTerminal) {
          continue;
        }
        final systemId = systemNotificationId(slot, groupId, notificationId);
        if (record.status == NotificationDeliveryStatus.presented &&
            record.owner != NotificationPresentationOwner.noVisual) {
          if (_loadedSystemInventory &&
              record.owner == NotificationPresentationOwner.detailedLocal &&
              !_activeSystemIdsAtStartup.contains(systemId)) {
            _missingLocalDeliveries.add(record.id);
            continue;
          }
          _deliveredMessages.remember(systemId, record);
        }
        _deliveryIdBySystemId[systemId] = record.id;
        _presentationOwnerBySystemId[systemId] = switch (record.owner) {
          NotificationPresentationOwner.remoteSystem =>
            PushPresentationOwner.remoteSystem,
          NotificationPresentationOwner.genericLocal =>
            PushPresentationOwner.genericLocal,
          NotificationPresentationOwner.detailedLocal ||
          NotificationPresentationOwner.noVisual =>
            PushPresentationOwner.noVisual,
        };
        if (Platform.isWindows &&
            record.owner == NotificationPresentationOwner.detailedLocal &&
            record.status == NotificationDeliveryStatus.presented) {
          _shownSystemIds.add(systemId);
        }
      }
    } catch (_) {}
  }

  Future<void> _requestIfAlreadyAuthorized() async {
    if (!_client.hasActiveClient) return;
    try {
      final state = await _client
          .query({'@type': 'getAuthorizationState'})
          .timeout(const Duration(seconds: 3));
      if (state.type == 'authorizationStateReady') {
        await requestPermissionsAfterLogin();
      }
    } catch (_) {}
  }

  Future<void> requestPermissionsAfterLogin() async {
    if (!_ready || _requestingPermissions) return;
    final preferences = NotificationDeliveryPreferences.shared;
    if (!preferences.localAlertsEnabled && !preferences.remotePushEnabled) {
      await requestTrackingAuthorizationAfterNotifications();
      await refreshPermissionBanner();
      return;
    }
    _requestingPermissions = true;
    try {
      if (!_permissionRequestedThisSession) {
        _permissionRequestedThisSession = true;
        await requestPermissions();
        debugPrint('notifications: permission request completed');
        await requestTrackingAuthorizationAfterNotifications();
      }
      await refreshPermissionBanner();
    } finally {
      _requestingPermissions = false;
    }
  }

  Future<void> requestPermissions() async {
    try {
      final androidGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      final iosGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      final macGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      if (androidGranted == false ||
          iosGranted == false ||
          macGranted == false) {
        _notificationsAvailable = false;
      } else if (androidGranted == true ||
          iosGranted == true ||
          macGranted == true ||
          Platform.isWindows) {
        _notificationsAvailable = true;
      }
    } on PlatformException catch (error) {
      _notificationsAvailable = false;
      debugPrint('Local notification permission request failed: $error');
    }
  }

  Future<bool> areNotificationsEnabled() async {
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.areNotificationsEnabled() ?? false;
      }
      if (Platform.isIOS || Platform.isMacOS) {
        final settings = await _appleNotificationSettings();
        return settings == null
            ? _notificationsAvailable
            : settings.isEnabled || settings.isProvisionalEnabled;
      }
      return true;
    } catch (_) {
      return _notificationsAvailable;
    }
  }

  Future<NotificationsEnabledOptions?> _appleNotificationSettings() async {
    if (Platform.isIOS) {
      return _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
    }
    if (Platform.isMacOS) {
      return _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
    }
    return null;
  }

  Future<void> refreshPermissionBanner() async {
    if (!_bannerPlatform) {
      showPermissionBanner.value = false;
      _notificationsAvailable = true;
      permissionStateRevision.value++;
      return;
    }
    var enabled = _notificationsAvailable;
    bool? messageSound;
    bool? backgroundSound;
    try {
      if (Platform.isAndroid) {
        enabled = await areNotificationsEnabled();
        if (enabled) {
          final channels = await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.getNotificationChannels();
          messageSound = androidChannelSoundEnabled(
            channels,
            androidMessageChannel.id,
          );
          backgroundSound = androidChannelSoundEnabled(
            channels,
            androidBackgroundMessageChannel.id,
          );
        }
      } else {
        final settings = await _appleNotificationSettings();
        if (settings != null) {
          enabled = settings.isEnabled || settings.isProvisionalEnabled;
          if (enabled) messageSound = settings.isSoundEnabled;
        }
      }
    } catch (_) {
      // Permission status and channel diagnostics can be temporarily unavailable.
    }
    _notificationsAvailable = enabled;
    _systemMessageSoundEnabled = messageSound;
    _systemBackgroundSoundEnabled = backgroundSound;
    showPermissionBanner.value = _permissionRequestedThisSession && !enabled;
    permissionStateRevision.value++;
  }

  Future<void> setLocalAlertsEnabled(bool enabled) async {
    await NotificationDeliveryPreferences.shared.setLocalAlertsEnabled(enabled);
    if (enabled) {
      await requestPermissionsAfterLogin();
    } else {
      await refreshPermissionBanner();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_backgroundPushMode) return;
    final wasBackground =
        _state == AppLifecycleState.paused ||
        _state == AppLifecycleState.inactive ||
        _state == AppLifecycleState.hidden;
    _state = state;
    if (state == AppLifecycleState.resumed && wasBackground) {
      unawaited(refreshPermissionBanner());
      unawaited(_drainNotificationActions());
    }
  }

  Future<void> _handleScopedUpdate(TdScopedUpdate event) async {
    final update = event.update;
    switch (update.type) {
      case 'updateScopeNotificationSettings':
        final scope = update.obj('scope')?.type;
        final settings = update.obj('notification_settings');
        if (scope != null && settings != null) {
          _scopeSettings['${event.clientId}:$scope'] = settings;
        }
        return;
      case 'updateAuthorizationState':
        final state = update.obj('authorization_state')?.type;
        if (state == 'authorizationStateReady') {
          _configureClient(event.clientId);
          if (!_backgroundPushMode) {
            unawaited(requestPermissionsAfterLogin());
          }
        } else if (state == 'authorizationStateLoggingOut') {
          await NotificationAccounts.shared.revoke(event.slot);
          await _clearClientNotifications(event);
        } else if (state == 'authorizationStateClosed') {
          // Ordinary process shutdown is not logout: delivered notifications
          // must remain clickable after exit, especially desktop toasts.
          _groups.removeWhere((key, _) => key.startsWith('${event.clientId}:'));
          _announcementHistory.removeClient(event.clientId);
          _awaitingRemoteInventory.removeWhere(
            (key, _) => key.$1 == event.clientId,
          );
          _hasPendingByClient.remove(event.clientId);
          NotificationWorkLease.shared.removeClient(event.clientId);
          _scopeSettings.removeWhere(
            (key, _) => key.startsWith('${event.clientId}:'),
          );
        }
        return;
      case 'updateActiveNotifications':
        await _applyActiveSnapshot(event, update);
        return;
      case 'updateNotificationGroup':
        // TDLib guarantees that processPushNotification emits its updates
        // before the request result. Capture the owner synchronously here,
        // before chat/sender hydration yields back to the event loop.
        final claim = PushDeliveryCoordinator.shared
            .claimProcessingPresentation(event.clientId);
        await _applyGroupDelta(event, update, claim);
        return;
      case 'updateNotification':
        await _applyNotificationReplacement(event, update);
        return;
      case 'updateHavePendingNotifications':
        final pending =
            update.boolean('have_delayed_notifications') == true ||
            update.boolean('have_unreceived_notifications') == true;
        _hasPendingByClient[event.clientId] = pending;
        NotificationWorkLease.shared.update(event.clientId, pending);
        return;
    }
  }

  // Invalidate pending presentations before the first await. TDLib's group
  // removal can arrive later than the actual read or deletion.
  Future<void>? _retireMessages(TdScopedUpdate event) {
    final update = event.update;
    final chatId = update.int64('chat_id');
    if (chatId == null ||
        chatId == 0 ||
        !_ready ||
        _client.clientId(event.slot) != event.clientId) {
      return null;
    }
    final receipt = NotificationRetirement.fromUpdate(update);
    if (receipt == null) return null;
    final removed = <(_NotificationGroupState, int, TdObject)>[];
    for (final group in _groups.values) {
      if (group.chatId != chatId || !_ownsNotificationGroup(event, group)) {
        continue;
      }
      for (final entry in group.notifications.entries.toList()) {
        if (!receipt.matchesNotification(entry.value)) continue;
        group.notifications.remove(entry.key);
        _awaitingRemoteInventory.remove((event.clientId, group.id, entry.key));
        removed.add((group, entry.key, entry.value));
      }
    }
    final saved = _deliveredMessages
        .forChat(event.slot, chatId)
        .where((e) => receipt.matchesDelivery(e.value))
        .toList(growable: false);
    if (removed.isEmpty && saved.isEmpty) return null;
    return _cancelRetired(event, chatId, removed, saved);
  }

  Future<void> _cancelRetired(
    TdScopedUpdate event,
    int chatId,
    List<(_NotificationGroupState, int, TdObject)> removed,
    List<MapEntry<int, NotificationDeliveryRecord>> saved,
  ) async {
    final key = await NotificationAccounts.shared.validate(event.slot);
    if (key == null) return;
    for (final entry in saved) {
      await _withdrawSaved(event, key, entry);
    }
    for (final (group, id, notification) in removed) {
      bool current() =>
          _client.clientId(event.slot) == event.clientId &&
          NotificationAccounts.shared.isCurrent(event.slot, key);
      if (!current()) return;
      final systemId = systemNotificationId(event.slot, group.id, id);
      if (saved.any((e) => e.key == systemId && e.value.accountKey == key)) {
        continue;
      }
      final deliveryId = _deliveryIdBySystemId[systemId];
      if (deliveryId != null) {
        await _deliveryLedger.update(
          deliveryId,
          (r) =>
              r.accountKey == key &&
                  r.chatId == chatId &&
                  r.messageId == notificationMessageId(notification)
              ? r.copyWith(status: NotificationDeliveryStatus.removed)
              : r,
        );
      }
      if (!current()) return;
      await _cancelSystemId(systemId, stillValid: current);
      if (current()) {
        await _removeRemoteDelivered(
          accountSlot: event.slot,
          accountKey: key,
          group: group,
          notification: notification,
        );
      }
    }
  }

  Future<void> _clearClientNotifications(TdScopedUpdate event) async {
    _deliveredMessages.clearSlot(event.slot);
    await PushDeviceRegistrar.shared.clearAccountNotifications(event.slot);
    for (final record in await _deliveryLedger.records()) {
      if (record.accountSlot != event.slot) continue;
      if (record.systemNotificationId != null &&
          record.owner != NotificationPresentationOwner.genericLocal) {
        await _cancelSystemId(record.systemNotificationId!);
      }
      await _deliveryLedger.update(
        record.id,
        (r) => r.copyWith(status: NotificationDeliveryStatus.removed),
      );
    }
    final keys = _groups.keys
        .where((key) => key.startsWith('${event.clientId}:'))
        .toList(growable: false);
    for (final key in keys) {
      final group = _groups.remove(key);
      if (group == null) continue;
      for (final notification in group.notifications.values) {
        await _removeRemoteDelivered(
          accountSlot: event.slot,
          group: group,
          notification: notification,
        );
        final id = notification.integer('id');
        if (id != null) {
          unawaited(
            _deliveryLedger.markNotification(
              accountSlot: event.slot,
              notificationGroupId: group.id,
              notificationId: id,
              status: NotificationDeliveryStatus.removed,
            ),
          );
          await _cancelSystemId(systemNotificationId(event.slot, group.id, id));
        }
      }
    }
    _hasPendingByClient.remove(event.clientId);
    _scopeSettings.removeWhere(
      (key, _) => key.startsWith('${event.clientId}:'),
    );
    NotificationWorkLease.shared.removeClient(event.clientId);
  }

  Future<void> _applyActiveSnapshot(
    TdScopedUpdate event,
    Map<String, dynamic> update,
  ) async {
    final snapshotGroups = [
      for (final raw in _objects(update['groups']))
        if (_groupFromObject(raw) case final _NotificationGroupState group)
          group,
    ];
    _groups.removeWhere((key, _) => key.startsWith('${event.clientId}:'));
    // TDLib's initial active list contains previously announced entries.
    // Reconcile removals and keep the existing OS alerts and tap payloads.
    for (final group in snapshotGroups) {
      _groups[_groupKey(event.clientId, group.id)] = group;
      _announcementHistory.observe(
        event.clientId,
        group.id,
        group.notifications.keys,
      );
    }
    final accountKey = await NotificationAccounts.shared.validate(event.slot);
    if (accountKey == null) return;
    bool current() =>
        _ready &&
        _client.clientId(event.slot) == event.clientId &&
        NotificationAccounts.shared.isCurrent(event.slot, accountKey);
    bool active(int groupId, int id) =>
        _groups[_groupKey(event.clientId, groupId)]?.notifications.containsKey(
          id,
        ) ==
        true;
    if (!current()) return;

    // The active list is bounded (25 groups, 10 entries each) and can be
    // empty during a background wake. Only a positive read receipt justifies
    // cancelling a delivered message missing from this list.
    final saved = _deliveredMessages
        .forAccount(event.slot, accountKey)
        .where(
          (e) => !active(e.value.notificationGroupId!, e.value.notificationId!),
        )
        .toList(growable: false);
    final reads = <int, int>{};
    for (final entry in saved) {
      if (!current()) return;
      final record = entry.value;
      if (record.threadId != null || record.directMessagesTopic) continue;
      final chatId = record.chatId!;
      final through = reads[chatId] ??=
          (await _chat(
            event.clientId,
            chatId,
          ))?.int64('last_read_inbox_message_id') ??
          0;
      if (NotificationRetirement.read(through).matchesDelivery(record)) {
        await _withdrawSaved(
          event,
          accountKey,
          entry,
          stillValid: () =>
              !active(record.notificationGroupId!, record.notificationId!),
        );
      }
    }
    if (!current()) return;
    await _deliveryLedger.retireInactiveNotifications(
      accountSlot: event.slot,
      accountKey: accountKey,
      isActive: active,
      isCurrentAccount: current,
      missingLocalDeliveries: _missingLocalDeliveries,
    );
    await _deliveryLedger.prune();
  }

  Future<void> _withdrawSaved(
    TdScopedUpdate event,
    String key,
    MapEntry<int, NotificationDeliveryRecord> entry, {
    bool Function()? stillValid,
  }) async {
    final systemId = entry.key, record = entry.value;
    bool current() =>
        _ready &&
        _client.clientId(event.slot) == event.clientId &&
        NotificationAccounts.shared.isCurrent(event.slot, key) &&
        record.accountKey == key &&
        _deliveredMessages.contains(systemId, record) &&
        (stillValid?.call() ?? true);
    if (!current()) return;
    var matched = false;
    await _deliveryLedger.update(record.id, (r) {
      if (!current() ||
          !r.hasExactMessageRoute ||
          r.accountSlot != event.slot ||
          r.accountKey != key ||
          r.chatId != record.chatId ||
          r.messageId != record.messageId ||
          r.notificationGroupId != record.notificationGroupId ||
          r.notificationId != record.notificationId) {
        return r;
      }
      matched = true;
      return r.isTerminal
          ? r
          : r.copyWith(status: NotificationDeliveryStatus.removed);
    });
    if (!matched || !current()) return;
    await PushDeviceRegistrar.shared.removeRemoteDeliveredNotification(
      accountSlot: event.slot,
      accountKey: key,
      chatId: record.chatId!,
      messageId: record.messageId,
      stillValid: current,
    );
    if (!current()) return;
    if (record.owner == NotificationPresentationOwner.detailedLocal) {
      await _cancelSystemId(systemId, stillValid: current);
    } else {
      _deliveredMessages.forget(systemId);
    }
  }

  Future<void> _applyGroupDelta(
    TdScopedUpdate event,
    Map<String, dynamic> update,
    PushPresentationClaim? claim,
  ) async {
    final groupId = update.integer('notification_group_id');
    if (groupId == null) return;
    final key = _groupKey(event.clientId, groupId);
    final group =
        _groups[key] ??
        _NotificationGroupState(
          id: groupId,
          chatId: update.int64('chat_id') ?? 0,
          settingsChatId: update.int64('notification_settings_chat_id') ?? 0,
          soundId: update.int64('notification_sound_id') ?? 0,
          totalCount: update.integer('total_count') ?? 0,
          type: update.obj('type') ?? const {},
        );
    group
      ..chatId = update.int64('chat_id') ?? group.chatId
      ..settingsChatId =
          update.int64('notification_settings_chat_id') ?? group.settingsChatId
      ..soundId = update.int64('notification_sound_id') ?? group.soundId
      ..totalCount = update.integer('total_count') ?? group.totalCount
      ..type = update.obj('type') ?? group.type;
    _groups[key] = group;
    final removedNotifications = <int, Map<String, dynamic>?>{};
    for (final id in _intList(update['removed_notification_ids'])) {
      removedNotifications[id] = group.notifications.remove(id);
      _awaitingRemoteInventory.remove((event.clientId, group.id, id));
    }
    final added = _objects(update['added_notifications']);
    final newIds = _announcementHistory.newAdditions(
      event.clientId,
      groupId,
      added: added.map((notification) => notification.integer('id')).nonNulls,
      removed: removedNotifications.keys,
    );
    for (final notification in added) {
      final id = notification.integer('id');
      if (id != null) group.notifications.putIfAbsent(id, () => notification);
    }
    // Complete state mutation before any platform/database await. A later
    // replacement/removal must remain newer than this delta's presentation.
    final withdrawals = removedNotifications.entries
        .where(
          (entry) => !keepDeliveredMessage(
            removedId: entry.key,
            removed: entry.value,
            totalCount: group.totalCount,
            remaining: group.notifications,
          ),
        )
        .toList();
    if (withdrawals.isNotEmpty) {
      final accountKey = await NotificationAccounts.shared.validate(event.slot);
      if (accountKey == null || !_ownsNotificationGroup(event, group)) return;
      for (final entry in withdrawals) {
        final id = entry.key, removed = entry.value;
        final messageId = removed == null
            ? null
            : notificationMessageId(removed);
        bool stillRemoved() =>
            _ownsNotificationGroup(event, group) &&
            NotificationAccounts.shared.isCurrent(event.slot, accountKey) &&
            !group.notifications.containsKey(id) &&
            (messageId == null ||
                !group.notifications.values.any(
                  (item) => notificationMessageId(item) == messageId,
                ));
        if (!stillRemoved()) continue;
        final systemId = systemNotificationId(event.slot, group.id, id);
        // A full message can have a different TDLib ID from the push that
        // owns the original OS alert. Retire that alert on a real withdrawal.
        final previous = _deliveredMessages
            .forChat(event.slot, group.chatId)
            .where((e) => e.key != systemId && e.value.messageId == messageId)
            .toList(growable: false);
        for (final saved in previous) {
          await _withdrawSaved(
            event,
            accountKey,
            saved,
            stillValid: stillRemoved,
          );
        }
        if (!stillRemoved()) continue;
        if (removed != null) {
          await _removeRemoteDelivered(
            accountSlot: event.slot,
            accountKey: accountKey,
            group: group,
            notification: removed,
            stillValid: stillRemoved,
          );
        }
        await _deliveryLedger.markNotification(
          accountSlot: event.slot,
          accountKey: accountKey,
          stillRemoved: stillRemoved,
          notificationGroupId: group.id,
          notificationId: id,
          status: NotificationDeliveryStatus.removed,
        );
        await _cancelSystemId(systemId, stillValid: stillRemoved);
      }
    }
    // A push claim must never be assigned to historical entries brought
    // back by TDLib, or shared between several unrelated announcements.
    final singleClaim = newIds.length == 1 ? claim : null;
    final albums = latestAlbumNotifications(newIds, group.notifications);
    for (final id in newIds) {
      if (albums.contains(id)) continue;
      final notification = group.notifications[id];
      if (notification == null || !identical(_groups[key], group)) continue;
      if (_notificationsAvailable) {
        await _queuePresentation(event, group, id, claim: singleClaim);
      }
    }
    if (identical(_groups[key], group) &&
        group.totalCount == 0 &&
        group.notifications.isEmpty) {
      _groups.remove(key);
    }
  }

  Future<void> _applyNotificationReplacement(
    TdScopedUpdate event,
    Map<String, dynamic> update,
  ) async {
    final groupId = update.integer('notification_group_id');
    final notification = update.obj('notification');
    final id = notification?.integer('id');
    if (groupId == null || notification == null || id == null) return;
    final group = _groups[_groupKey(event.clientId, groupId)];
    if (group == null) return;
    group.notifications[id] = notification;
    _announcementHistory.observe(event.clientId, groupId, [id]);
    final key = (group, id);
    if (_presentationWork.isPending(key) ||
        _shownSystemIds.contains(
          systemNotificationId(event.slot, groupId, id),
        )) {
      await _queuePresentation(event, group, id, refresh: true);
    }
  }

  Future<void> finishRemoteRestore() async {
    if (_remoteInventoryReady) return;
    _remoteInventoryReady = true;
    final pending = _awaitingRemoteInventory.entries.toList(growable: false);
    _awaitingRemoteInventory.clear();
    if (!_notificationsAvailable) return;
    for (final entry in pending) {
      final (event, group, claim) = entry.value;
      final notification = group.notifications[entry.key.$3];
      if (notification != null) {
        await _queuePresentation(event, group, entry.key.$3, claim: claim);
      }
    }
  }

  Future<Map<String, dynamic>?> _notificationDefaults(
    int clientId,
    Map<String, dynamic>? chat,
  ) async {
    final type = chat?.obj('type');
    if (type == null) return null;
    final scope =
        type.type == 'chatTypePrivate' || type.type == 'chatTypeSecret'
        ? 'notificationSettingsScopePrivateChats'
        : type.boolean('is_channel') == true
        ? 'notificationSettingsScopeChannelChats'
        : 'notificationSettingsScopeGroupChats';
    final key = '$clientId:$scope';
    var defaults = _scopeSettings[key];
    if (defaults == null) {
      try {
        defaults = await _client.queryTo(
          {
            '@type': 'getScopeNotificationSettings',
            'scope': {'@type': scope},
          },
          clientId,
          timeout: const Duration(seconds: 2),
        );
        if (defaults.type != 'scopeNotificationSettings') return null;
        // A settings update may have arrived while this query was pending.
        defaults = _scopeSettings.putIfAbsent(key, () => defaults!);
      } catch (_) {
        return null;
      }
    }
    return defaults;
  }

  Future<bool> _effectivePreview(
    int clientId,
    Map<String, dynamic>? chat,
  ) async {
    final settings = chat?.obj('notification_settings');
    return notificationPreviewEnabled(
      settings,
      settings?.boolean('use_default_show_preview') == false
          ? null
          : await _notificationDefaults(clientId, chat),
    );
  }

  bool _ownsNotificationGroup(
    TdScopedUpdate event,
    _NotificationGroupState group,
  ) =>
      _ready &&
      _client.clientId(event.slot) == event.clientId &&
      identical(_groups[_groupKey(event.clientId, group.id)], group);

  Future<void> _queuePresentation(
    TdScopedUpdate event,
    _NotificationGroupState group,
    int id, {
    PushPresentationClaim? claim,
    bool refresh = false,
  }) {
    final systemId = systemNotificationId(event.slot, group.id, id);
    return _presentationWork.run(
      (group, id),
      latest: () =>
          _ownsNotificationGroup(event, group) ? group.notifications[id] : null,
      present: (notification) => _present(
        event,
        group,
        notification,
        claim: claim,
        refresh: refresh || _shownSystemIds.contains(systemId),
      ),
    );
  }

  Future<void> _present(
    TdScopedUpdate event,
    _NotificationGroupState group,
    Map<String, dynamic> notification, {
    PushPresentationClaim? claim,
    bool refresh = false,
  }) async {
    final id = notification.integer('id');
    if (id == null) return;
    final systemId = systemNotificationId(event.slot, group.id, id);
    String? validatedKey;
    bool isActive() =>
        (validatedKey == null ||
            NotificationAccounts.shared.isCurrent(event.slot, validatedKey)) &&
        _ownsNotificationGroup(event, group) &&
        group.notifications.containsKey(id);
    bool current() =>
        isActive() && identical(group.notifications[id], notification);
    if (!current()) return;
    if (!_remoteInventoryReady) {
      if (!refresh) {
        _awaitingRemoteInventory[(event.clientId, group.id, id)] = (
          event,
          group,
          claim,
        );
      }
      return;
    }
    final accountKey = await NotificationAccounts.shared.validate(event.slot);
    validatedKey = accountKey;
    if (accountKey == null || !current()) return;
    if (!refresh &&
        _announcementHistory.wasRestored(
          event.slot,
          accountKey,
          group.id,
          id,
        )) {
      return;
    }
    // TDLib may assign a new ID to the full version of an already
    // delivered push. Reuse the original OS alert and its action payload.
    final target = notificationMessageId(notification);
    if (!refresh &&
        target != null &&
        _deliveredMessages
            .forChat(event.slot, group.chatId)
            .any(
              (e) =>
                  e.key != systemId &&
                  e.value.accountKey == accountKey &&
                  e.value.messageId == target &&
                  e.value.owner != NotificationPresentationOwner.genericLocal,
            )) {
      return;
    }
    final chat = await _chat(event.clientId, group.chatId);
    final settingsChat =
        group.settingsChatId == 0 || group.settingsChatId == group.chatId
        ? chat
        : await _chat(event.clientId, group.settingsChatId);
    // Resolve the destination's mute state, not the pinning sender's settings.
    // TDLib intentionally places pin alerts in the mentions group as well.
    var defaults = await _notificationDefaults(event.clientId, chat);
    var alertSettings = chat?.obj('notification_settings');
    final notificationType = notification.obj('type');
    final topic = notificationMessageTopic(
      notificationType?.obj('message') ?? notificationType,
    );
    String? topicName;
    if (topic.$1 != null && !topic.$2) {
      try {
        final forum = await _client.queryTo(
          {
            '@type': 'getForumTopic',
            'chat_id': group.chatId,
            'forum_topic_id': topic.$1,
          },
          event.clientId,
          timeout: const Duration(seconds: 2),
        );
        topicName = forum.obj('info')?.str('name')?.trim();
        final topicSettings = forum.obj('notification_settings');
        if (topicSettings != null) {
          defaults = notificationInheritedDefaults(alertSettings, defaults);
          alertSettings = topicSettings;
        }
      } catch (_) {
        // Retain the destination chat policy if the topic is unavailable.
      }
    }
    if (!current()) return;
    if (notificationAlertSuppressed(
      notification: notification,
      chatSettings: alertSettings,
      scopeSettings: defaults,
      isMentionGroup: group.type.type == 'notificationGroupTypeMentions',
    )) {
      await _removeRemoteDelivered(
        accountSlot: event.slot,
        group: group,
        notification: notification,
      );
      await _cancelSystemId(systemNotificationId(event.slot, group.id, id));
      return;
    }
    final preferences = NotificationDeliveryPreferences.shared;
    final showPreview =
        notificationActionsUnlocked &&
        notificationType?.boolean('show_preview') != false &&
        notificationType?.obj('message')?.obj('self_destruct_type') == null &&
        notificationType?.obj('message')?.boolean('is_content_secret') !=
            true &&
        preferences.allows(NotificationOption.sender) &&
        await _effectivePreview(event.clientId, settingsChat);
    final presentation = TelegramNotificationFormatter.format(
      notification: notification,
      chatTitle: chat?.str('title') ?? 'Navo',
      senderName: showPreview
          ? await _senderName(event.clientId, notification)
          : '',
      isGroup: _isGroupChat(chat),
      isChannel: chat?.obj('type')?.boolean('is_channel') == true,
      showPreview: showPreview,
      serviceUsers: showPreview
          ? await _serviceUsers(event.clientId, notification)
          : const {},
    );
    if (!current()) return;
    if (presentation.isOutgoing ||
        _blockedNotification(notification, presentation.body)) {
      await _cancelSystemId(systemId);
      return;
    }
    PushPresentationClaim? processingDecision;
    final candidateId = claim?.deliveryId;
    if (!refresh &&
        !_deliveryIdBySystemId.containsKey(systemId) &&
        candidateId != null) {
      final candidate = await _deliveryLedger.find(candidateId);
      if (!current()) return;
      if (candidate?.matchesNotification(
            accountSlot: event.slot,
            accountKey: accountKey,
            groupId: group.id,
            notificationId: id,
            chatId: group.chatId,
            messageId: presentation.messageId,
          ) ==
          true) {
        processingDecision = claim;
      }
    }
    if (Platform.isAndroid &&
        !refresh &&
        !_deliveryIdBySystemId.containsKey(systemId)) {
      final prior = await _deliveryLedger.androidPresentationFor(
        accountSlot: event.slot,
        accountKey: accountKey,
        groupId: group.id,
        notificationId: id,
        chatId: group.chatId,
        messageId: presentation.messageId,
      );
      if (!current()) return;
      if (prior != null &&
          (prior.isDeliveredRemoteAlert ||
              processingDecision?.owner !=
                  PushPresentationOwner.remoteSystem)) {
        processingDecision = PushPresentationClaim(
          owner: prior.isDeliveredRemoteAlert
              ? PushPresentationOwner.remoteSystem
              : PushPresentationOwner.genericLocal,
          deliveryId: prior.id,
        );
      }
    }
    if (processingDecision != null) {
      _presentationOwnerBySystemId[systemId] = processingDecision.owner;
      final deliveryId = processingDecision.deliveryId;
      if (deliveryId != null) _deliveryIdBySystemId[systemId] = deliveryId;
    }
    if (Platform.isIOS || Platform.isMacOS) {
      await PushDeviceRegistrar.shared.waitForAppleAlert(
        event.slot,
        group.chatId,
        presentation.messageId,
      );
      if (!current()) return;
      final remote = await _deliveryLedger.deliveredAppleMessages(
        accountSlot: event.slot,
        accountKey: accountKey,
        chatId: group.chatId,
        messageId: presentation.messageId,
      );
      if (!current()) return;
      if (remote.length > 1) {
        await reconcileAppleDeliveredNotification(remote.last);
        if (!current()) return;
      }
      if (remote.isNotEmpty) {
        // A confirmed system alert takes precedence over a transient TDLib claim.
        _presentationOwnerBySystemId[systemId] =
            PushPresentationOwner.remoteSystem;
        _deliveryIdBySystemId[systemId] = remote.last.id;
      }
    }
    final presentationOwner = _presentationOwnerBySystemId[systemId];
    var deliveryId = _deliveryIdBySystemId[systemId];
    if (deliveryId == null) {
      deliveryId = NotificationDeliveryLedger.idForNotification(
        accountSlot: event.slot,
        accountKey: accountKey,
        notificationGroupId: group.id,
        notificationId: id,
      );
      _deliveryIdBySystemId[systemId] = deliveryId;
      await _deliveryLedger.upsert(
        NotificationDeliveryRecord(
          id: deliveryId,
          receiverId: 0,
          accountSlot: event.slot,
          owner: NotificationPresentationOwner.noVisual,
          status: NotificationDeliveryStatus.processing,
          receivedAt: DateTime.now().toUtc(),
          notificationGroupId: group.id,
          notificationId: id,
          chatId: group.chatId,
          messageId: presentation.messageId,
          threadId: presentation.threadId,
          directMessagesTopic: presentation.directMessagesTopic,
        ),
      );
    }
    await _deliveryLedger.bindRoute(
      deliveryId,
      accountSlot: event.slot,
      accountKey: accountKey,
      notificationGroupId: group.id,
      notificationId: id,
      chatId: group.chatId,
      messageId: presentation.messageId,
      threadId: presentation.threadId,
      directMessagesTopic: presentation.directMessagesTopic,
      replyAllowed: notificationReplyAllowed(chat),
    );
    final deliveryRecord = await _deliveryLedger.find(deliveryId);
    if (!current()) return;
    if (deliveryRecord?.status == NotificationDeliveryStatus.presented &&
        deliveryRecord!.owner != NotificationPresentationOwner.noVisual) {
      _deliveredMessages.remember(systemId, deliveryRecord);
    }
    final windowVisible = Platform.isMacOS
        ? ResourceRecoveryCoordinator.shared.isMainWindowVisibleAndKey
        : Platform.isWindows
        ? await notificationDesktopWindowVisibleAndFocused(
            isVisible: windowManager.isVisible,
            isFocused: windowManager.isFocused,
          )
        : true;
    final visibleConversation =
        _state == AppLifecycleState.resumed &&
        windowVisible &&
        NotificationViewports.seesIncoming(
          event.slot,
          group.chatId,
          presentation.threadId,
          presentation.messageId,
        );
    final localPresentationAllowed = localNotificationPresentationAllowed(
      isAndroid: Platform.isAndroid,
      isIOS: Platform.isIOS,
      isMacOS: Platform.isMacOS,
      isWindows: Platform.isWindows,
      appResumed: _state == AppLifecycleState.resumed,
      mainWindowVisibleAndKey: windowVisible,
      processingUnpresentedPush:
          processingDecision != null &&
          processingDecision.owner != PushPresentationOwner.remoteSystem,
      // Pending registration is not proof that APNs cannot deliver an alert.
      remoteDeliveryOperational: preferences.remotePushEnabled,
    );
    final unpresentedPush =
        processingDecision != null &&
        processingDecision.owner != PushPresentationOwner.remoteSystem;
    if (!current()) return;
    final policy = notificationPresentationPolicy(
      notificationsAvailable: _notificationsAvailable,
      localAlertsEnabled: notificationLocalAlertsEnabledForDelivery(
        localEnabled: preferences.localAlertsEnabled,
        remoteEnabled: preferences.remotePushEnabled,
        background: notificationBackgroundDelivery(
          isMacOS: Platform.isMacOS,
          mainWindowVisibleAndKey: windowVisible,
          state: _state,
        ),
        // Android registers encrypted, data-only FCM. Live TDLib updates can
        // beat the wake callback, so background delivery must not await it.
        // Running macOS also filters raw APNs through this adapter. Preserve
        // remote-only background alerts before the APNs marker arrives.
        unpresentedPush:
            unpresentedPush || Platform.isAndroid || Platform.isMacOS,
      ),
      localPresentationAllowed: localPresentationAllowed,
      visibleConversation: visibleConversation,
      remoteSystemOwned:
          presentationOwner == PushPresentationOwner.remoteSystem,
    );
    if (policy == NotificationPresentationPolicy.suppressed) {
      if (!visibleConversation &&
          _notificationsAvailable &&
          (!NotificationDeliveryPreferences.shared.localAlertsEnabled ||
              !localPresentationAllowed) &&
          _shownSystemIds.contains(systemId)) {
        // Turning local alerts off or moving the application to the background
        // stops future local presentation. Neither transition retracts an
        // alert that was already in Notification Center.
        return;
      }
      await _bindDelivery(
        systemId: systemId,
        event: event,
        group: group,
        notificationId: id,
        messageId: presentation.messageId,
        threadId: presentation.threadId,
        directMessagesTopic: presentation.directMessagesTopic,
        owner: NotificationPresentationOwner.noVisual,
      );
      await _cancelSystemId(systemId);
      return;
    }
    if (policy == NotificationPresentationPolicy.remoteSystem) {
      await _bindDelivery(
        systemId: systemId,
        event: event,
        group: group,
        notificationId: id,
        messageId: presentation.messageId,
        threadId: presentation.threadId,
        directMessagesTopic: presentation.directMessagesTopic,
        owner: NotificationPresentationOwner.remoteSystem,
        channel: NotificationDeliveryChannel.remoteSystem,
        alertAlreadyEmitted: true,
      );
      await _cancelSystemId(systemId);
      _presentationOwnerBySystemId[systemId] =
          PushPresentationOwner.remoteSystem;
      _deliveryIdBySystemId[systemId] = deliveryId;
      if (deliveryRecord != null && current()) {
        _deliveredMessages.remember(
          systemId,
          deliveryRecord.copyWith(
            owner: NotificationPresentationOwner.remoteSystem,
          ),
        );
      }
      return;
    }
    final genericMayHaveAlerted =
        presentationOwner == PushPresentationOwner.genericLocal ||
        deliveryRecord?.owner == NotificationPresentationOwner.genericLocal;
    if ((Platform.isIOS || Platform.isMacOS) &&
        PushDeliveryCoordinator.shared.consumeSystemPresentedAlert(
          accountSlot: event.slot,
          chatId: group.chatId,
          messageId: presentation.messageId,
        )) {
      return;
    }
    final actionable =
        notificationActionsUnlocked &&
        presentation.targetKind == TelegramNotificationTargetKind.message &&
        (presentation.messageId ?? 0) > 0 &&
        group.chatId != 0;
    final replyPermitted =
        actionable &&
        preferences.allows(NotificationOption.reply) &&
        await resolveNotificationReply(
          chat,
          (request) => _client.queryTo(request, event.clientId),
          topicId: presentation.threadId,
          forSend: false,
        ).timeout(const Duration(milliseconds: 500), onTimeout: () => false);
    if (!current()) return;
    final canReply = replyPermitted && notificationActionsUnlocked;
    final canRead =
        actionable &&
        notificationActionsUnlocked &&
        preferences.allows(NotificationOption.read);
    final windowsActions = windowsMessageActions(
      deliveryId: deliveryId,
      canReply: Platform.isWindows && canReply,
      canRead: Platform.isWindows && canRead,
    );
    final payload = jsonEncode({
      'td_notification': true,
      'account_key': accountKey,
      'account_slot': event.slot,
      'notification_group_id': group.id,
      'notification_id': id,
      'chat_id': group.chatId,
      'message_id': presentation.messageId,
      'target_kind': presentation.targetKind.name,
      'push_message':
          notification.obj('type')?.type == 'notificationTypeNewPushMessage',
      'thread_id': presentation.threadId,
      'direct_messages_topic': presentation.directMessagesTopic,
      'delivery_id': deliveryId,
    });
    final visibleDetails = showPreview && !presentation.contentHidden;
    final name =
        visibleDetails &&
            accountNames.length > 1 &&
            preferences.allows(NotificationOption.account)
        ? accountNames[await NotificationAccounts.shared.telegramUserIdForSlot(
            event.slot,
          )]
        : null;
    final notificationTitle = [
      presentation.title,
      if (visibleDetails && topicName != null && topicName.isNotEmpty)
        topicName,
      if (name != null && name.trim().isNotEmpty) name.trim(),
    ].join(' · ');
    final grouped = preferences.allows(NotificationOption.group);
    final groupKey = androidDetailedNotificationGroup(
      event.slot,
      group.id,
      threadId: presentation.threadId,
      notificationId: grouped ? null : id,
    );
    final windowsBindings = {
      'navoTitle': notificationTitle,
      'navoBody': presentation.body,
    };
    if (Platform.isWindows && refresh) {
      final windows = _plugin
          .resolvePlatformSpecificImplementation<
            FlutterLocalNotificationsWindows
          >();
      if (current()) {
        try {
          await windows?.updateBindings(
            id: systemId,
            bindings: windowsBindings,
          );
        } on PlatformException catch (error) {
          debugPrint('Local notification update failed: $error');
        }
      }
      return;
    }
    final wasAlreadyShown = _shownSystemIds.contains(systemId);
    final isReplacement =
        refresh ||
        wasAlreadyShown ||
        genericMayHaveAlerted ||
        deliveryRecord?.alertAlreadyEmitted == true;
    final date = notification.integer('date') ?? 0;
    var shouldPlaySound = notificationShouldPlaySound(
      soundId: group.soundId,
      isSilentMessage: notification.boolean('is_silent') == true,
      isReplacement: isReplacement,
    );
    var useSilentAndroidChannel =
        Platform.isAndroid &&
        (refresh
            ? deliveryRecord?.channel != NotificationDeliveryChannel.messages
            : !shouldPlaySound);
    final processingContext = PushProcessingContext(
      ledger: _deliveryLedger,
      deliveryId: deliveryId,
    );
    await processingContext.exclusive(() async {
      if (!current()) return;
      final androidFallback =
          Platform.isAndroid &&
          !refresh &&
          genericMayHaveAlerted &&
          deliveryRecord?.owner == NotificationPresentationOwner.genericLocal &&
          deliveryRecord?.status == NotificationDeliveryStatus.presented;
      if (refresh || androidFallback) {
        // Only update a notification the OS still has. Apple and Android can
        // dismiss it while Dart is in the background.
        final visibleId = androidFallback
            ? deliveryRecord?.systemNotificationId
            : systemId;
        try {
          final active = await _plugin.getActiveNotifications();
          if (!active.any((item) {
            if (item.id == null || item.id != visibleId) return false;
            if (Platform.isAndroid) {
              if (androidFallback) {
                return matchesAndroidFallback(
                  item,
                  visibleId!,
                  processingContext.deliveryId,
                );
              }
              return item.tag == null &&
                  androidDetailedGroupMatches(
                    item.groupKey,
                    event.slot,
                    group.id,
                  );
            }
            return _decodePayload(item.payload ?? '')?['delivery_id'] ==
                processingContext.deliveryId;
          })) {
            return;
          }
        } catch (_) {
          return;
        }
        if (!current()) return;
      }
      final artwork = await cachedNotificationArtwork(
        chat: chat,
        message: notificationType?.obj('message'),
        preview: visibleDetails && preferences.allows(NotificationOption.media),
      );
      if (!current()) return;
      // A new APNs callback may have started while we prepared artwork.
      // Let it publish the remote claim before the local transaction runs.
      if ((Platform.isIOS || Platform.isMacOS) &&
          PushDeviceRegistrar.shared.hasPendingAppleAlerts) {
        await PushDeviceRegistrar.shared.waitForAppleAlert(
          event.slot,
          group.chatId,
          presentation.messageId,
        );
        if (!current()) return;
      }
      final claimed = await _deliveryLedger.claimWithAlert(
        processingContext.deliveryId,
        audible: shouldPlaySound,
        groupMessages: preferences.allows(NotificationOption.group),
        albumId: notificationType?.obj('message')?.int64('media_album_id') ?? 0,
        owner: NotificationPresentationOwner.detailedLocal,
        channel: useSilentAndroidChannel
            ? NotificationDeliveryChannel.messagesSilent
            : NotificationDeliveryChannel.messages,
        systemId: systemId,
        replacement: wasAlreadyShown || genericMayHaveAlerted,
      );
      if (claimed == NotificationClaim.denied) return;
      final quiet = claimed == NotificationClaim.quiet;
      if (quiet) {
        shouldPlaySound = false;
        useSilentAndroidChannel = Platform.isAndroid;
      }
      final androidChannel = useSilentAndroidChannel
          ? androidSilentMessageChannel
          : androidMessageChannel;
      Future<void> restoreFallback() async {
        if (!androidFallback || deliveryRecord == null) return;
        if (await processingContext.restoreFallback(deliveryRecord, systemId) &&
            _deliveryIdBySystemId[systemId] == deliveryRecord.id) {
          _deliveredMessages.remember(systemId, deliveryRecord);
        }
      }

      if (!isActive()) {
        if (androidFallback) {
          await restoreFallback();
          return;
        }
        await _deliveryLedger.update(
          deliveryId!,
          (record) =>
              record.copyWith(status: NotificationDeliveryStatus.cancelled),
        );
        return;
      }
      final attachment = Platform.isIOS || Platform.isMacOS
          ? await copyNotificationAttachment(artwork)
          : null;
      try {
        if (!isActive() || (visibleDetails && !notificationActionsUnlocked)) {
          await restoreFallback();
          await processingContext.fail('presentation_changed');
          return;
        }
        final show = _plugin.show(
          id: systemId,
          title: Platform.isWindows ? '{navoTitle}' : notificationTitle,
          body: Platform.isWindows ? '{navoBody}' : presentation.body,
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              androidChannel.id,
              androidChannel.name,
              channelDescription: androidChannel.description,
              importance: androidChannel.importance,
              priority: shouldPlaySound
                  ? Priority.high
                  : Priority.defaultPriority,
              category: AndroidNotificationCategory.message,
              actions: (canReply || canRead)
                  ? androidMessageActions(canReply: canReply)
                  : null,
              groupKey: groupKey,
              largeIcon: artwork == null
                  ? null
                  : FilePathAndroidBitmap(artwork),
              playSound: shouldPlaySound,
              enableVibration: shouldPlaySound,
              onlyAlertOnce: isReplacement || quiet,
              silent: !shouldPlaySound,
              when: date > 0 ? date * 1000 : null,
              visibility: NotificationVisibility.private,
              dismissIsolate: NotificationDismissedIsolate.background,
            ),
            iOS: appleMessageDetails(
              isIOS: true,
              slot: event.slot,
              groupId: group.id,
              thread: groupKey,
              attachmentPath: attachment?.path,
              replacement: isReplacement || quiet,
              playSound: shouldPlaySound,
              actionable: canReply || canRead,
              canRead: canRead,
              canReply: canReply,
            ),
            macOS: appleMessageDetails(
              isIOS: false,
              actionable: canReply || canRead,
              canRead: canRead,
              canReply: canReply,
              slot: event.slot,
              groupId: group.id,
              thread: groupKey,
              attachmentPath: attachment?.path,
              replacement: isReplacement || quiet,
              playSound: shouldPlaySound,
            ),
            windows: WindowsNotificationDetails(
              header: grouped && visibleDetails
                  ? WindowsHeader(
                      id: groupKey,
                      title: notificationTitle,
                      arguments: payload,
                    )
                  : null,
              images: [
                if (artwork != null)
                  WindowsImage(
                    File(artwork).uri,
                    altText: '',
                    placement: WindowsImagePlacement.appLogoOverride,
                  ),
              ],
              actions: windowsActions.actions,
              inputs: windowsActions.inputs,
              bindings: windowsBindings,
              timestamp: date > 0
                  ? DateTime.fromMillisecondsSinceEpoch(date * 1000)
                  : null,
              audio: shouldPlaySound ? null : WindowsNotificationAudio.silent(),
            ),
          ),
          payload: payload,
        );
        if (deliveryRecord != null) {
          _deliveredMessages.remember(
            systemId,
            deliveryRecord.copyWith(
              owner: NotificationPresentationOwner.detailedLocal,
              systemNotificationId: systemId,
            ),
          );
        }
        _nativeShows[systemId] = show;
        try {
          await show;
          // Android accepts notify() even when the silent channel is blocked.
          // Keep the working fallback and its actions until detail is visible.
          if (androidFallback &&
              !await androidDetailIsVisible(
                active: _plugin.getActiveNotifications,
                systemId: systemId,
                slot: event.slot,
                groupId: group.id,
              )) {
            await restoreFallback();
            return;
          }
        } finally {
          if (identical(_nativeShows[systemId], show)) {
            unawaited(_nativeShows.remove(systemId));
          }
        }
        if (!isActive()) {
          // A headless engine may stop, or a snapshot may replace the group
          // object, while the native call completes. Only explicit withdrawals
          // own cancellation. A terminal delivery must stay terminal.
          await processingContext.commitPresentation(
            alertEmitted: shouldPlaySound,
          );
          if (_ready &&
              _client.clientId(event.slot) == event.clientId &&
              _groups[_groupKey(event.clientId, group.id)]?.notifications
                      .containsKey(id) ==
                  true &&
              _deliveryIdBySystemId[systemId] == processingContext.deliveryId) {
            _shownSystemIds.add(systemId);
          }
          return;
        }
        _shownSystemIds.add(systemId);
        await _bindDelivery(
          systemId: systemId,
          event: event,
          group: group,
          notificationId: id,
          messageId: presentation.messageId,
          threadId: presentation.threadId,
          directMessagesTopic: presentation.directMessagesTopic,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: useSilentAndroidChannel
              ? NotificationDeliveryChannel.messagesSilent
              : NotificationDeliveryChannel.messages,
          alertAlreadyEmitted:
              genericMayHaveAlerted ||
              deliveryRecord?.alertAlreadyEmitted == true ||
              shouldPlaySound,
        );
        if (Platform.isIOS || Platform.isMacOS) {
          final remote = await _deliveryLedger.deliveredAppleMessages(
            accountSlot: event.slot,
            accountKey: accountKey,
            chatId: group.chatId,
            messageId: presentation.messageId,
          );
          if (remote.isNotEmpty) {
            await reconcileAppleDeliveredNotification(remote.last);
          }
        }
        if (Platform.isAndroid &&
            genericMayHaveAlerted &&
            deliveryRecord != null) {
          await PushDeviceRegistrar.shared.cancelAndroidFallback(
            deliveryRecord.receiverId,
            processingContext.deliveryId,
          );
          if (current()) {
            _presentationOwnerBySystemId[systemId] =
                PushPresentationOwner.noVisual;
          }
        }
      } on PlatformException catch (error) {
        if (!wasAlreadyShown && !genericMayHaveAlerted) {
          _deliveredMessages.forget(systemId);
        }
        await restoreFallback();
        await processingContext.fail('show_detailed');
        if (_isNotificationAuthorizationError(error)) {
          _notificationsAvailable = false;
          if (_bannerPlatform && _permissionRequestedThisSession) {
            showPermissionBanner.value = true;
          }
        }
        debugPrint('Local notification display failed: ${error.code}');
      } finally {
        await removeNotificationAttachment(attachment?.parent);
      }
    });
  }

  bool _blockedNotification(
    Map<String, dynamic> notification,
    String visibleText,
  ) {
    final type = notification.obj('type');
    final content = type?.type == 'notificationTypeNewMessage'
        ? type?.obj('message')?.obj('content')
        : type?.obj('content');
    final raw = TelegramNotificationFormatter.summaryForContent(content);
    return KeywordBlocker.shared.matches(raw) ||
        KeywordBlocker.shared.matches(visibleText);
  }

  Future<Map<int, String>> _serviceUsers(
    int clientId,
    Map<String, dynamic> notification,
  ) async {
    final message = notification.obj('type')?.obj('message');
    final content = message?.obj('content');
    if (content == null || !TDParse.isServiceContent(content.type)) {
      return const {};
    }
    final event = ServiceMessageEvent.fromJson(
      content,
      message?.obj('sender_id'),
    );
    final names = <int, String>{};
    final elapsed = Stopwatch()..start();
    var next = 0;
    // A multi-member invite must not hold delivery for two seconds per member.
    Future<void> resolve() async {
      while (next < event.userIds.length) {
        final remaining = const Duration(seconds: 2) - elapsed.elapsed;
        if (remaining <= Duration.zero) return;
        final id = event.userIds[next++];
        try {
          final user = await _client.queryTo(
            {'@type': 'getUser', 'user_id': id},
            clientId,
            timeout: remaining,
          );
          if (user.type != 'error') names[id] = TDParse.userName(user);
        } catch (_) {}
      }
    }

    await Future.wait(
      List.generate(event.userIds.length.clamp(0, 4), (_) => resolve()),
    );
    return names;
  }

  Future<String> _senderName(
    int clientId,
    Map<String, dynamic> notification,
  ) async {
    final type = notification.obj('type');
    final pushName = type?.str('sender_name')?.trim();
    if (pushName != null && pushName.isNotEmpty) return pushName;
    final sender = type?.obj('message')?.obj('sender_id');
    try {
      if (sender?.type == 'messageSenderUser') {
        final id = sender?.int64('user_id');
        if (id != null) {
          final user = await _client.queryTo(
            {'@type': 'getUser', 'user_id': id},
            clientId,
            timeout: const Duration(seconds: 2),
          );
          return TDParse.userName(user);
        }
      } else if (sender?.type == 'messageSenderChat') {
        final id = sender?.int64('chat_id');
        if (id != null) return (await _chat(clientId, id))?.str('title') ?? '';
      }
    } catch (_) {}
    return '';
  }

  Future<Map<String, dynamic>?> _chat(int clientId, int chatId) async {
    if (chatId == 0) return null;
    try {
      return await _client.queryTo(
        {'@type': 'getChat', 'chat_id': chatId},
        clientId,
        timeout: const Duration(seconds: 3),
      );
    } catch (_) {
      return null;
    }
  }

  bool _isGroupChat(Map<String, dynamic>? chat) {
    final type = chat?.obj('type');
    if (type?.type == 'chatTypeBasicGroup') return true;
    return type?.type == 'chatTypeSupergroup' &&
        type?.boolean('is_channel') != true;
  }

  /// An APNs alert can be registered after TDLib has already posted the
  /// local copy. Use proven account and message identity to retire that copy.
  Future<void> reconcileAppleDeliveredNotification(
    NotificationDeliveryRecord remote,
  ) async {
    final slot = remote.accountSlot;
    final key = remote.accountKey;
    final chatId = remote.chatId;
    final messageId = remote.messageId;
    if (!remote.isDeliveredAppleAlert ||
        remote.hasAmbiguousAccount ||
        remote.hasAmbiguousChat ||
        remote.hasAmbiguousTarget ||
        slot == null ||
        key == null ||
        chatId == null ||
        messageId == null) {
      return;
    }
    final localCopies = await _deliveryLedger.forTarget(
      accountSlot: slot,
      accountKey: key,
      chatId: chatId,
      messageId: messageId,
    );
    final alerts = localCopies
        .where(
          (r) =>
              r.accountKey == key &&
              r.isDeliveredAppleAlert &&
              !r.hasAmbiguousAccount &&
              !r.hasAmbiguousChat &&
              !r.hasAmbiguousTarget,
        )
        .toList();
    if (alerts.isEmpty || !NotificationAccounts.shared.isCurrent(slot, key)) {
      return;
    }
    final keep = alerts.last;
    final duplicates = alerts
        .where((r) => r.remoteRequestId != keep.remoteRequestId)
        .toList();
    if (duplicates.isNotEmpty &&
        await PushDeviceRegistrar.shared.removeAppleRequests(
          duplicates.map((r) => r.remoteRequestId!).toSet(),
        )) {
      for (final copy in duplicates) {
        await _deliveryLedger.update(
          copy.id,
          (r) =>
              r.isDeliveredAppleAlert &&
                  r.remoteRequestId == copy.remoteRequestId
              ? r.copyWith(status: NotificationDeliveryStatus.cancelled)
              : r,
        );
      }
    }
    for (final local in localCopies) {
      final systemId = local.systemNotificationId;
      final groupId = local.notificationGroupId;
      final notificationId = local.notificationId;
      // A late APNs receipt can take over the very same delivery row.
      // Check the local payload before cancelling a shared numeric identifier.
      if (local.id == keep.id &&
          systemId != null &&
          NotificationAccounts.shared.isCurrent(slot, key)) {
        try {
          final active = await _plugin.getActiveNotifications();
          if (active.any(
                (item) =>
                    item.id == systemId &&
                    _decodePayload(item.payload ?? '')?['delivery_id'] ==
                        keep.id,
              ) &&
              NotificationAccounts.shared.isCurrent(slot, key)) {
            await _cancelSystemId(systemId);
            _deliveredMessages.remember(systemId, keep);
          }
        } on PlatformException {
          // Leave the remote owner intact for a later inventory refresh.
        }
      }
      if (local.owner != NotificationPresentationOwner.detailedLocal ||
          local.status != NotificationDeliveryStatus.presented ||
          local.accountKey != key ||
          local.hasAmbiguousAccount ||
          local.hasAmbiguousChat ||
          local.hasAmbiguousTarget ||
          systemId == null ||
          groupId == null ||
          notificationId == null ||
          !NotificationAccounts.shared.isCurrent(slot, key)) {
        continue;
      }
      await _deliveryLedger.bindRoute(
        keep.id,
        accountSlot: slot,
        accountKey: key,
        notificationGroupId: groupId,
        notificationId: notificationId,
        chatId: chatId,
        messageId: messageId,
        threadId: local.threadId,
        directMessagesTopic: local.directMessagesTopic,
      );
      if (!NotificationAccounts.shared.isCurrent(slot, key) ||
          !await _cancelSystemId(systemId)) {
        continue;
      }
      _deliveredMessages.remember(
        systemId,
        keep.copyWith(
          notificationGroupId: groupId,
          notificationId: notificationId,
          threadId: local.threadId,
          directMessagesTopic: local.directMessagesTopic,
        ),
      );
      await _deliveryLedger.update(
        local.id,
        (record) =>
            record.owner == NotificationPresentationOwner.detailedLocal &&
                record.status == NotificationDeliveryStatus.presented
            ? record.copyWith(status: NotificationDeliveryStatus.cancelled)
            : record,
      );
    }
  }

  Future<bool> _cancelSystemId(int id, {bool Function()? stillValid}) async {
    // Read/delete/logout can race an asynchronous native post. Wait for that
    // specific post so a late completion cannot resurrect the withdrawn alert.
    final pending = _nativeShows[id];
    if (pending != null) {
      try {
        await pending;
      } catch (_) {
        // A failed refresh can still leave the previous notification visible.
      }
      if (_nativeShows.containsKey(id) &&
          !identical(_nativeShows[id], pending)) {
        return false;
      }
    }
    if (stillValid != null && !stillValid()) return false;
    final deliveryId = _deliveryIdBySystemId[id];
    var cancelled = false;
    try {
      await _plugin.cancel(id: id);
      cancelled = true;
    } catch (_) {}
    if (_deliveryIdBySystemId[id] != deliveryId) return cancelled;
    _shownSystemIds.remove(id);
    _deliveredMessages.forget(id);
    _presentationOwnerBySystemId.remove(id);
    _deliveryIdBySystemId.remove(id);
    return cancelled;
  }

  Future<void> _bindDelivery({
    required int systemId,
    required TdScopedUpdate event,
    required _NotificationGroupState group,
    required int notificationId,
    required int? messageId,
    int? threadId,
    bool? directMessagesTopic,
    required NotificationPresentationOwner owner,
    NotificationDeliveryStatus status = NotificationDeliveryStatus.presented,
    NotificationDeliveryChannel? channel,
    bool? alertAlreadyEmitted,
  }) async {
    final deliveryId = _deliveryIdBySystemId[systemId];
    if (deliveryId == null) return;
    await _deliveryLedger.bindNotification(
      deliveryId,
      accountSlot: event.slot,
      notificationGroupId: group.id,
      notificationId: notificationId,
      chatId: group.chatId,
      messageId: messageId,
      threadId: threadId,
      directMessagesTopic: directMessagesTopic,
      owner: owner,
      status: status,
      systemNotificationId: systemId,
      channel: channel,
      alertAlreadyEmitted: alertAlreadyEmitted,
    );
    PushDeviceRegistrar.shared.retryPendingNotificationOpens();
  }

  Future<void> _removeRemoteDelivered({
    required int accountSlot,
    String? accountKey,
    bool Function()? stillValid,
    required _NotificationGroupState group,
    required Map<String, dynamic> notification,
  }) async {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) return;
    await PushDeviceRegistrar.shared.removeRemoteDeliveredNotification(
      accountSlot: accountSlot,
      accountKey: accountKey,
      stillValid: stillValid,
      chatId: group.chatId,
      messageId: notificationMessageId(notification),
    );
  }

  Future<bool> handleLocalQuickAction(
    String payload,
    String? id,
    String? input,
  ) async {
    try {
      final action = NotificationQuickAction.parse(id, input);
      if (action == null) return false;
      final record = await localActionTarget(payload);
      if (record == null || !await action.runBound(record)) return false;
      final systemId = record.systemNotificationId;
      if (record.owner == NotificationPresentationOwner.genericLocal) {
        await finishAndroidFallbackAction(record);
      } else if (systemId != null) {
        await _cancelSystemId(systemId);
      }
      return true;
    } catch (_) {
      // Never log inline reply text or send a second time after a timeout.
      return false;
    }
  }

  Future<void> _openNotification(NotificationResponse? response) async {
    if (response == null || response.payload == null) return;
    if (response.notificationResponseType ==
            NotificationResponseType.selectedNotification &&
        AiNotificationInbox.instance.handle(response.payload!)) {
      return;
    }
    if (Platform.isWindows) {
      try {
        final handled = await handleWindowsMessageAction(
          response,
          run: (record, action) async {
            if (!await action.runBound(record)) return false;
            await _cancelSystemId(record.systemNotificationId!);
            return true;
          },
        );
        if (handled != null) return;
      } catch (_) {
        // An invalid action must never fall through to ordinary navigation.
        return;
      }
    }
    if (response.notificationResponseType ==
        NotificationResponseType.selectedNotificationAction) {
      await handleLocalQuickAction(
        response.payload!,
        response.actionId,
        response.input,
      );
      return;
    }
    await _actionInbox.enqueue(response);
    await _drainNotificationActions();
  }

  Future<NotificationOpenResult> _handleDurableOpen(
    NotificationOpenIntent intent,
    bool Function() current,
  ) => dispatchNotificationOpen(
    intent: intent,
    openRemote: () =>
        PushDeviceRegistrar.shared.openDurableTarget(intent, current),
    openLocal: () => _handleLocalDurableOpen(intent, current),
  );

  Future<NotificationOpenResult> _handleLocalDurableOpen(
    NotificationOpenIntent intent,
    bool Function() current,
  ) async {
    final payload = intent.transportPayload;
    if (payload == null) return NotificationOpenResult.invalidTarget;
    final data = _decodePayload(payload);
    if (data == null) return NotificationOpenResult.invalidTarget;
    if (intent.pushInboxId != null &&
        data.str('push_inbox_id') != null &&
        intent.pushInboxId != data.str('push_inbox_id')) {
      return NotificationOpenResult.invalidTarget;
    }
    final inboxId = intent.pushInboxId ?? data.str('push_inbox_id');
    if (inboxId != null) {
      return PushDeviceRegistrar.shared.openDurableAndroidTarget(
        inboxId,
        current,
        openedAt: intent.openedAt,
      );
    }
    final deliveryId = intent.deliveryId ?? data.str('delivery_id') ?? inboxId;
    final record = deliveryId == null
        ? null
        : await _deliveryLedger.find(deliveryId);
    if (_localOpenSourcesConflict(intent, data, record)) {
      await _markOpenFailure(deliveryId, NotificationOpenResult.invalidTarget);
      return NotificationOpenResult.invalidTarget;
    }
    final slot =
        intent.accountSlot ??
        data.integer('account_slot') ??
        record?.accountSlot;
    if (slot == null) {
      return NotificationOpenResult.invalidTarget;
    }
    final key = await NotificationAccounts.shared.validate(slot);
    final expected =
        intent.accountKey ?? data.str('account_key') ?? record?.accountKey;
    final identityFailure = notificationAccountIdentityResult(
      expected: expected,
      actual: key,
      removed:
          _client.isStartupConfigurationReady &&
          !_client.configuredSlots.contains(slot),
    );
    if (identityFailure != null) {
      await _markOpenFailure(
        deliveryId,
        identityFailure,
        stage: 'account_identity',
      );
      return identityFailure;
    }
    // The preflight above proves key is available and bound to this account.
    if (key == null) return NotificationOpenResult.transientFailure;
    if (!current()) return NotificationOpenResult.cancelled;
    final chatId =
        data.int64('chat_id') ??
        (record?.hasAmbiguousChat == true ? null : record?.chatId);
    final messageId =
        data.int64('message_id') ??
        (record?.hasAmbiguousTarget == true ? null : record?.messageId);
    // A notification tap is successful only after landing on the exact
    // message. Missing or ambiguous identifiers are malformed, so reject the
    // tap instead of guessing or degrading to a chat/list.
    if (!hasExactNotificationMessageTarget(
      chatId: chatId,
      messageId: messageId,
    )) {
      await _markOpenFailure(deliveryId, NotificationOpenResult.invalidTarget);
      return NotificationOpenResult.invalidTarget;
    }
    // Revalidate old payloads too: their thread_id may describe an ordinary
    // reply chain rather than a forum topic.
    final targetClientId = _client.clientId(slot);
    if (targetClientId == null) return NotificationOpenResult.transientFailure;
    final resolution = await resolveExactNotificationMessageTarget(
      chatId: chatId!,
      messageId: messageId!,
      recoverPushMessage:
          data.boolean('push_message') == true &&
          notificationPushRecoveryAllowed(
            intent.openedAt,
            synchronized:
                _client.latestConnectionStateType(targetClientId) ==
                'connectionStateReady',
          ),
      query: (request) => _client.queryTo(
        request,
        targetClientId,
        timeout: const Duration(seconds: 4),
      ),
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
      await _markOpenFailure(deliveryId, preflight, stage: 'message_preflight');
      return preflight;
    }
    final target = NavoChatTarget(
      chatId: chatId,
      title: 'Navo',
      messageId: messageId,
      threadId: resolution.threadId,
      directMessagesTopic: resolution.directMessagesTopic,
    );
    bool ownsTarget() =>
        current() && NotificationAccounts.shared.isCurrent(slot, key);
    if (!ownsTarget()) return NotificationOpenResult.cancelled;
    final result = await NavoRouter.openNotificationTarget(
      target,
      accountSlot: slot,
      current: ownsTarget,
    );
    if (result != NotificationOpenResult.landedExactly || !ownsTarget()) {
      await _markOpenFailure(deliveryId, result, stage: 'viewport');
      return ownsTarget() ? result : NotificationOpenResult.cancelled;
    }
    if (deliveryId != null) {
      await _deliveryLedger.update(
        deliveryId,
        (r) => r.copyWith(status: NotificationDeliveryStatus.opened),
      );
    }
    final groupId =
        data.integer('notification_group_id') ?? record?.notificationGroupId;
    final notificationId =
        data.integer('notification_id') ?? record?.notificationId;
    final clientId = _client.clientId(slot);
    if (clientId != null && groupId != null && notificationId != null) {
      _client.sendTo({
        '@type': 'removeNotification',
        'notification_group_id': groupId,
        'notification_id': notificationId,
      }, clientId);
    }
    return NotificationOpenResult.landedExactly;
  }

  Future<void> _markOpenFailure(
    String? deliveryId,
    NotificationOpenResult result, {
    String? stage,
  }) async {
    if (deliveryId == null || !result.isTerminal) return;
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

  bool _localOpenSourcesConflict(
    NotificationOpenIntent intent,
    Map<String, dynamic> data,
    NotificationDeliveryRecord? record,
  ) {
    bool conflicts<T>(T? first, T? second) =>
        first != null && second != null && first != second;
    if (conflicts(intent.accountSlot, data.integer('account_slot')) ||
        conflicts(intent.accountKey, data.str('account_key')) ||
        conflicts(intent.chatId, data.int64('chat_id')) ||
        conflicts(intent.messageId, data.int64('message_id')) ||
        conflicts(intent.deliveryId, data.str('delivery_id'))) {
      return true;
    }
    if (record == null) return false;
    if (record.hasAmbiguousAccount ||
        record.hasAmbiguousChat ||
        record.hasAmbiguousTarget ||
        conflicts(
          record.notificationGroupId,
          data.integer('notification_group_id'),
        ) ||
        conflicts(record.notificationId, data.integer('notification_id'))) {
      return true;
    }
    final payloadSlot = intent.accountSlot ?? data.integer('account_slot');
    final payloadKey = intent.accountKey ?? data.str('account_key');
    final payloadChat = intent.chatId ?? data.int64('chat_id');
    final payloadMessage = intent.messageId ?? data.int64('message_id');
    return conflicts(payloadSlot, record.accountSlot) ||
        conflicts(payloadKey, record.accountKey) ||
        conflicts(payloadChat, record.chatId) ||
        conflicts(payloadMessage, record.messageId);
  }

  Future<bool> _handleDismissedPayload(Map<String, dynamic>? data) async {
    final slot = data?.int64('account_slot')?.toInt();
    final expectedKey = data?.str('account_key');
    if (slot == null || expectedKey == null || expectedKey.isEmpty) return true;
    final accounts = NotificationAccounts.shared;
    final key = await accounts.validate(slot);
    if (key == null) return !await accounts.canRestore(slot, expectedKey);
    if (key != expectedKey) return true;
    final groupId = data?.integer('notification_group_id');
    final notificationId = data?.integer('notification_id');
    final deliveryId = data?.str('delivery_id');
    if (deliveryId != null && deliveryId.isNotEmpty) {
      await PushProcessingContext(
        ledger: _deliveryLedger,
        deliveryId: deliveryId,
      ).remove();
    }
    if (groupId == null || notificationId == null) return true;
    await _deliveryLedger.markNotification(
      accountSlot: slot,
      accountKey: key,
      notificationGroupId: groupId,
      notificationId: notificationId,
      status: NotificationDeliveryStatus.removed,
    );
    final clientId = _client.clientId(slot);
    if (clientId == null || !accounts.isCurrent(slot, key)) return false;
    _client.sendTo({
      '@type': 'removeNotification',
      'notification_group_id': groupId,
      'notification_id': notificationId,
    }, clientId);
    return true;
  }

  late final _actionRunner = CoalescingAsyncRunner(_processNotificationActions);

  Future<void> _drainNotificationActions() => _actionRunner.schedule();

  Future<void> _processNotificationActions() async {
    if (!_backgroundPushMode && _state == AppLifecycleState.resumed) {
      await NotificationOpenCoordinator.shared.consumeActionFeedback();
    }
    for (final action in await _actionInbox.pending()) {
      if (action.dismissed) {
        if (!await _handleDismissedPayload(_decodePayload(action.payload))) {
          continue;
        }
      } else {
        await NotificationOpenCoordinator.shared.submit(
          action.id,
          NotificationOpenIntent.local(action.payload),
        );
      }
      await _actionInbox.remove(action.id);
    }
  }

  Map<String, dynamic>? _decodePayload(String payload) {
    try {
      final decoded = jsonDecode(payload);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  bool _isNotificationAuthorizationError(PlatformException error) {
    final text = '${error.code} ${error.message} ${error.details}';
    return text.contains('not authorized') ||
        text.contains('UNErrorDomain') ||
        text.contains('Error 2003');
  }

  Future<void> stop() async {
    if (Platform.isIOS || Platform.isMacOS) {
      AppLockController.shared.removeListener(_syncApplePreferences);
    }
    _ready = false;
    NotificationOpenCoordinator.shared.dispose();
    NotificationOpenCoordinator.shared.handler = null;
    WidgetsBinding.instance.removeObserver(this);
    await _sub?.cancel();
    await _authReadySub?.cancel();
    await _clientCreatedSub?.cancel();
    _sub = null;
    _authReadySub = null;
    _clientCreatedSub = null;
    _groups.clear();
    _announcementHistory.clear();
    _awaitingRemoteInventory.clear();
    _shownSystemIds.clear();
    _deliveredMessages.clear();
    _missingLocalDeliveries.clear();
    _loadedSystemInventory = false;
    _presentationOwnerBySystemId.clear();
    _deliveryIdBySystemId.clear();
    _activeSystemIdsAtStartup.clear();
    _hasPendingByClient.clear();
    _scopeSettings.clear();
    NotificationWorkLease.shared.clear();
    showPermissionBanner.value = false;
    _permissionRequestedThisSession = false;
    _ready = false;
  }
}

enum NotificationPresentationPolicy { detailedLocal, remoteSystem, suppressed }

@visibleForTesting
Future<bool> notificationDesktopWindowVisibleAndFocused({
  required Future<bool> Function() isVisible,
  required Future<bool> Function() isFocused,
}) async {
  try {
    return await isVisible() && await isFocused();
  } catch (_) {
    return false;
  } // Unknown visibility must not suppress an alert.
}

@visibleForTesting
bool localNotificationPresentationAllowed({
  required bool isAndroid,
  required bool isIOS,
  required bool isMacOS,
  required bool isWindows,
  required bool appResumed,
  required bool mainWindowVisibleAndKey,
  required bool remoteDeliveryOperational,
  bool processingUnpresentedPush = false,
}) {
  if (isWindows) return true;
  // Running desktop engines filter live TDLib updates regardless of window
  // visibility. In particular, a live update can arrive before APNs claims
  // processing ownership. Known OS-presented deliveries are still excluded
  // by notificationPresentationPolicy's remoteSystemOwned check.
  if (isMacOS) return true;
  // Android FCM is a data wake; the running TDLib notification adapter owns
  // presentation even when its activity is backgrounded. A known system-owned
  // delivery is still suppressed by notificationPresentationPolicy.
  if (isAndroid) return true;
  if (isIOS) {
    return appResumed ||
        processingUnpresentedPush ||
        !remoteDeliveryOperational;
  }
  return true;
}

@visibleForTesting
bool notificationBackgroundDelivery({
  required bool isMacOS,
  required bool mainWindowVisibleAndKey,
  required AppLifecycleState state,
}) => isMacOS
    ? state != AppLifecycleState.resumed || !mainWindowVisibleAndKey
    : state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.detached;

@visibleForTesting
bool notificationLocalAlertsEnabledForDelivery({
  required bool localEnabled,
  required bool remoteEnabled,
  required bool background,
  required bool unpresentedPush,
}) => localEnabled || (background && remoteEnabled && unpresentedPush);

@visibleForTesting
NotificationPresentationPolicy notificationPresentationPolicy({
  required bool notificationsAvailable,
  required bool localAlertsEnabled,
  required bool localPresentationAllowed,
  required bool visibleConversation,
  required bool remoteSystemOwned,
}) {
  if (!notificationsAvailable || visibleConversation) {
    return NotificationPresentationPolicy.suppressed;
  }
  if (remoteSystemOwned) return NotificationPresentationPolicy.remoteSystem;
  return localAlertsEnabled && localPresentationAllowed
      ? NotificationPresentationPolicy.detailedLocal
      : NotificationPresentationPolicy.suppressed;
}

@visibleForTesting
DarwinNotificationDetails appleMessageDetails({
  required bool isIOS,
  required int slot,
  required int groupId,
  required bool replacement,
  required bool playSound,
  bool actionable = false,
  bool canReply = false,
  bool canRead = true,
  String? thread,
  String? attachmentPath,
}) => DarwinNotificationDetails(
  presentAlert: !replacement,
  presentBanner: !replacement,
  presentList: true,
  presentBadge: true,
  presentSound: !replacement && playSound,
  // Foreground presentation flags alone do not control background banners.
  interruptionLevel: replacement ? InterruptionLevel.passive : null,
  threadIdentifier: thread ?? 'navo.$slot.$groupId',
  attachments: attachmentPath == null
      ? null
      : [DarwinNotificationAttachment(attachmentPath)],
  categoryIdentifier: !actionable || (!canReply && !canRead)
      ? 'navo.message'
      : canReply
      ? (canRead ? replyCategory : replyOnlyCategory)
      : readCategory,
  dismissIsolate: isIOS
      ? NotificationDismissedIsolate.background
      : NotificationDismissedIsolate.main,
);

@visibleForTesting
bool notificationShouldPlaySound({
  required int soundId,
  required bool isSilentMessage,
  required bool isReplacement,
}) => soundId != 0 && !isSilentMessage && !isReplacement;

@visibleForTesting
String notificationAndroidChannel({
  required int soundId,
  required bool isSilentMessage,
  required bool isReplacement,
}) =>
    notificationShouldPlaySound(
      soundId: soundId,
      isSilentMessage: isSilentMessage,
      isReplacement: isReplacement,
    )
    ? androidMessageChannel.id
    : androidSilentMessageChannel.id;

@visibleForTesting
int systemNotificationId(
  int accountSlot,
  int notificationGroupId,
  int notificationId,
) {
  var value =
      (notificationId & 0x7fffffff) ^
      ((notificationGroupId & 0x7fffffff) * 0x119de1f3) ^
      ((accountSlot + 1) * 0x45d9f3b);
  value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff;
  value ^= value >> 16;
  return value & 0x7fffffff;
}

String _groupKey(int clientId, int groupId) => '$clientId:$groupId';

_NotificationGroupState? _groupFromObject(Map<String, dynamic> raw) {
  final id = raw.integer('id');
  if (id == null) return null;
  final notifications = <int, Map<String, dynamic>>{};
  for (final notification in _objects(raw['notifications'])) {
    final notificationId = notification.integer('id');
    if (notificationId != null) notifications[notificationId] = notification;
  }
  return _NotificationGroupState(
    id: id,
    chatId: raw.int64('chat_id') ?? 0,
    settingsChatId: raw.int64('notification_settings_chat_id') ?? 0,
    soundId: raw.int64('notification_sound_id') ?? 0,
    totalCount: raw.integer('total_count') ?? 0,
    type: raw.obj('type') ?? const {},
    notifications: notifications,
  );
}

List<Map<String, dynamic>> _objects(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

List<int> _intList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is int)
        item
      else if (int.tryParse('$item') case final int parsed)
        parsed,
  ];
}

/// TDLib emits multiple album entries together. Keep the last incoming
/// member as the exact reply/read target, independently for each topic.
Set<int> latestAlbumNotifications(Iterable<int> ids, Map<int, TdObject> items) {
  final latest = <(int, int?, bool), int>{};
  final superseded = <int>{};
  for (final id in ids) {
    final message = items[id]?.obj('type')?.obj('message');
    final album = message?.int64('media_album_id') ?? 0;
    if (album == 0 || message?.boolean('is_outgoing') == true) continue;
    final thread = notificationMessageTopic(message);
    final key = (album, thread.$1, thread.$2);
    if (latest[key] case final int previous) superseded.add(previous);
    latest[key] = id;
  }
  return superseded;
}

bool Function(TdObject)? notificationRetirementFilter(TdObject update) =>
    NotificationRetirement.fromUpdate(update)?.matchesNotification;

/// Field-level chat overrides take precedence; missing scope data is private.
bool notificationPreviewEnabled(
  Map<String, dynamic>? chatSettings,
  Map<String, dynamic>? scopeSettings,
) {
  if (chatSettings != null &&
      chatSettings['use_default_show_preview'] == false) {
    return chatSettings['show_preview'] == true;
  }
  return scopeSettings != null && scopeSettings['show_preview'] == true;
}
