//
//  account_store.dart
//
//  UI-facing coordinator for multi-account: exposes the configured accounts
//  (with each one's identity for display), the active slot, and actions to
//  switch or add an account. Port of the Swift `AccountStore`.
//

import '../platform/widget_storage.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/independent_window_coordinator.dart';
import '../app/os_deep_link_controller.dart';
import '../app/startup_trace.dart';
import '../broadcast/broadcast_runtime.dart';
import '../channels/forum_topic_controller.dart';
import '../chat/chat_state_store.dart';
import '../chat/custom_emoji.dart';
import '../chat/emoji_store.dart';
import '../chat/gif_store.dart';
import '../chat/sender_profile_cache.dart';
import '../chat/sticker_store.dart';
import '../chats/local_pin_store.dart';
import '../chats/search_view.dart';
import '../gift/local_gift_style_store.dart';
import '../gift/stars_balance.dart';
import '../media/media_download_coordinator.dart';
import '../plus/plus_identity_service.dart';
import '../premium/accent_colors_store.dart';
import '../premium/premium_status.dart';
import '../premium/profile_accent_colors_store.dart';
import '../settings/auto_download_media_controller.dart';
import '../settings/download_coordinator.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/slot_quarantine.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/background_store.dart';
import '../theme/theme_controller.dart';
import 'account_backup_service.dart';
import 'auth_manager.dart';
import 'local_account_scope.dart';
import '../community_passport/community_badge_wear.dart';
import 'me_profile_cache.dart';
import 'startup_account_recovery.dart';
import '../call/call_session_coordinator.dart';

class AccountSummary {
  AccountSummary({
    required this.slot,
    required this.userId,
    required this.name,
    required this.phone,
    this.avatarPath,
    this.unreadChatCount = 0,
    this.unreadMessageCount = 0,
  });
  final int slot;
  final int userId;
  final String name;
  final String phone;
  final String? avatarPath; // resolved via this account's OWN TDLib client
  final int unreadChatCount;
  final int unreadMessageCount;

  int countFor(UnreadBadgeMode mode) => switch (mode) {
    UnreadBadgeMode.messages => unreadMessageCount,
    UnreadBadgeMode.chats => unreadChatCount,
  };

  AccountSummary copyWithUnread({
    int? unreadChatCount,
    int? unreadMessageCount,
  }) => AccountSummary(
    slot: slot,
    userId: userId,
    name: name,
    phone: phone,
    avatarPath: avatarPath,
    unreadChatCount: unreadChatCount ?? this.unreadChatCount,
    unreadMessageCount: unreadMessageCount ?? this.unreadMessageCount,
  );
}

class AccountStore extends ChangeNotifier {
  AccountStore(SharedPreferences prefs)
    : _prefs = prefs,
      _activeSlot = prefs.getInt('drachma.activeSlot') ?? 0 {
    // Restore an add-account that was in progress when the app was killed, so
    // its half-created slot can still be cleaned up.
    _pendingSlot = prefs.getInt(_pendingKey);
    _returnSlot = prefs.getInt(_returnKey) ?? 0;
    _pendingSessionReplacementSourceSlot = prefs.getInt(_replacementSourceKey);
    _pendingSessionReplacementTargetSlot = prefs.getInt(_replacementTargetKey);
    _pendingSessionReplacementAccountId = prefs.getString(
      _replacementAccountKey,
    );
    // Refresh the switcher when one of our own accounts changes (e.g. after a
    // name edit) — TDLib emits updateUser for us. Filtered to known self-ids so
    // it doesn't fire for every contact seen in chats.
    TdClient.shared
        .subscribe(types: const {'updateAuthorizationState', 'updateUser'})
        .listen((u) {
          if (u.type == 'updateAuthorizationState') {
            final state = u.obj('authorization_state');
            if (state?.type == 'authorizationStateReady') {
              unawaited(_removePendingSessionReplacementSource());
            }
            return;
          }
          if (u.type != 'updateUser') return;
          final uid = u.obj('user')?.int64('id');
          if (uid != null && _selfIds.contains(uid)) refresh();
        });
    // Any slot (active or background) becoming Ready: clear pending add and
    // refresh the switcher so cold-start does not hide logged-in accounts.
    TdClient.shared.onAuthorizationReady.listen(_onSlotAuthorizationReady);
    TdClient.shared.onUnreadCacheChanged.listen((_) => _syncUnreadCounts());
  }

  static const _pendingKey = 'drachma.pendingSlot';
  static const _returnKey = 'drachma.pendingReturnSlot';
  static const _replacementSourceKey = 'drachma.iCloudReplacement.sourceSlot';
  static const _replacementTargetKey = 'drachma.iCloudReplacement.targetSlot';
  static const _replacementAccountKey = 'drachma.iCloudReplacement.accountId';

  final SharedPreferences _prefs;
  int _activeSlot;
  List<AccountSummary> _summaries = [];
  final Set<int> _selfIds = {}; // our own user ids across accounts

  // An in-progress "add account": the freshly-created slot whose login has not
  // completed, and the slot we should fall back to if the user aborts. While
  // this is set, backing out of the login flow discards [_pendingSlot] and
  // returns to [_returnSlot] rather than leaving a half-created account entry.
  // Persisted so it survives an app kill mid-login.
  int? _pendingSlot;
  int _returnSlot = 0;
  int? _pendingSessionReplacementSourceSlot;
  int? _pendingSessionReplacementTargetSlot;
  String? _pendingSessionReplacementAccountId;
  bool _removingSessionReplacementSource = false;
  Timer? _readyRefreshTimer;
  Future<void>? _startupRecoveryFuture;
  int _accountIntentGeneration = 0;
  bool _startupSelectionResolved = false;
  Set<int> _historicalAuditSlots = {};
  Timer? _slotAuditTimer;
  bool _slotAuditRunning = false;

