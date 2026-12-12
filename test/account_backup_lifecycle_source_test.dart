import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('device removal verifies backups without revoking or deleting them', () {
    final source = File('lib/auth/account_store.dart').readAsStringSync();
    final start = source.indexOf('Future<void> removeAccount(');
    final end = source.indexOf('Future<void> logOutActive(', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final method = source.substring(start, end);

    expect(method, contains('prepareSlotForRemoval'));
    expect(method, contains('allowWithoutBackup'));
    expect(method, isNot(contains("'@type': 'logOut'")));
    expect(method, isNot(contains('deleteLocalAccountId')));
  });

  test('destructive logout revokes Telegram and both backup destinations', () {
    final source = File('lib/auth/account_store.dart').readAsStringSync();
    final start = source.indexOf('Future<void> _removeAccountSession(');
    final end = source.indexOf('Future<int?> _userIdForSlot(', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final method = source.substring(start, end);

    expect(method, contains('revokeICloudRecoveryForAccountId'));
    expect(method, contains('logOutSlotAndWait(slot)'));
    expect(method, contains('deleteLocalAccountId'));
  });

  test('settings logout preserves both backups without server revocation', () {
    final storeSource = File('lib/auth/account_store.dart').readAsStringSync();
    final preserveStart = storeSource.indexOf(
      'Future<void> logOutActivePreservingBackups(',
    );
    final preserveEnd = storeSource.indexOf(
      'Future<void> logOutAccount(',
      preserveStart,
    );
    expect(preserveStart, greaterThanOrEqualTo(0));
    expect(preserveEnd, greaterThan(preserveStart));
    final preserveMethod = storeSource.substring(preserveStart, preserveEnd);
    expect(preserveMethod, contains('backupSlot(slot)'));
    expect(
      preserveMethod,
      contains('removeAccount(slot, auth, allowWithoutBackup: true)'),
    );
    expect(preserveMethod, isNot(contains('logOutSlotAndWait')));
    expect(preserveMethod, isNot(contains('deleteLocalAccountId')));
    expect(storeSource, contains('logOutSlotAndWait(slot)'));

    final tdSource = File('lib/tdlib/td_client.dart').readAsStringSync();
    expect(tdSource, contains('Future<void> logOutSlotAndWait('));
    expect(tdSource, contains('await waiter.future.timeout(timeout)'));

    final settingsSource = File(
      'lib/settings/settings_view.dart',
    ).readAsStringSync();
    expect(settingsSource, contains('logOutActivePreservingBackups'));
    expect(settingsSource, contains('settingsLogOutConfirm'));
    expect(settingsSource, contains('settingsLoggingOut'));
    expect(settingsSource, isNot(contains('_removeFromDevice')));
  });

  test('logout and cloud backup share an account serialization queue', () {
    final backupSource = File(
      'lib/auth/account_backup_service.dart',
    ).readAsStringSync();
    final storeSource = File('lib/auth/account_store.dart').readAsStringSync();
    expect(backupSource, contains('_iCloudAccountOperations'));
    expect(
      'runSerializedICloudAccountOperation'.allMatches(backupSource),
      hasLength(greaterThanOrEqualTo(2)),
    );
    expect(storeSource, contains('runSerializedICloudAccountOperation'));
  });

  test('cloud restore can keep imported recovery slots hidden', () {
    final source = File('lib/tdlib/td_client.dart').readAsStringSync();
    expect(source, contains('bool activate = true'));
    expect(source, contains('if (activate) setActive(newSlot);'));
    expect(source, contains('Future<void> discardTransientSlot(int slot)'));
    expect(
      File('lib/auth/account_backup_service.dart').readAsStringSync(),
      contains("deviceModel: 'Navo Recovery'"),
    );
  });

  test('two-step verification reuses the login password for iCloud', () {
    final backupSource = File(
      'lib/auth/account_backup_service.dart',
    ).readAsStringSync();
    final authSource = File('lib/auth/auth_manager.dart').readAsStringSync();
    final viewSource = File('lib/auth/login_view.dart').readAsStringSync();

    expect(backupSource, contains('completeSessionPassword'));
    expect(authSource, contains('_loginPassword'));
    expect(authSource, contains('finalizeLoginBackup'));
    expect(viewSource, contains('loginBackupToICloud'));
    expect(viewSource, contains('AuthFinalizingLogin'));
    expect(
      File('lib/settings/account_backup_view.dart').readAsStringSync(),
      isNot(contains('_promptForICloudRecoveryPassword')),
    );
    expect(
      backupSource,
      isNot(
        contains(
          'Telegram requires an interactive login before iCloud backup can be enabled',
        ),
      ),
    );
  });

  test('iCloud records use v4 server ids and pending promotion', () {
    final source = File(
      'lib/auth/account_backup_service.dart',
    ).readAsStringSync();
    expect(source, contains('navo.tdlib.session_string.v4'));
    expect(source, contains('serverSessionId'));
    expect(source, contains("'state': 'pending'"));
    expect(source, contains("'promoteRecoverySession'"));
    expect(source, contains("'readRecoverySessionForMaintenance'"));
    expect(source, contains("'getActiveSessions'"));
    expect(source, contains("'terminateSession'"));
    expect(source, contains("'saveRecoveryTombstone'"));
  });

  test('recovery auth keys are exported only after TDLib closes', () {
    final backupSource = File(
      'lib/auth/account_backup_service.dart',
    ).readAsStringSync();
    final tdSource = File('lib/tdlib/td_client.dart').readAsStringSync();

    final closeIndex = backupSource.indexOf('closeSlotAndWait(slot)');
    final exportIndex = backupSource.indexOf(
      'exportSessionStringForSlot',
      closeIndex,
    );
    final importIndex = backupSource.indexOf(
      'verificationSlot = await importICloudRecovery',
      exportIndex,
    );
    expect(closeIndex, greaterThanOrEqualTo(0));
    expect(exportIndex, greaterThan(closeIndex));
    expect(importIndex, greaterThan(exportIndex));
    expect(tdSource, contains('_clientClosedWaiters'));
    expect(tdSource, contains('_closedClientIds'));
    expect(tdSource, contains('await waiter.future.timeout(timeout)'));
    expect(tdSource, contains('await discardTransientSlot(newSlot);'));
  });

  test('background reconciliation never imports the recovery credential', () {
    final source = File(
      'lib/auth/account_backup_service.dart',
    ).readAsStringSync();
    final start = source.indexOf(
      'Future<AccountSessionBackup?> reconcileICloudRecoverySessions(',
    );
    final end = source.indexOf(
      'Future<Map<String, dynamic>> _currentServerSession',
      start,
    );
    final method = source.substring(start, end < 0 ? source.length : end);
    expect(method, contains("'@type': 'getActiveSessions'"));
    expect(method, isNot(contains('importICloudRecovery(')));
  });

  test(
    'device removal preflight validates iCloud from the current session',
    () {
      final source = File(
        'lib/auth/account_backup_service.dart',
      ).readAsStringSync();
      final start = source.indexOf(
        'Future<AccountBackupPreparationResult> prepareSlotForRemoval(',
      );
      final end = source.indexOf(
        'Future<_ExportedAccountSession> _exportSlotSession(',
        start,
      );
      final method = source.substring(start, end);
      expect(method, contains('verifyICloudRecoveryServerSessionForSlot'));
      expect(method, isNot(contains('importICloudRecovery(')));
      expect(method, isNot(contains('listICloudBackups(')));
    },
  );

  test('interrupted cloud restore replacement is persisted and recovered', () {
    final source = File('lib/auth/account_store.dart').readAsStringSync();
    expect(source, contains('_replacementSourceKey'));
    expect(source, contains('_replacementTargetKey'));
    expect(source, contains('_replacementAccountKey'));
    expect(source, contains('_persistSessionReplacement'));
    expect(source, contains('_recoverPendingSessionReplacement'));
    expect(source, contains('_removePendingSessionReplacementSource'));
  });

  test('Apple login steps share one default-on iCloud choice', () {
    final source = File('lib/auth/login_view.dart').readAsStringSync();
    expect(source, contains('bool _iCloudBackupRequested = true'));
    expect('_iCloudBackupChoice(auth)'.allMatches(source), hasLength(5));
    expect(source, contains('loginICloudBackupInfoMessage'));
    expect(source, contains('AuthFinalizingLogin'));
  });

  test('settings mode hides every iCloud control', () {
    final source = File(
      'lib/settings/account_backup_view.dart',
    ).readAsStringSync();
    expect(
      source,
      matches(
        RegExp(
          r'!widget\.showCreateAction\s*&&\s*AccountBackupService\.isICloudPlatformSupported',
        ),
      ),
    );
    expect(source, isNot(contains('_setICloudEnabled')));
    expect(source, isNot(contains('_backupToICloud')));
  });
}
