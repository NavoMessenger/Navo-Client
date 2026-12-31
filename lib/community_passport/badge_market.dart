part of 'community_passport_views.dart';

final _personalMarket = badgeMarketEnabled;
typedef _Listing = Map<String, dynamic>;

final _marketPages = <_BadgeMarketState>{};

Future<void> returnToBadgeMarket(BuildContext context, String id) async {
  if (!badgeMarketEnabled) return;
  for (final page in _marketPages) {
    if (page.ready &&
        page.selected == id &&
        ModalRoute.of(page.context)?.isCurrent == true) {
      await page._reload();
      return;
    }
  }
  // Return links only select an order. They contain no credentials or actions.
  await openBadgeMarketLink(context, 'https://badge.navo.im/market/$id');
}

Future<bool> openBadgeMarketLink(BuildContext context, String raw) async {
  if (!_personalMarket || badgeTestnetOrigin == null) return false;
  final listing = badgeMarketLink(raw);
  if (listing == null) return false;
  final active = context.read<AccountStore?>()?.activeSummary;
  if (active == null) return false;
  final account = BadgeAccount(active);
  try {
    if (!account.valid) return false;
    await NavoRouter.pushPage<void>(
      context,
      _BadgeMarket(
        account: account,
        initialSale: listing.id,
        link: listing.link,
      ),
    );
  } finally {
    account.close();
  }
  return true;
}

Future<void> openBadgeSale(
  BuildContext context, {
  BadgeAccount? account,
  CommunityBadgeClaim? claim,
  int? expectedUser,
}) async {
  if (!_personalMarket || badgeTestnetOrigin == null) return;
  final summary = context.read<AccountStore?>()?.activeSummary;
  if (expectedUser != null && expectedUser != summary?.userId) return;
  final current = account ?? (summary == null ? null : BadgeAccount(summary));
  if (current == null || !current.valid) {
    showToast(
      context,
      badgeTonText('请先登录持有 NFT 的账号', 'Sign in to the NFT holder account.'),
    );
    return;
  }
  try {
    await NavoRouter.pushPage<void>(
      context,
      _BadgeMarket(account: current, tab: 1, claim: claim?.id),
    );
  } finally {
    if (account == null) current.close();
  }
}

class _MarketEntry extends StatefulWidget {
  const _MarketEntry({required this.claim, this.account});
  final CommunityBadgeClaim claim;
  final BadgeAccount? account;
  @override
  State<_MarketEntry> createState() => _MarketEntryState();
}

class _MarketEntryState extends State<_MarketEntry> {
  String? sale;
  @override
  void initState() {
    super.initState();
    if (!widget.claim.held) unawaited(_lookup());
  }

