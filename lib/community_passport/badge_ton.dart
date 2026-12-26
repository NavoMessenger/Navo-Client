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
}) async {
  if (!campaign.awaitingTestnetIssue) return campaign;
  await account.requireOwner(campaign.chatId);
  Future<CommunityBadgeCampaign> refresh() async {
    final latest = await CommunityPassportApi.preview(campaign.publicToken);
    account.check();
    if (latest.id != campaign.id || !latest.tonTestnet) {
      throw const CommunityPassportException('invalid_response');
    }
    return latest;
  }

  if (resumed) {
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
  );
  account.check();
  if (!context.mounted) return null;
  await _openWallet(uri);
  if (!context.mounted || !account.valid) return null;
  final check = await confirmDialog(
    context,
    title: badgeTonText('等待测试网确认', 'Awaiting testnet confirmation'),
    message: badgeTonText(
      '请在网页连接测试网钱包并确认发行。可稍后从「我发行的」继续。',
      'Connect your testnet wallet on the web and confirm issuance. You can resume from Issued later.',
    ),
    confirmText: badgeTonText('检查发行结果', 'Check issuance'),
    cancelText: badgeTonText('稍后继续', 'Resume later'),
  );
  if (!check || !context.mounted || !account.valid) return null;
  final latest = await refresh();
  if (!latest.awaitingTestnetIssue) return latest;
  if (context.mounted) {
    showToast(
      context,
      badgeTonText('尚未确认，请稍后在「我发行的」中查看。', 'Still pending. Check Issued later.'),
    );
  }
  return null;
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
