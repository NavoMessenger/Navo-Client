import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:navo/auth/startup_account_recovery.dart';

void main() {
  const ready = StartupAccountAuthorization.ready;
  const phone = StartupAccountAuthorization.waitPhoneNumber;
  const resumable = StartupAccountAuthorization.resumableLogin;
  const initializing = StartupAccountAuthorization.initializing;

  test('keeps an active Ready account', () {
    final decision = resolveStartupAccount(
      configuredSlots: const [0, 1],
      activeSlot: 1,
      authorizationBySlot: const {0: ready, 1: ready},
    );
    expect(decision.action, StartupAccountRecoveryAction.keepActive);
  });

  test('keeps a resumable active login even when another account is Ready', () {
    final decision = resolveStartupAccount(
      configuredSlots: const [3, 7, 9],
      activeSlot: 9,
      authorizationBySlot: const {3: ready, 7: ready, 9: resumable},
    );
    expect(decision.action, StartupAccountRecoveryAction.keepActive);
    expect(decision.targetSlot, isNull);
    expect(decision.orphanSlot, isNull);
  });

  test(
    'keeps unresolved last-active account while another account is Ready',
    () {
      for (final states in [
        const {3: ready, 9: initializing},
        const {3: ready},
      ]) {
        final decision = resolveStartupAccount(
          configuredSlots: const [3, 9],
          activeSlot: 9,
          authorizationBySlot: states,
        );
        expect(decision.action, StartupAccountRecoveryAction.keepActive);
        expect(decision.targetSlot, isNull);
      }
    },
  );

  test('prefers a Ready pending-return account', () {
    final decision = resolveStartupAccount(
      configuredSlots: const [2, 5, 8],
      activeSlot: 8,
      pendingSlot: 8,
      pendingReturnSlot: 5,
      authorizationBySlot: const {2: ready, 5: ready, 8: phone},
    );
    expect(decision.action, StartupAccountRecoveryAction.removeOrphanLoginSlot);
    expect(decision.targetSlot, 5);
    expect(decision.orphanSlot, 8);
  });

  test('keeps an empty login when no local account is Ready', () {
    final decision = resolveStartupAccount(
      configuredSlots: const [0, 1],
      activeSlot: 1,
      authorizationBySlot: const {0: resumable, 1: phone},
    );
    expect(decision.action, StartupAccountRecoveryAction.stayInLogin);
  });

  test('removes only an unmarked empty phone-number slot', () {
    final empty = resolveStartupAccount(
      configuredSlots: const [0, 4],
      activeSlot: 4,
      authorizationBySlot: const {0: ready, 4: phone},
    );
    final resumableLogin = resolveStartupAccount(
      configuredSlots: const [0, 4],
      activeSlot: 4,
      authorizationBySlot: const {0: ready, 4: resumable},
    );

    expect(empty.action, StartupAccountRecoveryAction.removeOrphanLoginSlot);
    expect(empty.orphanSlot, 4);
    expect(resumableLogin.action, StartupAccountRecoveryAction.keepActive);
    expect(resumableLogin.orphanSlot, isNull);
  });

  test('authorization classifier preserves resumable login states', () {
    for (final type in [
      'authorizationStateWaitCode',
      'authorizationStateWaitEmailAddress',
      'authorizationStateWaitEmailCode',
      'authorizationStateWaitPassword',
      'authorizationStateWaitRegistration',
      'authorizationStateWaitOtherDeviceConfirmation',
    ]) {
      expect(
        startupAuthorizationFromTdlibType(type),
        StartupAccountAuthorization.resumableLogin,
      );
    }
    expect(
      startupAuthorizationFromTdlibType(
        'authorizationStateWaitTdlibParameters',
      ),
      StartupAccountAuthorization.initializing,
    );
    for (final type in [
      'authorizationStateClosing',
      'authorizationStateClosed',
      'futureUnknownState',
      null,
    ]) {
      expect(
        startupAuthorizationFromTdlibType(type),
        StartupAccountAuthorization.initializing,
      );
    }
  });

  test('a later Ready state keeps and enters the persisted account', () {
    final initializingDecision = resolveStartupAccount(
      configuredSlots: const [0, 1],
      activeSlot: 1,
      authorizationBySlot: const {0: ready, 1: initializing},
    );
    final readyDecision = resolveStartupAccount(
      configuredSlots: const [0, 1],
      activeSlot: 1,
      authorizationBySlot: const {0: ready, 1: ready},
    );

    expect(
      initializingDecision.action,
      StartupAccountRecoveryAction.keepActive,
    );
    expect(readyDecision.action, StartupAccountRecoveryAction.keepActive);
  });

  test('late startup result cannot override a newer account intent', () {
    expect(
      startupRecoverySnapshotIsCurrent(
        expectedGeneration: 4,
        currentGeneration: 5,
        expectedActiveSlot: 2,
        currentActiveSlot: 2,
        expectedActiveClientId: 20,
        currentActiveClientId: 20,
      ),
      isFalse,
    );
    expect(
      startupRecoverySnapshotIsCurrent(
        expectedGeneration: 4,
        currentGeneration: 4,
        expectedActiveSlot: 2,
        currentActiveSlot: 3,
        expectedActiveClientId: 20,
        currentActiveClientId: 30,
      ),
      isFalse,
    );
    expect(
      startupRecoverySnapshotIsCurrent(
        expectedGeneration: 4,
        currentGeneration: 4,
        expectedActiveSlot: 2,
        currentActiveSlot: 2,
        expectedActiveClientId: 20,
        currentActiveClientId: 20,
      ),
      isTrue,
    );
  });

  test('auth reload uses finite backoff without a login fallback', () {
    expect(AuthManager.reloadRetryDelays, const [
      Duration(seconds: 1),
      Duration(seconds: 3),
      Duration(seconds: 10),
    ]);
  });
}
