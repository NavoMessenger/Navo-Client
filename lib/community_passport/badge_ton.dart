import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../resource/owner_binding_sheet.dart';
import '../resource/resource_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'badge_account.dart';
import 'badge_motion.dart';
import 'community_badge_models.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';
import 'community_passport_views.dart'
    show openBadgeTransfers, openBadgeSale, BadgeStyleStrip;

part 'badge_pricing.dart';
part 'badge_dynamic_pricing.dart';

String badgeTonText(String zh, String en) =>
    AppStrings.currentLocaleKey.startsWith('zh') ? zh : en;

Future<void> openBadgeWallet(BadgeAccount account) async {
  final origin = badgeTestnetOrigin;
  if (origin == null) {
    throw const CommunityPassportException('testnet_disabled');
  }
  final data = await CommunityPassportApi.walletCall(account.userId, 'start');
  final ticket = data['ticket'];
  if (ticket is! String || !RegExp(r'^[0-9a-f-]{72}$').hasMatch(ticket)) {
    throw const CommunityPassportException('invalid_response');
  }
  account.check();
  await _openWallet(origin.replace(path: '/wallet', fragment: 'ton=$ticket'));
}

Future<void> launchContactTransfer(Map<String, dynamic> data) async {
  final ticket = data['ticket'], token = data['token'];
  if (badgeTestnetOrigin == null ||
      ticket is! String ||
      !RegExp(r'^[0-9a-f-]{72}$').hasMatch(ticket) ||
      token is! String ||
      !RegExp(r'^[0-9a-f-]{36}$').hasMatch(token)) {
    throw const CommunityPassportException('invalid_response');
  }
  await _openWallet(
    badgeTestnetOrigin!.replace(
      path: '/pass.html',
      queryParameters: {'claim': token, 'mode': 'contact'},
      fragment: 'ton=$ticket',
    ),
  );
}

Future<void> _openWallet(Uri uri) async {
  if (uri.origin != badgeTestnetOrigin?.origin ||
      !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw const CommunityPassportException('wallet_unavailable');
  }
}

