part of 'community_passport_views.dart';

bool isTransferId(String? id) =>
    id != null &&
    RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$').hasMatch(id);

/// Private chat delivery never grants receipt rights. No badge metadata,
/// account IDs or wallet details are placed in the public link preview.
Uri badgeInviteLink(String id) {
  final origin = badgeTestnetOrigin;
  if (origin == null || !isTransferId(id)) {
    throw const CommunityPassportException('invalid_input');
  }
  return origin.replace(path: '/invite', fragment: id);
}

const _giftBot = 'hisou_bot';
const _giftApp = 'nft';

Future<int?> _giftBotId(BadgeAccount account) async {
  final chat = await account.query({
    '@type': 'searchPublicChat',
    'username': _giftBot,
  });
  final type = chat.obj('type');
  final bot = type?.int64('user_id');
  if (!account.valid ||
      type?.type != 'chatTypePrivate' ||
      bot == null ||
      bot <= 0) {
    return null;
  }
  return bot;
}

/// Telegram owns the permission. Only remember a decision to skip the
/// prompt, by user ID (never by reusable slot), until explicitly retried.
Future<bool> enableGiftNotifications(
  BadgeAccount account, {
  required Future<bool> Function() ask,
  bool manual = false,
}) async {
  if (badgeTestnetOrigin == null || !account.valid) return false;
  final key = 'navo.ton.testnet.skipBotPrompt.${account.userId}';
  try {
    final prefs = await SharedPreferences.getInstance();
    if (!manual && prefs.getBool(key) == true) return false;
    final bot = await _giftBotId(account).timeout(const Duration(seconds: 4));
    if (bot == null || !account.valid) return false;
    Future<void> request(String method) async {
      final result = await account
          .query({'@type': method, 'bot_user_id': bot})
          .timeout(const Duration(seconds: 4));
      if (result.type != 'ok') throw StateError('Permission unavailable');
    }

    try {
      await request('canBotSendMessages');
    } on TdError catch (error) {
      if (error.code != 404 || !account.valid) return false;
      final granted = await ask();
      if (!account.valid) return false;
      if (!granted) {
        await prefs.setBool(key, true);
        return false;
      }
      await account.verify();
      if (!account.valid) return false;
      await request('allowBotToSendMessages');
    }
    if (prefs.containsKey(key)) await prefs.remove(key);
    return account.valid;
  } catch (_) {
    // A blocked bot or a transient Telegram failure must not block a gift.
    return false;
  }
}

Uri badgeMiniAppLink(String id) {
  badgeInviteLink(id); // Enforce the same testnet gate and opaque ID format.
  return Uri.https('t.me', '/$_giftBot/$_giftApp', {'startapp': id});
}

/// Check registration on the sender's own slot without launching the app,
/// requesting write access or disclosing the invitation to the bot.
Future<bool> badgeDirectInviteAvailable(BadgeAccount account) async {
  if (!account.valid || badgeTestnetOrigin == null) return false;
  Future<bool> lookup() async {
    final bot = await _giftBotId(account);
    if (bot == null) return false;
    final found = await account.query({
      '@type': 'searchWebApp',
      'bot_user_id': bot,
      'web_app_short_name': _giftApp,
    });
    return account.valid &&
        found.type == 'foundWebApp' &&
        found.obj('web_app')?.str('short_name')?.toLowerCase() == _giftApp;
  }

  try {
    return await lookup().timeout(const Duration(seconds: 3));
  } catch (_) {
    return false;
  }
}

String badgeInviteMessage(String id, {bool direct = true}) => direct
    ? badgeTonText(
        '🎁 我送你一枚 Navo NFT 徽章\n点击在 Telegram 内免费接收 · TON 测试网\n${badgeMiniAppLink(id)}',
        '🎁 A Navo NFT badge for you\nTap to accept for free in Telegram · TON Testnet\n${badgeMiniAppLink(id)}',
      )
    : badgeTonText(
        '🎁 我送你一枚 Navo NFT 徽章\n仅限你的 Telegram 账号接收。无需安装 Navo，接收免费。\nTON 测试网 · 请在邀请到期前打开\n${badgeInviteLink(id)}',
        '🎁 A Navo NFT badge for you\nOnly your Telegram account can accept. Free to receive, no Navo install needed.\nTON Testnet · Open before the invitation expires\n${badgeInviteLink(id)}',
      );

bool badgeTransferChatAllowed(ChatSummary chat, int self) =>
    chat.kind == ChatKind.privateChat &&
    !chat.isSavedMessages &&
    !chat.peerIsBot &&
    !chat.peerIsDeleted &&
    !chat.isMtprotoProxySponsored &&
    chat.id > 0 &&
    chat.id != self &&
    (chat.peerUserId == null || chat.peerUserId == chat.id);

