import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/icloud_backup');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('only completed credential verification allows background reuse', () {
    final now = DateTime.now().toUtc();
    ICloudRecoveryMetadata record(
      ICloudRecoveryCredentialState state, {
      int version = 4,
      DateTime? verifiedAt,
    }) => ICloudRecoveryMetadata(
      storageId: '123',
      accountId: '123',
      state: 'canonical',
      createdAt: now,
      serverSessionId: 456,
      formatVersion: version,
      credentialState: state,
      credentialVerifiedAt: verifiedAt,
    );
    expect(
      record(
        ICloudRecoveryCredentialState.invalid,
        verifiedAt: now,
      ).canReuseVerifiedCredential,
      isFalse,
    );
    expect(
      record(
        ICloudRecoveryCredentialState.pending,
        verifiedAt: now,
      ).canReuseVerifiedCredential,
      isFalse,
    );
    expect(
      record(ICloudRecoveryCredentialState.verified).canReuseVerifiedCredential,
      isFalse,
    );
    expect(
      record(
        ICloudRecoveryCredentialState.verified,
        version: 3,
        verifiedAt: now,
      ).canReuseVerifiedCredential,
      isFalse,
    );
    expect(
      record(
        ICloudRecoveryCredentialState.verified,
        verifiedAt: now,
      ).canReuseVerifiedCredential,
      isTrue,
    );
  });

  test('local backup defaults on and iCloud backup defaults off', () async {
    expect(await AccountBackupService.shared.isEnabled, isTrue);
    expect(await AccountBackupService.shared.isICloudEnabled, isFalse);
  });

  test('account cloud operations are serialized by account id', () async {
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final events = <String>[];

    final first = AccountBackupService.shared
        .runSerializedICloudAccountOperation('serialized-account', () async {
          events.add('first-start');
          firstStarted.complete();
          await releaseFirst.future;
          events.add('first-end');
        });
    await firstStarted.future;
    final second = AccountBackupService.shared
        .runSerializedICloudAccountOperation('serialized-account', () async {
          events.add('second-start');
        });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['first-start']);
    releaseFirst.complete();
    await Future.wait([first, second]);
    expect(events, ['first-start', 'first-end', 'second-start']);
  });

  test(
    'iCloud list asks native code to authenticate and decodes sessions',
    () async {
      final calls = <MethodCall>[];
      final bytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 'navo.tdlib.session_string.v1',
            'id': '123',
            'name': 'Example',
            'createdAt': '2026-09-22T10:00:00Z',
            'sessionString': 'test-session',
          }),
        ),
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'isSupported') return true;
        if (call.method == 'getAllSessions') return [bytes];
        return null;
      });

      final backups = await AccountBackupService.shared.listICloudBackups(
        authenticationReason: 'Unlock backups',
      );

      expect(backups, hasLength(1));
      expect(backups.single.id, '123');
      expect(backups.single.sessionString, 'test-session');
      expect(backups.single.kind, AccountBackupKind.localSession);
      expect(calls.map((call) => call.method), [
        'isSupported',
        'getAllSessions',
        'isSupported',
        'getRecoveryMetadata',
      ]);
      expect(calls[1].arguments, {'reason': 'Unlock backups'});
    },
  );

  test(
    'v2 iCloud recovery entries preserve their dedicated-session kind',
    () async {
      final bytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 'navo.tdlib.session_string.v2',
            'id': '456',
            'name': 'Recovery',
            'kind': 'iCloudRecovery',
            'createdAt': '2026-09-23T10:00:00Z',
            'sessionString': 'dedicated-session',
          }),
        ),
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isSupported') return true;
        if (call.method == 'getAllSessions') return [bytes];
        return null;
      });

      final backups = await AccountBackupService.shared.listICloudBackups(
        authenticationReason: 'Unlock backups',
      );

      expect(backups.single.kind, AccountBackupKind.iCloudRecovery);
    },
  );

  test('v3 recovery entries preserve Telegram session metadata', () async {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'navo.tdlib.session_string.v3',
          'id': '789',
          'name': 'Recovery v3',
          'kind': 'iCloudRecovery',
          'createdAt': '2026-09-23T11:00:00Z',
          'verifiedAt': '2026-09-23T11:01:00Z',
          'serverSessionId': 998877,
          'serverLoginDate': 1790142000,
          'transactionId': 'txn-1',
          'sessionString': 'dedicated-session-v3',
        }),
      ),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isSupported') return true;
      if (call.method == 'getAllSessions') return [bytes];
      return null;
    });

    final backup = (await AccountBackupService.shared.listICloudBackups(
      authenticationReason: 'Unlock backups',
    )).single;

    expect(backup.kind, AccountBackupKind.iCloudRecovery);
    expect(backup.serverSessionId, 998877);
    expect(backup.serverLoginDate, 1790142000);
    expect(backup.transactionId, 'txn-1');
    expect(backup.verifiedAt, DateTime.parse('2026-09-23T11:01:00Z'));
  });

  test('v4 metadata marks a recovery credential invalid', () async {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'navo.tdlib.session_string.v4',
          'id': '900',
          'name': 'Recovery v4',
          'kind': 'iCloudRecovery',
          'createdAt': '2026-09-23T12:00:00Z',
          'serverSessionId': 42,
          'sessionString': 'dedicated-session-v4',
          'recoveryState': 'verified',
        }),
      ),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isSupported') return true;
      if (call.method == 'getAllSessions') return [bytes];
      if (call.method == 'getRecoveryMetadata') {
        return <Object?>[
          <String, Object?>{
            'storageId': '900',
            'accountId': '900',
            'state': 'canonical',
            'credentialState': 'invalid',
            'formatVersion': 4,
            'createdAt': '2026-09-23T12:00:00Z',
            'serverSessionId': 42,
          },
        ];
      }
      return null;
    });

    final backup = (await AccountBackupService.shared.listICloudBackups(
      authenticationReason: 'Unlock backups',
    )).single;
    expect(backup.recoveryState, ICloudRecoveryCredentialState.invalid);
  });

  test(
    'cloud deletion targets the cloud channel and passes auth reason',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isSupported') return true;
        calls.add(call);
        if (call.method == 'getRecoveryMetadata') return <Object?>[];
        if (call.method == 'saveRecoveryTombstone') {
          return <String, Object?>{'verified': true, 'synchronizable': true};
        }
        return null;
      });
      final backup = AccountSessionBackup(
        id: '123',
        name: 'Example',
        createdAt: DateTime.utc(2026, 9, 22),
        sizeBytes: 4,
        sessionString: 'test',
      );

      await AccountBackupService.shared.deleteICloudBackup(
        backup,
        authenticationReason: 'Unlock backups',
      );

      expect(calls.map((call) => call.method), [
        'deleteSession',
        'getRecoveryMetadata',
        'saveRecoveryTombstone',
      ]);
      expect(calls.first.arguments, {'id': '123', 'reason': 'Unlock backups'});
    },
  );
}
