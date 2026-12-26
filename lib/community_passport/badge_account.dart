import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/account_store.dart';
import '../chat/chat_picker_search.dart';
import '../components/confirm_dialog.dart';
import '../resource/l10n.dart';
import '../resource/owner_auto_verification.dart';
import '../resource/owner_session_store.dart';
import '../resource/resource_api.dart';
import '../resource/resource_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

/// Bound to a live TDLib instance, not just a reusable numeric account slot.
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
      TdClient.shared.clientId(slot) == client &&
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

  Future<void> requireOwner(int chatId) async {
    await verify();
    final member = await query({
      '@type': 'getChatMember',
      'chat_id': chatId,
      'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
    });
    if (member.obj('status')?.type != 'chatMemberStatusCreator') {
      throw const CommunityPassportException('owner_required');
    }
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

class BadgeCommunity {
  const BadgeCommunity(this.id, this.title, this.username, this.channel);
  final int id;
  final String title, username;
  final bool channel;

  bool matches(String filter, bool? byChannel) {
    final q = filter.trim().toLowerCase().replaceFirst(RegExp('^@'), '');
    return (byChannel == null || channel == byChannel) &&
        (title.toLowerCase().contains(q) || username.toLowerCase().contains(q));
  }

  static Future<BadgeCommunity?> read(PickerQuery query, int id) async {
    final chat = await query({'@type': 'getChat', 'chat_id': id});
    final type = chat.obj('type');
    if (type == null || chat.boolean('is_direct_messages_group') == true) {
      return null;
    }
    final basic = type.type == 'chatTypeBasicGroup';
    if (!basic && type.type != 'chatTypeSupergroup') return null;
    final key = basic ? 'basic_group_id' : 'supergroup_id';
    final groupId = type.int64(key);
    if (groupId == null) return null;
    final group = await query({
      '@type': basic ? 'getBasicGroup' : 'getSupergroup',
      key: groupId,
    });
    if (group.obj('status')?.type != 'chatMemberStatusCreator' ||
        group.obj('status')?.boolean('is_member') == false ||
        group.boolean('is_direct_messages_group') == true ||
        (basic && (group.int64('upgraded_to_supergroup_id') ?? 0) != 0)) {
      return null;
    }
    return BadgeCommunity(
      id,
      chat.str('title') ?? '',
      basic ? '' : TDParse.primaryUsername(group),
      type.boolean('is_channel') == true,
    );
  }
}

/// Never infer an empty account from one page with no eligible communities.
Future<void> scanBadgeCommunities(
  PickerQuery read, {
  required bool Function() current,
  required void Function(List<BadgeCommunity>) append,
}) async {
  final seen = <int>{};
  bool failed = false;
  Future<void> hydrate(List<int> values) async {
    final ids = values.where(seen.add).toList();
    for (var i = 0; i < ids.length && current(); i += 8) {
      final batch = await Future.wait(
        ids.skip(i).take(8).map((id) async {
          try {
            return await BadgeCommunity.read(read, id);
          } catch (_) {
            failed = true;
            return null;
          }
        }),
      );
      final owners = batch.whereType<BadgeCommunity>().toList();
      if (current() && owners.isNotEmpty) append(owners);
    }
  }

  await Future.wait(
    ['chatListMain', 'chatListArchive'].map((list) async {
      var count = 0;
      try {
        while (current()) {
          final page = await pickerChatPage(
            read,
            list,
            count + 64,
            previousCount: count,
          );
          await hydrate(page.ids);
          if (!page.more) break;
          if (page.ids.length <= count) {
            failed = true;
            break;
          }
          count = page.ids.length;
        }
      } catch (_) {
        failed = true;
      }
    }),
  );
  if (current() && failed) {
    throw const CommunityPassportException('owner_check_failed');
  }
}
