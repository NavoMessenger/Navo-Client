enum StartupAccountAuthorization {
  ready,
  waitPhoneNumber,
  resumableLogin,
  initializing,
}

enum StartupAccountRecoveryAction {
  keepActive,
  switchToReady,
  stayInLogin,
  removeOrphanLoginSlot,
}

class StartupAccountRecoveryDecision {
  const StartupAccountRecoveryDecision({
    required this.action,
    this.targetSlot,
    this.orphanSlot,
  });

  final StartupAccountRecoveryAction action;
  final int? targetSlot;
  final int? orphanSlot;
}

bool startupRecoverySnapshotIsCurrent({
  required int expectedGeneration,
  required int currentGeneration,
  required int expectedActiveSlot,
  required int currentActiveSlot,
  required int? expectedActiveClientId,
  required int? currentActiveClientId,
}) =>
    expectedGeneration == currentGeneration &&
    expectedActiveSlot == currentActiveSlot &&
    expectedActiveClientId != null &&
    expectedActiveClientId == currentActiveClientId;

StartupAccountAuthorization startupAuthorizationFromTdlibType(String? type) {
  return switch (type) {
    'authorizationStateReady' => StartupAccountAuthorization.ready,
    'authorizationStateWaitPhoneNumber' =>
      StartupAccountAuthorization.waitPhoneNumber,
    'authorizationStateWaitPremiumPurchase' ||
    'authorizationStateWaitCode' ||
    'authorizationStateWaitEmailAddress' ||
    'authorizationStateWaitEmailCode' ||
    'authorizationStateWaitPassword' ||
    'authorizationStateWaitRegistration' ||
    'authorizationStateWaitOtherDeviceConfirmation' =>
      StartupAccountAuthorization.resumableLogin,
    // WaitTdlibParameters, Closing, Closed, unknown future TDLib states and a
    // getAuthorizationState timeout all mean that startup has not established
    // that this saved account is logged out. Preserve the user's last active
    // account until TDLib publishes a conclusive state.
    _ => StartupAccountAuthorization.initializing,
  };
}

/// Chooses the deterministic startup account without touching TDLib or prefs.
///
/// A saved account backup is deliberately not an input: backups are restored
/// only after an explicit user action and never participate in cold-start
/// account selection.
StartupAccountRecoveryDecision resolveStartupAccount({
  required List<int> configuredSlots,
  required int activeSlot,
  required Map<int, StartupAccountAuthorization> authorizationBySlot,
  int? pendingSlot,
  int? pendingReturnSlot,
}) {
  final activeAuthorization =
      authorizationBySlot[activeSlot] ??
      StartupAccountAuthorization.initializing;
  if (activeAuthorization == StartupAccountAuthorization.ready) {
    return const StartupAccountRecoveryDecision(
      action: StartupAccountRecoveryAction.keepActive,
    );
  }

  if (activeAuthorization == StartupAccountAuthorization.initializing ||
      activeAuthorization == StartupAccountAuthorization.resumableLogin) {
    return const StartupAccountRecoveryDecision(
      action: StartupAccountRecoveryAction.keepActive,
    );
  }

  final readySlots = configuredSlots
      .where(
        (slot) =>
            slot != activeSlot &&
            authorizationBySlot[slot] == StartupAccountAuthorization.ready,
      )
      .toList(growable: false);
  if (readySlots.isEmpty) {
    return const StartupAccountRecoveryDecision(
      action: StartupAccountRecoveryAction.stayInLogin,
    );
  }

  final target =
      pendingReturnSlot != null && readySlots.contains(pendingReturnSlot)
      ? pendingReturnSlot
      : readySlots.first;
  // Only WaitPhoneNumber proves that the selected slot is an empty login. A
  // pending slot in a resumable or initializing state must remain available.
  if (activeAuthorization == StartupAccountAuthorization.waitPhoneNumber) {
    return StartupAccountRecoveryDecision(
      action: StartupAccountRecoveryAction.removeOrphanLoginSlot,
      targetSlot: target,
      orphanSlot: activeSlot,
    );
  }
  return StartupAccountRecoveryDecision(
    action: StartupAccountRecoveryAction.switchToReady,
    targetSlot: target,
  );
}
