part of 'badge_ton.dart';

/// Parse as integer nanotons. The last digit must be zero to split exactly.
int? parseBadgePrice(String input) {
  final value = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^[0-9]{1,7}(?:\.[0-9]{1,8})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  final amount =
      int.parse(parts.first) * 1000000000 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(9, '0')));
  return amount <= 9007199154740990 ? amount : null;
}

/// Totals can exceed the safe JSON integer range. Keep them as strings.
String badgeTonAmount(Object? nano) {
  final digits = '$nano';
  if (!RegExp(r'^\d+$').hasMatch(digits)) return '—';
  final padded = digits.padLeft(10, '0');
  final point = padded.length - 9;
  final fraction = padded.substring(point).replaceFirst(RegExp(r'0+$'), '');
  return padded.substring(0, point) + (fraction.isEmpty ? '' : '.$fraction');
}

String badgeUpgradeCost(int? price, {bool direct = false}) {
  if (price == null) {
    return badgeTonText(
      '旧版合集 · 升级预付 0.11 测试 TON，另付网络费，余款退回。',
      'Legacy collection · Prepay 0.11 test TON plus network fees. Excess is returned.',
    );
  }
  final total = badgeTonAmount(price + 100000000);
  final fee = badgeTonAmount(price);
  return badgeTonText(
    '${direct ? '领取定价' : '升级定价'} $fee，链上预付 0.10，共发送 $total 测试 TON。另付网络费，余款退回。',
    'Price $fee + 0.10 blockchain advance = $total test TON. Network fees apply. Excess is returned.',
  );
}

Future<void> openBadgeCollection(String address) async {
  if (!RegExp(r'^[A-Za-z0-9_-]{48}$').hasMatch(address)) return;
  await launchUrl(
    Uri.https('testnet.tonviewer.com', '/$address'),
    mode: LaunchMode.externalApplication,
  );
}

/// Only the editor keeps unfinished input. A wallet request needs an explicit
/// confirmation and carries integer amounts, never these text fields.
class BadgePriceDraft {
  String _shared = '0';
  bool _individual = false;
  int _index = 0;
  final List<String> _values = [];
}

typedef BadgeIssuePrice = ({
  int amount,
  List<int> prices,
  bool direct,
  int styleCount,
});

Future<BadgeIssuePrice?> reviewBadgeIssuePrice(
  BuildContext context, {
  required String title,
  required bool direct,
  required List<String> styleUrls,
  required BadgePriceDraft draft,
}) async {
  List<int> prices = const [];
  final amount = await showGlassSheet<int>(
    context: context,
    scrollMode: OverlayScrollMode.shell,
    builder: (_) => BadgePriceSheet(
      title: title,
      direct: direct,
      styleUrls: styleUrls,
      draft: draft,
      onStylePrices: (values) => prices = values,
    ),
  );
  return amount == null
      ? null
      : (
          amount: amount,
          prices: prices,
          direct: direct,
          styleCount: styleUrls.length,
        );
}

class BadgePriceSheet extends StatefulWidget {
  const BadgePriceSheet({
    super.key,
    required this.title,
    this.lockedPrice,
    this.direct = false,
    this.styleUrls = const [],
    this.initialPrices = const [],
    this.onStylePrices,
    this.draft,
  });
  final BadgePriceDraft? draft;
  final bool direct;
  final List<String> styleUrls;
  final List<int> initialPrices;
  final ValueChanged<List<int>>? onStylePrices;
  final String title;
  final int? lockedPrice;

  @override
  State<BadgePriceSheet> createState() => _BadgePriceSheetState();
}

class _BadgePriceSheetState extends State<BadgePriceSheet> {
  late final _draft =
      widget.draft ??
      (BadgePriceDraft()
        .._shared = badgeTonAmount(widget.lockedPrice ?? 0)
        .._individual = widget.initialPrices.isNotEmpty
        .._values.addAll(widget.initialPrices.map(badgeTonAmount)));
  bool get _individual => _draft._individual;
  List<String> get _values => _draft._values;
  int get _index => _draft._index;
  late final _amount = TextEditingController(
    text: _individual ? _values[_index] : _draft._shared,
  );

  void _update(String value) {
    setState(() {
      if (_individual) {
        _values[_index] = value;
      } else {
        _draft._shared = value;
      }
    });
  }