Future<Map<String, dynamic>> _transferUser(
  BadgeAccount account,
  int peer,
) async {
  if (peer <= 0 || peer == account.userId) {
    throw const CommunityPassportException('invalid_peer');
  }
  final user = await account.query({'@type': 'getUser', 'user_id': peer});
  if (!account.valid) throw const CommunityPassportException('account_changed');
  if (user.int64('id') != peer || user.obj('type')?.type != 'userTypeRegular') {
    throw const CommunityPassportException('invalid_peer');
  }
  return user;
}

Future<void> sendBadgeInviteMessage(
  BadgeAccount account,
  int peer,
  String id, {
  required bool direct,
  required Future<bool> Function() stillPending,
  required bool Function() isCurrent,
}) async {
  final message = badgeInviteMessage(id, direct: direct);
  void check() {
    if (!account.valid || !isCurrent()) {
      throw const CommunityPassportException('account_changed');
    }
  }

  check();
  if (peer <= 0 || peer == account.userId) {
    throw const CommunityPassportException('invalid_peer');
  }
  await account.verify();
  check();
  await _transferUser(account, peer);
  check();
  final allowed = await account.query({
    '@type': 'canSendMessageToUser',
    'user_id': peer,
    'only_local': false,
  });
  check();
  if (allowed.type != 'canSendMessageToUserResultOk') {
    throw CommunityPassportException(
      allowed.type == 'canSendMessageToUserResultUserHasPaidMessages'
          ? 'invite_paid'
          : 'invite_failed',
    );
  }
  final chat = await account.query({
    '@type': 'createPrivateChat',
    'user_id': peer,
    'force': false,
  });
  check();
  final chatId = chat.int64('id');
  if (chatId == null ||
      chatId == 0 ||
      chat.obj('type')?.type != 'chatTypePrivate' ||
      chat.obj('type')?.int64('user_id') != peer) {
    throw const CommunityPassportException('invalid_peer');
  }
  if (!await stillPending()) throw const CommunityPassportException('changed');
  check();
  final result = await account.query({
    '@type': 'sendMessage',
    'chat_id': chatId,
    'input_message_content': {
      '@type': 'inputMessageText',
      'clear_draft': false,
      'text': {
        '@type': 'formattedText',
        'text': message,
        'entities': <Object>[],
      },
      'link_preview_options': {
        '@type': 'linkPreviewOptions',
        // Telegram may show the bot's unrelated directory preview.
        'is_disabled': direct,
      },
    },
  });
  check();
  if (result.type != 'message' ||
      result.int64('chat_id') != chatId ||
      result.obj('sending_state')?.type == 'messageSendingStateFailed') {
    throw const CommunityPassportException('invite_failed');
  }
}

Future<void> openBadgeTransfers(
  BuildContext context, {
  BadgeAccount? account,
  String? focus,
  CommunityBadgeClaim? claim,
}) async {
  if (badgeTestnetOrigin == null || (focus != null && !isTransferId(focus))) {
    return;
  }
  final active = context.read<AccountStore?>()?.activeSummary;
  final owner = account ?? (active == null ? null : BadgeAccount(active));
  if (owner == null || !owner.valid) {
    showToast(
      context,
      badgeTonText('请先登录收发徽章的账号', 'Sign in to your badge account first.'),
    );
    return;
  }
  try {
    await NavoRouter.pushPage<void>(
      context,
      _Transfers(account: owner, focus: focus, claim: claim),
    );
  } finally {
    if (account == null) owner.close();
  }
}

class BadgeTransfersEntry extends StatelessWidget {
  const BadgeTransfersEntry({
    super.key,
    required this.account,
    required this.onReturn,
  });
  final BadgeAccount account;
  final Future<void> Function() onReturn;
  @override
  Widget build(BuildContext context) {
    final inbox = BadgeNftInbox.shared;
    return ListenableBuilder(
      listenable: inbox,
      builder: (context, _) {
        final count = inbox
            .unread(account.userId)
            .where((key) => key.startsWith('transfer:'))
            .length;
        return TextButton.icon(
          icon: count == 0
              ? const Icon(Icons.swap_horiz_rounded)
              : Badge.count(count: count),
          label: Text(badgeTonText('转赠记录', 'Transfers')),
          onPressed: () async {
            await openBadgeTransfers(context, account: account);
            if (context.mounted && account.valid) await onReturn();
          },
        );
      },
    );
  }
}

typedef _RowData = Map<String, dynamic>;

class _Transfers extends StatefulWidget {
  const _Transfers({required this.account, this.focus, this.claim});
  final BadgeAccount account;
  final String? focus;
  final CommunityBadgeClaim? claim;
  @override
  State<_Transfers> createState() => _TransfersState();
}

