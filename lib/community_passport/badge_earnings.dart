part of 'community_passport_views.dart';

class _BadgeEarnings extends StatefulWidget {
  const _BadgeEarnings({required this.account});
  final BadgeAccount account;
  @override
  State<_BadgeEarnings> createState() => _BadgeEarningsState();
}

class _BadgeEarningsState extends State<_BadgeEarnings> {
  final t = badgeTonText;
  Map<String, dynamic>? summary;
  final items = <Map<String, dynamic>>[];
  String? filter, cursor;
  bool busy = false, failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load({
    bool more = false,
    String? series,
    bool change = false,
  }) async {
    if (busy || (more && cursor == null)) return;
    final account = widget.account;
    setState(() {
      busy = true;
      failed = false;
      if (change) {
        filter = series;
        summary = null;
        items.clear();
        cursor = null;
      }
    });
    try {
      await account.verify();
      if (!await account.authorize()) {
        if (!mounted || !await account.bind(context)) {
          throw const CommunityPassportException('owner_required');
        }
      }
      account.check();
      if (!mounted) return;
      final data = await CommunityPassportApi.earnings(
        account.userId,
        before: more ? cursor : null,
        campaignId: filter,
      );
      account.check();
      if (!mounted) return;
      final rows = (data['items'] as List).cast<Map<String, dynamic>>();
      if (!more) items.clear();
      items.addAll(rows);
      summary = data;
      cursor = data['next'] as String?;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget section(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
    child: Text(label, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget seriesRow(Map<String, dynamic> row) {
    final price = row['price'];
    final wallet = row['issuer'] as String?;
    final label = price == null
        ? t('旧版合约 · 不参与分账', 'Legacy contract · No split')
        : '${row['mixed'] == true ? t('分款定价', 'Per design') : '${t('定价', 'Price')} ${badgeTonAmount(price)} TON'}   ·   ${row['count']} ${t('次铸造', 'mints')}\n${t('我的分成', 'My share')} ${badgeTonAmount(row['creator'])} TON';
    return SettingsCard.rows(
      children: [
        NavigationRow(
          title: Text('${row['name']} · ${row['chat']}'),
          subtitle: Text(label),
          showChevron: filter == null && price != null,
          onTap: busy || filter != null || price == null
              ? null
              : () => load(change: true, series: row['id'] as String),
        ),
        if (wallet != null && price != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: SelectableText(
              '${t('收款钱包', 'Payout wallet')}  $wallet',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        TextButton.icon(
          onPressed: () => openBadgeCollection(row['collection'] as String),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: Text(t('查看链上合集', 'View collection on chain')),
        ),
      ],
    );
  }

  Widget itemRow(Map<String, dynamic> item) {
    final date = DateTime.tryParse('${item['time']}')?.toLocal();
    final stamp = date == null ? '' : date.toString().substring(0, 16);
    return NavigationRow(
      title: Text('${item['name']} #${item['serial']}'),
      subtitle: Text(
        '$stamp\n${t('铸造价', 'Price')} ${badgeTonAmount(item['price'])} TON\n${t('我的分成', 'My share')} ${badgeTonAmount(item['creator'])}  ·  Navo ${badgeTonAmount(item['platform'])} TON',
      ),
      trailing: const Icon(Icons.open_in_new, size: 16),
      showChevron: false,
      onTap: () => openBadgeCollection(item['collection'] as String),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.account.valid ? summary : null;
    final typography = Theme.of(context).textTheme;
    return _passportScaffold(
      context,
      title: t('收益中心', 'Earnings'),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: RefreshIndicator(
            onRefresh: load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 12, bottom: 48),
              children: [
                if (badgeMarketEnabled)
                  TextButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    onPressed: () => NavoRouter.pushPage<void>(
                      context,
                      _BadgeMarket(account: widget.account, tab: 3),
                    ),
                    label: Text(t('转售收入与版税', 'Resale income and royalties')),
                  ),
                if (filter != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: busy ? null : () => load(change: true),
                      icon: const Icon(Icons.arrow_back),
                      label: Text(t('全部合集', 'All collections')),
                    ),
                  ),
                if (data != null) ...[
                  SettingsCard(
                    children: [
                      Text(
                        '${widget.account.name} · ${t('TON 测试网', 'TON testnet')}',
                        style: typography.labelLarge,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        t(
                          '累计创建者分成 · $badgeCreatorPercent%',
                          'Creator share · $badgeCreatorPercent%',
                        ),
                        style: typography.titleMedium,
                      ),
                      SelectableText(
                        '${badgeTonAmount(data['creator'])} TON',
                        style: typography.headlineMedium?.copyWith(
                          color: context.colors.action,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Divider(height: 24),
                      Text(
                        '${t('已确认铸造', 'Confirmed mints')}  ${data['upgrades']}\n${t('铸造定价合计', 'Total mint prices')}  ${badgeTonAmount(data['gross'])} TON\nNavo $badgeNavoPercent%  ${badgeTonAmount(data['platform'])} TON',
                      ),
                      const SizedBox(height: 12),
                      Text(
                        t(
                          '按已确认铸造的编号统计，免费铸造只计次数。分成由合约直接发至各合集的发行钱包。未扣发行成本，不含链上预付款。测试币无实际价值。',
                          'Confirmed mints only. Free mints count toward volume. The contract sends your share directly to each issuing wallet. Issuance costs and chain advances are excluded. Test coins have no real value.',
                        ),
                        style: typography.bodySmall,
                      ),
                    ],
                  ),
                  section(t('发行合集', 'Collections')),
                  if ((data['series'] as List).isEmpty)
                    SettingsCard(
                      children: [
                        Text(t('暂无已上链的合集', 'No collections on chain yet')),
                      ],
                    ),
                  for (final row
                      in (data['series'] as List).cast<Map<String, dynamic>>())
                    seriesRow(row),
                  section(t('铸造明细', 'Mint history')),
                  if (items.isEmpty)
                    SettingsCard(
                      children: [Text(t('暂无已确认的铸造', 'No mints confirmed yet'))],
                    )
                  else
                    SettingsCard.rows(
                      children: [for (final item in items) itemRow(item)],
                    ),
                ],
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (failed || data == null)
                  TextButton(
                    onPressed: load,
                    child: Text(
                      t('读取失败，点击重新验证并刷新', 'Could not load. Verify and retry'),
                    ),
                  )
                else if (cursor != null)
                  TextButton(
                    onPressed: () => load(more: true),
                    child: Text(t('加载更多', 'Load more')),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
