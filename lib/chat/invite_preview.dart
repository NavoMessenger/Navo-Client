import 'dart:async';

import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import 'telegram_link_parser.dart';

typedef InviteQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

/// Use exactly the same native URL at check and join time. In particular,
/// '+' is a path character, not a form-encoded space.
Future<({String url, Map<String, dynamic> info})> checkInvite(
  String raw,
  InviteQuery query,
) async {
  final url = TelegramLinkParser.parse(raw)?.normalizedUrl ?? raw;
  final info = await query({
    '@type': 'checkChatInviteLink',
    'invite_link': url,
  });
  return (url: url, info: info);
}

typedef InviteScope = ({int slot, int clientId, int generation, int chatId});

InviteScope inviteScope(int slot, int clientId, int chatId) => (
  slot: slot,
  clientId: clientId,
  generation: TdClient.shared.recoveryGeneration,
  chatId: chatId,
);

/// A known chat ID can represent temporary preview access. Keep the checked
/// credential in memory only, including when desktop navigation reuses a pane.
class InvitePreviews {
  static final shared = InvitePreviews();
  final _links = <InviteScope, ({String url, bool approval, Timer expiry})>{};

  void forget(InviteScope scope) => _links.remove(scope)?.expiry.cancel();

  void remember(InviteScope scope, String url, {required bool approval}) {
    forget(scope);
    _links[scope] = (
      url: url,
      approval: approval,
      expiry: Timer(const Duration(minutes: 30), () => forget(scope)),
    );
  }

  bool? approval(InviteScope scope) => _links[scope]?.approval;

  /// True means membership. A pending request must not unlock the composer.
  Future<bool> join(InviteScope scope, InviteQuery query) async {
    final preview = _links[scope];
    try {
      await query(
        preview == null
            ? {'@type': 'joinChat', 'chat_id': scope.chatId}
            : {'@type': 'joinChatByInviteLink', 'invite_link': preview.url},
      );
    } on TdError catch (error) {
      if (error.message == 'INVITE_REQUEST_SENT') return false;
      if (error.message != 'USER_ALREADY_PARTICIPANT') rethrow;
    }
    if (_links[scope]?.expiry == preview?.expiry) forget(scope);
    return true;
  }
}

String inviteJoinNotice(Object error) {
  if (error is TdError) {
    if (error.message == 'INVITE_REQUEST_SENT') {
      return AppStringKeys.chatJoinRequestPending;
    }
    if (error.message.startsWith('INVITE_HASH_') ||
        error.message == 'INVITE_LINK_EXPIRED') {
      return AppStringKeys.resourceInviteInvalid;
    }
  }
  return AppStringKeys.topicPostContentActionFailed;
}
