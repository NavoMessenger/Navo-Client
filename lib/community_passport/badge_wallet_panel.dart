part of 'community_passport_views.dart';

/// Only mounted inside a particular BadgeAccount. The browser may stage an
/// address, but cannot approve a link or detach another account's wallet.
class BadgeWalletPanel extends StatefulWidget {
  const BadgeWalletPanel({
    super.key,
    required this.account,
    required this.wallet,
    required this.onChanged,
    this.transferEntry,
  });
  final BadgeAccount account;
  final Widget? transferEntry;
  final BadgeWallet? wallet;
  final Future<void> Function(BadgeWallet) onChanged;

  @override
  State<BadgeWalletPanel> createState() => _BadgeWalletPanelState();
}

class _BadgeWalletPanelState extends State<BadgeWalletPanel> {
  bool _busy = false, _waiting = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_waiting && !_busy) unawaited(_run('check'));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _run(String action) async {
    final account = widget.account;
    bool current() => mounted && account.valid && widget.account == account;
    if (_busy || !current()) return;
    setState(() => _busy = true);
    try {
      await account.verify();
      if (!mounted || !current()) return;
      final verified = await account.authorize();
      if (!mounted ||
          !current() ||
          (!verified && !await account.bind(context)) ||
          !current() ||
          !mounted) {
        return;
      }
      final user = account.userId;
      if (action == 'start') {
        _waiting = true;
        await openBadgeWallet(account);
        return;
      }
      final previous = widget.wallet?.address ?? '';
      if (action == 'unlink') {
        final yes = await confirmDialog(
          context,
          title: badgeTonText('解除钱包绑定？', 'Unlink wallet?'),
          message: badgeTonText(
            '只解除 Navo 的关联并摘下此钱包的 NFT，不会转移链上资产。',
            'Removes worn NFTs without moving any on-chain assets.',
          ),
          confirmText: badgeTonText('解除绑定', 'Unlink'),
        );
        if (!yes || !current()) return;
      }
      var snapshot = await CommunityPassportApi.wallet(
        user,
        action: action == 'check' ? 'assets' : action,
        address: action == 'unlink' ? previous : null,
      );
      if (!mounted || !current()) return;
      if (action == 'check' && snapshot.pending.isNotEmpty) {
        final next = snapshot.pending;
        final replace = previous.isNotEmpty && previous != next;
        final yes = await confirmDialog(
          context,
          title: badgeTonText(
            replace ? '更换测试网钱包？' : '确认绑定钱包？',
            replace ? 'Replace testnet wallet?' : 'Link testnet wallet?',
          ),
          message:
              '${account.name} · $user\n\n$next\n\n${replace ? badgeTonText("更换后将摘下旧钱包的 NFT。", "Worn NFTs from the previous wallet will be removed.") : badgeTonText("请核对签名钱包的完整地址。绑定无需支付。", "Verify the signed address. Linking is free.")}',
          confirmText: badgeTonText('确认绑定', 'Link wallet'),
        );
        if (!mounted || !current()) return;
        snapshot = await CommunityPassportApi.wallet(
          user,
          action: yes ? 'confirm' : 'cancel',
          address: next,
        );
        if (!mounted || !current()) return;
        _waiting = false;
      } else if (action == 'check' && _waiting) {
        showToast(
          context,
          badgeTonText(
            '尚未收到签名。完成后点「检查绑定」，超时可重新连接。',
            'No signature yet. Check again or reconnect after expiry.',
          ),
        );
      } else {
        _waiting = false;
      }
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(account.slot);
      await widget.onChanged(snapshot);
      if (mounted && current() && snapshot.deferred) {
        showToast(
          context,
          badgeTonText(
            '链上查询稍有延迟，正在后台同步。',
            'Chain check delayed. Sync will continue in the background.',
          ),
        );
      }
    } catch (e) {
      if (!mounted || !current()) return;
      if (action == 'start') _waiting = false;
      showToast(
        context,
        e.toString().contains('wallet_in_use')
            ? badgeTonText(
                '这个钱包已绑定其他账号，请先在原账号解绑。',
                'Unlink this wallet from its other account first.',
              )
            : badgeTonText(
                '未完成，请检查账号和网络后重新连接。',
                'Check the account and network, then reconnect.',
              ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.wallet;
    final address = data?.address ?? '';
    final linked = address.isNotEmpty;
    final pending = _waiting || (data?.pending.isNotEmpty ?? false);
    final c = Theme.of(context).colorScheme;
    final short = address.length > 16
        ? '${address.substring(0, 6)}…${address.substring(address.length - 6)}'
        : address;
    final label = data == null
        ? badgeTonText('验证账号并同步钱包', 'Verify account to sync')
        : linked
        ? badgeTonText('持有 ${data.count} 枚 NFT', '${data.count} NFTs held')
        : badgeTonText('绑定 TON 钱包', 'Link TON wallet');
    final sub = linked
        ? '$short · ${badgeTonText("测试网", "Testnet")}'
        : badgeTonText('同步获赠的 NFT · 仅测试网', 'Sync received NFTs · Testnet only');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: c.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(20),
        child: Column(
          children: [
            ListTile(
              leading: Icon(
                Icons.account_balance_wallet_rounded,
                color: c.primary,
              ),
              title: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(sub),
              onTap: _busy
                  ? null
                  : () => _run(
                      pending
                          ? 'check'
                          : data == null
                          ? 'assets'
                          : linked
                          ? 'sync'
                          : 'start',
                    ),
              trailing: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      linked ? Icons.sync_rounded : Icons.chevron_right_rounded,
                    ),
            ),
            if (linked ||
                pending ||
                data == null ||
                widget.transferEntry != null)
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  ?widget.transferEntry,
                  if (pending)
                    TextButton(
                      onPressed: _busy ? null : () => _run('check'),
                      child: Text(badgeTonText('检查绑定', 'Check link')),
                    ),
                  if (linked || pending || data == null)
                    TextButton(
                      onPressed: _busy ? null : () => _run('start'),
                      child: Text(
                        pending
                            ? badgeTonText('重新连接', 'Reconnect')
                            : linked
                            ? badgeTonText('更换钱包', 'Change wallet')
                            : badgeTonText('连接钱包', 'Connect wallet'),
                      ),
                    ),
                  if (linked)
                    TextButton(
                      onPressed: _busy ? null : () => _run('unlink'),
                      child: Text(badgeTonText('解除绑定', 'Unlink')),
                    ),
                  if (pending)
                    TextButton(
                      onPressed: _busy ? null : () => _run('cancel'),
                      child: Text(badgeTonText('取消', 'Cancel')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