  Future<void> _lookup() async {
    final user = context.read<AccountStore>().activeSummary?.userId;
    if (user == null) return;
    try {
      final d = await CommunityPassportApi.market(user, 'browse', {
        'claim': widget.claim.id,
      });
      for (final row in d['sales'] as List) {
        if (row['visibility'] == 'public' &&
            row['stage'] == 'listed' &&
            row['series'] == widget.claim.campaign.tonCollection &&
            row['serial'] == widget.claim.serialNumber &&
            mounted &&
            context.read<AccountStore>().activeSummary?.userId == user) {
          setState(() => sale = row['id']);
          return;
        }
      }
    } catch (_) {
      // A proof card must stay usable even when trading is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.claim.held && sale == null) return const SizedBox.shrink();
    return TextButton.icon(
      icon: const Icon(Icons.storefront_outlined),
      label: Text(
        widget.claim.held
            ? badgeTonText('出售或管理此编号', 'Sell or manage this NFT')
            : badgeTonText('在售 · 查看此编号', 'For sale · View this NFT'),
      ),
      onPressed: () async {
        final summary = context.read<AccountStore>().activeSummary;
        if (summary == null) return;
        final account = widget.account ?? BadgeAccount(summary);
        try {
          if (account.valid) {
            await NavoRouter.pushPage<void>(
              context,
              _BadgeMarket(
                account: account,
                initialSale: sale,
                claim: widget.claim.id,
              ),
            );
          }
        } finally {
          if (widget.account == null) account.close();
        }
      },
    );
  }
}

@visibleForTesting
Widget badgeMarketTestView(BadgeAccount account) =>
    _BadgeMarket(account: account);

class _BadgeMarket extends StatefulWidget {
  const _BadgeMarket({
    required this.account,
    this.initialSale,
    this.link,
    this.claim,
    this.tab = 0,
  });
  final BadgeAccount account;
  final int tab;
  final String? initialSale, claim, link;
  @override
  State<_BadgeMarket> createState() => _BadgeMarketState();
}

class _BadgeMarketState extends State<_BadgeMarket> {
  BadgeAccount get account => widget.account;
  late final AppLifecycleListener _life;
  late String? selected = widget.initialSale, claim = widget.claim;
  final _amount = TextEditingController(), _find = TextEditingController();
  late int _tab = widget.tab;
  bool _busy = false, _editing = false, _public = false, _cheap = false;
  String? _error;
  String? get _link =>
      selected != null && selected == widget.initialSale ? widget.link : null;
  bool _scopeSelected = false;
  bool _verify = false;
  _Listing? _data;
  BadgeWallet? _wallet;
  Timer? _ticker;
  String t(String zh, String en) => badgeTonText(zh, en);
  List<_Listing> rows(String key) =>
      ((_data?[key] as List?) ?? []).cast<_Listing>();
  bool get ready => mounted && account.valid;
  @override
  void initState() {
    super.initState();
    _marketPages.add(this);
    _life = AppLifecycleListener(onResume: _reload);
    _ticker = Timer.periodic(const Duration(seconds: 25), (_) {
      if (ready &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          !_editing &&
          _amount.text.isEmpty) {
        unawaited(_reload());
      }
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    _marketPages.remove(this);
    _ticker?.cancel();
    _life.dispose();
    _amount.dispose();
    _find.dispose();
    super.dispose();
  }

  String _explain(Object e) => switch (e.toString()) {
    'issuer_unverified' || 'invalid_item' => t(
      '暂时无法核对合集和创建者钱包，请稍后再试。',
      'Collection verification pending. Try later.',
    ),
    'not_holder' || 'refresh' || 'already_listed' || 'sale_unavailable' => t(
      '持有状态或报价已变，请刷新后重新确认。',
      'Ownership or price changed. Refresh to confirm.',
    ),
    'transfer_pending' => t(
      '转赠进行中，请先完成或取消转赠。',
      'Finish or cancel the pending gift first.',
    ),
    'pending' => t('等待链上确认，请稍后刷新。', 'Awaiting confirmation. Refresh shortly.'),
    'identity_required' => t(
      '请验证当前 Telegram 账号。',
      'Verify your current Telegram account.',
    ),
    'readonly' => t(
      '此账号暂时只能查看测试市场。',
      'This test market is read-only for this account.',
    ),
    _ => _friendlyError(e),
  };
  Future<void> _reload() async {
    if (!ready || _busy) return;
    final requestedSale = selected, requestedClaim = claim;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await account.verify();
      final d = await account.marketInventory({
        'id': ?selected,
        'link': ?_link,
        'claim': ?claim,
      });
      if (!ready || requestedSale != selected || requestedClaim != claim) {
        return;
      }
      setState(() {
        _data = d;
        if (claim != null && selected == null) {
          final active = rows('sales').where(
            (r) =>
                r['mine'] == true &&
                r['claim'] == claim &&
                !['returned', 'sold'].contains(r['stage']),
          );
          if (active.isNotEmpty) selected = active.first['id'];
          if (!_scopeSelected) {
            _public = rows(
              'items',
            ).any((r) => r['claim'] == claim && r['private'] == false);
            _scopeSelected = true;
          }
        }
      });
      if (d['wallet'] == null &&
          _personalMarket &&
          _wallet == null &&
          d['write'] == true) {
        final wallet = await CommunityPassportApi.wallet(account.userId);
        if (ready) setState(() => _wallet = wallet);
      }
    } catch (e) {
      if (ready) {
        setState(() {
          _error = _explain(e);
          _verify = e.toString() == 'identity_required';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      if (ready && (requestedClaim != claim || requestedSale != selected)) {
        unawaited(_reload());
      }
    }
  }

  void _open([_Listing? r]) {
    setState(() {
      selected = r?['id'];
      claim = r?['claim'];
      _editing = false;
      _public = r?['private'] == false;
      _scopeSelected = r != null;
      _amount.clear();
      _error = null;
    });
    unawaited(_reload());
  }

  Future<void> _act(String action, _Listing r) async {
    if (_busy || !ready) return;
    final p = action == 'buy'
        ? int.parse(r['price'])
        : badgeMarketPrice(_amount.text);
    if (action == 'buy' ||
        action == 'cancel' ||
        action == 'recover' ||
        action == 'discard') {
      if (!await confirmDialog(
            context,
            title: _name(r),
            message: action == 'buy'
                ? t(
                    '合计 ${badgeMarketAmount(p! + 100000000)} 测试 TON（含执行预付 0.1 TON），网络费另计。请在钱包确认一次。',
                    'Confirm ${badgeMarketAmount(p + 100000000)} test TON once, including 0.1 TON execution allowance. Network fees extra.',
                  )
                : action == 'recover'
                ? t(
                    '仅将此编号退回原卖家钱包，另附 0.10 测试 TON。',
                    'Recover to the original seller only. Attach 0.10 test TON.',
                  )
                : action == 'cancel'
                ? t(
                    '撤单会退回此编号，附带 0.07 测试 TON，网络费另计。',
                    'Return this NFT for 0.07 test TON plus network fees?',
                  )
                : t('放弃尚未签名的挂单？', 'Discard this unsigned listing?'),
            confirmText: t('继续', 'Continue'),
          ) ||
          !ready ||
          _busy) {
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await account.verify();
      final d = await CommunityPassportApi.market(account.userId, action, {
        'id': ?r['id'],
        'claim': ?r['claim'],
        'version': ?r['version'],
        'link': ?_link,
        'price': ?p?.toString(),
        'visibility': _public ? 'public' : 'link',
      });
      if (!ready) return;
      if (d['discarded'] == true) {
        setState(() {
          selected = null;
          claim = null;
          _tab = 1;
          _data = null;
        });
      } else {
        setState(() {
          selected = d['id'];
          _editing = false;
          _amount.clear();
        });
        final u = badgeMarketTicket(d['url'], badgeTestnetOrigin);
        if (u == null ||
            !await browser.launchUrl(
              u,
              mode: browser.LaunchMode.externalApplication,
            )) {
          throw const CommunityPassportException('open_failed');
        }
      }
    } catch (e) {
      if (ready) {
        setState(() {
          _error = _explain(e);
          _verify = e.toString() == 'identity_required';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (ready && _error == null) await _reload();
  }

  String _name(_Listing r) =>
      "${r['title']}  #${r['serial'].toString().padLeft(4, '0')}";
  String _stage(_Listing r) => r['recovery'] == true
      ? t('待取回', 'Recovery available')
      : r['pending'] == true && !['sold', 'returned'].contains(r['stage'])
      ? t('正在核对', 'Checking')
      : switch (r['stage']) {
          'prepare' => t('待创建托管合约', 'Awaiting escrow'),
          'deposit' => t('待转入藏品', 'Awaiting deposit'),
          'listed' =>
            r['pending'] == true ? t('等待确认', 'Confirming') : t('在售', 'Listed'),
          'delivering' => t('交付中', 'Delivering'),
          'returning' => t('撤单中', 'Returning'),
          'returned' => t('已撤单', 'Cancelled'),
          'sold' =>
            r['bought'] == true ? t('已购入', 'Purchased') : t('已售', 'Sold'),
          _ => t('持有', 'Owned'),
        };
  Widget _image(_Listing r, double side) {
    final image = '${r['image'] ?? ''}';
    const icon = Icon(Icons.workspace_premium_outlined);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox.square(
        dimension: side,
        child: image.isEmpty
            ? icon
            : BadgeMediaView(
                image,
                compact: side < 80,
                fallback: Image.network(
                  image,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => icon,
                ),
              ),
      ),
    );
  }

  String _short(String v) =>
      v.length > 17 ? '${v.substring(0, 6)}…${v.substring(v.length - 6)}' : v;
  String _money(_Listing r) =>
      '${badgeMarketAmount(int.parse(r['price']))} TON';
  Widget _note(String s) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(s, style: AppTextStyle.footnote(context.colors.textSecondary)),
  );
  Widget _action(
    String label,
    String action,
    _Listing r, {
    bool valid = true,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: NavoGlassButton(
      label: label,
      prominent: !['discard', 'cancel'].contains(action),
      height: 48,
      onPressed: valid && !_busy ? () => _act(action, r) : null,
    ),
  );
  Iterable<Widget> _detail(_Listing r) sync* {
    final mine = r['mine'] == true,
        stage = r['stage'],
        live = stage == 'listed',
        p = badgeMarketPrice(_amount.text);
    final enabled =
        _personalMarket && _data?['write'] == true && _data?['wallet'] != null;
    yield Center(child: _image(r, 142));
    yield const SizedBox(height: 12);
    yield Text(
      _name(r),
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge,
    );
    yield Center(
      child: _note(
        [
          if (r['style'] != null) r['style'],
          _stage(r),
          if (stage != null) _money(r),
        ].join(' · '),
      ),
    );
    if (mine && r['recovery'] == true && _personalMarket) {
      yield _note(
        t(
          '已转入托管，但挂牌未生效。请取回原编号，切勿再次转入。',
          'Escrow holds this NFT but listing is incomplete. Recover it instead of depositing again.',
        ),
      );
      yield _action(t('取回 NFT', 'Recover NFT'), 'recover', r);
    } else if (r['pending'] == true && !['sold', 'returned'].contains(stage)) {
      yield _note(
        t(
          '正在核对链上结果，无需重复提交。可稍后在订单中查看。',
          'Checking the original transaction. Check Orders later without resubmitting.',
        ),
      );
      yield TextButton(
        onPressed: _busy ? null : _reload,
        child: Text(t('查看进度', 'Check progress')),
      );
    } else if (stage == null && r['transferPending'] == true) {
      yield _note(
        t('转赠处理中，完成或取消后可出售。', 'Finish or cancel the gift before listing.'),
      );
    } else if (enabled &&
        ((stage == null && r['active'] != true) ||
            (_editing && mine && live))) {
      yield TextField(
        controller: _amount,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: t('一口价', 'Fixed price'),
          suffixText: 'TON',
          hintText: '0.1 – 1,000,000',
        ),
      );
      yield _note(
        p == null
            ? t(
                '最低 0.1 TON，最多 6 位小数。',
                'Minimum 0.1 TON, up to 6 decimal places.',
              )
            : t(
                '预计获得 ${badgeMarketAmount(p * 38 ~/ 40)} TON。创建者和 Navo 各收 ${badgeMarketAmount(p ~/ 40)} TON。',
                'You receive ${badgeMarketAmount(p * 38 ~/ 40)} TON. Creator and Navo each receive ${badgeMarketAmount(p ~/ 40)} TON.',
              ),
      );
      if (stage == null) {
        yield SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _public,
          onChanged: (v) => setState(() => _public = v),
          title: Text(t('公开出售', 'Public listing')),
          subtitle: Text(
            _public
                ? t(
                    '市场和佩戴卡会展示此编号，任何人可购买。',
                    'Visible to everyone on the market and worn card.',
                  )
                : t(
                    '仅链接可见，持链接者可购买和转发。',
                    'Anyone with the link can buy or share it.',
                  ),
          ),
        );
        yield _note(
          t(
            '合计附 0.135 测试 TON（创建合约 0.05，转入 NFT 0.085），网络费另计。支持时一次确认，否则分两次。挂牌期间可佩戴，转赠前需撤单。',
            'Attach 0.135 test TON (0.05 for escrow and 0.085 for deposit) plus network fees. One confirmation if supported, otherwise two. Cancel before gifting.',
          ),
        );
      }
      if (stage != null) {
        yield _note(
          t(
            '改价附带 0.015 测试 TON，网络费另计。',
            'Attach 0.015 test TON to change price, plus network fees.',
          ),
        );
      }
      yield _action(
        stage == null
            ? t('出售 NFT · 前往钱包挂牌', 'Sell NFT · Open wallet')
            : t('确认改价', 'Update price'),
        stage == null ? 'create' : 'reprice',
        r,
        valid: p != null,
      );
    } else if (live) {
      if (mine) {
        if (enabled) yield _actionEditButton(r);
        if (_personalMarket) {
          yield _action(t('撤单并取回', 'Cancel and recover'), 'cancel', r);
        }
      } else if (enabled && r['pending'] != true) {
        yield _action(
          t('购买此编号 · ${_money(r)}', 'Buy this NFT · ${_money(r)}'),
          'buy',
          r,
        );
      }
      if (_personalMarket &&
          (r['visibility'] == 'public' || r['link'] != null)) {
        final url = Uri.https(
          'badge.navo.im',
          '/market/${r['id']}',
        ).replace(fragment: r['link']);
        yield TextButton.icon(
          icon: const Icon(Icons.ios_share),
          label: Text(
            r['link'] == null
                ? t('分享出售链接', 'Share listing')
                : t('分享仅链接挂单', 'Share private link'),
          ),
          onPressed: () =>
              shareTextLink(context, '${_name(r)} · ${_money(r)}\n$url'),
        );
      }
    } else if (mine && ['prepare', 'deposit'].contains(stage)) {
      if (enabled) {
        yield _note(
          stage == 'deposit'
              ? t(
                  '合约已创建，只需转入藏品，附带 0.085 测试 TON，网络费另计。',
                  'Escrow deployed. Only the 0.085 test TON deposit and network fees remain.',
                )
              : t(
                  '创建合约和转入藏品合计 0.135 测试 TON，网络费另计。',
                  'Deploy and deposit for 0.135 test TON plus network fees.',
                ),
        );
        yield _action(
          stage == 'prepare'
              ? t('继续挂牌', 'Resume listing')
              : t('继续转入此编号', 'Deposit NFT'),
          'resume',
          r,
        );
      }
      if (enabled && stage == 'prepare' && r['discardable'] != false) {
        yield _action(t('放弃草稿', 'Discard draft'), 'discard', r);
      }
    }
    if (r['original'] != null) {
      yield TextButton(
        onPressed: () =>
            openLink(context, 'https://badge.navo.im/b/${r["original"]}'),
        child: Text(t('查看首发 · 领取同款', 'Original edition · Claim another')),
      );
    }
    if (stage == 'sold') {
      final refund = r['executionRefund'];
      if (r['bought'] == true && refund is Map) {
        final amount = int.tryParse('${refund['amount']}');
        if (amount != null) {
          yield _note(
            '${t("执行预付已返还", "Execution refund received")} · ${badgeMarketAmount(amount)} TON',
          );
          if (refund['tx'] is String) yield SelectableText(refund['tx']);
        } else {
          yield _note(t('正在核对执行预付返还。', 'Checking execution refund.'));
        }
      }
      for (final role in ['1', '2']) {
        if ((role == '1' ? mine : r['royalty'] == true)) {
          final receipt = r['payments']?[role];
          final title = role == '1'
              ? t('转售收入', 'Resale')
              : t('创建者版税', 'Royalty');
          yield _note(
            '$title · ${receipt == null ? t("正在核对到账", "Checking receipt") : "${badgeMarketAmount(int.parse(receipt["amount"]))} TON"}',
          );
          if (receipt != null) yield SelectableText(receipt['tx']);
        }
      }
    }
    yield _note(t('合集地址', 'Collection'));
    yield SelectableText(r['series']);
    if (r['escrow'] != null) {
      yield _note(t('托管合约', 'Escrow contract'));
      yield SelectableText(r['escrow']);
    }
  }

  Widget _actionEditButton(_Listing r) => TextButton(
    onPressed: () {
      setState(() {
        _editing = true;
        _amount.text = badgeMarketAmount(int.parse(r['price']));
      });
    },
    child: Text(t('修改价格', 'Change price')),
  );
  @override
  Widget build(BuildContext context) {
    final same = context.select<AccountStore, bool>(
      (s) =>
          s.activeSummary?.userId == account.userId &&
          s.activeSlot == account.slot,
    );
    if (!same || !account.valid) {
      return _passportScaffold(
        context,
        title: 'NFT',
        child: Center(
          child: Text(t('账号已切换，请重新打开。', 'Account changed. Reopen the market.')),
        ),
      );
    }
    final detail = selected != null || claim != null;
    final sales = rows('sales'), assets = rows('items');
    final exact = selected != null
        ? sales.where((r) => r['id'] == selected)
        : assets.where((r) => r['claim'] == claim);
    final needle = _find.text.trim().toLowerCase();
    final publicSales =
        sales
            .where((x) => x['visibility'] == 'public' && x['stage'] == 'sold')
            .toList()
          ..sort((a, b) => '${b["closed"]}'.compareTo('${a["closed"]}'));
    int total(String role) => sales.fold(
      0,
      (n, r) => n + (int.tryParse('${r["payments"]?[role]?["amount"]}') ?? 0),
    );
    final result =
        <_Listing>[
          if (_tab == 1) ...assets.where((r) => r['active'] != true),
          ...sales.where(
            (r) => switch (_tab) {
              0 => r['visibility'] == 'public' && r['stage'] == 'listed',
              1 =>
                r['mine'] == true && !['returned', 'sold'].contains(r['stage']),
              2 =>
                r['mine'] == true ||
                    r['bought'] == true ||
                    r['pending'] == true,
              _ =>
                r['stage'] == 'sold' &&
                    (r['mine'] == true || r['royalty'] == true),
            },
          ),
        ]..removeWhere(
          (r) => !'${_name(r)} ${r["style"] ?? ""} ${r["series"]}'
              .toLowerCase()
              .contains(needle),
        );
    if (_cheap) {
      result.sort(
        (a, b) => int.parse(
          a['price'] ?? '0',
        ).compareTo(int.parse(b['price'] ?? '0')),
      );
    }
    return PopScope(
      canPop: !detail,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && detail) _open();
      },
      child: _passportScaffold(
        context,
        title: t('NFT 市场', 'NFT market'),
        onBack: detail ? _open : null,
        child: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            key: PageStorageKey((account.userId, selected, claim, _tab)),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 60),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _note(
                      'TON · TESTNET  ${_short(_data?["wallet"] ?? "")}',
                    ),
                  ),
                  IconButton(
                    onPressed: _busy ? null : _reload,
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: t('刷新', 'Refresh'),
                  ),
                ],
              ),
              if (!detail) ...[
                CupertinoSlidingSegmentedControl<int>(
                  key: const ValueKey('nft-market-tabs'),
                  groupValue: _tab,
                  children: {
                    for (final (index, title) in [
                      t('市场', 'Market'),
                      t('出售', 'Sell'),
                      t('订单', 'Orders'),
                      t('收益', 'Income'),
                    ].indexed)
                      index: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          title,
                          key: ValueKey('market-tab-$index'),
                          style: AppTextStyle.body(context.colors.textPrimary),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  },
                  onValueChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _tab = v;
                        _find.clear();
                      });
                    }
                  },
                ),
                if (_tab == 1)
                  _note(
                    t(
                      '选择要出售的 NFT 编号，设置 TON 一口价。',
                      'Choose an NFT and set a fixed TON price.',
                    ),
                  ),
                if (_tab == 0 && _personalMarket)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      onPressed: () => setState(() {
                        _tab = 1;
                        _find.clear();
                      }),
                      icon: const Icon(Icons.sell_outlined, size: 18),
                      label: Text(t('出售 NFT', 'Sell NFT')),
                    ),
                  ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                _note(_error!),
                if (!_verify)
                  TextButton.icon(
                    icon: const Icon(Icons.refresh),
                    onPressed: _busy ? null : _reload,
                    label: Text(t('重新加载', 'Retry')),
                  ),
                if (_verify)
                  TextButton(
                    onPressed: () async {
                      if (!ready || _busy) return;
                      final ok = await account.authorize();
                      if (!ready || !context.mounted) return;
                      if (ok || await account.bind(context)) {
                        if (ready) await _reload();
                      }
                    },
                    child: Text(t('重新验证账号', 'Verify account')),
                  ),
              ],
              if (_data != null) ...[
                if (!_personalMarket || _data?['write'] != true)
                  _note(
                    !_personalMarket
                        ? t(
                            '此版本支持查看市场和订单。',
                            'This build supports viewing the market and orders.',
                          )
                        : t(
                            '当前账号尚未开放测试交易。请在 Navo 中使用已绑定测试钱包的试点账号。',
                            'Trading is limited to pilot accounts with a linked test wallet.',
                          ),
                  ),
                if (_personalMarket &&
                    _data?['write'] == true &&
                    _data?['wallet'] == null)
                  BadgeWalletPanel(
                    account: account,
                    wallet: _wallet,
                    onChanged: (w) async {
                      _wallet = w;
                      await _reload();
                    },
                  ),
                if (detail) ...[
                  if (exact.isNotEmpty)
                    ..._detail(exact.first)
                  else if (!_busy)
                    _note(
                      t('没有找到此编号，或挂单已失效。', 'NFT or listing not available.'),
                    ),
                ] else ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoSearchTextField(
                          controller: _find,
                          placeholder: t(
                            '名称、款式、编号或合集地址',
                            'Name, style, serial or collection',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        isSelected: _cheap,
                        tooltip: t('低价优先', 'Lowest price'),
                        icon: const Icon(Icons.sort_rounded),
                        onPressed: () => setState(() => _cheap = !_cheap),
                      ),
                    ],
                  ),
                  if (_tab == 0 &&
                      (publicSales.isNotEmpty || result.isNotEmpty))
                    _note(
                      [
                        if (result.isNotEmpty)
                          t(
                            '最低在售 ${badgeMarketAmount(result.map((r) => int.parse(r["price"])).reduce(min))} TON',
                            'Floor ${badgeMarketAmount(result.map((r) => int.parse(r["price"])).reduce(min))} TON',
                          ),
                        if (needle.isEmpty && publicSales.isNotEmpty)
                          t(
                            '最近成交 ${_money(publicSales.first)}',
                            'Last sale ${_money(publicSales.first)}',
                          ),
                      ].join(' · '),
                    ),
                  if (_tab == 3)
                    _note(
                      t(
                        '转售实收 ${badgeMarketAmount(total("1"))} TON · 版税实收 ${badgeMarketAmount(total("2"))} TON',
                        'Sales received ${badgeMarketAmount(total("1"))} TON · Royalties ${badgeMarketAmount(total("2"))} TON',
                      ),
                    ),
                  if (result.isEmpty &&
                      !_busy &&
                      (_tab != 1 ||
                          (_data?['wallet'] != null &&
                              _data?['write'] == true)))
                    _note(
                      needle.isNotEmpty
                          ? t('未找到匹配的编号', 'No matches')
                          : [
                              t(
                                '暂无公开挂单。仅链接出售的 NFT 不会出现在这里。',
                                'No public listings. Link-only sales stay private.',
                              ),
                              t(
                                '暂无可出售的 NFT。请先将徽章升级为 NFT。',
                                'Upgrade a badge to an NFT first.',
                              ),
                              t('暂无订单', 'No orders yet'),
                              t('暂无转售或版税收入', 'No resale income yet'),
                            ][_tab],
                    ),
                  for (final r in result)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SettingsCard.rows(
                        children: [
                          NavigationRow(
                            leading: _image(r, 52),
                            title: Text(
                              _name(r),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.bodyLarge(
                                context.colors.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  [
                                    _stage(r),
                                    if (r['style'] != null) r['style'],
                                    if (r['visibility'] == 'link')
                                      t('仅链接', 'Link only'),
                                    _short(r['series']),
                                  ].join(' · '),
                                  style: AppTextStyle.footnote(
                                    context.colors.textSecondary,
                                  ),
                                ),
                                if (r['price'] != null ||
                                    (_personalMarket &&
                                        _data?['write'] == true))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      r['price'] == null
                                          ? t('出售', 'Sell')
                                          : _money(r),
                                      style: AppTextStyle.body(
                                        context.colors.action,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            onTap: () => _open(r),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
