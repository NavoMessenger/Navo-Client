import 'package:flutter/material.dart';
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
import 'community_badge_models.dart';
import 'community_passport_api.dart';

String badgeTonText(String zh, String en) =>
    AppStrings.currentLocaleKey.startsWith('zh') ? zh : en;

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
}) async {
  if (!existing && !campaign.awaitingTestnetIssue) return campaign;
  if (existing && campaign.tonTestnet) return campaign;
  await account.requireOwner(campaign.chatId);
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

  if (existing) {
    final latest = await refresh();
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
    final latest = await refresh();
    if (!latest.awaitingTestnetIssue) return latest;
  }
  if (!context.mounted) return null;
  if (!await account.authorize()) {
    if (!context.mounted || await account.bind(context) != true) return null;
  }
  account.check();
  final uri = await CommunityPassportApi.testnetLaunch(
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

class BadgeTestnetButton extends StatefulWidget {
  const BadgeTestnetButton({
    super.key,
    required this.claim,
    this.account,
    this.publicView = false,
  });
  final CommunityBadgeClaim claim;
  final BadgeAccount? account;
  final bool publicView;
  @override
  State<BadgeTestnetButton> createState() => _BadgeTestnetButtonState();
}

class _BadgeTestnetButtonState extends State<BadgeTestnetButton> {
  bool _busy = false;
  Future<void> _launch() async {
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
      if (widget.publicView) {
        await _openWallet(Uri.parse(claim.proofUrl));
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
      await _openWallet(uri);
    } catch (_) {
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
    if (!widget.claim.campaign.tonTestnet ||
        widget.claim.publicToken.isEmpty ||
        badgeTestnetOrigin == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 8),
      child: NavoGlassButton(
        icon: const Icon(Icons.account_balance_wallet_outlined, size: 20),
        label: widget.publicView
            ? badgeTonText('查看 NFT · TON 测试网', 'View NFT · TON testnet')
            : badgeTonText(
                '升级或转赠 NFT · TON 测试网',
                'Upgrade or gift NFT · TON testnet',
              ),
        onPressed: _busy ? null : _launch,
      ),
    );
  }
}
