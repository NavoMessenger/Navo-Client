part of 'badge_ton.dart';

typedef _Rule = Map<String, dynamic>;
Future<void> showBadgePricing(
  BuildContext context,
  BadgeAccount account,
  CommunityBadgeCampaign campaign,
) async {
  if (!await account.authorize()) {
    if (!context.mounted || await account.bind(context) != true) return;
  }
  if (!context.mounted || !account.valid) return;
  await showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.shell,
    builder: (_) => _PricingEditor(account, campaign),
  );
}

class _PricingEditor extends StatefulWidget {
  const _PricingEditor(this.account, this.badge);
  final BadgeAccount account;
  final CommunityBadgeCampaign badge;
  @override
  State<_PricingEditor> createState() => _PricingState();
}

class _PricingState extends State<_PricingEditor> {
  static const t = badgeTonText;
  _Rule? info;
  List<_Rule> rules = [];
  int index = 0;
  bool dirty = false, busy = false, reviewed = false;
  String? note;
  int generation = 0;
  static const amounts = ['price', 'promo', 'scheduled'];
  @override
  void initState() {
    super.initState();
    unawaited(request('read'));
  }

  String date(int seconds) => DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
  ).toString().substring(0, 16);
  String source(dynamic v) => switch (v) {
    'tier' => t('阶梯价', 'Tier'),
    'promo' => t('限时优惠', 'Promotion'),
    'scheduled' => t('定时价', 'Scheduled'),
    _ => t('常规价', 'Base'),
  };
  void load(_Rule data) {
    info = data;
    rules = [
      for (final _Rule raw in data['rules'])
        {
          for (final k in amounts)
            if (raw[k] != null) k: badgeTonAmount(raw[k]),
          for (final k in ['at', 'from', 'until', 'history'])
            if (raw[k] != null) k: raw[k],
          'tiers': <dynamic>[
            for (final x in raw['tiers'] ?? [])
              {
                'count': x['count'].toString(),
                'price': badgeTonAmount(x['price']),
              },
          ],
        },
    ];
    index = index.clamp(0, rules.length - 1);
    dirty = reviewed = false;
    generation++;
  }

  String convert(String x) {
    final value = parseBadgePrice(x);
    if (value == null) throw const CommunityPassportException('invalid_price');
    return value.toString();
  }

  List<_Rule> encode() => [
    for (final r in rules)
      {
        for (final k in amounts)
          if (r[k] != null) k: convert(r[k]),
        for (final k in ['at', 'from', 'until', 'history'])
          if (r[k] != null) k: r[k],
        'tiers': [
          for (final x in r['tiers'])
            {
              'count': int.tryParse(x['count']) ?? 0,
              'price': convert(x['price']),
            },
        ],
      },
  ];
  Future<void> request(String op) async {
    if (busy || !mounted) return;
    final campaign = widget.badge;
    final account = widget.account;
    setState(() {
      busy = true;
      note = null;
    });
    try {
      account.check();
      final data = await CommunityPassportApi.pricing(
        account.userId,
        campaign.publicToken,
        op,
        version: info?['version'],
        rules: op == 'preview' || op == 'save' ? encode() : null,
      );
      account.check();
      if (!mounted) return;
      if (op == 'preview') {
        info = data;
        reviewed = true;
      } else if (op == 'migrate') {
        info = data;
      } else {
        load(data);
        if (op == 'save') note = t('已保存，新订单按新规则计价。', 'Saved for new orders.');
      }
      if (op == 'migrate' && data['ticket'] != null) {
        final ticket = data['ticket'].toString();
        if (!RegExp(r'^[0-9a-f-]{72}$').hasMatch(ticket)) {
          throw const CommunityPassportException('invalid_response');
        }
        await _openWallet(
          badgeTestnetOrigin!.replace(
            path: '/pass.html',
            queryParameters: {'token': campaign.publicToken},
            fragment: 'ton=$ticket',
          ),
        );
      }
    } catch (e) {
      final code = e.toString();
      if (code == 'price_conflict') {
        reviewed = false;
        try {
          final latest = await CommunityPassportApi.pricing(
            account.userId,
            campaign.publicToken,
            'read',
          );
          account.check();
          if (mounted) info = latest;
        } catch (_) {
          /* keep the draft visible */
        }
      }
      note = switch (code) {
        'price_conflict' => t(
          '其他设备已修改价格。已保留输入，请对照最新价格重新预览。',
          'Prices changed elsewhere. Your input is kept. Compare and preview again.',
        ),
        'open_orders' => t(
          '有订单正在锁价。结清后可切换阶梯计数方式或分款范围。',
          'Settle pending orders before changing the counting scope.',
        ),
        'invalid_price' => t(
          '请检查金额、递增的累计名额和优惠时间，金额最多 8 位小数。',
          'Check prices, increasing thresholds and dates. Use up to 8 decimal places.',
        ),
        'account_changed' => t(
          '当前账号已切换，请重新打开。',
          'Account changed. Reopen this panel.',
        ),
        'issuer_unverified' => t(
          '正在核对原发行钱包或编号，请稍后重试。',
          'Check issuer and original serials before retrying.',
        ),
        _ => t('暂时无法完成，请刷新后重试。', 'Unable to complete. Refresh and try again.'),
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  void update(VoidCallback edit) {
    setState(() {
      edit();
      dirty = true;
      note = null;
      reviewed = false;
    });
  }

  Future<void> close() async {
    if (!dirty ||
        await confirmDialog(
          context,
          title: t('放弃修改？', 'Discard changes?'),
          message: t('定价尚未保存。', 'Pricing has not been saved.'),
          confirmText: t('放弃', 'Discard'),
        )) {
      if (mounted) Navigator.pop(context);
    }
  }

  Widget field(_Rule r, String k, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextFormField(
      key: ValueKey('$generation/$index/$k/$label'),
      initialValue: r[k],
      keyboardType: TextInputType.numberWithOptions(decimal: k != 'count'),
      decoration: InputDecoration(
        labelText: label,
        suffixText: k == 'count' ? null : 'TON',
        border: const OutlineInputBorder(),
      ),
      onChanged: (v) => update(() => r[k] = v),
    ),
  );
  Widget moment(_Rule r, String k, String label) => TextButton(
    onPressed: () async {
      final value = DateTime.fromMillisecondsSinceEpoch(r[k] * 1000);
      final day = await showDatePicker(
        context: context,
        initialDate: value,
        firstDate: DateTime(2001),
        lastDate: DateTime(2099),
      );
      if (!mounted || day == null) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(value),
      );
      if (!mounted || time == null) return;
      update(
        () => r[k] =
            DateTime(
              day.year,
              day.month,
              day.day,
              time.hour,
              time.minute,
            ).millisecondsSinceEpoch ~/
            1000,
      );
    },
    child: Text('$label · ${date(r[k])}'),
  );
  Widget advanced(_Rule r) {
    final tiers = r['tiers'] as List;
    int after(int minutes) =>
        DateTime.now().add(Duration(minutes: minutes)).millisecondsSinceEpoch ~/
        60000 *
        60;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(t('高级定价', 'Advanced pricing')),
      maintainState: true,
      subtitle: Text(
        t(
          '限时优惠、阶梯、定时调价 · 设备当地时间',
          'Promotions, tiers and scheduling · Local time',
        ),
      ),
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(t('限时优惠', 'Promotion')),
          value: r['promo'] != null,
          onChanged: (v) => update(() {
            if (v) {
              r.addAll({
                'promo': r['price'],
                'from': after(0),
                'until': after(1440),
              });
            } else {
              r.removeWhere((k, _) => ['promo', 'from', 'until'].contains(k));
            }
          }),
        ),
        if (r['promo'] != null) ...[
          field(r, 'promo', t('优惠价', 'Promo price')),
          moment(r, 'from', t('开始', 'From')),
          moment(r, 'until', t('结束', 'Until')),
        ],
        if (tiers.isNotEmpty) ...[
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(t('计入历史铸造', 'Include past mints')),
            subtitle: Text(
              t(
                '关闭时从新规则生效起计，改价保留进度。',
                'Off starts at activation. Price edits keep progress.',
              ),
            ),
            value: r['history'] == true,
            onChanged: (v) => update(() => r['history'] = v),
          ),
          for (final (i, row) in tiers.indexed)
            Row(
              children: [
                Expanded(
                  child: field(
                    row,
                    'count',
                    t('第 ${i + 1} 档累计', 'Through #${i + 1}'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: field(
                    row,
                    'price',
                    t('第 ${i + 1} 档价格', 'Tier ${i + 1} price'),
                  ),
                ),
                IconButton(
                  tooltip: t('移除', 'Remove'),
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => update(() {
                    tiers.removeAt(i);
                    generation++;
                  }),
                ),
              ],
            ),
        ],
        if (tiers.length < 20)
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(t('添加阶梯', 'Add tier')),
            onPressed: () => update(
              () => tiers.add({
                'count':
                    ((tiers.isEmpty
                                ? 0
                                : int.tryParse(tiers.last['count']) ?? 0) +
                            100)
                        .toString(),
                'price': r['price'],
              }),
            ),
          ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(t('定时调整常规价', 'Schedule base price')),
          value: r['at'] != null,
          onChanged: (v) => update(() {
            if (v) {
              r.addAll({'scheduled': r['price'], 'at': after(1440)});
            } else {
              r.remove('at');
              r.remove('scheduled');
            }
          }),
        ),
        if (r['at'] != null) ...[
          field(r, 'scheduled', t('届时常规价', 'Scheduled price')),
          moment(r, 'at', t('生效', 'Starts')),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.badge;
    final d = info;
    final live = d?['phase'] == 'live';
    final r = rules.isEmpty ? null : rules[index];
    final current = d == null
        ? null
        : d['current'][index.clamp(0, d['current'].length - 1)];
    final result = d == null || (!reviewed && dirty)
        ? null
        : d['preview'][index];
    final theme = Theme.of(context);
    return PopScope(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (done, _) {
        if (!done && !busy) unawaited(close());
      },
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t('定价管理', 'Manage pricing'),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: t('关闭', 'Close'),
                    onPressed: busy ? null : close,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '${c.badgeTitle} · ${c.publicToken.substring(0, 6).toUpperCase()} · TON Testnet',
              ),
              const SizedBox(height: 12),
              if (current != null)
                Text(
                  '${t(c.directNft ? '领取价' : '升级价', c.directNft ? 'Mint' : 'Upgrade')}  ${badgeTonAmount(current['price'])} TON · ${source(current['reason'])}',
                  style: theme.textTheme.titleMedium,
                ),
              if (d != null && !live) ...[
                Text(
                  t(
                    '已铸造 ${d['minted']} 枚，原 NFT 地址和归属不变。原发行钱包需提供 0.05 测试 TON 合约资金，另计网络费，免平台费。迁移期间暂停新增铸造订单。',
                    '${d['minted']} minted. Original NFTs stay in place. Fund the new contract with 0.05 test TON plus gas, no platform fee. New mints pause during migration.',
                  ),
                ),
                if (d['phase'] == 'draining')
                  Text(
                    t(
                      '等待原订单和钱包凭证结清。',
                      'Waiting for existing orders and vouchers.',
                    ),
                  ),
                if (d['phase'] == 'setup')
                  Text(
                    t(
                      '已提交交易请只刷新状态，避免重复付款。',
                      'If already submitted, refresh only.',
                    ),
                  ),
                NavoGlassButton(
                  prominent: true,
                  onPressed: busy
                      ? null
                      : () async {
                          if (d['phase'] == 'legacy' &&
                              !await confirmDialog(
                                context,
                                title: t('启用新定价', 'Activate pricing'),
                                message: t(
                                  '暂停新订单并核对旧编号，随后用原发行钱包确认一次。',
                                  'Pause new mints and verify serials before approving once with the original wallet.',
                                ),
                                confirmText: t('开始迁移', 'Start migration'),
                              )) {
                            return;
                          }
                          await request('migrate');
                        },
                  child: Text(
                    d['phase'] == 'legacy'
                        ? t('启用新定价', 'Activate pricing')
                        : t('继续迁移并授权', 'Continue migration'),
                  ),
                ),
              ],
              if (live && r != null)
                AbsorbPointer(
                  absorbing: busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (c.styles.length > 1)
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: Text(t('按款式定价', 'Price each design')),
                          subtitle: Text(
                            t(
                              '统一价共用名额，分款独立计数。',
                              'Shared tiers or separate counters per design.',
                            ),
                          ),
                          value: rules.length > 1,
                          onChanged: (v) async {
                            if (!v &&
                                !await confirmDialog(
                                  context,
                                  title: t('改为统一价？', 'Share one price?'),
                                  message: t(
                                    '所有款式将沿用当前款的规则，共用阶梯名额。',
                                    'Use this design’s rules and share tier slots across all designs.',
                                  ),
                                  confirmText: t('继续', 'Continue'),
                                )) {
                              return;
                            }
                            if (!mounted) return;
                            update(() {
                              rules = [
                                for (
                                  int i = 0;
                                  i < (v ? c.styles.length : 1);
                                  i++
                                )
                                  jsonDecode(jsonEncode(r)) as _Rule,
                              ];
                              index = 0;
                              generation++;
                            });
                          },
                        ),
                      if (rules.length > 1) ...[
                        BadgeStyleStrip(
                          urls: [for (final style in c.styles) style.url],
                          active: index,
                          onTap: (i) => setState(() => index = i),
                          label: (i) => '#${i + 1}',
                        ),
                        DropdownButton<int>(
                          value: index,
                          isExpanded: true,
                          items: [
                            for (int i = 0; i < rules.length; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(
                                  '${t('第 ${i + 1} 款', 'Design ${i + 1}')} · ${rules[i]['price']} TON',
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => index = v ?? 0),
                        ),
                        if (c.directNft)
                          Text(
                            t(
                              '保存后直接领取将先选款。',
                              'Buyers choose a design before minting.',
                            ),
                          ),
                      ],
                      field(r, 'price', t('常规价', 'Base price')),
                      advanced(r),
                      Text(
                        t(
                          '自动取最低适用价。已有订单锁价 10 分钟，普通徽章免费领取不受影响。创建者 70%，Navo 30%。',
                          'Lowest eligible price. Orders lock for 10 min. Free badges are unchanged. Creator 70%, Navo 30%.',
                        ),
                      ),
                      if (result != null) ...[
                        const Divider(),
                        Text(
                          '${t('新订单', 'New orders')}  ${badgeTonAmount(result['price'])} TON · ${source(result['reason'])}',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (result['remaining'].isNotEmpty)
                          Text(
                            t('各档剩余名额 ', 'Slots left by tier ') +
                                result['remaining'].join(' / '),
                          ),
                        for (final x in result['timeline'])
                          Text(
                            '${date(x['at'])} · ${badgeTonAmount(x['price'])} TON · ${source(x['reason'])}',
                          ),
                        if (reviewed && rules.length > 1)
                          Text(
                            t('各款生效价 ', 'All current prices ') +
                                [
                                  for (final x in d!['preview'])
                                    badgeTonAmount(x['price']),
                                ].join(' / '),
                          ),
                      ],
                      const SizedBox(height: 14),
                      NavoGlassButton(
                        prominent: true,
                        onPressed: !dirty || busy
                            ? null
                            : () => request(reviewed ? 'save' : 'preview'),
                        child: Text(
                          reviewed
                              ? (d!['preview'] as List).any(
                                      (x) => x['price'] == '0',
                                    )
                                    ? t(
                                        '含零定价，确认保存',
                                        'Includes zero prices · Save',
                                      )
                                    : t('确认保存', 'Save changes')
                              : t('预览新价格', 'Preview prices'),
                        ),
                      ),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(t('修改记录', 'Price history')),
                        children: [
                          for (final x in d!['history'])
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${x['channel']} · ${DateTime.parse(x['saved']).toLocal().toString().substring(0, 16)}',
                              ),
                              subtitle: Text(
                                [
                                  'v${x['version']}',
                                  for (final (i, row)
                                      in (x['rules'] as List).indexed)
                                    [
                                      '#${i + 1}',
                                      '${badgeTonAmount(row['price'])} TON',
                                      if (row['promo'] != null)
                                        '${t('优惠', 'Promo')} ${badgeTonAmount(row['promo'])} (${date(row['from'])} – ${date(row['until'])})',
                                      if (row['at'] != null)
                                        '${date(row['at'])} → ${badgeTonAmount(row['scheduled'])}',
                                      for (final tier in row['tiers'] ?? [])
                                        '≤${tier['count']} → ${badgeTonAmount(tier['price'])}',
                                    ].join(' · '),
                                ].join('\n'),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
              if (note != null)
                Text(note!, style: TextStyle(color: theme.colorScheme.primary)),
              if (!busy)
                TextButton(
                  onPressed: () async {
                    if (dirty &&
                        !await confirmDialog(
                          context,
                          title: t('重新载入？', 'Reload?'),
                          message: t(
                            '将放弃本地修改。',
                            'Local changes will be discarded.',
                          ),
                          confirmText: t('重新载入', 'Reload'),
                        )) {
                      return;
                    }
                    await request('read');
                  },
                  child: Text(t('刷新状态', 'Refresh status')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
