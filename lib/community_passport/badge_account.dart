import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/account_store.dart';
import '../components/confirm_dialog.dart';
import '../resource/l10n.dart';
import '../resource/owner_auto_verification.dart';
import '../resource/owner_session_store.dart';
import '../resource/resource_api.dart';
import '../resource/resource_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

/// Bound to the app’s active TDLib instance for this account.
/// The center owns this object. Closing it invalidates outstanding operations.
class BadgeAccount {
  BadgeAccount(AccountSummary account)
    : slot = account.slot,
      name = account.name,
      userId = account.userId,
      client = TdClient.shared.clientId(account.slot) ?? 0;

  Future<List<CommunityBadgeClaim>>? _pendingClaims;
  final _claimsAge = Stopwatch();
  List<CommunityBadgeClaim>? _claims;
  final int slot, client, userId;
  final String name;
  bool _closed = false;
  final _verification = OwnerAutoVerification();

  bool get valid =>
      !_closed &&
      userId > 0 &&
      client != 0 &&
      TdClient.shared.isClientActiveForSlot(slot, client) &&
      TdClient.shared.isClientReady(client);

  void close() {
    _closed = true;
    _claims = null;
    _verification.cancel();
  }

  void check() {
    if (!valid) throw const CommunityPassportException('account_changed');
  }

  Future<Map<String, dynamic>> query(Map<String, dynamic> body) async {
    check();
    final result = await TdClient.shared.queryTo(body, client);
    check();
    if (body['@type'] == 'getMe' && result.int64('id') != userId) {
      throw const CommunityPassportException('account_changed');
    }
    return result;
  }

  Future<void> verify() async {
    await query({'@type': 'getMe'});
  }

  // A detail sheet can reuse this session's recently verified collection for
  // display. Manual refreshes and management checks always read fresh data.
  Future<List<CommunityBadgeClaim>> claims({bool forDisplay = false}) async {
    check();
    final cached = _claims;
    if (forDisplay &&
        cached != null &&
        _claimsAge.elapsed < const Duration(minutes: 1)) {
      return cached;
    }
    return _pendingClaims ??= _fetchClaims().whenComplete(() {
      _pendingClaims = null;
    });
  }

  @protected
  Future<List<CommunityBadgeClaim>> readClaims() =>
      CommunityPassportApi.passport(userId);

  Future<List<CommunityBadgeClaim>> _fetchClaims() async {
    _claims = null;
    final result = await readClaims();
    check();
    _claimsAge
      ..reset()
      ..start();
    return _claims = result;
  }

  Future<Map<String, dynamic>> marketInventory(
    Map<String, dynamic> fields,
  ) async {
    check();
    final result = await CommunityPassportApi.market(userId, 'browse', fields);
    check();
    return result;
  }

  Future<Map<String, dynamic>> portal(
    String operation, [
    Map<String, Object?> fields = const {},
  ]) async {
    check();
    final result = await CommunityPassportApi.portal(userId, operation, fields);
    check();
    return result;
  }

  Future<List<CommunityBadgeWearSlot>> wearSlots() {
    check();
    return CommunityPassportApi.getMyCommunityBadgeWearState(tgUserId: userId);
  }

  Future<BadgeCenterPage> page({
    int? chat,
    required String state,
    String? cursor,
  }) async {
    check();
    return CommunityPassportApi.centerPage(
      userId,
      chat: chat,
      state: state,
      cursor: cursor,
    );
  }

  // Never read or replace the foreground ResourceController's binding challenge.
  Future<bool> authorize({
    bool fresh = false,
    Future<bool> Function(Uri)? manualStart,
  }) async {
    final device = await ResourceController.shared.getOrCreateClientId();
    return _verification.ensure(
      key: (slot, client, manualStart != null),
      manualStart: manualStart,
      expectedUserId: userId,
      isCurrent: () => valid,
      query: query,
      readToken: fresh ? (_) async => null : OwnerSessionStore.token,
      begin: (_, valid) => ResourceApi.startOwnerBinding(clientId: device),
      poll: (code) =>
          ResourceApi.checkOwnerBinding(clientId: device, code: code),
      save: (result, valid) async {
        if (!valid() || result.tgUserId != userId) return false;
        await OwnerSessionStore.save(
          userId,
          result.token!,
          result.refreshToken!,
          result.expiresAt!,
        );
        return valid();
      },
    );
  }

  Future<bool> bind(BuildContext context) async {
    if (!valid) return false;
    // Never open a verification bot using the foreground chat router.
    return authorize(
      fresh: true,
      manualStart: (link) async {
        if (!valid || !context.mounted) return false;
        final copy = await confirmDialog(
          context,
          title: name,
          message: ResourceL10n.bindingSteps,
          confirmText: ResourceL10n.bindingCopyLink,
        );
        if (!copy || !valid || !context.mounted) return false;
        await Clipboard.setData(ClipboardData(text: link.toString()));
        if (!valid || !context.mounted) return false;
        return confirmDialog(
          context,
          title: name,
          message:
              '${ResourceL10n.bindingCopied}\n${ResourceL10n.bindingWaitingHint}',
          confirmText: ResourceL10n.bindingDone,
        );
      },
    );
  }
}

Future<Map<String, dynamic>> badgeAccountMe(BadgeAccount? account, int client) {
  const request = {'@type': 'getMe'};
  return account?.query(request) ?? TdClient.shared.queryTo(request, client);
}

/// Existing non-center routes still require the foreground account.
bool badgeAccountCurrent(BadgeAccount? account, int slot, int client) =>
    account == null
    ? TdClient.shared.isClientActiveForSlot(slot, client)
    : account.slot == slot && account.client == client && account.valid;
