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

String badgeUpgradeCost(int? price) {
  if (price == null) {
    return badgeTonText(
      '旧版合集 · 升级预付 0.11 测试 TON，另付网络费，余款退回。',
      'Legacy collection · Prepay 0.11 test TON plus network fees. Excess is returned.',
    );
  }
  final total = badgeTonAmount(price + 100000000);
  final fee = badgeTonAmount(price);
  return badgeTonText(
    '升级定价 $fee，链上预付 0.10，共发送 $total 测试 TON。另付网络费，余款退回。',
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

class BadgePriceSheet extends StatefulWidget {
  const BadgePriceSheet({super.key, required this.title, this.lockedPrice});
  final String title;
  final int? lockedPrice;

  @override
  State<BadgePriceSheet> createState() => _BadgePriceSheetState();
}

class _BadgePriceSheetState extends State<BadgePriceSheet> {
  late final _amount = TextEditingController(
    text: badgeTonAmount(widget.lockedPrice ?? 0),
  );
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
    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('NFT 升级定价', 'NFT upgrade price'),
              style: theme.textTheme.titleLarge,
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
              t(
                '普通徽章仍可免费领取。持有人自愿升级，创建者分成直接发到本次发行的钱包。',
                'Claims stay free. Holders choose whether to upgrade. The issuing wallet receives your share directly.',
              ),
            ),
            const SizedBox(height: 12),
            if (!locked) ...[
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in ['0', '0.1', '0.5', '1', '5'])
                    ChoiceChip(
                      label: Text(preset == '0' ? t('免费', 'Free') : preset),
                      selected: price == parseBadgePrice(preset),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _amount.text = preset),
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
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: locked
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
                      Text(badgeUpgradeCost(price)),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              t(
                '发行预付 0.15 测试 TON（含平台费 0.10），另付网络费。继续后本合集定价锁定，无法更改。',
                'Issuance requires 0.15 test TON (including 0.10 platform fee) plus network fees. Continuing permanently locks the collection price.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            NavoGlassButton(
              prominent: true,
              onPressed: price == null
                  ? null
                  : () => Navigator.pop(context, price),
              child: Text(t('确认定价并前往钱包', 'Confirm price and open wallet')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('取消', 'Cancel')),
            ),
          ],
        ),
      ),
    );
  }
}