  Future<void> _persistPending() async {
    final p = _pendingSlot;
    if (p == null) {
      await _prefs.remove(_pendingKey);
      await _prefs.remove(_returnKey);
    } else {
      await _prefs.setInt(_pendingKey, p);
      await _prefs.setInt(_returnKey, _returnSlot);
    }
  }

  Future<void> _persistSessionReplacement() async {
    final source = _pendingSessionReplacementSourceSlot;
    final target = _pendingSessionReplacementTargetSlot;
    if (source == null || target == null) {
      await _prefs.remove(_replacementSourceKey);
      await _prefs.remove(_replacementTargetKey);
      await _prefs.remove(_replacementAccountKey);
      return;
    }
    await _prefs.setInt(_replacementSourceKey, source);
    await _prefs.setInt(_replacementTargetKey, target);
    final accountId = _pendingSessionReplacementAccountId;
    if (accountId == null) {
      await _prefs.remove(_replacementAccountKey);
    } else {
      await _prefs.setString(_replacementAccountKey, accountId);
    }
  }

  void _onSlotAuthorizationReady(int slot) {
    if (slot == _pendingSlot) {
      _pendingSlot = null;
      unawaited(_persistPending());
    }
    _scheduleRefreshAfterReady();
    if (_historicalAuditSlots.contains(slot)) _scheduleHistoricalSlotAudit();
  }

