import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/prefs_migration.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

enum AccountBackupKind { localSession, iCloudRecovery }

enum ICloudRecoveryCredentialState { verified, invalid, pending, legacy }

class AccountSessionBackup {
  const AccountSessionBackup({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.sizeBytes,
    required this.sessionString,
    this.phone,
    this.userId,
    this.kind = AccountBackupKind.localSession,
    this.serverSessionId,
    this.serverLoginDate,
    this.verifiedAt,
    this.transactionId,
    this.recoveryState = ICloudRecoveryCredentialState.legacy,
  });

  final String id;
  final String name;
  final String? phone;
  final int? userId;
  final DateTime createdAt;
  final int sizeBytes;
  final String sessionString;
  final AccountBackupKind kind;
  final int? serverSessionId;
  final int? serverLoginDate;
  final DateTime? verifiedAt;
  final String? transactionId;
  final ICloudRecoveryCredentialState recoveryState;

  String get displayName => name.trim().isEmpty ? id : name;
}

class AccountBackupPreparationResult {
  const AccountBackupPreparationResult({
    required this.localEnabled,
    required this.localVerified,
    required this.iCloudEnabled,
    required this.iCloudVerified,
    this.localError,
    this.iCloudError,
  });

  final bool localEnabled;
  final bool localVerified;
  final bool iCloudEnabled;
  final bool iCloudVerified;
  final String? localError;
  final String? iCloudError;

  bool get hasEnabledTarget => localEnabled || iCloudEnabled;
  bool get isVerified =>
      hasEnabledTarget &&
      (!localEnabled || localVerified) &&
      (!iCloudEnabled || iCloudVerified);

  String get failureMessage => [
    if (!hasEnabledTarget) 'No account backup destination is enabled',
    if (localEnabled && !localVerified)
      'Local backup failed: ${localError ?? 'verification failed'}',
    if (iCloudEnabled && !iCloudVerified)
      'iCloud backup failed: ${iCloudError ?? 'verification failed'}',
  ].join('\n');
}

class AccountRemovalBackupException implements Exception {
  const AccountRemovalBackupException(this.result);
  final AccountBackupPreparationResult result;
  @override
  String toString() => result.failureMessage;
}

class ICloudRecoveryMetadata {
  const ICloudRecoveryMetadata({
    required this.storageId,
    required this.accountId,
    required this.state,
    required this.createdAt,
    this.serverSessionId,
    this.serverLoginDate,
    this.transactionId,
    this.credentialState = ICloudRecoveryCredentialState.legacy,
    this.credentialVerifiedAt,
    this.formatVersion = 3,
  });

  final String storageId;
  final String accountId;
  final String state;
  final DateTime createdAt;
  final int? serverSessionId;
  final int? serverLoginDate;
  final String? transactionId;
  final ICloudRecoveryCredentialState credentialState;
  final DateTime? credentialVerifiedAt;
  final int formatVersion;

  bool get isCanonical => state == 'canonical' && storageId == accountId;

  bool get canReuseVerifiedCredential =>
      formatVersion >= 4 &&
      credentialState == ICloudRecoveryCredentialState.verified &&
      credentialVerifiedAt != null;

  static ICloudRecoveryMetadata? fromMap(Map<Object?, Object?> map) {
    final storageId = map['storageId']?.toString();
    final accountId = map['accountId']?.toString();
    if (storageId == null || accountId == null) return null;
    int? asInt(Object? value) => value is int
        ? value
        : value is num
        ? value.toInt()
        : int.tryParse('$value');
    return ICloudRecoveryMetadata(
      storageId: storageId,
      accountId: accountId,
      state: map['state']?.toString() ?? 'legacy',
      createdAt:
          DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      serverSessionId: asInt(map['serverSessionId']),
      serverLoginDate: asInt(map['serverLoginDate']),
      transactionId: map['transactionId']?.toString(),
      credentialState: ICloudRecoveryCredentialState.values.firstWhere(
        (value) => value.name == map['credentialState']?.toString(),
        orElse: () => ICloudRecoveryCredentialState.legacy,
      ),
      credentialVerifiedAt: DateTime.tryParse(
        map['credentialVerifiedAt']?.toString() ?? '',
      ),
      formatVersion: asInt(map['formatVersion']) ?? 3,
    );
  }
}

class AccountBackupService {
  AccountBackupService._();
  static final AccountBackupService shared = AccountBackupService._();

  static const _channel = MethodChannel('navo/account_backup');
  static const _iCloudChannel = MethodChannel('navo/icloud_backup');
  static const _format = 'navo.tdlib.session_string.v4';
  static const _v3Format = 'navo.tdlib.session_string.v3';
  static const _v2Format = 'navo.tdlib.session_string.v2';
  static const _v1Format = 'navo.tdlib.session_string.v1';
  static const _legacyFormat = 'mithka.tdlib.session_string.v1';
  static const _enabledKey = 'navo.accountBackup.enabled';
  static const _iCloudLastSyncKey = 'navo.accountBackup.iCloudLastSync';
  static const _secureKeyPrefix = 'navo.account_backup.';
  final Set<int> _inFlightAutoBackups = {};
  final Map<String, Future<AccountSessionBackup>> _inFlightICloudBackups = {};
  final Map<String, Future<void>> _iCloudAccountOperations = {};
  final math.Random _secureRandom = math.Random.secure();
  String? _lastError;
  int _undecryptableCount = 0;
  Future<void>? _androidMigrateFuture;

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static bool get isPlatformSupported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  static bool get isICloudPlatformSupported =>
      Platform.isIOS || Platform.isMacOS;

  Future<bool> get isICloudSupported async {
    if (!isICloudPlatformSupported) return false;
    return await _iCloudChannel.invokeMethod<bool>('isSupported') ?? false;
  }

  /// Kept for lifecycle compatibility. iCloud enrollment is now per account;
  /// an account is enrolled when a canonical cloud record exists.
  Future<bool> get isICloudEnabled async => false;