// Only refresh after an explicit user action. A browser return alone is not
// evidence of a successful payment.
Future<CommunityBadgeCampaign?> completeTestnetIssue(
  BuildContext context,
  BadgeAccount account,
  CommunityBadgeCampaign campaign, {
  bool resumed = false,
  bool existing = false,
  BadgeIssuePrice? confirmedPrice,
}) async {
  if (!existing && !campaign.awaitingTestnetIssue) return campaign;
  if (existing && campaign.tonTestnet) return campaign;
  await account.verify();
  Future<CommunityBadgeCampaign> refresh() async {
    final latest = await CommunityPassportApi.preview(campaign.publicToken);
    account.check();
    if (latest.id != campaign.id ||
        latest.chatId != campaign.chatId ||
        (!existing && !latest.tonTestnet)) {
      throw const CommunityPassportException('invalid_response');
    }
    return latest;
  }

  var terms = campaign;
  if (existing) {
    final latest = terms = await refresh();
    if (latest.tonTestnet) return latest;
    if (!context.mounted) return null;
    final proceed = await confirmDialog(
      context,
      title: latest.pendingNftActivation
          ? badgeTonText('继续开启 NFT 升级', 'Resume NFT setup')
          : badgeTonText('开启 NFT 升级', 'Enable NFT upgrades'),
      message: badgeTonText(
        '「${latest.badgeTitle}」已领取 ${latest.claimedCount} 枚。保留原编号和领取记录，已领取者可自愿升级。不会重开领取或延长有效期。\n\n仅限 TON 测试网。创建合集需发送 0.15 枚测试币，另付网络费。名称、图案和钱包地址会公开上链。已提交过交易请用原钱包继续查询。',
        '${latest.badgeTitle} has ${latest.claimedCount} claims. Holders keep their numbers and may upgrade without claiming again. Claim status and deadlines stay unchanged.\n\nTON testnet only. Creating the collection costs 0.15 test coins plus network fees. Name, artwork and wallet address will be public. Resume with the same wallet if already submitted.',
      ),
      confirmText: badgeTonText('继续到测试网钱包', 'Continue to testnet wallet'),
    );
    if (!proceed || !context.mounted || !account.valid) return null;
  } else if (resumed) {
    final latest = terms = await refresh();
    if (!latest.awaitingTestnetIssue) return latest;
  }
  if (!context.mounted) return null;
  if (!await account.authorize()) {
    if (!context.mounted || await account.bind(context) != true) return null;
  }
  account.check();
  if (!context.mounted) return null;
  int? price;
  List<int> prices = terms.stylePrices;
  // Only reuse the review for a fresh, matching issue. Existing collections
  // and resumptions always use the server's actual terms, including zero.
  if (confirmedPrice != null &&
      !existing &&
      !resumed &&
      !terms.tonLegacy &&
      terms.tonPriceNano == null &&
      prices.isEmpty &&
      confirmedPrice.direct == terms.directNft &&
      confirmedPrice.styleCount == terms.styles.length) {
    price = confirmedPrice.amount;
    prices = confirmedPrice.prices;
  } else if (!terms.tonLegacy) {
    price = await showGlassSheet<int>(
      context: context,
      scrollMode: OverlayScrollMode.shell,
      builder: (ctx) => BadgePriceSheet(
        title: terms.badgeTitle,
        lockedPrice: terms.tonPriceNano,
        styleUrls: terms.styles.map((s) => s.url).toList(),
        direct: terms.directNft,
        initialPrices: terms.stylePrices,
        onStylePrices: (v) => prices = v,
      ),
    );
    if (price == null || !context.mounted || !account.valid) return null;
  }
  final uri = await CommunityPassportApi.testnetLaunch(
    priceNano: price,
    stylePrices: prices,
    token: campaign.publicToken,
    userId: account.userId,
    issue: true,
    existingChatId: existing ? campaign.chatId : null,
  );
  account.check();
  if (!context.mounted) return null;
  await _openWallet(uri);
  if (!context.mounted || !account.valid) return null;
  final check = await confirmDialog(
    context,
    title: badgeTonText('等待测试网确认', 'Awaiting testnet confirmation'),
    message: existing
        ? badgeTonText(
            '请在网页确认开启 NFT 升级。若已付款，请在网页查询链上结果，避免重复发送。可随时从原徽章继续。',
            'Confirm NFT setup on the web. If you already paid, check the transaction there before sending again. Resume from this badge anytime.',
          )
        : badgeTonText(
            '请在网页连接测试网钱包并确认发行。可稍后从「我发行的」继续。',
            'Connect your testnet wallet on the web and confirm issuance. You can resume from Issued later.',
          ),
    confirmText: existing
        ? badgeTonText('检查开启结果', 'Check status')
        : badgeTonText('检查发行结果', 'Check issuance'),
    cancelText: badgeTonText('稍后继续', 'Resume later'),
  );
  if ((!check && !existing) || !context.mounted || !account.valid) return null;
  final latest = await refresh();
  if (existing) return latest;
  if (!latest.awaitingTestnetIssue) return latest;
  if (context.mounted) {
    showToast(
      context,
      badgeTonText('尚未确认，请稍后在「我发行的」中查看。', 'Still pending. Check Issued later.'),
    );
  }
  return null;
}

class BadgeNftActivationButton extends StatelessWidget {
  const BadgeNftActivationButton({
    super.key,
    required this.campaign,
    required this.onPressed,
  });

  final CommunityBadgeCampaign campaign;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (badgeTestnetOrigin == null || campaign.tonTestnet) {
      return const SizedBox.shrink();
    }
    return NavoGlassButton(
      icon: const Icon(Icons.account_balance_wallet_outlined, size: 20),
      label: campaign.pendingNftActivation
          ? badgeTonText(
              '继续开启 NFT 升级 · TON 测试网',
              'Resume NFT setup · TON testnet',
            )
          : badgeTonText(
              '开启 NFT 升级 · TON 测试网',
              'Enable NFT upgrades · TON testnet',
            ),
      onPressed: onPressed,
    );
  }
}

String badgeNftLabel(BadgeNftState state) => switch (state) {
  BadgeNftState.available => badgeTonText('可升级 NFT', 'NFT available'),
  BadgeNftState.minted => badgeTonText('已上链', 'Minted'),
  BadgeNftState.gifted => badgeTonText('已转赠', 'Transferred'),
};