  void _switch(bool value) {
    setState(() {
      _draft._individual = value;
      if (value) {
        if (_values.isEmpty) {
          _values.addAll(List.filled(widget.styleUrls.length, _amount.text));
        }
        _amount.text = _values[_index];
      } else {
        _amount.text = _draft._shared;
      }
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = widget.lockedPrice != null;
    final price = parseBadgePrice(_amount.text);
    const t = badgeTonText;
    final prices = _individual
        ? _values.map(parseBadgePrice).toList()
        : <int?>[];
    final invalid = prices.indexOf(null);
    final mixed = prices.toSet().length > 1;
    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (widget.draft != null)
                  IconButton(
                    key: const ValueKey('badge-price-back'),
                    tooltip: t('返回修改', 'Back to editing'),
                    onPressed: () => Navigator.pop(context),
                    icon: const BackButtonIcon(),
                  ),
                Expanded(
                  child: Text(
                    widget.direct
                        ? t('NFT 领取定价', 'NFT mint price')
                        : t('NFT 升级定价', 'NFT upgrade price'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              widget.title,
              style: theme.textTheme.titleMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Text(
              widget.direct
                  ? t(
                      '领取者通过钱包直接铸造，链上确认后获得 NFT。名称和作品将公开。',
                      'Collectors mint directly in their wallet. Name and artwork are public.',
                    )
                  : t(
                      '普通徽章仍可免费领取。持有人自愿升级，创建者分成直接发到本次发行的钱包。',
                      'Claims stay free. Holders choose whether to upgrade. The issuing wallet receives your share directly.',
                    ),
            ),
            const SizedBox(height: 12),
            if (widget.styleUrls.length > 1 && !locked)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(t('按款式定价', 'Price each design')),
                value: _individual,
                onChanged: price == null && !_individual ? null : _switch,
              ),
            if (_individual) ...[
              BadgeStyleStrip(
                urls: widget.styleUrls,
                active: _index,
                label: (i) => prices[i] == null
                    ? t('检查价格', 'Invalid')
                    : '${badgeTonAmount(prices[i])} TON',
                onTap: (i) => setState(() {
                  _draft._index = i;
                  _amount.text = _values[i];
                }),
              ),
              if (widget.direct && mixed)
                Text(
                  t(
                    '价格不同时自动开启自由选款，领取者先选款再付款。',
                    'Different prices enable design selection before payment.',
                  ),
                ),
              if (invalid >= 0)
                Text(
                  t(
                    '请检查第 ${invalid + 1} 款的价格',
                    'Check the price for design ${invalid + 1}',
                  ),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              const SizedBox(height: 10),
            ],
            if (!locked) ...[
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in ['0', '0.1', '0.5', '1', '5'])
                    ChoiceChip(
                      label: Text(preset == '0' ? t('免费', 'Free') : preset),
                      selected: price == parseBadgePrice(preset),
                      showCheckmark: false,
                      onSelected: (_) {
                        _amount.text = preset;
                        _update(preset);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _amount,
              readOnly: locked,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: _update,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: _individual
                    ? t(
                        '第 ${_index + 1} 款 · ${locked ? '已锁定' : '定价'}',
                        'Design ${_index + 1} · ${locked ? 'Locked' : 'Price'}',
                      )
                    : locked
                    ? t('已锁定的定价', 'Locked price')
                    : t('自定义定价', 'Custom price'),
                suffixText: t('测试 TON', 'Test TON'),
                errorMaxLines: 2,
                errorText: price == null
                    ? t(
                        '请输入 0 至 9007199.15474099，最多 8 位小数',
                        'Enter 0–9007199.15474099 with up to 8 decimals',
                      )
                    : null,
              ),
            ),
            if (price != null) ...[
              const SizedBox(height: 14),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${t('创建者', 'Creator')} $badgeCreatorPercent%    ${badgeTonAmount(price ~/ 10 * badgeCreatorTenths)} TON',
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        'Navo $badgeNavoPercent%    ${badgeTonAmount(price ~/ 10 * badgeNavoTenths)} TON',
                      ),
                      const Divider(height: 20),
                      Text(badgeUpgradeCost(price, direct: widget.direct)),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              t(
                '发行预付 0.15 测试 TON（含平台费 0.10），另付网络费。钱包首次确认后，可在「我发行的」调整新订单定价。',
                'Issuance requires 0.15 test TON (including 0.10 platform fee) plus network fees. After wallet approval, edit new order prices in My editions.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            NavoGlassButton(
              prominent: true,
              onPressed: price == null || invalid >= 0
                  ? null
                  : () {
                      final values = prices.cast<int>().toList();
                      widget.onStylePrices?.call(
                        mixed || locked ? values : const [],
                      );
                      Navigator.pop(
                        context,
                        values.isEmpty ? price : values.first,
                      );
                    },
              child: Text(t('确认定价并前往钱包', 'Confirm price and open wallet')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                widget.draft == null
                    ? t('取消', 'Cancel')
                    : t('返回修改', 'Back to editing'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