class _TransfersState extends State<_Transfers> {
  BadgeAccount get account => widget.account;
  bool get current => mounted && account.valid;
  List<_RowData> records = [], rules = [];
  final names = <int, Future<String>>{};
  bool _preparingInvite = false;
  bool busy = false,
      loaded = false,
      linked = false,
      initial = true,
      choose = false;
  String? issue, focus, checking;
  int tab = 0;
  Timer? followUp, progress;
  BadgeWallet unlinkedWallet = const BadgeWallet();
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    focus = widget.focus;
    choose = widget.claim != null;
    lifecycle = AppLifecycleListener(
      onInactive: () => progress?.cancel(),
      onResume: () {
        if (checking != null && !busy && current) {
          unawaited(_reload());
        } else {
          _watchOutgoing();
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current) unawaited(_reload());
    });
  }

  @override
  void dispose() {
    followUp?.cancel();
    progress?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  Future<String> _name(int peer) => names.putIfAbsent(peer, () async {
    try {
      final user = await account.query({'@type': 'getUser', 'user_id': peer});
      if (user.int64('id') == peer) {
        final label = TDParse.userName(user);
        if (label.trim().isNotEmpty) return '$label · ID $peer';
      }
    } catch (_) {}
    return 'ID $peer';
  });

  Future<void> _run(Future<void> Function() action) async {
    if (!current || busy) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      await action();
    } catch (e) {
      if (!current) return;
      final code = e is CommunityPassportException ? e.code : '';
      if (code == 'identity_required' ||
          code == 'unauthorized' ||
          code == 'identity_expired') {
        setState(() {
          issue = 'auth';
          loaded = false;
          records = [];
          rules = [];
        });
      } else {
        final msg = switch (code) {
          'invite_paid' => badgeTonText(
            '对方要求付费私聊，未发送或扣费。可复制邀请链接。',
            'Paid chat. No message sent or Stars spent. Copy the link instead.',
          ),
          'invite_failed' => badgeTonText(
            '未确认发送成功，请检查私聊或复制邀请链接。',
            'Delivery not confirmed. Check the chat or copy the invitation link.',
          ),
          'bind_first' => badgeTonText(
            '请先绑定接收钱包',
            'Link your receiving wallet first.',
          ),
          'already_pending' => badgeTonText(
            '此编号已有转赠，请先查看发出的记录',
            'Check the existing outgoing transfer for this serial.',
          ),
          'not_holder' => badgeTonText(
            '请确认当前账号绑定了持有这枚 NFT 的钱包',
            'Link the wallet holding this NFT to this account.',
          ),
          'rate_limit' => badgeTonText(
            '邀请过于频繁，请稍后再试',
            'Too many invitations. Try later.',
          ),
          'reminder_limit' => badgeTonText(
            '每 24 小时可提醒一次，最多两次',
            'One reminder per 24 hours, two per invitation.',
          ),
          'unavailable' || 'invalid_peer' => badgeTonText(
            '暂时无法向此人转赠',
            'This recipient is unavailable.',
          ),
          'changed' || 'transfer_changed' => badgeTonText(
            '地址或状态已变化，请刷新后重新确认',
            'Details changed. Refresh and review again.',
          ),
          _ => _friendlyError(e),
        };
        if (!loaded) {
          setState(() => issue = msg);
        } else {
          if (mounted) showToast(context, msg);
        }
        if (loaded &&
            [
              'changed',
              'already_pending',
              'unavailable',
              'not_holder',
            ].contains(code)) {
          try {
            await _read();
          } catch (_) {}
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _reload({bool verify = false, String? retryProof}) async {
    await _run(() async {
      await account.verify();
      if (verify) {
        final ok = await account.authorize(fresh: true);
        if (!mounted || !current) return;
        if (!ok && !await account.bind(context)) {
          issue = 'auth';
          return;
        }
      }
      if (!current) return;
      final proof = retryProof ?? checking;
      checking = null;
      if (proof != null) {
        try {
          final preview = widget.claim?.publicToken == proof
              ? widget.claim!
              : await CommunityPassportApi.claimPreview(
                  proof,
                  recordView: false,
                );
          if (current) await BadgeNftSync.refresh(preview);
        } catch (_) {
          /* The inbox remains authoritative until chain reconciliation. */
        }
      }
      if (current) await _read();
      if (current &&
          proof != null &&
          retryProof == null &&
          records.any(
            (r) =>
                r['proof'] == proof &&
                (r['state'] == 'submitted' || r['state'] == 'signing'),
          )) {
        followUp?.cancel();
        followUp = Timer(const Duration(seconds: 7), () {
          if (current && !busy && checking == null) {
            unawaited(_reload(retryProof: proof));
          }
        });
      }
    });
    if (current && loaded && initial) {
      initial = false;
      if (choose && linked) await _pick();
    }
  }

  String _key(_RowData r) => 'transfer:${r["state"]}:${r["revision"]}';
  void _ack() {
    if (tab == 2 || !current) return;
    final inbox = BadgeNftInbox.shared;
    // The user can open an invitation before the next banner poll.
    inbox.opened(account.userId, {
      for (final r in records)
        if (r['manual'] != true &&
            (tab == 1
                ? r['outgoing'] == true &&
                      (r['state'] == 'ready' || r['state'] == 'declined')
                : r['outgoing'] != true &&
                      (r['state'] == 'invited' || r['state'] == 'binding')))
          _key(r),
    });
  }

  Widget _segment(String title, bool sent) {
    final pending = BadgeNftInbox.shared.unread(account.userId);
    final dot = records.any(
      (r) => (r['outgoing'] == true) == sent && pending.contains(_key(r)),
    );
    return Badge(isLabelVisible: dot, child: Text(title));
  }

  Future<void> _read() async {
    final data = await CommunityPassportApi.transfer(account.userId, 'list');
    if (!current) return;
    final rows = (data['records'] as List).cast<_RowData>().toList();
    if (data['linked'] != true &&
        initial &&
        (choose ||
            rows.any(
              (r) => r['state'] == 'binding' && r['outgoing'] != true,
            ))) {
      try {
        unlinkedWallet = await CommunityPassportApi.wallet(account.userId);
      } catch (_) {
        /* Wallet linking remains available after a network failure. */
      }
      if (!current) return;
    }
    final highlighted = rows.where((r) => r['id'] == focus).firstOrNull;
    if (highlighted != null) {
      rows.remove(highlighted);
      rows.insert(0, highlighted);
    }
    if (initial) {
      final keys = BadgeNftInbox.shared.unread(account.userId);
      final first =
          highlighted ??
          rows.where((r) => keys.contains(_key(r))).firstOrNull ??
          rows.firstOrNull;
      tab = choose || first?['outgoing'] == true ? 1 : 0;
    }
    setState(() {
      linked = data['linked'] == true;
      records = rows;
      rules = (data['rules'] as List? ?? []).cast<_RowData>();
      loaded = true;
    });
    _ack();
    _watchOutgoing();
  }

  Future<void> _pick() async {
    final claim = widget.claim;
    if (!current || busy || claim == null) return;
    final chat = await NavoRouter.pushPage<ChatSummary>(
      context,
      ChatPickerView(
        title: badgeTonText('选择接收人', 'Choose recipient'),
        chatFilter: (chat) => badgeTransferChatAllowed(chat, account.userId),
      ),
    );
    if (chat == null ||
        !current ||
        !badgeTransferChatAllowed(chat, account.userId)) {
      return;
    }
    final peer = chat.id;
    var resolved = false;
    await _run(() async {
      final user = await _transferUser(account, peer);
      if (!current) return;
      final username = TDParse.allActiveUsernames(user).firstOrNull;
      final display = TDParse.userName(user).trim();
      names[peer] = Future.value(
        [
          display.isEmpty ? chat.title : display,
          if (username != null) '@$username',
          'ID $peer',
        ].join(' · '),
      );
      resolved = true;
    });
    if (current && resolved && widget.claim?.id == claim.id) {
      await _create(
        peer,
        claim.id,
        '${claim.campaign.badgeTitle} #${claim.serialNumber}',
      );
    }
  }

  // Granting ongoing wallet access is independent of a one-off gift.
  Future<void> _pickTrustedContact() async {
    if (!current || busy) return;
    final person = await NavoRouter.pushPage<Contact>(
      context,
      Builder(
        builder: (pickerContext) => ContactPickerView(
          title: '${account.name} · ${badgeTonText("选择联系人", "Choose contact")}',
          query: account.query,
          singlePerson: true,
          excludeUserIds: {account.userId},
          onDone: (people) {
            if (people.length == 1 && account.valid && pickerContext.mounted) {
              Navigator.pop(pickerContext, people.single);
            }
          },
        ),
      ),
    );
    if (person == null || !current) return;
    names[person.id] = Future.value(
      '${person.name} ${person.usernameLabel} · ID ${person.id}',
    );
    await _rule('allow', person.id);
  }

  Future<void> _create(int peer, String claim, String title) async {
    final name = await _name(peer);
    if (!mounted ||
        !current ||
        !await confirmDialog(
          context,
          title: badgeTonText('发起转赠？', 'Start transfer?'),
          message:
              '$title\n${account.name} → $name\n\n${badgeTonText("未获授权时会创建 72 小时有效的站内邀请，下一步可选择私聊发送。签名前不扣费。", "Without prior consent a 72-hour invitation is created. Choose whether to send it in chat next. No charge until you sign.")}',
          confirmText: badgeTonText('继续', 'Continue'),
        )) {
      return;
    }
    _RowData? ready, invited;
    await _run(() async {
      await _offerNotifications();
      if (!current) return;
      await _transferUser(account, peer);
      if (!current) return;
      final data = await CommunityPassportApi.transfer(
        account.userId,
        'create',
        peer: peer,
        claimId: claim,
      );
      if (!current) return;
      final row = (data['records'] as List).single as _RowData;
      focus = row['id'] as String;
      tab = 1;
      choose = false;
      await _read();
      invited = records
          .where(
            (r) =>
                r['id'] == focus &&
                (r['state'] == 'invited' || r['state'] == 'binding'),
          )
          .firstOrNull;
      ready = records
          .where((e) => e['id'] == focus && e['state'] == 'ready')
          .firstOrNull;
    });
    if (ready != null && current) await _act('launch', ready!);
    if (invited != null && current) await _shareInvite(invited!);
  }

  Future<void> _rule(String action, [int? peer]) async {
    final label = peer == null ? '' : await _name(peer);
    final msg = switch (action) {
      'allow' => badgeTonText(
        '允许此联系人在发起转赠时直接获取你当前绑定的钱包地址。公开地址可能关联链上历史。',
        'This contact may see your linked address when sending an NFT. Public addresses may reveal wallet history.',
      ),
      'block' => badgeTonText(
        '拒绝此人的待处理邀请并屏蔽后续邀请。',
        'Decline pending requests from this sender and block new ones.',
      ),
      'close' => badgeTonText(
        '拒绝所有待处理邀请并停止接收新邀请。',
        'Decline all pending invitations and stop new ones.',
      ),
      'ask' => badgeTonText(
        '恢复逐次询问，待处理转赠也需要重新同意。',
        'Ask each time, including for pending transfers.',
      ),
      _ => badgeTonText(
        '恢复接收邀请，保留单独设置的联系人权限。',
        'Resume invitations with individual permissions unchanged.',
      ),
    };
    if (!mounted ||
        !current ||
        !await confirmDialog(
          context,
          title: badgeTonText('更改转赠隐私？', 'Change transfer privacy?'),
          message:
              '$label\n$msg\n${badgeTonText("已交给钱包的交易无法撤回。", "Transactions already sent to a wallet cannot be recalled.")}',
        )) {
      return;
    }
    await _run(() async {
      await CommunityPassportApi.transfer(account.userId, action, peer: peer);
      if (current) await _read();
    });
  }

  Future<void> _shareInvite(_RowData row) async {
    if (busy ||
        _preparingInvite ||
        !current ||
        row['outgoing'] != true ||
        row['manual'] == true) {
      return;
    }
    final id = row['id'] as String;
    final peer = row['peer'] as int;
    _preparingInvite = true;
    final (name, direct) = await (
      _name(peer),
      badgeDirectInviteAvailable(account),
    ).wait.whenComplete(() => _preparingInvite = false);
    if (!mounted ||
        !current ||
        busy ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final message = badgeInviteMessage(id, direct: direct);
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      title: badgeTonText('发送转赠邀请', 'Send gift invitation'),
      message: '${account.name} → $name\n\n$message',
      actions: [
        NavoGlassAction(
          label: badgeTonText('通过 Telegram 私聊发送', 'Send in Telegram chat'),
          value: 'send',
          icon: const Icon(Icons.send_rounded),
        ),
        if (direct)
          NavoGlassAction(
            label: badgeTonText('复制小程序链接', 'Copy Mini App link'),
            value: 'mini',
            icon: const Icon(Icons.telegram),
          ),
        NavoGlassAction(
          label: badgeTonText('复制网页链接', 'Copy web link'),
          value: 'copy',
          icon: const Icon(Icons.link_rounded),
        ),
        NavoGlassAction(
          label: badgeTonText('系统分享', 'Share via…'),
          value: 'share',
          icon: const Icon(Icons.ios_share_rounded),
        ),
      ],
    );
    if (!mounted || !current || busy || action == null) return;
    if (action == 'copy' || action == 'mini') {
      await Clipboard.setData(
        ClipboardData(
          text: (action == 'mini' ? badgeMiniAppLink(id) : badgeInviteLink(id))
              .toString(),
        ),
      );
      if (mounted && current) {
        showToast(context, badgeTonText('已复制邀请链接', 'Link copied'));
      }
      return;
    }
    if (action == 'share') {
      await shareTextLink(context, message);
      return;
    }
    if (action != 'send') return;
    await _run(() async {
      try {
        await sendBadgeInviteMessage(
          account,
          peer,
          id,
          direct: direct,
          isCurrent: () => current,
          stillPending: () async {
            final latest = await CommunityPassportApi.transfer(
              account.userId,
              'list',
              id: id,
            );
            final now = (latest['records'] as List)
                .cast<_RowData>()
                .firstOrNull;
            return now != null &&
                now['id'] == id &&
                now['peer'] == peer &&
                now['outgoing'] == true &&
                (now['state'] == 'invited' || now['state'] == 'binding');
          },
        );
      } on CommunityPassportException {
        rethrow;
      } catch (_) {
        throw const CommunityPassportException('invite_failed');
      }
      if (mounted && current) {
        showToast(
          context,
          badgeTonText(
            '已提交到 Telegram，送达状态请查看私聊',
            'Queued in Telegram. Check the chat for delivery.',
          ),
        );
      }
    });
  }

  // While waiting in the outbox, refresh just this invitation on a bounded
  // schedule. Never poll the wallet or holdings collection for this.
  void _watchOutgoing() {
    progress?.cancel();
    if (!current ||
        tab != 1 ||
        !loaded ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final row = records
        .where(
          (r) =>
              r['outgoing'] == true &&
              [
                'invited',
                'binding',
                'signing',
                'submitted',
              ].contains(r['state']),
        )
        .firstOrNull;
    if (row == null) return;
    final id = row['id'] as String;
    var checkingStatus = false;
    progress = Timer.periodic(const Duration(seconds: 15), (timer) async {
      if (!current || tab != 1 || timer.tick > 20) {
        timer.cancel();
        return;
      }
      if (checkingStatus || busy || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      checkingStatus = true;
      try {
        final data = await CommunityPassportApi.transfer(
          account.userId,
          'list',
          id: id,
        );
        if (!current || !timer.isActive || busy || tab != 1) return;
        final updated = (data['records'] as List).cast<_RowData>().firstOrNull;
        if (updated == null || updated['state'] != row['state']) {
          timer.cancel();
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            await _reload();
          }
        }
      } catch (_) {
        /* Leave manual refresh and the account inbox available. */
      } finally {
        checkingStatus = false;
      }
    });
  }

  Future<void> _act(String action, _RowData row) async {
    final id = row['id'] as String, peer = row['peer'] as int;
    final title = '${row["title"]} #${row["serial"]}';
    if (action == 'create') {
      await _create(peer, row['claim_id'] as String, title);
      return;
    }
    if (action == 'block') {
      await _rule(action, peer);
      return;
    }
    if (action == 'share') {
      await _shareInvite(row);
      return;
    }
    final name = await _name(peer);
    final to = row['address'] as String?;
    final message = switch (action) {
      'launch' =>
        '$to\n\n${badgeTonText("请核对上方完整地址。在持有钱包签名，预付 0.03 测试 TON，余款退回。链上转赠不可撤销。", "Verify the full address. Sign with the owner wallet. Send 0.03 test TON, excess refunded. Transfers are irreversible.")}',
      'accept' => badgeTonText(
        '同意将当前或接下来绑定的钱包地址提供给此人，仅用于本次转赠。对方签名并经链上确认后到账。公开地址可能关联链上历史。',
        'Share your current or next linked address with this sender for this transfer. Delivery requires their signature and chain confirmation. Addresses may reveal wallet history.',
      ),
      'remind' => badgeTonText(
        '在 Navo 内提醒一次，每 24 小时一次，最多两次。',
        'Send a reminder in Navo. Once per 24 hours, twice in total.',
      ),
      _ => badgeTonText(
        '此邀请将失效，NFT 仍归持有人所有。',
        'This invitation will end. The holder keeps the NFT.',
      ),
    };
    if (!mounted ||
        !current ||
        !await confirmDialog(
          context,
          title: _actionLabel(action),
          message: '$title · TON Testnet\n$name\n\n$message',
          confirmText: action == 'launch'
              ? badgeTonText('打开持有钱包', 'Open wallet')
              : _actionLabel(action),
        )) {
      return;
    }
    await _run(() async {
      if (action == 'accept') await _offerNotifications();
      if (!current) return;
      final data = await CommunityPassportApi.transfer(
        account.userId,
        action,
        id: id,
        address: action == 'launch' ? to : null,
      );
      if (!current) return;
      if (action == 'launch') {
        followUp?.cancel();
        checking = row['proof'] as String?;
        await launchContactTransfer(data);
      } else {
        focus = id;
        await _read();
      }
    });
  }

  Future<void> _offerNotifications({bool manual = false}) async {
    final enabled = await enableGiftNotifications(
      account,
      manual: manual,
      ask: () async {
        if (!mounted || !current) return false;
        return confirmDialog(
          context,
          title: badgeTonText('开启转赠通知？', 'Enable gift notifications?'),
          message:
              '${account.name}\n${badgeTonText("允许 @hisou_bot 在 Telegram 私聊你。对方确认接收后，点通知即可在小程序中连接钱包签名，也可接收到账提醒。", "Allow @hisou_bot to message you in Telegram. Open a notification to sign in your wallet once the recipient accepts, or see when a gift arrives.")}',
          confirmText: badgeTonText('开启通知', 'Enable notifications'),
          cancelText: badgeTonText('暂不开启', 'Not now'),
        );
      },
    );
    if (manual && mounted && current) {
      showToast(
        context,
        enabled
            ? badgeTonText('已开启转赠通知', 'Gift notifications enabled')
            : badgeTonText(
                '未开启，请检查机器人是否被屏蔽',
                'Not enabled. Check whether the bot is blocked.',
              ),
      );
    }
  }

  Widget _privacy() {
    final closed = rules.any((r) => r['peer'] == 0);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: Text(
            badgeTonText('开启 Telegram 转赠通知', 'Enable Telegram gift alerts'),
          ),
          subtitle: Text(
            badgeTonText(
              '@hisou_bot · 待签名及到账提醒',
              '@hisou_bot · Signature requests and receipts',
            ),
          ),
          onTap: busy
              ? null
              : () => _run(() => _offerNotifications(manual: true)),
        ),
        SwitchListTile(
          title: Text(badgeTonText('允许接收邀请', 'Receive invitations')),
          value: !closed,
          onChanged: busy ? null : (value) => _rule(value ? 'open' : 'close'),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            badgeTonText(
              '默认每次询问。仅在同意本次邀请或单独授权后，发送方才能获取钱包地址。屏蔽只影响 Navo 内的邀请，无法阻止他人向公开地址转账。',
              'By default, senders need your consent each time. You can allow individual contacts. Blocking applies to Navo invitations only, not transfers to public addresses.',
            ),
          ),
        ),
        if (!closed)
          ListTile(
            leading: const Icon(Icons.person_add_alt),
            title: Text(badgeTonText('允许联系人直接转赠', 'Allow direct transfers')),
            subtitle: Text(
              linked
                  ? badgeTonText('仅授权你选择的联系人', 'Only contacts you approve')
                  : badgeTonText('请先绑定钱包', 'Link a wallet first'),
            ),
            onTap: busy || !linked ? null : _pickTrustedContact,
          ),
        for (final r in rules)
          if (r['peer'] != 0)
            ListTile(
              title: _peer(r['peer'] as int),
              subtitle: Text(
                r['rule'] == 'allow'
                    ? badgeTonText('已允许直接转赠', 'Direct transfers allowed')
                    : badgeTonText('已屏蔽', 'Blocked'),
              ),
              trailing: TextButton(
                onPressed: busy ? null : () => _rule('ask', r['peer'] as int),
                child: Text(badgeTonText('恢复询问', 'Reset')),
              ),
            ),
      ],
    );
  }

  Widget _peer(int peer) => FutureBuilder<String>(
    future: _name(peer),
    key: ValueKey(peer),
    builder: (_, s) => Text(
      s.data ?? 'ID $peer',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
  );
  Widget _box(Widget child) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final outgoing = tab == 1;
    final shown = records
        .where((r) => (r['outgoing'] == true) == outgoing)
        .toList();
    final needsWallet =
        !linked &&
        (tab == 2 ||
            choose ||
            (!outgoing && shown.any((r) => r['state'] == 'binding')));
    final claim = widget.claim;
    final missing =
        widget.focus != null && !records.any((r) => r['id'] == widget.focus);
    return _passportScaffold(
      context,
      title: badgeTonText('转赠记录', 'Transfers'),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 48),
              children: [
                _box(
                  Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.swap_horiz_rounded),
                        title: Text(account.name),
                        subtitle: Text('TON Testnet · ID ${account.userId}'),
                        trailing: IconButton(
                          tooltip: badgeTonText('刷新', 'Refresh'),
                          icon: const Icon(Icons.refresh),
                          onPressed: busy ? null : _reload,
                        ),
                      ),
                      if (busy) const LinearProgressIndicator(),
                      if (!current)
                        Text(
                          badgeTonText(
                            '账号已切换，请重新进入',
                            'Account changed. Open transfers again.',
                          ),
                        )
                      else if (issue != null)
                        ListTile(
                          title: Text(
                            issue == 'auth'
                                ? badgeTonText(
                                    '验证当前账号后查看私人转赠记录',
                                    'Verify this account to view private transfers.',
                                  )
                                : issue!,
                          ),
                          trailing: TextButton(
                            onPressed: busy
                                ? null
                                : () => _reload(verify: issue == 'auth'),
                            child: Text(
                              issue == 'auth'
                                  ? badgeTonText('验证', 'Verify')
                                  : badgeTonText('刷新', 'Refresh'),
                            ),
                          ),
                        )
                      else if (loaded) ...[
                        if (missing)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              badgeTonText(
                                '邀请已失效或不属于当前账号。请在徽章中心切换至收件账号。',
                                'Invitation unavailable. Switch to the intended account in Badge Center.',
                              ),
                            ),
                          ),
                        if (choose && claim != null)
                          ListTile(
                            title: Text(
                              '${claim.campaign.badgeTitle} #${claim.serialNumber}',
                            ),
                            subtitle: Text(
                              linked
                                  ? badgeTonText('从聊天中选择', 'Choose from chats')
                                  : badgeTonText(
                                      '请先绑定持有这枚 NFT 的钱包',
                                      'Link the wallet holding this NFT first.',
                                    ),
                            ),
                            leading: const Icon(
                              Icons.chat_bubble_outline_rounded,
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: linked && !busy ? _pick : null,
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                          child: SizedBox(
                            width: double.infinity,
                            child: CupertinoSlidingSegmentedControl<int>(
                              groupValue: tab,
                              children: {
                                0: _segment(
                                  badgeTonText('收到的', 'Received'),
                                  false,
                                ),
                                1: _segment(badgeTonText('发出的', 'Sent'), true),
                                2: Text(badgeTonText('隐私', 'Privacy')),
                              },
                              onValueChanged: (i) {
                                if (i == null || busy) return;
                                setState(() => tab = i);
                                _ack();
                                _watchOutgoing();
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (current && loaded) ...[
                  if (needsWallet)
                    BadgeWalletPanel(
                      account: account,
                      wallet: unlinkedWallet,
                      onChanged: (_) => _reload(),
                    ),
                  if (tab == 2)
                    _box(_privacy())
                  else if (shown.isEmpty)
                    _box(
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          badgeTonText('暂无转赠记录', 'No transfers yet'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    for (final row in shown)
                      _box(
                        BadgeTransferCard(
                          record: row,
                          peer: row['peer'] is int
                              ? _peer(row['peer'] as int)
                              : null,
                          onAction: busy ? null : (a) => _act(a, row),
                        ),
                      ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _actionLabel(String action) => switch (action) {
  'share' => badgeTonText('分享邀请', 'Share'),
  'remind' => badgeTonText('提醒', 'Remind'),
  'accept' => badgeTonText('同意接收', 'Accept'),
  'decline' => badgeTonText('拒绝', 'Decline'),
  'block' => badgeTonText('屏蔽', 'Block'),
  'cancel' => badgeTonText('撤销邀请', 'Cancel invitation'),
  'launch' => badgeTonText('确认并签名', 'Review and sign'),
  'create' => badgeTonText('重新邀请', 'Invite again'),
  _ => throw ArgumentError(action),
};

class BadgeTransferCard extends StatelessWidget {
  const BadgeTransferCard({
    super.key,
    required this.record,
    this.peer,
    required this.onAction,
  });
  final Map<String, dynamic> record;
  final Widget? peer;
  final ValueChanged<String>? onAction;
  String _date(Object? raw) {
    final time = DateTime.tryParse('$raw')?.toLocal();
    return time == null ? '' : time.toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) {
    final state = record['state'];
    final sent = record['outgoing'] == true;
    final manual = record['manual'] == true;
    final waiting = state == 'invited' || state == 'binding';
    final active = waiting || state == 'ready';
    final label = switch (state) {
      'invited' =>
        sent
            ? badgeTonText('等待对方同意', 'Awaiting consent')
            : badgeTonText('邀请你接收', 'Invitation received'),
      'binding' =>
        sent
            ? badgeTonText('等待对方准备接收', 'Waiting for recipient')
            : badgeTonText('请在上方绑定钱包', 'Link your wallet above'),
      'ready' =>
        sent
            ? badgeTonText('待你签名', 'Ready for signature')
            : badgeTonText('等待对方签名', 'Waiting for sender'),
      'signing' => badgeTonText('钱包签名中', 'Awaiting wallet'),
      'submitted' => badgeTonText('链上确认中', 'Confirming on chain'),
      'completed' => badgeTonText('转赠成功', 'Delivered'),
      'cancelled' => badgeTonText('已撤销', 'Cancelled'),
      'declined' => badgeTonText('已拒绝', 'Declined'),
      'expired' => badgeTonText('已过期', 'Expired'),
      _ => badgeTonText('持有人已变更', 'Owner changed'),
    };
    final actions = <String>[
      if (!manual && peer != null) ...[
        if (sent && waiting) ...['share', 'remind'],
        if (sent && state == 'ready' && record['address'] is String) 'launch',
        if (sent && active) 'cancel',
        if (!sent && state == 'invited') 'accept',
        if (!sent && active) ...['decline', 'block'],
        if (sent && (state == 'cancelled' || state == 'expired')) 'create',
      ],
    ];
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ProfileBadgeImage(
                url: record['image'] as String? ?? '',
                size: 48,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${record["title"]} #${record["serial"]}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    peer ?? Text(badgeTonText('钱包地址转赠', 'Wallet transfer')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            label,
            style: TextStyle(
              color: colors.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            active
                ? '${badgeTonText("有效至", "Until")} ${_date(record["expires_at"])}'
                : _date(record["updated_at"]),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (sent && state == 'ready' && record['address'] is String)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(record['address'] as String),
            ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final action in actions)
                    if (['launch', 'accept', 'share'].contains(action))
                      NavoGlassButton(
                        prominent: true,
                        onPressed: onAction == null
                            ? null
                            : () => onAction!(action),
                        child: Text(_actionLabel(action)),
                      )
                    else
                      TextButton(
                        onPressed: onAction == null
                            ? null
                            : () => onAction!(action),
                        child: Text(_actionLabel(action)),
                      ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