/// Only a detail view contacts the chain. Cards use one passport snapshot,
/// with a per-claim override while a wallet handoff is in progress.
class BadgeNftSync {
  static final _reads = <String, Future<BadgeNftState>>{};
  static final _live = <String, ValueNotifier<BadgeNftState?>>{};

  static ValueNotifier<BadgeNftState?> watch(CommunityBadgeClaim claim) {
    final key = claim.statusKey;
    final result = _live.remove(key) ?? ValueNotifier<BadgeNftState?>(null);
    _live[key] = result;
    if (_live.length > 256) _live.remove(_live.keys.first);
    return result;
  }

  static void seed(List<CommunityBadgeClaim> claims) {
    for (final c in claims) {
      if (c.supportsNft &&
          c.nftState != null &&
          !_reads.containsKey(c.statusKey)) {
        _live[c.statusKey]?.value = c.nftState;
      }
    }
  }

  static Future<BadgeNftState> refresh(CommunityBadgeClaim claim) {
    final key = claim.statusKey;
    return _reads[key] ??= _read(claim)
        .then((value) {
          watch(claim).value = value;
          return value;
        })
        .whenComplete(() {
          _reads.remove(key);
        });
  }

  static Future<BadgeNftState> _read(CommunityBadgeClaim claim) async {
    final origin = badgeTestnetOrigin!;
    final response = await http
        .post(
          origin.replace(path: '/ton/status'),
          headers: {
            'Content-Type': 'application/json',
            'Origin': origin.origin,
          },
          body: jsonEncode({'claim': true, 'token': claim.publicToken}),
        )
        .timeout(const Duration(seconds: 16));
    if (response.statusCode != 200) throw const FormatException();
    final data = jsonDecode(response.body);
    if (data is! Map || data['collection'] != claim.campaign.tonCollection) {
      throw const FormatException();
    }
    if (claim.held &&
        claim.wallet.isNotEmpty &&
        data['action'] == 'gift' &&
        data['owner'] is String) {
      return data['owner'] == claim.wallet
          ? BadgeNftState.minted
          : BadgeNftState.gifted;
    }
    return switch ((data['action'], data['nft_state'])) {
      ('upgrade', 'available') => BadgeNftState.available,
      ('gift', 'minted') => BadgeNftState.minted,
      ('gift', 'gifted') => BadgeNftState.gifted,
      _ => throw const FormatException(),
    };
  }
}

class BadgeTestnetButton extends StatefulWidget {
  const BadgeTestnetButton({
    super.key,
    required this.claim,
    this.account,
    this.publicView = false,
    this.onCollect,
  });
  final CommunityBadgeClaim claim;
  final BadgeAccount? account;
  final bool publicView;
  final VoidCallback? onCollect;
  @override
  State<BadgeTestnetButton> createState() => _BadgeTestnetButtonState();
}

