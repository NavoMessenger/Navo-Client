import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

const botRightLabels = {
  'can_manage_chat': 'chatAdminRightManageChat',
  'can_change_info': 'botPermChangeInfo',
  'can_post_messages': 'chatAdminRightPostMessages',
  'can_edit_messages': 'chatAdminRightEditMessages',
  'can_delete_messages': 'chatAdminRightDeleteMessages',
  'can_invite_users': 'chatAdminRightInviteUsers',
  'can_restrict_members': 'chatAdminRightBanUsers',
  'can_pin_messages': 'botPermPinMessages',
  'can_manage_topics': 'chatAdminRightManageTopics',
  'can_promote_members': 'chatAdminRightAddAdmins',
  'can_manage_video_chats': 'botPermManageVideoChats',
  'can_post_stories': 'chatAdminRightPostStories',
  'can_edit_stories': 'chatAdminRightEditStories',
  'can_delete_stories': 'chatAdminRightDeleteStories',
  'can_manage_direct_messages': 'chatAdminRightManageDirectMessages',
  'can_manage_tags': 'chatAdminsCustomTitle',
  'can_send_welcome_messages': 'chatAdminRightManageWelcome',
  'is_anonymous': 'chatAdminRightAnonymous',
};

typedef BotGrant = ({bool invite, Set<String> held, Set<String> added});

// TDLib's only_check deliberately skips membership and promotion. Never
// default to the unrelated "add an administrator" form's checked rights.
BotGrant botGrant(
  TdObject spec,
  TdObject me,
  TdObject bot,
  TdObject permissions,
) {
  const creator = 'chatMemberStatusCreator',
      admin = 'chatMemberStatusAdministrator',
      member = 'chatMemberStatusMember';
  final owner = me.type == creator && me['is_member'] == true;
  final mine = me.obj('rights') ?? {};
  final present = switch (bot.type) {
    admin || member => true,
    'chatMemberStatusRestricted' => bot['is_member'] == true,
    'chatMemberStatusLeft' => false,
    _ => throw StateError('Bot membership unavailable'),
  };
  final requested = spec.obj('bot_administrator_rights');
  Set<String> flags(TdObject r) => {
    for (final e in r.entries)
      if (e.value == true) e.key,
  };
  final held = bot.type == admin
      ? flags(bot.obj('rights') ?? (throw StateError('Missing rights')))
      : <String>{};
  final added = requested == null
      ? <String>{}
      : ({...flags(requested), 'can_manage_chat'}..removeAll(held));
  if (!botRightLabels.keys.toSet().containsAll({...added, ...held}))
    throw StateError('Unknown rights');
  final invite =
      !present && (spec['bot_is_member'] == true || requested != null);
  if (added.isNotEmpty) {
    if (bot.type == admin && !owner && bot['can_be_edited'] != true)
      throw StateError('Cannot edit admin');
    if (!owner &&
        (me.type != admin ||
            mine['can_promote_members'] != true ||
            added.any((k) => mine[k] != true)))
      throw StateError('Cannot grant requested rights');
  } else if (invite &&
      !owner &&
      !(me.type == admin && mine['can_invite_users'] == true) &&
      !(me.type == member && permissions['can_invite_users'] == true) &&
      !(me.type == 'chatMemberStatusRestricted' &&
          me['is_member'] == true &&
          me.obj('permissions')?['can_invite_users'] == true)) {
    throw StateError('Cannot invite bot');
  }
  return (invite: invite, held: held, added: added);
}

Future<bool> confirmBotShare({
  required Future<String> Function() check,
  required Future<bool> Function(String) confirm,
  required Future<void> Function() submit,
}) async {
  final original = await check();
  if (!await confirm(original)) return false;
  if (original != await check()) throw StateError('Authorization changed');
  await submit();
  return true;
}

String botRightsSummary(BotGrant grant, {required bool channel}) {
  String label(String k) => AppStrings.t(switch (k) {
    'can_change_info' when channel => 'chatAdminRightEditChannelInfo',
    'can_manage_chat' when channel => 'botPermManageChat',
    _ => botRightLabels[k]!,
  });
  return [
    if (grant.invite) AppStrings.t('botInviteRequired'),
    if (grant.held.isNotEmpty) AppStrings.t('botGrantedRights'),
    for (final key in botRightLabels.keys)
      if (grant.held.contains(key)) '• ${label(key)}',
    if (grant.added.isNotEmpty) AppStrings.t('botNewRights'),
    for (final key in botRightLabels.keys)
      if (grant.added.contains(key)) '+ ${label(key)}',
  ].join('\n');
}

// Request keyboard fields are scalar values or nested administrator rights.
bool sameBotRequest(TdObject? a, TdObject b) {
  if (a == null || a.length != b.length) return false;
  for (final key in b.keys) {
    if (!a.containsKey(key)) return false;
    final child = b.obj(key);
    if (child == null ? a[key] != b[key] : !sameBotRequest(a.obj(key), child))
      return false;
  }
  return true;
}

bool matchesBotShare(
  TdObject message, {
  required int chat,
  required int button,
  required Set<int> targets,
  required bool sharingChat,
  required int after,
}) {
  final c = message.obj('content');
  if (targets.isEmpty ||
      message.int64('chat_id') != chat ||
      (message.int64('id') ?? 0) <= after ||
      message['is_outgoing'] != true ||
      message.obj('sending_state') != null ||
      message.obj('forward_info') != null ||
      c == null ||
      c.integer('button_id') != button)
    return false;
  if (sharingChat)
    return c.type == 'messageChatShared' &&
        targets.length == 1 &&
        c.obj('chat')?.int64('chat_id') == targets.single;
  final users = c.objects('users');
  return c.type == 'messageUsersShared' &&
      users != null &&
      users.length == targets.length &&
      users.map((u) => u.int64('user_id')).toSet().containsAll(targets);
}

typedef BotShareKey = ({
  int slot,
  int client,
  int account,
  int chat,
  int source,
  int button,
});

/// Keep ambiguous grants across composer disposal and switching away and
/// back to this account. A different TDLib session cannot consume a receipt.
final class BotShareAttempt {
  BotShareAttempt._(this.key);

  final BotShareKey key;
  static final _busy = <BotShareKey>{};
  static final _uncertain =
      <BotShareKey, ({Set<int> targets, bool sharingChat, int after})>{};
  bool _finished = false;

  // Acquire synchronously before opening any picker or authorization dialog.
  static BotShareAttempt? acquire(BotShareKey key) =>
      _busy.add(key) ? BotShareAttempt._(key) : null;

  bool get pending => _uncertain.containsKey(key);

  Future<void> submit({
    required Set<int> targets,
    required bool sharingChat,
    required int after,
    required Future<void> Function() send,
  }) async {
    if (_finished || pending) throw StateError('Unresolved bot share');
    _uncertain[key] = (
      targets: Set<int>.unmodifiable(targets),
      sharingChat: sharingChat,
      after: after,
    );
    try {
      await send();
      _uncertain.remove(key);
    } on TdError catch (e) {
      if (e.code >= 400 && e.code < 500 && e.code != 408) {
        _uncertain.remove(key);
      }
      rethrow;
    }
  }

  bool acceptReceipt(TdObject message) {
    final request = _uncertain[key];
    if (_finished ||
        request == null ||
        !matchesBotShare(
          message,
          chat: key.chat,
          button: key.button,
          targets: request.targets,
          sharingChat: request.sharingChat,
          after: request.after,
        )) {
      return false;
    }
    _uncertain.remove(key);
    return true;
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    _busy.remove(key);
  }
}