  void _scheduleRefreshAfterReady() {
    _readyRefreshTimer?.cancel();
    _readyRefreshTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(refresh());
    });
  }

  int get activeSlot => _activeSlot;
  bool get startupSelectionResolved => _startupSelectionResolved;
  List<AccountSummary> get summaries => _summaries;
  SharedPreferences get prefs => _prefs;

  AccountSummary? get activeSummary {
    for (final s in _summaries) {
      if (s.slot == _activeSlot) return s;
    }
    return null;
  }

  /// Unread total across inactive accounts (for the header avatar badge).
  int otherAccountsUnread(UnreadBadgeMode mode) {
    var total = 0;
    for (final s in _summaries) {
      if (s.slot == _activeSlot) continue;
      total += s.countFor(mode);
    }
    return total;
  }

  void _commitActiveSlot(int slot, {bool tdlibAlreadyActive = false}) {
    final previousSlot = _activeSlot;
    if (!tdlibAlreadyActive) TdClient.shared.setActive(slot);
    final committedSlot = TdClient.shared.activeSlot;
    _activeSlot = committedSlot;
    LocalAccountScope.shared.activate(committedSlot);
    _activeAccountChanged(previousSlot);
  }

  void _activeAccountChanged(int previousSlot) {
    // A child Mini App is owned by the TDLib client that created its launch
    // session. Close it during an account switch so its navigation callbacks
    // can never be applied to the newly active account. The host retains the
    // captured client id long enough to send closeWebApp to the old client.
    IndependentWindowCoordinator.instance.onAccountChanged(
      previousAccountSlot: previousSlot,
      accountSlot: _activeSlot,
      clientId: TdClient.shared.clientId(_activeSlot),
    );
    CustomEmojiCenter.shared.reset();
    SenderProfileCache.shared.clearAll();
    ForumTopicController.shared.reset();
    EmojiStore.shared.reset();
    StickerStore.shared.reset();
    GifStore.shared.reset();
    PremiumStatus.shared.reset();
    AccentColorsStore.shared.reset();
    ProfileAccentColorsStore.shared.reset();
    LocalGiftStyleStore.shared.onSlotChanged();
    StarsBalance.shared.reset();
    BackgroundStore.invalidateInstalledCache();
    // Drop search Recent/People snapshots so the next open cannot hydrate
    // another account's list (or write it into this slot's prefs).
    resetGlobalSearchSessionCaches();
    unawaited(PremiumStatus.shared.refresh());
    unawaited(StarsBalance.shared.refresh());
    unawaited(AccentColorsStore.shared.ensureStarted());
    unawaited(ProfileAccentColorsStore.shared.ensureStarted());
  }

  void _forgetSlotCaches(int slot) {
    OsDeepLinkController.shared.clearSlot(slot);
    BroadcastRuntime.shared.clearSlot(slot);
    unawaited(LocalAccountScope.shared.clearSlot(slot));
    CommunityBadgeWearResolver.shared.clearSlot(slot);
    unawaited(LocalPinStore.shared.clearSlot(slot));
    unawaited(DownloadCoordinator.shared.removeAccount(slot));
    unawaited(AutoDownloadMediaController.shared.clearSlot(slot));
    MediaDownloadCoordinator.shared.clearSlot(slot);
    TdFileCenter.shared.clearAllCachedPaths(slot: slot);
    TelegramEntityStore.shared.clearSlot(slot);
    ChatStateStore.shared.clearSlot(slot);
    SenderProfileCache.shared.clearSlot(slot);
  }

  Future<void> _removePendingSessionReplacementSource() async {
    final source = _pendingSessionReplacementSourceSlot;
    if (source == null || _removingSessionReplacementSource) return;
    if (source == _activeSlot) return;
    if (!TdClient.shared.configuredSlots.contains(source)) {
      _pendingSessionReplacementSourceSlot = null;
      _pendingSessionReplacementTargetSlot = null;
      _pendingSessionReplacementAccountId = null;
      await _persistSessionReplacement();
      return;
    }
    _removingSessionReplacementSource = true;
    try {
      _forgetSlotCaches(source);
      await TdClient.shared.discardTransientSlot(source);
      _pendingSessionReplacementSourceSlot = null;
      _pendingSessionReplacementTargetSlot = null;
      _pendingSessionReplacementAccountId = null;
      await _persistSessionReplacement();
      await refresh();
    } finally {
      _removingSessionReplacementSource = false;
    }
  }

  /// True while an add-account login is in progress on the active slot.
  bool get hasPendingAdd => _pendingSlot != null && _pendingSlot == _activeSlot;

  /// True while the active account slot is the replacement session being
  /// created from a restored session. QR confirmation is handled internally by
  /// the restored source slot, so the login UI should only show follow-up auth
  /// steps such as 2FA/code entry.
  bool get isActiveSessionReplacementPending =>
      _pendingSessionReplacementSourceSlot != null &&
      _pendingSessionReplacementTargetSlot == _activeSlot;

  /// Display name of the account we'd return to if the pending add is aborted.
  String? get returnAccountName {
    if (!hasPendingAdd) return null;
    for (final s in _summaries) {
      if (s.slot == _returnSlot) return s.name;
    }
    return null;
  }

  /// Reconciles persisted account selection once per cold start.
  ///
  /// A stale or interrupted login must not strand the app on the login route
  /// when another local TDLib account is already authorized. Session backups
  /// are intentionally excluded; restoring one always remains a user action.
  Future<void> recoverStartupAccount(AuthManager auth) {
    return _startupRecoveryFuture ??= _recoverStartupAccount(auth);
  }

  /// Kept for callers from older integrations; startup recovery now covers
  /// both interrupted pending adds and unmarked orphan login slots.
  Future<void> recoverPendingAddOnStartup(AuthManager auth) =>
      recoverStartupAccount(auth);

  Future<void> _recoverStartupAccount(AuthManager auth) async {
    final generation = _accountIntentGeneration;
    StartupTrace.shared.record('account_recovery_waiting', {
      'persisted_active_slot': _activeSlot,
      'pending_slot': _pendingSlot,
      'pending_return_slot': _pendingSlot == null ? null : _returnSlot,
    });
    try {
      // Wait for the exact point at which TdClient has restored preferences and
      // created every configured client. A wall-clock probe must never decide
      // that the user's saved account is logged out.
      await TdClient.shared.startupConfigurationReady;
      if (generation != _accountIntentGeneration) return;

      final active = TdClient.shared.activeSlot;
      final activeClientId = TdClient.shared.clientId(active);
      final pending = _pendingSlot;
      final slots = List<int>.from(TdClient.shared.configuredSlots);
      _historicalAuditSlots = slots.toSet();
      if (activeClientId == null || !slots.contains(active)) return;

      // TdClient validates the persisted active slot against the restored slot
      // list. Adopt that result before any account-scoped router is created.
      _commitActiveSlot(active, tdlibAlreadyActive: true);
      StartupTrace.shared.record('account_configuration_adopted', {
        'configured_slot_count': slots.length,
        'active_slot': active,
        'pending_relation': _startupSlotRelation(pending, active, slots),
        'return_relation': _startupSlotRelation(
          pending == null ? null : _returnSlot,
          active,
          slots,
        ),
      });

      // A timeout or an initializing TDLib state is deliberately inconclusive:
      // it must never demote the persisted last-active account. AuthManager will
      // advance the route when the client's eventual authorization update lands.
      final authorizations = await _startupAuthorizations(slots);
      StartupTrace.shared.record('account_authorizations', {
        'slots': [
          for (final slot in slots)
            {
              'slot': slot,
              'active': slot == active,
              'client_created': TdClient.shared.clientId(slot) != null,
              'authorization':
                  (authorizations[slot] ??
                          StartupAccountAuthorization.initializing)
                      .name,
            },
        ],
      });

      // A click/account action during the async probe owns the final selection.
      if (!startupRecoverySnapshotIsCurrent(
        expectedGeneration: generation,
        currentGeneration: _accountIntentGeneration,
        expectedActiveSlot: active,
        currentActiveSlot: TdClient.shared.activeSlot,
        expectedActiveClientId: activeClientId,
        currentActiveClientId: TdClient.shared.clientId(active),
      )) {
        StartupTrace.shared.record('account_recovery_stale');
        return;
      }

      await _recoverPendingSessionReplacement(authorizations, slots);

      final decision = resolveStartupAccount(
        configuredSlots: slots,
        activeSlot: active,
        authorizationBySlot: authorizations,
        pendingSlot: pending,
        pendingReturnSlot: pending == null ? null : _returnSlot,
      );
      StartupTrace.shared.record('account_recovery_decision', {
        'action': decision.action.name,
        'active_slot': active,
        'target_slot': decision.targetSlot,
        'orphan_slot': decision.orphanSlot,
      });

      if (pending != null &&
          (pending != active ||
              authorizations[pending] == StartupAccountAuthorization.ready)) {
        _pendingSlot = null;
        await _persistPending();
      }

      switch (decision.action) {
        case StartupAccountRecoveryAction.keepActive:
          _resolveStartupSelection();
          unawaited(refresh());
        case StartupAccountRecoveryAction.stayInLogin:
          if (_pendingSlot != null) {
            _pendingSlot = null;
            await _persistPending();
          }
          _resolveStartupSelection();
        case StartupAccountRecoveryAction.switchToReady:
          final target = decision.targetSlot;
          if (target == null) return;
          await _applyStartupAccountSwitch(target, auth);
        case StartupAccountRecoveryAction.removeOrphanLoginSlot:
          final target = decision.targetSlot;
          final orphan = decision.orphanSlot;
          if (target == null || orphan == null) return;
          if (_pendingSlot == orphan) {
            _pendingSlot = null;
            await _persistPending();
          }
          await _applyStartupAccountSwitch(target, auth);
          if (TdClient.shared.configuredSlots.contains(orphan) &&
              TdClient.shared.activeSlot != orphan) {
            _forgetSlotCaches(orphan);
            await TdClient.shared.quarantineSlot(
              orphan,
              reason: 'abandoned_startup_login',
            );
            await refresh();
          }
      }
    } catch (error) {
      StartupTrace.shared.record('account_recovery_error', {
        'error': error.runtimeType.toString(),
      });
    } finally {
      _resolveStartupSelection();
    }
  }

  Future<void> _recoverPendingSessionReplacement(
    Map<int, StartupAccountAuthorization> authorizations,
    List<int> slots,
  ) async {
    final source = _pendingSessionReplacementSourceSlot;
    final target = _pendingSessionReplacementTargetSlot;
    if (source == null && target == null) return;

    if (source == null ||
        target == null ||
        !slots.contains(source) ||
        !slots.contains(target)) {
      if (source != null &&
          slots.contains(source) &&
          source != TdClient.shared.activeSlot) {
        _forgetSlotCaches(source);
        await TdClient.shared.discardTransientSlot(source);
      }
      _pendingSessionReplacementSourceSlot = null;
      _pendingSessionReplacementTargetSlot = null;
      _pendingSessionReplacementAccountId = null;
      await _persistSessionReplacement();
      return;
    }

    if (target == TdClient.shared.activeSlot &&
        authorizations[target] == StartupAccountAuthorization.ready) {
      await _removePendingSessionReplacementSource();
    }
  }

  void _resolveStartupSelection() {
    if (_startupSelectionResolved) return;
    _startupSelectionResolved = true;
    StartupTrace.shared.record('account_recovery_complete', {
      'active_slot': _activeSlot,
    });
    notifyListeners();
    _scheduleHistoricalSlotAudit();
  }

  Set<int> get _protectedAuditSlots => {
    TdClient.shared.activeSlot,
    ?_pendingSlot,
    if (_pendingSlot != null) _returnSlot,
    ?_pendingSessionReplacementSourceSlot,
    ?_pendingSessionReplacementTargetSlot,
  };

  void _scheduleHistoricalSlotAudit() {
    _slotAuditTimer?.cancel();
    _slotAuditTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_auditHistoricalSlots());
    });
  }

  Future<void> _auditHistoricalSlots() async {
    if (_slotAuditRunning || !_startupSelectionResolved) return;
    _slotAuditRunning = true;
    final td = TdClient.shared;
    final generation = _accountIntentGeneration;
    final identities = <int, String>{};
    final userIds = <int, int>{};
    final currentSessions = <int, Map<String, dynamic>>{};
    final stateBySlot = <int, String>{};
    final emptySlots = <int>{};
    var isolated = 0;
    try {
      final candidates = _historicalAuditSlots
          .where(
            (s) => td.configuredSlots.contains(s) && !td.isTransientSlot(s),
          )
          .toList();
      for (final slot in candidates) {
        if (generation != _accountIntentGeneration || td.isShuttingDown) return;
        final cid = td.clientId(slot);
        if (cid == null) continue;
        try {
          final state = await td.queryTo(
            {'@type': 'getAuthorizationState'},
            cid,
            timeout: const Duration(seconds: 3),
          );
          if (state.type != null) stateBySlot[slot] = state.type!;
          // A cached profile is only display data, not an authorization. A
          // confirmed phone-number state has no usable logged-in session.
          // Active/pending logins are still protected and files are preserved.
          if (state.type == 'authorizationStateWaitPhoneNumber') {
            emptySlots.add(slot);
          }
          if (state.type != 'authorizationStateReady') continue;
          final me = await td.queryTo(
            {'@type': 'getMe'},
            cid,
            timeout: const Duration(seconds: 3),
          );
          final user = me.int64('id');
          if (user == null) continue;
          userIds[slot] = user;
          final sessions = await td.queryTo(
            {'@type': 'getActiveSessions'},
            cid,
            timeout: const Duration(seconds: 5),
          );
          final current = (sessions.objects('sessions') ?? [])
              .where((s) => s['is_current'] == true)
              .firstOrNull;
          final sessionId = current?.int64('id');
          if (current == null || sessionId == null) continue;
          identities[slot] = '$user:$sessionId';
          currentSessions[slot] = current;
        } catch (_) {
          // Incomplete identity, authorization or network evidence => retain.
        }
      }
      final verifiedCloudSessions = <String>{};
      try {
        final records = await AccountBackupService.shared
            .inspectICloudRecoveryRecords();
        for (final record in records) {
          if (record.isCanonical &&
              record.canReuseVerifiedCredential &&
              record.serverSessionId != null) {
            verifiedCloudSessions.add(
              '${record.accountId}:${record.serverSessionId}',
            );
          }
        }
      } catch (_) {
        // Unavailable metadata cannot authorize recovery-slot quarantine.
      }
      final reasons = planHistoricalSlotQuarantine(
        sessions: {
          for (final entry in currentSessions.entries)
            entry.key: (
              userId: userIds[entry.key]!,
              sessionId: entry.value.int64('id')!,
              isRecovery: entry.value.str('device_model') == 'Navo Recovery',
            ),
        },
        emptyLoginSlots: emptySlots,
        verifiedCloudSessions: verifiedCloudSessions,
        activeSlot: td.activeSlot,
        protectedSlots: _protectedAuditSlots,
      );
      for (final entry in reasons.entries) {
        if (generation != _accountIntentGeneration || td.isShuttingDown) return;
        if (_protectedAuditSlots.contains(entry.key) ||
            !td.configuredSlots.contains(entry.key)) {
          continue;
        }
        // Recheck empty login state after the network scan; it may have advanced.
        final cid = td.clientId(entry.key);
        if (cid == null) continue;
        if (entry.value == 'abandoned_empty_login') {
          final state = await td.queryTo({
            '@type': 'getAuthorizationState',
          }, cid);
          if (state.type != 'authorizationStateWaitPhoneNumber') continue;
        }
        if (generation != _accountIntentGeneration ||
            _protectedAuditSlots.contains(entry.key)) {
          return;
        }
        Future<void> isolate() async {
          if (generation != _accountIntentGeneration ||
              _protectedAuditSlots.contains(entry.key) ||
              td.clientId(entry.key) != cid) {
            return;
          }
          await td.quarantineSlot(entry.key, reason: entry.value);
        }

        final user = userIds[entry.key];
        if (user != null) {
          await AccountBackupService.shared.runSerializedICloudAccountOperation(
            '$user',
            isolate,
          );
        } else {
          await isolate();
        }
        if (td.configuredSlots.contains(entry.key)) continue;
        _historicalAuditSlots.remove(entry.key);
        isolated++;
      }
      StartupTrace.shared.record('slot_online_audit', {
        'inspected_slots': candidates.length,
        'identified_accounts': userIds.values.toSet().length,
        'identified_server_sessions': identities.values.toSet().length,
        'quarantined_slots': isolated,
        'retained_slots': td.configuredSlots.length,
        'retained_authorization_states': <String, int>{
          for (final state in stateBySlot.values.toSet())
            state: stateBySlot.entries
                .where(
                  (entry) =>
                      entry.value == state &&
                      td.configuredSlots.contains(entry.key),
                )
                .length,
        },
        'ready_recovery_instances': currentSessions.values
            .where((session) => session.str('device_model') == 'Navo Recovery')
            .length,
      });
      if (isolated > 0) await refresh();
    } catch (error) {
      StartupTrace.shared.record('slot_audit_deferred', {
        'error': error.runtimeType.toString(),
      });
    } finally {
      _slotAuditRunning = false;
    }
  }

  String _startupSlotRelation(int? slot, int active, List<int> slots) {
    if (slot == null) return 'none';
    if (slot == active) return 'active';
    return slots.contains(slot) ? 'configured' : 'stale';
  }

  Future<Map<int, StartupAccountAuthorization>> _startupAuthorizations(
    List<int> slots,
  ) async {
    final entries = await Future.wait(
      slots.map((slot) async {
        final cid = TdClient.shared.clientId(slot);
        if (cid == null) {
          return MapEntry(slot, StartupAccountAuthorization.initializing);
        }
        try {
          final state = await TdClient.shared
              .queryTo({'@type': 'getAuthorizationState'}, cid)
              .timeout(const Duration(seconds: 2));
          return MapEntry(slot, startupAuthorizationFromTdlibType(state.type));
        } catch (_) {
          return MapEntry(slot, StartupAccountAuthorization.initializing);
        }
      }),
    );
    return Map<int, StartupAccountAuthorization>.fromEntries(entries);
  }

  Future<void> _applyStartupAccountSwitch(int target, AuthManager auth) async {
    if (!TdClient.shared.configuredSlots.contains(target)) return;
    _commitActiveSlot(target);
    notifyListeners();
    auth.reloadAuthState();
    _resolveStartupSelection();
    unawaited(refresh());
  }

  /// Re-reads each account's identity (getMe per client) for the switcher.
  Future<void> refresh() async {
    final tdlibActiveSlot = TdClient.shared.activeSlot;
    if (_activeSlot != tdlibActiveSlot) {
      _commitActiveSlot(tdlibActiveSlot, tdlibAlreadyActive: true);
    }
    final result = <AccountSummary>[];
    for (final slot in List<int>.from(TdClient.shared.configuredSlots)) {
      if (TdClient.shared.isTransientSlot(slot)) continue;
      final cid = TdClient.shared.clientId(slot);
      if (cid == null) continue;
      Map<String, dynamic>? me;
      try {
        me = await TdClient.shared.queryTo({'@type': 'getMe'}, cid);
      } catch (_) {}
      final selfId = me?.int64('id');
      if (selfId != null) {
        _selfIds.add(selfId);
        // The pending add has finished logging in — it's a real account now.
        if (slot == _pendingSlot) {
          _pendingSlot = null;
          unawaited(_persistPending());
        }
      }
      final parsedName = me != null ? TDParse.userName(me) : '';
      if (me == null || selfId == null || parsedName.isEmpty) continue;
      final name = parsedName;
      final phone = TDParse.formatPhone(me.str('phone_number'));

      String? avatarPath;
      final fileId = me.obj('profile_photo')?.obj('small')?.integer('id');
      if (fileId != null) {
        try {
          final res = await TdClient.shared.queryTo({
            '@type': 'downloadFile',
            'file_id': fileId,
            'priority': 1,
            'offset': 0,
            'limit': 0,
            'synchronous': true,
          }, cid);
          final path = res.obj('local')?.str('path');
          if (path != null && path.isNotEmpty) avatarPath = path;
        } catch (_) {}
      }
      final unread = TdClient.shared.unreadCountsForSlot(slot);
      result.add(
        AccountSummary(
          slot: slot,
          userId: selfId,
          name: name,
          phone: phone,
          avatarPath: avatarPath,
          unreadChatCount: unread.chatCount,
          unreadMessageCount: unread.messageCount,
        ),
      );
      final usernames = TDParse.allActiveUsernames(me);
      unawaited(
        MeProfileCache.save(
          _prefs,
          slot,
          MeProfileSeed(
            userId: selfId,
            name: name,
            usernames: usernames,
            avatarPath: avatarPath,
          ),
        ),
      );
    }
    _summaries = result;
    notifyListeners();
  }

  void _syncUnreadCounts() {
    if (_summaries.isEmpty) return;
    var changed = false;
    final next = <AccountSummary>[];
    for (final s in _summaries) {
      final unread = TdClient.shared.unreadCountsForSlot(s.slot);
      if (s.unreadChatCount != unread.chatCount ||
          s.unreadMessageCount != unread.messageCount) {
        changed = true;
        next.add(
          s.copyWithUnread(
            unreadChatCount: unread.chatCount,
            unreadMessageCount: unread.messageCount,
          ),
        );
      } else {
        next.add(s);
      }
    }
    if (!changed) return;
    _summaries = next;
    notifyListeners();
  }

  /// Switches to an existing account and re-gates auth on it.
  Future<void> switchTo(int slot, AuthManager auth) async {
    if (slot == _activeSlot) return;
    if (!await CallSessionCoordinator.shared.requestStop()) return;
    _accountIntentGeneration += 1;
    _commitActiveSlot(slot);
    notifyListeners();
    auth.reloadAuthState();
    refresh();
  }

  /// Creates a fresh account and switches to it (lands on the login flow).
  /// Remembers the current account so an aborted login can return to it.
  void addAccount(AuthManager auth) {
    _accountIntentGeneration += 1;
    _returnSlot = _activeSlot;
    final slot = TdClient.shared.addSlot();
    _pendingSlot = slot;
    unawaited(_persistPending());
    _commitActiveSlot(slot);
    notifyListeners();
    auth.reloadAuthState();
    refresh();
  }

  Future<TdFreshSessionResult> createFreshSessionFromRestoredSlot(
    int sourceSlot,
    AuthManager auth,
  ) async {
    _accountIntentGeneration += 1;
    final sourceClientId = TdClient.shared.clientId(sourceSlot);
    final sourceMe = sourceClientId == null
        ? null
        : await TdClient.shared.queryTo({'@type': 'getMe'}, sourceClientId);
    final result = await TdClient.shared.createFreshSessionFromSlot(sourceSlot);
    _commitActiveSlot(result.slot, tdlibAlreadyActive: true);
    _pendingSessionReplacementTargetSlot = result.slot;
    _pendingSessionReplacementSourceSlot = sourceSlot;
    _pendingSessionReplacementAccountId = sourceMe?.int64('id')?.toString();
    await _persistSessionReplacement();
    if (!result.needsInteractiveLogin) {
      await _removePendingSessionReplacementSource();
    }
    notifyListeners();
    auth.reloadAuthState();
    await refresh();
    return result;
  }

  /// Prepares the active slot so the user can enter a phone number again.
  ///
  /// Returns `true` when TDLib is still at code/password/registration and the
  /// login UI should overlay the phone step (`_forcePhone`). Returns `false`
  /// when the client is already at (or was reset to) [AuthWaitPhoneNumber].
  ///
  /// When [forceClientReset] is true (e.g. before requesting QR login), always
  /// replaces the active client so TDLib is at `WaitPhoneNumber`.
  bool resetActiveLoginToPhone(
    AuthManager auth, {
    bool forceClientReset = false,
  }) {
    _accountIntentGeneration += 1;
    auth.preparePhoneReentry();
    if (!forceClientReset) {
      if (auth.step is AuthWaitPhoneNumber) return false;
      if (auth.canSoftReenterPhone) return true;
    } else if (auth.step is AuthWaitPhoneNumber) {
      return false;
    }

    final wasPending = _pendingSlot == _activeSlot;
    final oldSlot = _activeSlot;
    final newSlot = TdClient.shared.replaceActiveWithFreshLoginSlot();
    _commitActiveSlot(newSlot, tdlibAlreadyActive: true);
    if (wasPending) {
      _pendingSlot = newSlot;
      unawaited(_persistPending());
    }
    notifyListeners();
    auth.reloadAuthState();
    _forgetSlotCaches(oldSlot);
    unawaited(TdClient.shared.deleteSlotData(oldSlot));
    unawaited(refresh());
    return false;
  }

  /// Restarts an unexpectedly closed active client without replacing its slot
  /// or deleting its TDLib database. Returns false during normal app shutdown.
  bool recoverUnexpectedlyClosedAccount(AuthManager auth) {
    if (auth.step is! AuthClosed || TdClient.shared.isShuttingDown) {
      return false;
    }
    _accountIntentGeneration += 1;
    if (!TdClient.shared.restartActiveClientPreservingData()) return false;
    StartupTrace.shared.record('account_closed_client_recovery', {
      'active_slot': _activeSlot,
    });
    auth.reloadAuthState();
    return true;
  }

  /// Aborts an in-progress "add account": switches back to the account we came
  /// from and discards the transient slot. No-op if there's no pending add.
  void cancelAddAccount(AuthManager auth) {
    _accountIntentGeneration += 1;
    final pending = _pendingSlot;
    if (pending == null) return;
    _pendingSlot = null;
    unawaited(_persistPending());
    final slots = TdClient.shared.configuredSlots;
    final target = slots.contains(_returnSlot) && _returnSlot != pending
        ? _returnSlot
        : slots.firstWhere((s) => s != pending, orElse: () => pending);
    if (target == pending) {
      final replacement = TdClient.shared.replaceActiveWithFreshLoginSlot();
      _commitActiveSlot(replacement, tdlibAlreadyActive: true);
    } else {
      _commitActiveSlot(target); // must point away before removing
      _forgetSlotCaches(pending);
      TdClient.shared.removeSlot(pending);
    }
    notifyListeners();
    auth.reloadAuthState();
    refresh();
  }

  /// Removes an account slot from the switcher. If this is the last slot,
  /// replace it with a clean login slot so the app lands on initial login.
  Future<void> removeAccount(
    int slot,
    AuthManager auth, {
    bool allowWithoutBackup = false,
    String iCloudAuthenticationReason = 'Verify the iCloud recovery session',
  }) async {
    _accountIntentGeneration += 1;
    final slots = TdClient.shared.configuredSlots
        .where((value) => !TdClient.shared.isTransientSlot(value))
        .toList();
    if (!slots.contains(slot)) return;
    final userId = await _userIdForSlot(slot);
    if (!allowWithoutBackup) {
      final prepared = await AccountBackupService.shared.prepareSlotForRemoval(
        slot,
        iCloudAuthenticationReason: iCloudAuthenticationReason,
      );
      if (!prepared.isVerified) {
        throw AccountRemovalBackupException(prepared);
      }
    }
    if (slots.length <= 1) {
      if (slot == _pendingSlot) {
        _pendingSlot = null;
        await _persistPending();
      }
      final replacement = TdClient.shared.addSlot();
      _commitActiveSlot(replacement);
      _forgetSlotCaches(slot);
      await TdClient.shared.discardTransientSlot(slot);
      if (userId != null) {
        await PlusIdentityService.shared.removeTelegramId('$userId');
        await WidgetStorageControl.clearOwner(userId);
      }
      notifyListeners();
      auth.reloadAuthState();
      await refresh();
      return;
    }
    if (slot == _activeSlot) {
      final target = slots.firstWhere((s) => s != slot);
      _commitActiveSlot(target);
      auth.reloadAuthState();
    }
    if (slot == _pendingSlot) {
      _pendingSlot = null;
      await _persistPending();
    }
    _forgetSlotCaches(slot);
    await TdClient.shared.discardTransientSlot(slot);
    if (userId != null) {
      await PlusIdentityService.shared.removeTelegramId('$userId');
      await WidgetStorageControl.clearOwner(userId);
    }
    notifyListeners();
    await refresh();
  }

  /// Logs out the active account. When another logged-in account exists, switch
  /// to it first and remove the logged-out slot so the UI does not land on a
  /// stale account row.
  Future<void> logOutActive(
    AuthManager auth, {
    String iCloudAuthenticationReason = 'Remove the iCloud recovery session',
  }) => logOutAccount(
    _activeSlot,
    auth,
    iCloudAuthenticationReason: iCloudAuthenticationReason,
  );

  /// A global PIN reset must leave no previously authenticated local account.
  Future<void> logOutAllForAppLockReset(
    AuthManager auth, {
    required String iCloudAuthenticationReason,
  }) async {
    final slots = List<int>.of(TdClient.shared.configuredSlots);
    // Remove background accounts first; retain the lock throughout all work.
    slots.sort(
      (a, b) => a == _activeSlot
          ? 1
          : b == _activeSlot
          ? -1
          : 0,
    );
    for (final slot in slots) {
      await logOutAccount(
        slot,
        auth,
        iCloudAuthenticationReason: iCloudAuthenticationReason,
      );
    }
    if (TdClient.shared.configuredSlots.any(slots.contains)) {
      throw StateError('Account reset is incomplete');
    }
    for (final remaining in TdClient.shared.configuredSlots) {
      final client = TdClient.shared.clientId(remaining);
      if (client == null) throw StateError('Account reset is incomplete');
      final state = await TdClient.shared.queryTo({
        '@type': 'getAuthorizationState',
      }, client);
      if (state.type != 'authorizationStateWaitPhoneNumber') {
        throw StateError('Account reset is incomplete');
      }
    }
  }

  /// Leaves this device while retaining the authorization saved in backups.
  /// Server revocation is reserved for the explicit destructive account action.
  Future<void> logOutActivePreservingBackups(AuthManager auth) async {
    final slot = _activeSlot;
    final userId = await _userIdForSlot(slot);
    if (userId == null) throw StateError('Account identity is unavailable');
    await AccountBackupService.shared.runSerializedICloudAccountOperation(
      '$userId',
      () async {
        if (slot != _activeSlot) throw StateError('Active account changed');
        if (await AccountBackupService.shared.isEnabled) {
          await AccountBackupService.shared.backupSlot(slot);
        }
        await removeAccount(slot, auth, allowWithoutBackup: true);
      },
    );
  }

  /// Revokes the Telegram session for [slot], then removes local data and the
  /// matching Keychain account backup.
  Future<void> logOutAccount(
    int slot,
    AuthManager auth, {
    String iCloudAuthenticationReason = 'Remove the iCloud recovery session',
  }) async {
    await _removeAccountSession(
      slot,
      auth,
      revokeSession: true,
      revokeICloudRecovery: true,
      iCloudAuthenticationReason: iCloudAuthenticationReason,
    );
  }

  /// Cleans up a slot after Telegram has already deleted its account.
  Future<void> removeDeletedAccount(int slot, AuthManager auth) async {
    await _removeAccountSession(
      slot,
      auth,
      revokeSession: false,
      revokeICloudRecovery: false,
      iCloudAuthenticationReason: 'Remove the invalid iCloud recovery session',
    );
  }

  Future<void> _removeAccountSession(
    int slot,
    AuthManager auth, {
    required bool revokeSession,
    required bool revokeICloudRecovery,
    required String iCloudAuthenticationReason,
  }) async {
    _accountIntentGeneration += 1;
    final userId = await _userIdForSlot(slot);
    if (userId != null) {
      await AccountBackupService.shared.runSerializedICloudAccountOperation(
        '$userId',
        () => _removeAccountSessionLocked(
          slot,
          auth,
          userId: userId,
          revokeSession: revokeSession,
          revokeICloudRecovery: revokeICloudRecovery,
          iCloudAuthenticationReason: iCloudAuthenticationReason,
        ),
      );
      return;
    }
    await _removeAccountSessionLocked(
      slot,
      auth,
      userId: null,
      revokeSession: revokeSession,
      revokeICloudRecovery: revokeICloudRecovery,
      iCloudAuthenticationReason: iCloudAuthenticationReason,
    );
  }

  Future<void> _removeAccountSessionLocked(
    int slot,
    AuthManager auth, {
    required int? userId,
    required bool revokeSession,
    required bool revokeICloudRecovery,
    required String iCloudAuthenticationReason,
  }) async {
    final slots = TdClient.shared.configuredSlots;
    if (!slots.contains(slot)) return;
    final oldClientId = TdClient.shared.clientId(slot);
    final isActiveSlot = slot == _activeSlot;
    final target = isActiveSlot ? await _nextReadySlot(after: slot) : null;

    if (revokeSession && !revokeICloudRecovery && userId != null) {
      try {
        await AccountBackupService.shared
            .verifyICloudRecoveryServerSessionForSlot(slot, '$userId');
      } catch (error) {
        // Cloud verification must never turn a normal Telegram logout into an
        // account-removal failure. Network errors remain retryable at restore.
        debugPrint('iCloud recovery pre-logout check skipped: $error');
      }
    }

    if (revokeSession &&
        revokeICloudRecovery &&
        userId != null &&
        await AccountBackupService.shared.hasICloudBackupForAccountId(
          '$userId',
        )) {
      await AccountBackupService.shared.revokeICloudRecoveryForAccountId(
        '$userId',
        authenticationReason: iCloudAuthenticationReason,
        sourceSlot: slot,
      );
    }

    if (revokeSession && oldClientId != null) {
      await TdClient.shared.logOutSlotAndWait(slot);
    }

    if (isActiveSlot && target != null) {
      _commitActiveSlot(target);
      if (slot == _pendingSlot) {
        _pendingSlot = null;
        await _persistPending();
      }
      notifyListeners();
      auth.reloadAuthState();
    }

    if (slot == _pendingSlot) {
      _pendingSlot = null;
      await _persistPending();
    }

    if (isActiveSlot && target == null) {
      final replacement = TdClient.shared.replaceActiveWithFreshLoginSlot();
      _commitActiveSlot(replacement, tdlibAlreadyActive: true);
      notifyListeners();
      auth.reloadAuthState();
    } else if (TdClient.shared.configuredSlots.contains(slot)) {
      TdClient.shared.removeSlot(slot);
    }
    _forgetSlotCaches(slot);
    await TdClient.shared.deleteSlotData(slot);
    if (userId != null) {
      await PlusIdentityService.shared.removeTelegramId('$userId');
      await WidgetStorageControl.clearOwner(userId);
      await AccountBackupService.shared.deleteLocalAccountId('$userId');
    }
    await refresh();
  }

  Future<int?> _userIdForSlot(int slot) async {
    for (final summary in _summaries) {
      if (summary.slot == slot) return summary.userId;
    }
    final cid = TdClient.shared.clientId(slot);
    if (cid == null) return null;
    try {
      final me = await TdClient.shared
          .queryTo({'@type': 'getMe'}, cid)
          .timeout(const Duration(seconds: 2));
      return me.int64('id');
    } catch (_) {
      return null;
    }
  }

  Future<int?> _nextReadySlot({required int after}) async {
    final slots = TdClient.shared.configuredSlots;
    if (slots.length <= 1) return null;
    final index = slots.indexOf(after);
    final candidates = <int>[
      if (index >= 0) ...slots.skip(index + 1),
      if (index >= 0) ...slots.take(index),
      if (index < 0) ...slots,
    ].where((slot) => slot != after);
    for (final slot in candidates) {
      if (TdClient.shared.isTransientSlot(slot)) continue;
      if (await _slotIsReady(slot)) return slot;
    }
    return null;
  }

  Future<bool> _slotIsReady(int slot) async {
    final cid = TdClient.shared.clientId(slot);
    if (cid == null) return false;
    try {
      final state = await TdClient.shared
          .queryTo({'@type': 'getAuthorizationState'}, cid)
          .timeout(const Duration(seconds: 2));
      if (state.type == 'authorizationStateReady') return true;
    } catch (_) {}
    try {
      await TdClient.shared
          .queryTo({'@type': 'getMe'}, cid)
          .timeout(const Duration(seconds: 2));
      return true;
    } catch (_) {}
    return false;
  }
}