  Future<DateTime?> get iCloudLastSyncAt async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_iCloudLastSyncKey);
    return value == null ? null : DateTime.tryParse(value);
  }

  Future<void> _markICloudSynced() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _iCloudLastSyncKey,
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  @Deprecated('iCloud backup is selected per login')
  Future<void> setICloudEnabled(
    bool value, {
    String? authenticationReason,
  }) async {
    throw UnsupportedError('iCloud backup is selected during login');
  }

  @Deprecated('iCloud backup is selected per login')
  Future<void> syncAllReadyAccountsToICloud() async {
    // Deliberately no-op. Existing accounts are preserved and reconciled, but
    // new cloud credentials are only created from an explicit login choice.
  }

  /// Creates or reuses the account's dedicated recovery authorization. The
  /// temporary local slot is removed without logging it out, so the cloud copy
  /// remains valid and can mint a new device session later.
  Future<AccountSessionBackup> backupActiveAccountToICloud({String? password}) {
    return ensureICloudRecoveryBackupForSlot(
      TdClient.shared.activeSlot,
      password: password,
    );
  }

  Future<AccountSessionBackup> ensureICloudRecoveryBackupForSlot(
    int slot, {
    String? password,
  }) async {
    if (!await isICloudSupported) {
      throw UnsupportedError('iCloud Keychain backup is unavailable');
    }
    final source = await _exportSlotSession(slot);
    final existingOperation = _inFlightICloudBackups[source.backup.id];
    if (existingOperation != null) return await existingOperation;
    final operation = runSerializedICloudAccountOperation(
      source.backup.id,
      () =>
          _createOrReuseICloudRecoveryBackup(slot, source, password: password),
    );
    _inFlightICloudBackups[source.backup.id] = operation;
    try {
      return await operation;
    } finally {
      if (identical(_inFlightICloudBackups[source.backup.id], operation)) {
        final removedOperation = _inFlightICloudBackups.remove(
          source.backup.id,
        );
        assert(identical(removedOperation, operation));
      }
    }
  }

  /// Serializes cloud credential maintenance and account logout for one
  /// Telegram account. This prevents a successful cloud commit from racing
  /// with removal of the source TDLib slot.
  Future<T> runSerializedICloudAccountOperation<T>(
    String accountId,
    Future<T> Function() operation,
  ) async {
    final previous = _iCloudAccountOperations[accountId];
    final completion = Completer<void>();
    final marker = completion.future;
    _iCloudAccountOperations[accountId] = marker;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // A failed predecessor must not permanently block later maintenance.
      }
    }
    try {
      return await operation();
    } finally {
      completion.complete();
      if (identical(_iCloudAccountOperations[accountId], marker)) {
        final removedOperation = _iCloudAccountOperations.remove(accountId);
        assert(identical(removedOperation, marker));
      }
    }
  }

  Future<AccountSessionBackup> _createOrReuseICloudRecoveryBackup(
    int slot,
    _ExportedAccountSession source, {
    String? password,
  }) async {
    await _migrateLegacyICloudRecovery(source.backup.id);
    final reused = await reconcileICloudRecoverySessions(
      slot,
      accountId: source.backup.id,
    );
    if (reused != null) {
      await _markICloudSynced();
      return reused;
    }

    int? recoverySlot;
    try {
      final fresh = await TdClient.shared.createFreshSessionFromSlot(
        slot,
        activate: false,
        deviceModel: 'Navo Recovery',
      );
      recoverySlot = fresh.slot;
      if (fresh.needsInteractiveLogin) {
        final cid = TdClient.shared.clientId(recoverySlot);
        final state = cid == null
            ? null
            : await TdClient.shared
                  .queryTo({'@type': 'getAuthorizationState'}, cid)
                  .timeout(const Duration(seconds: 3));
        if (state?.type != 'authorizationStateWaitPassword') {
          throw StateError(
            'Telegram requires an unsupported interactive login step',
          );
        }
        if (password != null && password.isNotEmpty) {
          await TdClient.shared.completeSessionPassword(
            recoverySlot,
            password: password,
            expectedUserId: source.backup.userId!,
          );
        } else {
          throw StateError(
            'Telegram two-step verification password is required',
          );
        }
      }
      return await _saveICloudRecoverySlot(
        recoverySlot,
        sourceSlot: slot,
        source: source,
      );
    } finally {
      if (recoverySlot != null &&
          recoverySlot != TdClient.shared.activeSlot &&
          TdClient.shared.configuredSlots.contains(recoverySlot)) {
        await TdClient.shared.discardTransientSlot(recoverySlot);
      }
    }
  }

  Future<void> _migrateLegacyICloudRecovery(String accountId) async {
    final legacy = (await _iCloudRecoveryMetadata())
        .where(
          (record) =>
              record.accountId == accountId &&
              record.state == 'legacy' &&
              record.serverSessionId == null,
        )
        .firstOrNull;
    if (legacy == null) return;
    int? slot;
    try {
      final raw = await _iCloudChannel.invokeMethod<Object?>(
        'readRecoverySessionForMaintenance',
        {'id': legacy.storageId},
      );
      final data = _coerceBytes(raw);
      final backup = data == null ? null : _decode(data);
      if (backup == null || backup.kind != AccountBackupKind.iCloudRecovery) {
        throw const FormatException('Legacy iCloud recovery record is invalid');
      }
      slot = await importICloudRecovery(backup);
      final session = await _currentServerSession(slot);
      final sessionId = session.int64('id');
      if (sessionId == null) {
        throw StateError('Legacy session id is unavailable');
      }
      final promoted = await _iCloudChannel
          .invokeMapMethod<String, Object?>('promoteRecoverySession', {
            'sourceId': legacy.storageId,
            'id': accountId,
            'accountId': accountId,
            'credentialState': 'verified',
            'credentialVerifiedAt': DateTime.now().toUtc().toIso8601String(),
            'formatVersion': 4,
            'serverSessionId': sessionId,
            'serverLoginDate': session.integer('log_in_date'),
            'transactionId': 'legacy-$sessionId',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
          });
      if (promoted?['verified'] != true) {
        throw StateError('Legacy iCloud recovery migration failed');
      }
    } catch (_) {
      await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
        'id': legacy.storageId,
      });
    } finally {
      if (slot != null &&
          slot != TdClient.shared.activeSlot &&
          TdClient.shared.configuredSlots.contains(slot)) {
        await TdClient.shared.discardTransientSlot(slot);
      }
    }
  }

  Future<AccountSessionBackup> _saveICloudRecoverySlot(
    int slot, {
    required int sourceSlot,
    required _ExportedAccountSession source,
  }) async {
    final serverSession = await _currentServerSession(slot);
    final serverSessionId = serverSession.int64('id');
    if (serverSessionId == null) {
      throw StateError('Telegram did not return the recovery session id');
    }
    final now = DateTime.now().toUtc();
    final transactionId = _newTransactionId();
    final userId = source.backup.userId;
    if (userId == null) throw StateError('Recovery account id is unavailable');

    // TDLib must flush and fully close the source before the same auth key is
    // exported and imported for verification. Running both clients at once can
    // make Telegram invalidate the key as AUTH_KEY_DUPLICATED.
    await TdClient.shared.closeSlotAndWait(slot);
    final sessionString = await TdClient.shared.exportSessionStringForSlot(
      slot,
      userId: userId,
    );
    TdClient.shared.validateSessionString(
      sessionString,
      expectedUserId: userId,
    );
    final backup = AccountSessionBackup(
      id: source.backup.id,
      name: source.backup.name,
      phone: source.backup.phone,
      userId: userId,
      createdAt: now,
      sizeBytes: utf8.encode(sessionString).length,
      sessionString: sessionString,
      kind: AccountBackupKind.iCloudRecovery,
      serverSessionId: serverSessionId,
      serverLoginDate: serverSession.integer('log_in_date'),
      verifiedAt: now,
      transactionId: transactionId,
      recoveryState: ICloudRecoveryCredentialState.verified,
    );
    final pendingId = '${backup.id}.pending.$transactionId';
    var committed = false;
    try {
      final result = await _iCloudChannel
          .invokeMapMethod<String, Object?>('saveSession', {
            'id': pendingId,
            'accountId': backup.id,
            'kind': 'icloudRecovery',
            'state': 'pending',
            'credentialState': 'pending',
            'formatVersion': 4,
            'serverSessionId': serverSessionId,
            'serverLoginDate': backup.serverLoginDate,
            'transactionId': transactionId,
            'createdAt': now.toIso8601String(),
            'data': _encode(backup, slot: slot),
          });
      if (result?['verified'] != true || result?['synchronizable'] != true) {
        throw StateError('iCloud Keychain did not verify the saved backup');
      }

      int? verificationSlot;
      try {
        verificationSlot = await importICloudRecovery(backup);
        final current = await _currentServerSession(verificationSlot);
        if (current.int64('id') != serverSessionId) {
          throw StateError('iCloud recovery session id verification failed');
        }
      } finally {
        if (verificationSlot != null &&
            verificationSlot != TdClient.shared.activeSlot &&
            TdClient.shared.configuredSlots.contains(verificationSlot)) {
          await TdClient.shared.discardTransientSlot(verificationSlot);
        }
      }

      final verifiedAt = DateTime.now().toUtc();
      final promoted = await _iCloudChannel
          .invokeMapMethod<String, Object?>('promoteRecoverySession', {
            'sourceId': pendingId,
            'id': backup.id,
            'accountId': backup.id,
            'credentialState': 'verified',
            'credentialVerifiedAt': verifiedAt.toIso8601String(),
            'formatVersion': 4,
            'serverSessionId': serverSessionId,
            'serverLoginDate': backup.serverLoginDate,
            'transactionId': transactionId,
            'createdAt': now.toIso8601String(),
          });
      if (promoted?['verified'] != true) {
        throw StateError('iCloud recovery backup could not be committed');
      }
      committed = true;
      await reconcileICloudRecoverySessions(sourceSlot, accountId: backup.id);
      await _markICloudSynced();
      return backup;
    } finally {
      if (!committed) {
        try {
          await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
            'id': pendingId,
          });
        } catch (_) {}
        final sourceClient = TdClient.shared.clientId(sourceSlot);
        if (sourceClient != null) {
          try {
            await TdClient.shared
                .queryTo({
                  '@type': 'terminateSession',
                  'session_id': serverSessionId,
                }, sourceClient)
                .timeout(const Duration(seconds: 8));
          } catch (_) {}
        }
      }
    }
  }

  /// Finishes the backup work selected on the login screen. Local backup stays
  /// automatic on every supported platform; iCloud is created only when the
  /// user selected it for this login.
  Future<void> finalizeLoginBackup(
    int slot, {
    String? password,
    required bool requested,
  }) async {
    Object? localError;
    if (await isEnabled && await isSupported) {
      try {
        await backupSlot(slot);
      } catch (error) {
        localError = error;
      }
    }
    if (requested && await isICloudSupported) {
      await ensureICloudRecoveryBackupForSlot(slot, password: password);
    }
    if (localError != null) {
      _lastError = formatBackupError(localError);
    }
  }

  Future<List<ICloudRecoveryMetadata>> _iCloudRecoveryMetadata() async {
    if (!await isICloudSupported) return const [];
    final raw = await _iCloudChannel.invokeMethod<List<Object?>>(
      'getRecoveryMetadata',
    );
    final records = <ICloudRecoveryMetadata>[];
    for (final item in raw ?? const <Object?>[]) {
      if (item is! Map) continue;
      final metadata = ICloudRecoveryMetadata.fromMap(item);
      if (metadata != null) records.add(metadata);
    }
    return records;
  }

  Future<ICloudRecoveryMetadata?> inspectICloudRecoveryMetadata(
    String accountId,
  ) async {
    final records = await _iCloudRecoveryMetadata();
    return records
        .where((record) => record.accountId == accountId && record.isCanonical)
        .firstOrNull;
  }

  /// Metadata only; this never unlocks, imports, updates or revokes credentials.
  Future<List<ICloudRecoveryMetadata>> inspectICloudRecoveryRecords() =>
      _iCloudRecoveryMetadata();

  /// Checks an existing cloud recovery authorization through the current
  /// account without importing the cloud credential.
  Future<bool?> verifyICloudRecoveryServerSessionForSlot(
    int slot,
    String accountId,
  ) async {
    final metadata = await inspectICloudRecoveryMetadata(accountId);
    if (metadata == null) return null;
    final expectedId = metadata.serverSessionId;
    final clientId = TdClient.shared.clientId(slot);
    if (expectedId == null || clientId == null) return false;
    final response = await TdClient.shared
        .queryTo({'@type': 'getActiveSessions'}, clientId)
        .timeout(const Duration(seconds: 8));
    final match = (response.objects('sessions') ?? const []).where(
      (session) =>
          session.int64('id') == expectedId &&
          session.str('device_model') == 'Navo Recovery' &&
          !(session.boolean('is_current') ?? false),
    );
    final valid = match.isNotEmpty;
    if (!valid) {
      await markICloudRecoveryInvalid(
        accountId,
        reason: const TdSessionRestoreException(
          'Saved iCloud recovery session has been revoked',
        ),
      );
    }
    return valid;
  }

  /// Reconciles canonical and hidden pending records against Telegram's server
  /// session list. Only session ids recorded by Navo are ever terminated.
  Future<AccountSessionBackup?> reconcileICloudRecoverySessions(
    int slot, {
    String? accountId,
  }) async {
    if (!await isICloudSupported || !await _slotIsReady(slot)) return null;
    final source = await _exportSlotSession(slot);
    final id = accountId ?? source.backup.id;
    final records = (await _iCloudRecoveryMetadata())
        .where((record) => record.accountId == id)
        .toList();
    if (records.isEmpty) return null;

    final cid = TdClient.shared.clientId(slot);
    if (cid == null) return null;
    final response = await TdClient.shared
        .queryTo({'@type': 'getActiveSessions'}, cid)
        .timeout(const Duration(seconds: 8));
    final sessions = response.objects('sessions') ?? const [];
    final byId = <int, Map<String, dynamic>>{};
    for (final session in sessions) {
      final sessionId = session.int64('id');
      if (sessionId != null) byId[sessionId] = session;
    }
    final tombstones =
        records.where((record) => record.state == 'tombstone').toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    var liveRecords = records
        .where((record) => record.state != 'tombstone')
        .toList();
    if (tombstones.isNotEmpty) {
      final newestTombstone = tombstones.first;
      final newerLive = liveRecords
          .where(
            (record) => record.createdAt.isAfter(newestTombstone.createdAt),
          )
          .toList();
      if (newerLive.isEmpty) {
        for (final sessionId
            in liveRecords
                .map((record) => record.serverSessionId)
                .whereType<int>()
                .where(byId.containsKey)
                .toSet()) {
          await TdClient.shared
              .queryTo({
                '@type': 'terminateSession',
                'session_id': sessionId,
              }, cid)
              .timeout(const Duration(seconds: 8));
        }
        for (final record in liveRecords) {
          await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
            'id': record.storageId,
          });
        }
        return null;
      }
      liveRecords = newerLive;
      for (final tombstone in tombstones) {
        await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
          'id': tombstone.storageId,
        });
      }
    }
    final candidates = liveRecords.where((record) {
      final sessionId = record.serverSessionId;
      final session = sessionId == null ? null : byId[sessionId];
      return record.canReuseVerifiedCredential &&
          session != null &&
          session.str('device_model') == 'Navo Recovery' &&
          !(session.boolean('is_current') ?? false);
    }).toList();
    if (candidates.isEmpty) return null;

    candidates.sort((a, b) {
      final dateCompare = (a.serverLoginDate ?? 0).compareTo(
        b.serverLoginDate ?? 0,
      );
      if (dateCompare != 0) return dateCompare;
      return (a.serverSessionId ?? 0).compareTo(b.serverSessionId ?? 0);
    });
    // The server session list is the maintenance authority. Never import the
    // canonical auth key in background reconciliation: another device could be
    // restoring it at the same time and Telegram may revoke both copies.
    final winner = candidates.first;
    if (!winner.isCanonical) {
      final promoted = await _iCloudChannel
          .invokeMapMethod<String, Object?>('promoteRecoverySession', {
            'sourceId': winner.storageId,
            'id': id,
            'accountId': id,
            'credentialState': 'verified',
            'credentialVerifiedAt': winner.credentialVerifiedAt!
                .toIso8601String(),
            'formatVersion': 4,
            'serverSessionId': winner.serverSessionId,
            'serverLoginDate': winner.serverLoginDate,
            'transactionId': winner.transactionId,
            'createdAt': winner.createdAt.toIso8601String(),
          });
      if (promoted?['verified'] != true) {
        throw StateError('iCloud recovery backup reconciliation failed');
      }
    }

    final winnerId = winner.serverSessionId;
    final loserIds = candidates
        .map((record) => record.serverSessionId)
        .whereType<int>()
        .where((sessionId) => sessionId != winnerId)
        .toSet();
    for (final sessionId in loserIds) {
      await TdClient.shared
          .queryTo({'@type': 'terminateSession', 'session_id': sessionId}, cid)
          .timeout(const Duration(seconds: 8));
    }

    final expiry = DateTime.now().toUtc().subtract(const Duration(days: 7));
    for (final record in records) {
      // A pending winner may have just replaced a losing canonical record at
      // the same storage key. Never delete that key using the stale snapshot.
      final isLoser =
          !record.isCanonical && loserIds.contains(record.serverSessionId);
      final expiredWinnerCopy =
          record.serverSessionId == winnerId &&
          !record.isCanonical &&
          record.createdAt.isBefore(expiry);
      if (!isLoser && !expiredWinnerCopy) continue;
      await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
        'id': record.storageId,
      });
    }

    return AccountSessionBackup(
      id: id,
      name: source.backup.name,
      phone: source.backup.phone,
      userId: source.backup.userId,
      createdAt: winner.createdAt,
      sizeBytes: 0,
      sessionString: '',
      kind: AccountBackupKind.iCloudRecovery,
      serverSessionId: winnerId,
      serverLoginDate: winner.serverLoginDate,
      verifiedAt: DateTime.now().toUtc(),
      transactionId: winner.transactionId,
      recoveryState: ICloudRecoveryCredentialState.verified,
    );
  }

  Future<Map<String, dynamic>> _currentServerSession(int slot) async {
    final cid = TdClient.shared.clientId(slot);
    if (cid == null) throw StateError('Recovery session client is unavailable');
    final response = await TdClient.shared
        .queryTo({'@type': 'getActiveSessions'}, cid)
        .timeout(const Duration(seconds: 8));
    final sessions = response.objects('sessions') ?? const [];
    return sessions.firstWhere(
      (session) => session.boolean('is_current') ?? false,
      orElse: () => throw StateError('Current Telegram session was not found'),
    );
  }

  String _newTransactionId() {
    final random = List<int>.generate(12, (_) => _secureRandom.nextInt(256));
    return '${DateTime.now().microsecondsSinceEpoch}-${base64UrlEncode(random).replaceAll('=', '')}';
  }

  /// Native code authenticates with Face ID, Touch ID, or device credentials
  /// before returning any session strings to Dart.
  Future<List<AccountSessionBackup>> listICloudBackups({
    required String authenticationReason,
    bool excludeLoggedIn = false,
  }) async {
    if (!await isICloudSupported) return const [];
    final raw = await _iCloudChannel.invokeMethod<List<Object?>>(
      'getAllSessions',
      {'reason': authenticationReason},
    );
    final metadataByAccount = <String, ICloudRecoveryMetadata>{};
    for (final metadata in await _iCloudRecoveryMetadata()) {
      if (metadata.isCanonical) {
        metadataByAccount[metadata.accountId] = metadata;
      }
    }
    final byId = <String, AccountSessionBackup>{};
    for (final item in raw ?? const <Object?>[]) {
      final data = _coerceBytes(item);
      final decoded = data == null ? null : _decode(data);
      if (decoded == null) continue;
      final metadata = metadataByAccount[decoded.id];
      final backup = AccountSessionBackup(
        id: decoded.id,
        name: decoded.name,
        phone: decoded.phone,
        userId: decoded.userId,
        createdAt: decoded.createdAt,
        sizeBytes: decoded.sizeBytes,
        sessionString: decoded.sessionString,
        kind: decoded.kind,
        serverSessionId: metadata?.serverSessionId ?? decoded.serverSessionId,
        serverLoginDate: metadata?.serverLoginDate ?? decoded.serverLoginDate,
        verifiedAt: metadata?.credentialVerifiedAt ?? decoded.verifiedAt,
        transactionId: metadata?.transactionId ?? decoded.transactionId,
        recoveryState: metadata?.credentialState ?? decoded.recoveryState,
      );
      final existing = byId[backup.id];
      if (existing == null || backup.createdAt.isAfter(existing.createdAt)) {
        byId[backup.id] = backup;
      }
    }
    final loggedIn = excludeLoggedIn ? await _loggedInUserIds() : <int>{};
    final backups = byId.values.where((backup) {
      final userId = backup.userId ?? int.tryParse(backup.id);
      return userId == null || !loggedIn.contains(userId);
    }).toList();
    backups.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return backups;
  }

  Future<void> deleteICloudBackup(
    AccountSessionBackup backup, {
    required String authenticationReason,
  }) async {
    if (!await isICloudSupported) return;
    await _iCloudChannel.invokeMethod<void>('deleteSession', {
      'id': backup.id,
      'reason': authenticationReason,
    });
    for (final record in (await _iCloudRecoveryMetadata()).where(
      (record) => record.accountId == backup.id,
    )) {
      await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
        'id': record.storageId,
      });
    }
    await _writeICloudRecoveryTombstone(backup.id);
  }

  Future<void> _writeICloudRecoveryTombstone(String accountId) async {
    final transactionId = _newTransactionId();
    final result = await _iCloudChannel
        .invokeMapMethod<String, Object?>('saveRecoveryTombstone', {
          'id': '$accountId.tombstone.$transactionId',
          'accountId': accountId,
          'transactionId': transactionId,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
    if (result?['verified'] != true || result?['synchronizable'] != true) {
      throw StateError('iCloud recovery deletion could not be verified');
    }
  }

  /// Android uses encrypted secure storage; other platforms use native
  /// Keychain / DPAPI via [MethodChannel].
  static bool get _usesSecureStore => Platform.isAndroid;

  /// Most recent auto/manual backup failure message (cleared on success).
  String? get lastError => _lastError;

  static String formatBackupError(Object error) {
    if (error is PlatformException) {
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) return message;
      return error.code;
    }
    return error.toString();
  }

  /// Windows DPAPI files that could not be decrypted on this machine.
  int get undecryptableCount => _undecryptableCount;

  Future<bool> get isSupported async {
    if (!isPlatformSupported) return false;
    if (_usesSecureStore) return true;
    return await _channel.invokeMethod<bool>('isSupported') ?? false;
  }

  Future<bool> get isEnabled async {
    final prefs = await SharedPreferences.getInstance();
    return PrefsMigration.getBool(prefs, _enabledKey) ?? true;
  }

  Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
    if (!value) {
      await deleteAll();
    }
  }

  Future<void> backupActiveAccountIfEnabled() async {
    await backupAllReadyAccountsIfEnabled();
  }

  /// Backs up every configured slot that is currently [authorizationStateReady].
  Future<void> backupAllReadyAccountsIfEnabled() async {
    final localEnabled = await isEnabled;
    if (!localEnabled && !await isICloudSupported) return;

    for (final slot in List<int>.from(TdClient.shared.configuredSlots)) {
      if (TdClient.shared.isTransientSlot(slot)) continue;
      if (!await _slotIsReady(slot)) continue;
      if (!_inFlightAutoBackups.add(slot)) continue;
      try {
        final cid = TdClient.shared.clientId(slot);
        if (cid == null) continue;
        final me = await TdClient.shared.queryTo({'@type': 'getMe'}, cid);
        final userId = me.int64('id');
        if (userId == null) continue;
        await runSerializedICloudAccountOperation('$userId', () async {
          if (TdClient.shared.clientId(slot) != cid ||
              TdClient.shared.isTransientSlot(slot) ||
              !await _slotIsReady(slot)) {
            return;
          }
          if (localEnabled && await isSupported) await backupSlot(slot);
          if (await isICloudSupported) {
            await reconcileICloudRecoverySessions(slot);
          }
        });
        _lastError = null;
      } catch (error) {
        _lastError = formatBackupError(error);
        stderr.writeln('☁️ [Navo] account backup skipped (slot $slot): $error');
      } finally {
        _inFlightAutoBackups.remove(slot);
      }
    }
  }

  Future<List<AccountSessionBackup>> listBackups() async {
    if (!await isSupported) return const [];
    if (_usesSecureStore) {
      await _migrateAndroidPlaintextIfNeeded();
    }
    final backupsById = <String, AccountSessionBackup>{};
    _undecryptableCount = 0;
    if (_usesSecureStore) {
      for (final data in await _secureStoreReadAll()) {
        final backup = _decode(data);
        if (backup == null) continue;
        final existing = backupsById[backup.id];
        if (existing == null || backup.createdAt.isAfter(existing.createdAt)) {
          backupsById[backup.id] = backup;
        }
      }
    } else {
      final raw = await _channel.invokeMethod<Object?>('getAllSessions');
      final rawItems = <Object?>[];
      if (raw is List) {
        rawItems.addAll(raw);
      } else if (raw is Map) {
        final sessions = raw['sessions'];
        if (sessions is List) rawItems.addAll(sessions);
        final count = raw['undecryptableCount'];
        if (count is int) {
          _undecryptableCount = count;
        } else if (count is num) {
          _undecryptableCount = count.toInt();
        }
      }
      for (final item in rawItems) {
        final data = _coerceBytes(item);
        if (data == null) continue;
        final backup = _decode(data);
        if (backup == null) continue;
        final existing = backupsById[backup.id];
        if (existing == null || backup.createdAt.isAfter(existing.createdAt)) {
          backupsById[backup.id] = backup;
        }
      }
    }
    final backups = backupsById.values.toList();
    backups.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return backups;
  }

  Future<List<AccountSessionBackup>> listRestorableBackups() async {
    final backups = await listBackups();
    if (backups.isEmpty) return const [];
    final loggedInIds = await _loggedInUserIds();
    if (loggedInIds.isEmpty) return backups;
    return backups.where((backup) {
      final userId = backup.userId ?? int.tryParse(backup.id);
      return userId == null || !loggedInIds.contains(userId);
    }).toList();
  }

  Future<Set<int>> _loggedInUserIds() async {
    final ids = <int>{};
    for (final slot in List<int>.from(TdClient.shared.configuredSlots)) {
      if (TdClient.shared.isTransientSlot(slot)) continue;
      final cid = TdClient.shared.clientId(slot);
      if (cid == null) continue;
      try {
        final me = await TdClient.shared
            .queryTo({'@type': 'getMe'}, cid)
            .timeout(const Duration(seconds: 2));
        final userId = me.int64('id');
        if (userId != null) ids.add(userId);
      } catch (_) {}
    }
    return ids;
  }

  Future<bool> _slotIsReady(int slot) async {
    final cid = TdClient.shared.clientId(slot);
    if (cid == null) return false;
    try {
      final state = await TdClient.shared
          .queryTo({'@type': 'getAuthorizationState'}, cid)
          .timeout(const Duration(seconds: 3));
      return state.type == 'authorizationStateReady';
    } catch (_) {
      return false;
    }
  }

  Future<AccountSessionBackup> backupActiveAccount() async {
    return backupSlot(TdClient.shared.activeSlot);
  }

  Future<AccountSessionBackup> backupSlot(int slot) async {
    if (!await isSupported) {
      throw UnsupportedError(
        'Account session backup is not available on this platform',
      );
    }
    final exported = await _exportSlotSession(slot);
    final data = _encode(exported.backup, slot: exported.slot);
    if (_usesSecureStore) {
      await _migrateAndroidPlaintextIfNeeded();
      await _secureStoreSave(exported.backup.id, data);
    } else {
      await _channel.invokeMethod<void>('saveSession', {
        'id': exported.backup.id,
        'data': data,
      });
    }
    final verified = (await listBackups()).where(
      (item) =>
          item.id == exported.backup.id &&
          item.sessionString == exported.backup.sessionString,
    );
    if (verified.isEmpty) {
      throw StateError('Local backup write could not be verified');
    }
    _lastError = null;
    return exported.backup;
  }

  Future<AccountSessionBackup> exportActiveSession() async {
    if (!await isSupported) {
      throw UnsupportedError(
        'Account session export is not available on this platform',
      );
    }
    return (await _exportSlotSession(TdClient.shared.activeSlot)).backup;
  }

  Future<AccountBackupPreparationResult> prepareSlotForRemoval(
    int slot, {
    required String iCloudAuthenticationReason,
  }) async {
    final localEnabled = await isEnabled;
    final source = await _exportSlotSession(slot);
    final cloudEnabled =
        await inspectICloudRecoveryMetadata(source.backup.id) != null;
    var localVerified = false;
    var cloudVerified = false;
    String? localError;
    String? cloudError;

    if (localEnabled) {
      try {
        await backupSlot(slot);
        localVerified = true;
      } catch (error) {
        localError = formatBackupError(error);
      }
    }
    if (cloudEnabled) {
      try {
        final reconciled = await reconcileICloudRecoverySessions(
          slot,
          accountId: source.backup.id,
        );
        if (reconciled == null) {
          throw StateError('The iCloud recovery session is no longer valid');
        }
        final valid = await verifyICloudRecoveryServerSessionForSlot(
          slot,
          source.backup.id,
        );
        if (valid != true) {
          throw StateError('The iCloud recovery session is no longer valid');
        }
        cloudVerified = true;
      } catch (error) {
        cloudError = formatBackupError(error);
      }
    }
    return AccountBackupPreparationResult(
      localEnabled: localEnabled,
      localVerified: localVerified,
      iCloudEnabled: cloudEnabled,
      iCloudVerified: cloudVerified,
      localError: localError,
      iCloudError: cloudError,
    );
  }

  Future<_ExportedAccountSession> _exportSlotSession(
    int slot, {
    AccountBackupKind kind = AccountBackupKind.localSession,
  }) async {
    final cid = TdClient.shared.clientId(slot);
    if (cid == null) {
      throw StateError('No TDLib client for account slot $slot');
    }
    final state = await TdClient.shared
        .queryTo({'@type': 'getAuthorizationState'}, cid)
        .timeout(const Duration(seconds: 3));
    if (state.type != 'authorizationStateReady') {
      throw StateError('Account slot $slot is not ready for backup');
    }
    final me = await TdClient.shared
        .queryTo({'@type': 'getMe'}, cid)
        .timeout(const Duration(seconds: 5));
    final userId = me.int64('id');
    if (userId == null) {
      throw StateError('TDLib getMe did not return a user id');
    }
    final name = TDParse.userName(me);
    final phone = TDParse.formatPhone(me.str('phone_number'));
    final sessionString = await TdClient.shared.exportSessionStringForSlot(
      slot,
      userId: userId,
    );
    if (sessionString.trim().isEmpty) {
      throw StateError('TDLib session string is empty');
    }
    TdClient.shared.validateSessionString(
      sessionString,
      expectedUserId: userId,
    );

    final id = userId.toString();
    final createdAt = DateTime.now().toUtc();
    return _ExportedAccountSession(
      slot: slot,
      backup: AccountSessionBackup(
        id: id,
        name: name,
        phone: phone,
        userId: userId,
        createdAt: createdAt,
        sizeBytes: utf8.encode(sessionString).length,
        sessionString: sessionString,
        kind: kind,
      ),
    );
  }

  Future<int> restore(AccountSessionBackup backup) async {
    final slot = await TdClient.shared.restoreSessionSlot(backup.sessionString);
    return slot;
  }

  Future<int> restoreSessionString(String sessionString) async {
    TdClient.shared.validateSessionString(sessionString);
    return TdClient.shared.restoreSessionSlot(sessionString);
  }

  Future<TdFreshSessionResult> createFreshSessionFromSlot(int sourceSlot) {
    return TdClient.shared.createFreshSessionFromSlot(sourceSlot);
  }

  Future<int> importICloudRecovery(AccountSessionBackup backup) {
    return TdClient.shared.restoreSessionSlot(
      backup.sessionString,
      reuseExisting: false,
      activate: false,
    );
  }

  Future<int> importVerifiedICloudRecovery(AccountSessionBackup backup) async {
    if (backup.kind != AccountBackupKind.iCloudRecovery ||
        backup.recoveryState == ICloudRecoveryCredentialState.invalid) {
      throw const TdSessionRestoreException(
        'Saved iCloud recovery session has been revoked',
      );
    }
    TdClient.shared.validateSessionString(
      backup.sessionString,
      expectedUserId: backup.userId ?? int.tryParse(backup.id),
    );
    final slot = await importICloudRecovery(backup);
    try {
      final current = await _currentServerSession(slot);
      final expectedSessionId = backup.serverSessionId;
      if (expectedSessionId != null &&
          current.int64('id') != expectedSessionId) {
        throw const TdSessionRestoreException(
          'Saved iCloud recovery session no longer matches Telegram',
        );
      }
      return slot;
    } catch (_) {
      if (slot != TdClient.shared.activeSlot &&
          TdClient.shared.configuredSlots.contains(slot)) {
        await TdClient.shared.discardTransientSlot(slot);
      }
      rethrow;
    }
  }

  static bool isDefinitiveRecoveryRevocation(Object error) {
    if (error is TdSessionRestoreException) return true;
    final text = error.toString().toUpperCase();
    return text.contains('AUTH_KEY_DUPLICATED') ||
        text.contains('SESSION_REVOKED') ||
        text.contains('AUTH_KEY_UNREGISTERED') ||
        text.contains('AUTH_KEY_INVALID') ||
        text.contains('AUTHORIZATIONSTATEWAITPHONENUMBER') ||
        text.contains('REQUIRES REAUTHORIZATION') ||
        text.contains('NOT AUTHORIZED');
  }

  Future<void> markICloudRecoveryInvalid(
    String accountId, {
    required Object reason,
  }) async {
    if (!await isICloudSupported) return;
    await _iCloudChannel.invokeMethod<void>('markRecoveryInvalid', {
      'id': accountId,
      'reason': _safeRecoveryFailureCode(reason),
      'invalidatedAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  static String _safeRecoveryFailureCode(Object error) {
    final text = error.toString().toUpperCase();
    for (final code in const [
      'AUTH_KEY_DUPLICATED',
      'SESSION_REVOKED',
      'AUTH_KEY_UNREGISTERED',
      'AUTH_KEY_INVALID',
    ]) {
      if (text.contains(code)) return code;
    }
    return 'REAUTHORIZATION_REQUIRED';
  }

  Future<void> revokeICloudRecoveryBackup(
    AccountSessionBackup backup, {
    required String authenticationReason,
  }) async {
    if (backup.kind == AccountBackupKind.iCloudRecovery) {
      int? slot;
      try {
        slot = await importICloudRecovery(backup);
        final cid = TdClient.shared.clientId(slot);
        if (cid == null) {
          throw StateError('Recovery session client is unavailable');
        }
        final records = (await _iCloudRecoveryMetadata())
            .where((record) => record.accountId == backup.id)
            .toList();
        final current = await _currentServerSession(slot);
        final currentId = current.int64('id');
        for (final sessionId
            in records
                .map((record) => record.serverSessionId)
                .whereType<int>()
                .toSet()) {
          if (sessionId == currentId) continue;
          await TdClient.shared
              .queryTo({
                '@type': 'terminateSession',
                'session_id': sessionId,
              }, cid)
              .timeout(const Duration(seconds: 8));
        }
        await TdClient.shared
            .queryTo({'@type': 'logOut'}, cid)
            .timeout(const Duration(seconds: 12));
      } on TdSessionRestoreException {
        // The server already revoked this recovery authorization. Its stale
        // Keychain item still needs to be removed so logout/disable can finish.
      } finally {
        if (slot != null &&
            slot != TdClient.shared.activeSlot &&
            TdClient.shared.configuredSlots.contains(slot)) {
          await TdClient.shared.discardTransientSlot(slot);
        }
      }
    }
    await deleteICloudBackup(
      backup,
      authenticationReason: authenticationReason,
    );
  }

  Future<void> revokeICloudRecoveryForAccountId(
    String id, {
    required String authenticationReason,
    int? sourceSlot,
  }) async {
    if (!await isICloudSupported) return;
    final backups = await listICloudBackups(
      authenticationReason: authenticationReason,
    );
    final backup = backups.where((item) => item.id == id).firstOrNull;
    if (backup != null) {
      await revokeICloudRecoveryBackup(
        backup,
        authenticationReason: authenticationReason,
      );
      return;
    }
    final records = (await _iCloudRecoveryMetadata())
        .where((record) => record.accountId == id)
        .toList();
    final slot = sourceSlot;
    final cid = slot == null ? null : TdClient.shared.clientId(slot);
    if (slot != null && cid != null && await _slotIsReady(slot)) {
      for (final sessionId
          in records
              .map((record) => record.serverSessionId)
              .whereType<int>()
              .toSet()) {
        await TdClient.shared
            .queryTo({
              '@type': 'terminateSession',
              'session_id': sessionId,
            }, cid)
            .timeout(const Duration(seconds: 8));
      }
    }
    for (final record in records) {
      await _iCloudChannel.invokeMethod<void>('deleteRecoveryRecord', {
        'id': record.storageId,
      });
    }
    await _writeICloudRecoveryTombstone(id);
  }

  Future<bool> hasICloudBackupForAccountId(String id) async {
    if (!await isICloudSupported) return false;
    return await inspectICloudRecoveryMetadata(id) != null ||
        (await _iCloudChannel.invokeMethod<bool>('hasSession', {'id': id}) ??
            false);
  }

  Future<void> revokeAllICloudRecoverySessions({
    required String authenticationReason,
  }) async {
    if (!await isICloudSupported) return;
    final backups = await listICloudBackups(
      authenticationReason: authenticationReason,
    );
    for (final backup in backups) {
      await revokeICloudRecoveryBackup(
        backup,
        authenticationReason: authenticationReason,
      );
    }
  }

  Future<void> delete(AccountSessionBackup backup) async {
    await deleteLocalAccountId(backup.id);
  }

  Future<void> deleteLocalAccountId(String id) async {
    if (!await isSupported) return;
    if (_usesSecureStore) {
      await _migrateAndroidPlaintextIfNeeded();
      await _secureStoreDelete(id);
      return;
    }
    await _channel.invokeMethod<void>('deleteSession', {'id': id});
  }

  @Deprecated('Use deleteLocalAccountId for explicit storage semantics')
  Future<void> deleteAccountId(String id) => deleteLocalAccountId(id);

  Future<void> deleteAll() async {
    if (!await isSupported) return;
    if (_usesSecureStore) {
      await _migrateAndroidPlaintextIfNeeded();
      await _secureStoreDeleteAll();
      await _legacyFileStoreDeleteAll();
      return;
    }
    await _channel.invokeMethod<void>('deleteAllSessions');
    _undecryptableCount = 0;
  }

  Future<void> _migrateAndroidPlaintextIfNeeded() {
    return _androidMigrateFuture ??= _doMigrateAndroidPlaintext();
  }

  Future<void> _doMigrateAndroidPlaintext() async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await _legacyFileStoreDir(create: false);
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final data = await entity.readAsBytes();
          final backup = _decode(Uint8List.fromList(data));
          if (backup == null) continue;
          await _secureStoreSave(backup.id, Uint8List.fromList(data));
          await entity.delete();
        } catch (error) {
          stderr.writeln('☁️ [Navo] plaintext backup migrate failed: $error');
        }
      }
      try {
        if (await dir.exists()) {
          final remaining = await dir.list().isEmpty;
          if (remaining) await dir.delete(recursive: true);
        }
      } catch (_) {}
    } catch (error) {
      stderr.writeln('☁️ [Navo] plaintext backup migrate skipped: $error');
    }
  }

  Future<Directory> _legacyFileStoreDir({bool create = true}) async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/account_session_backups');
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _legacyFileStoreDeleteAll() async {
    final dir = await _legacyFileStoreDir(create: false);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  String _secureKey(String id) => '$_secureKeyPrefix$id';

  Future<List<Uint8List>> _secureStoreReadAll() async {
    final all = await _secureStorage.readAll();
    final out = <Uint8List>[];
    for (final entry in all.entries) {
      if (!entry.key.startsWith(_secureKeyPrefix)) continue;
      final value = entry.value;
      if (value.isEmpty) continue;
      out.add(Uint8List.fromList(utf8.encode(value)));
    }
    return out;
  }

  Future<void> _secureStoreSave(String id, Uint8List data) async {
    await _secureStorage.write(key: _secureKey(id), value: utf8.decode(data));
  }

  Future<void> _secureStoreDelete(String id) async {
    await _secureStorage.delete(key: _secureKey(id));
  }

  Future<void> _secureStoreDeleteAll() async {
    final all = await _secureStorage.readAll();
    for (final key in all.keys) {
      if (key.startsWith(_secureKeyPrefix)) {
        await _secureStorage.delete(key: key);
      }
    }
  }

  static Uint8List? _coerceBytes(Object? item) {
    if (item is Uint8List) return item;
    if (item is ByteBuffer) return item.asUint8List();
    if (item is ByteData) {
      return item.buffer.asUint8List(item.offsetInBytes, item.lengthInBytes);
    }
    if (item is List<int>) return Uint8List.fromList(item);
    return null;
  }

  Uint8List _encode(AccountSessionBackup backup, {required int slot}) {
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'format': _format,
          'id': backup.id,
          'accountId': backup.id,
          'slot': slot,
          'userId': backup.userId,
          'name': backup.name,
          'phone': backup.phone,
          'createdAt': backup.createdAt.toIso8601String(),
          'kind': backup.kind.name,
          'serverSessionId': backup.serverSessionId,
          'serverLoginDate': backup.serverLoginDate,
          'verifiedAt': backup.verifiedAt?.toIso8601String(),
          'transactionId': backup.transactionId,
          'recoveryState': backup.recoveryState.name,
          'sessionString': backup.sessionString,
        }),
      ),
    );
  }

  AccountSessionBackup? _decode(Uint8List data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      if (map['format'] != _format &&
          map['format'] != _v3Format &&
          map['format'] != _v2Format &&
          map['format'] != _v1Format &&
          map['format'] != _legacyFormat) {
        return null;
      }
      final sessionString = map['sessionString'];
      if (sessionString is! String || sessionString.trim().isEmpty) {
        return null;
      }
      final createdAtText = map['createdAt'];
      final createdAt = createdAtText is String
          ? DateTime.tryParse(createdAtText)
          : null;
      final id = map['accountId']?.toString() ?? map['id']?.toString();
      if (id == null || id.isEmpty) return null;
      final userIdValue = map['userId'];
      final kind =
          (map['format'] == _format ||
                  map['format'] == _v3Format ||
                  map['format'] == _v2Format) &&
              map['kind'] == AccountBackupKind.iCloudRecovery.name
          ? AccountBackupKind.iCloudRecovery
          : AccountBackupKind.localSession;
      return AccountSessionBackup(
        id: id,
        name: map['name']?.toString() ?? id,
        phone: map['phone']?.toString(),
        userId: userIdValue is int ? userIdValue : int.tryParse('$userIdValue'),
        createdAt: createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        sizeBytes: utf8.encode(sessionString).length,
        sessionString: sessionString,
        kind: kind,
        serverSessionId: map['serverSessionId'] is int
            ? map['serverSessionId'] as int
            : int.tryParse('${map['serverSessionId']}'),
        serverLoginDate: map['serverLoginDate'] is int
            ? map['serverLoginDate'] as int
            : int.tryParse('${map['serverLoginDate']}'),
        verifiedAt: DateTime.tryParse('${map['verifiedAt'] ?? ''}'),
        transactionId: map['transactionId']?.toString(),
        recoveryState: ICloudRecoveryCredentialState.values.firstWhere(
          (value) => value.name == map['recoveryState']?.toString(),
          orElse: () => map['format'] == _format
              ? ICloudRecoveryCredentialState.verified
              : ICloudRecoveryCredentialState.legacy,
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

class _ExportedAccountSession {
  const _ExportedAccountSession({required this.slot, required this.backup});

  final int slot;
  final AccountSessionBackup backup;
}