class _BadgeTestnetButtonState extends State<BadgeTestnetButton> {
  bool _busy = false, _checking = false, _failed = false;
  bool _waiting = false;
  late final AppLifecycleListener _lifecycle;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume);
    if (widget.claim.supportsNft) {
      unawaited(_refresh());
    }
  }

  @override
  void didUpdateWidget(BadgeTestnetButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.claim.statusKey != widget.claim.statusKey ||
        oldWidget.claim.supportsNft != widget.claim.supportsNft) {
      _retry?.cancel();
      _waiting = _checking = _busy = _failed = false;
      if (widget.claim.supportsNft) unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  bool get currentAccount => widget.account?.valid ?? true;

  void _resume() {
    if (!_waiting || !mounted) return;
    _waiting = false;
    unawaited(_refresh(afterWallet: true));
  }

  Future<void> _refresh({bool afterWallet = false}) async {
    if (_checking || !mounted) return;
    final claim = widget.claim;
    final before = BadgeNftSync.watch(claim).value ?? claim.nftState;
    _retry?.cancel();
    setState(() => _checking = true);
    try {
      final result = await BadgeNftSync.refresh(claim);
      if (!mounted || widget.claim.statusKey != claim.statusKey) return;
      _failed = false;
      if (before != result && currentAccount) {
        CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
          widget.account?.slot,
        );
      }
      // A wallet can return before finality. Do one bounded follow-up.
      if (afterWallet && before == result) {
        _retry = Timer(const Duration(seconds: 6), _refresh);
      }
    } catch (_) {
      if (mounted && widget.claim.statusKey == claim.statusKey) {
        _failed = true;
      }
    } finally {
      if (mounted && widget.claim.statusKey == claim.statusKey) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _launch(String mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    final claim = widget.claim;
    final account = widget.account;
    final client = account?.client ?? TdClient.shared.requestClientId;
    final slot = account?.slot ?? TdClient.shared.activeSlot;
    bool current() =>
        mounted &&
        claim.id == widget.claim.id &&
        badgeAccountCurrent(account, slot, client);
    try {
      if (mode != 'upgrade') {
        if (mode == 'transfer') {
          final choice = await showNavoGlassActionSheet<String>(
            context: context,
            title: badgeTonText('转赠 NFT', 'Transfer NFT'),
            message:
                '${claim.campaign.badgeTitle} · #${claim.serialNumber.toString().padLeft(4, "0")} · TON Testnet',
            actions: [
              NavoGlassAction(
                label: badgeTonText('从聊天中选择', 'Choose from chats'),
                value: 'person',
                icon: const Icon(Icons.chat_bubble_outline_rounded),
              ),
              NavoGlassAction(
                label: badgeTonText('输入钱包地址', 'Enter wallet address'),
                value: 'manual',
                icon: const Icon(Icons.account_balance_wallet_outlined),
              ),
            ],
          );
          if (!mounted || !current() || choice == null) return;
          if (choice == 'person') {
            await openBadgeTransfers(context, account: account, claim: claim);
            if (current()) await _refresh(afterWallet: true);
            return;
          }
          _waiting = true;
        }
        final proof = Uri.parse(claim.proofUrl);
        await _openWallet(
          proof.replace(
            queryParameters: {...proof.queryParameters, 'mode': mode},
          ),
        );
        return;
      }
      final id = (await badgeAccountMe(account, client)).int64('id');
      if (!current() || id == null) return;
      final bound =
          await (account?.authorize() ??
              ResourceController.shared.bindOwnerAutomatically(
                expectedTgUserId: id,
              ));
      if (!mounted || !current()) return;
      if (!bound) {
        final result =
            await (account?.bind(context) ??
                showTelegramIdentityBindingSheet(context));
        if (!current() || result != true) return;
      }
      if (!mounted || !current()) return;
      if (!await confirmDialog(
            context,
            title: badgeTonText('确认升级 NFT', 'Confirm NFT upgrade'),
            message:
                badgeUpgradeCost(claim.campaign.tonPriceNano) +
                badgeTonText(
                  '\n确认后锁价 10 分钟。请在钱包页核对实际金额。',
                  '\nPrice held for 10 minutes. Review the total before signing.',
                ),
            confirmText: badgeTonText('锁价并继续', 'Reserve price'),
          ) ||
          !mounted ||
          !current())
        return;
      final uri = await CommunityPassportApi.testnetLaunch(
        token: claim.publicToken,
        userId: id,
        issue: false,
      );
      if (!current() ||
          (await badgeAccountMe(account, client)).int64('id') != id ||
          !current()) {
        return;
      }
      _waiting = true;
      await _openWallet(uri);
    } catch (_) {
      _waiting = false;
      if (mounted) {
        showToast(
          context,
          badgeTonText(
            '请确认领取账号和网络后重试。',
            'Check the original claiming account and connection.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final claim = widget.claim;
    if (!claim.supportsNft) return const SizedBox.shrink();
    return ValueListenableBuilder<BadgeNftState?>(
      valueListenable: BadgeNftSync.watch(claim),
      builder: (context, live, _) {
        final state = live ?? claim.nftState;
        final canUpgrade =
            !widget.publicView &&
            !claim.campaign.directNft &&
            state == BadgeNftState.available;
        final canGift =
            !widget.publicView &&
            state == BadgeNftState.minted &&
            (claim.held || !claim.received && claim.wallet.isEmpty);
        final canSend = !_checking && !_busy && !_failed;
        final t = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12, top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        badgeTonText('TON 测试网', 'TON testnet'),
                        if (state != null) badgeNftLabel(state),
                      ].join(' · '),
                      style: t.titleSmall,
                    ),
                  ),
                  IconButton(
                    onPressed: _checking || _busy ? null : _refresh,
                    tooltip: badgeTonText('重新查询链上状态', 'Check chain status'),
                    icon: _checking
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ],
              ),
              if (!widget.publicView &&
                  state == BadgeNftState.minted &&
                  !claim.held)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    badgeTonText(
                      '请在「我的徽章」绑定持有钱包，验证后即可佩戴。',
                      'Link the holding wallet in My Badges to wear this NFT.',
                    ),
                    style: t.bodySmall,
                  ),
                ),
              if (_failed || canUpgrade || state == BadgeNftState.gifted) ...[
                Text(
                  _failed
                      ? badgeTonText(
                          '暂时无法确认链上状态，请刷新后再操作。',
                          'Could not verify the chain. Refresh before proceeding.',
                        )
                      : canUpgrade
                      ? badgeUpgradeCost(claim.campaign.tonPriceNano)
                      : badgeTonText(
                          'NFT 已转出，保留历史记录，不能继续佩戴。',
                          'Transferred. History is preserved and wear is disabled.',
                        ),
                  style: t.bodySmall,
                ),
                const SizedBox(height: 10),
              ],
              if (!claim.campaign.directNft &&
                  widget.onCollect != null &&
                  state != BadgeNftState.minted &&
                  state != BadgeNftState.gifted) ...[
                NavoGlassButton(
                  label: badgeTonText('免费收藏', 'Keep for free'),
                  prominent: true,
                  onPressed: _busy ? null : widget.onCollect,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 19),
                ),
                const SizedBox(height: 8),
              ],
              if (canUpgrade)
                NavoGlassButton(
                  label: badgeTonText('升级为 NFT', 'Upgrade to NFT'),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 19),
                  onPressed: canSend ? () => _launch('upgrade') : null,
                ),
              if (widget.publicView || !canUpgrade && state != null)
                NavoGlassButton(
                  label: badgeTonText('查看 NFT', 'View NFT'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 19),
                  onPressed: _busy ? null : () => _launch('view'),
                ),
              if (canGift && claim.held && badgeMarketEnabled) ...[
                const SizedBox(height: 8),
                NavoGlassButton(
                  label: badgeTonText('出售 NFT', 'Sell NFT'),
                  icon: const Icon(Icons.sell_outlined, size: 19),
                  onPressed: _busy
                      ? null
                      : () async {
                          await openBadgeSale(
                            context,
                            account: widget.account,
                            claim: claim,
                          );
                          if (mounted) await _refresh(afterWallet: true);
                        },
                ),
              ],
              if (canGift) ...[
                const SizedBox(height: 8),
                NavoGlassButton(
                  label: badgeTonText('转赠 NFT', 'Transfer NFT'),
                  icon: const Icon(Icons.card_giftcard, size: 19),
                  onPressed: canSend ? () => _launch('transfer') : null,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Once a transfer is observed, remove all stale wear actions from open sheets.
class BadgeWearControl extends StatelessWidget {
  const BadgeWearControl({super.key, required this.claim, required this.child});
  final CommunityBadgeClaim claim;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!claim.supportsNft) return child;
    return ValueListenableBuilder<BadgeNftState?>(
      valueListenable: BadgeNftSync.watch(claim),
      builder: (_, state, _) {
        final latest = state ?? claim.nftState;
        if (latest == BadgeNftState.gifted ||
            (latest == BadgeNftState.minted && !claim.held)) {
          return const SizedBox.shrink();
        }
        return child;
      },
    );
  }
}

String directBadgeCost(CommunityBadgeCampaign c, int? style) {
  const t = badgeTonText;
  if (!c.isAvailable) return t('NFT 领取已结束', 'Minting has closed');
  if (c.chooseStyle && style == null) {
    return t('请先选款查看费用 · TON 测试网', 'Select a design to see fees · TON testnet');
  }
  final price = c.priceAt(style);
  if (price == null) return t('尚未完成发行', 'Issuance pending');
  return t(
        '直接领取 NFT · 链上确认后到账。',
        'Mint directly. Delivered after confirmation. ',
      ) +
      badgeUpgradeCost(price, direct: true);
}

// A browser return is never proof of minting. Only accept the authenticated
// claim produced after the testnet reader has verified the numbered item.
Future<CommunityBadgeClaim?> claimDirectNft(
  BuildContext context,
  CommunityBadgeCampaign campaign,
  int user,
  int? style,
  bool Function() current, {
  String? appearance,
}) async {
  if (!await confirmDialog(
        context,
        title: badgeTonText('确认领取 NFT', 'Confirm mint'),
        message:
            directBadgeCost(campaign, style) +
            badgeTonText(
              '\n确认后锁价 10 分钟，已有订单按原价继续。',
              '\nOrders hold their price for 10 minutes. Existing reservations keep the original price.',
            ),
        confirmText: badgeTonText('确认并继续', 'Continue'),
      ) ||
      !current() ||
      !context.mounted)
    return null;
  final result = await CommunityPassportApi.directOrder(
    campaign,
    user,
    style,
    appearance: appearance,
  );
  if (!context.mounted || !current()) return null;
  CommunityBadgeClaim readClaim(Map<String, dynamic> data) {
    final row = Map<String, dynamic>.from(data['claim'] as Map);
    final claim = CommunityBadgeClaim.fromJson(
      row,
      wallet: row['wallet'] as String? ?? '',
    );
    if (claim.campaign.id != campaign.id ||
        !claim.campaign.directNft ||
        !claim.onChain) {
      throw const CommunityPassportException('invalid_response');
    }
    return claim;
  }

  if (result['claim'] is Map) return readClaim(result);
  if (result['pending'] != true) {
    final token = result['token'],
        ticket = result['ticket'],
        index = result['style_index'];
    if (token is! String ||
        !RegExp(r'^[0-9a-f-]{36}$').hasMatch(token) ||
        ticket is! String ||
        !RegExp(r'^[0-9a-f-]{72}$').hasMatch(ticket) ||
        (campaign.chooseStyle && index != style) ||
        int.tryParse('${result['price_nano']}') == null) {
      throw const CommunityPassportException('invalid_response');
    }
    final locked = int.parse(result['price_nano'].toString());
    final reserved = result['appearance'];
    final changedLook =
        reserved != null && appearance != null && reserved != appearance;
    final names = badgeEffects[reserved];
    if (changedLook && names == null) {
      throw const CommunityPassportException('invalid_response');
    }
    if (changedLook ||
        locked != campaign.priceAt(campaign.chooseStyle ? style : null)) {
      if (!await confirmDialog(
            context,
            title: changedLook
                ? badgeTonText('确认已锁定的外观', 'Review reserved look')
                : badgeTonText('核对订单锁定价', 'Review locked price'),
            message:
                (changedLook && names != null
                    ? badgeTonText(
                        '此订单已锁定「${names.first}」。如需更换，请等订单过期后重选。\n',
                        'Reserved look: ${names.last}. To change it, wait for the order to expire.\n',
                      )
                    : '') +
                badgeUpgradeCost(locked, direct: true),
            confirmText: badgeTonText('前往钱包', 'Continue to wallet'),
          ) ||
          !current() ||
          !context.mounted)
        return null;
    }
    await _openWallet(
      badgeTestnetOrigin!.replace(
        path: '/pass.html',
        queryParameters: {'claim': token},
        fragment: 'ton=$ticket',
      ),
    );
  }
  if (!context.mounted || !current()) return null;
  final check = await confirmDialog(
    context,
    title: badgeTonText('等待 NFT 到账', 'Waiting for your NFT'),
    message: badgeTonText(
      '请在钱包确认一次即可。链上确认后会自动加入「我领取的」。未完成的付款将在约 10 分钟后释放名额。',
      'Confirm once in your wallet. Your NFT will appear after confirmation. Unpaid reservations expire in about 10 minutes.',
    ),
    confirmText: badgeTonText('检查领取结果', 'Check status'),
    cancelText: badgeTonText('稍后查看', 'Later'),
  );
  if (!check || !current()) return null;
  final latest = await CommunityPassportApi.directOrder(
    campaign,
    user,
    style,
    check: true,
  );
  if (latest['claim'] is Map) return readClaim(latest);
  throw const CommunityPassportException('payment_pending');
}
