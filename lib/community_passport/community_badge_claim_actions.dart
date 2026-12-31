import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../resource/owner_binding_sheet.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart' show ChatSummary;
import '../theme/app_theme.dart';
import 'badge_account.dart';
import 'badge_ton.dart';
import 'badge_motion_export.dart';
import 'community_badge_actions.dart';
import 'community_badge_card.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';

part 'badge_wear_share.dart';

class CommunityBadgePostClaimActions extends StatefulWidget {
  final BadgeAccount? account;
  const CommunityBadgePostClaimActions({
    this.account,
    super.key,
    required this.claim,
    required this.slot,
    required this.clientId,
    required this.userId,
  });

  final CommunityBadgeClaim claim;
  final int slot;
  final int clientId;
  final int userId;

  @override
  State<CommunityBadgePostClaimActions> createState() =>
      _CommunityBadgePostClaimActionsState();
}

class _CommunityBadgePostClaimActionsState
    extends State<CommunityBadgePostClaimActions> {
  bool _collected = false;
  bool _wearing = false;
  bool _worn = false;

  bool get _current =>
      badgeAccountCurrent(widget.account, widget.slot, widget.clientId);

  Future<void> _wear() async {
    if (_wearing || _worn) return;
    if (!_current) {
      showToast(context, AppStringKeys.communityPassportAccountChanged);
      return;
    }
    setState(() => _wearing = true);
    Future<void> equip() => CommunityPassportApi.equipCommunityBadge(
      tgUserId: widget.userId,
      claimId: widget.claim.id,
      scope: CommunityBadgeWearScope.featured,
      scopeChatId: 0,
    );
    try {
      try {
        await equip();
      } on CommunityPassportException catch (error) {
        if (error.code != 'identity_required') rethrow;
        if (!mounted || !_current) return;
        final bound =
            await (widget.account?.bind(context) ??
                showTelegramIdentityBindingSheet(context));
        if (bound != true || !mounted || !_current) return;
        await equip();
      }
      if (!_current) return;
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      if (!mounted) return;
      setState(() => _worn = true);
      await BadgeWearShareSession(
        claim: widget.claim,
        account: widget.account,
        slot: widget.slot,
        clientId: widget.clientId,
        userId: widget.userId,
      ).show(context);
    } on CommunityPassportException catch (error) {
      if (mounted && _current) {
        showToast(
          context,
          error.code.contains('wear_limit')
              ? AppStringKeys.communityPassportWearLimit
              : AppStringKeys.communityPassportActionFailed,
        );
      }
    } catch (_) {
      if (mounted && _current) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) setState(() => _wearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_wearing && !_worn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CommunityBadgeClaimCompactCard(claim: widget.claim),
        const SizedBox(height: 12),
        Text(
          AppStrings.t(AppStringKeys.communityPassportClaimedSuccess, {
            'value1': widget.claim.serialNumber,
          }),
          textAlign: TextAlign.center,
          style: AppTextStyle.title(context.colors.textPrimary),
        ),
        const SizedBox(height: 8),
        if (widget.account != null)
          Text(widget.account!.name, textAlign: TextAlign.center),
        if (widget.claim.campaign.tonTestnet)
          if (_collected)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                badgeTonText(
                  '已免费收藏，随时可在「我领取的」中升级。',
                  'Saved for free. Upgrade later from your collection.',
                ),
                textAlign: TextAlign.center,
              ),
            )
          else
            BadgeTestnetButton(
              claim: widget.claim,
              account: widget.account,
              onCollect: () {
                if (_current) setState(() => _collected = true);
              },
            ),
        const SizedBox(height: 8),
        BadgeWearControl(
          claim: widget.claim,
          child: NavoGlassButton(
            onPressed: editable ? _wear : null,
            prominent: true,
            height: 50,
            icon: Icon(
              _worn ? NavoGlyph.check : Icons.workspace_premium_rounded,
            ),
            label: AppStrings.t(
              _worn
                  ? AppStringKeys.communityPassportWearDone
                  : _wearing
                  ? AppStringKeys.communityPassportWearing
                  : AppStringKeys.communityPassportWearAction,
            ),
          ),
        ),
        BadgeShareActions(
          campaign: widget.claim.campaign,
          claim: widget.claim,
          account: widget.account,
        ),
      ],
    );
  }
}

Widget _storyCardPreview({
  CommunityBadgeClaim? claim,
  CommunityBadgeCampaign? campaign,
  required GlobalKey cardKey,
  required double height,
}) => SizedBox(
  height: height,
  child: Center(
    child: FittedBox(
      child: RepaintBoundary(
        key: cardKey,
        child: SizedBox(
          width: 360,
          height: 640,
          child: claim != null
              ? CommunityBadgeStoryCard(claim: claim)
              : CommunityBadgeStoryCard.issue(issue: campaign!),
        ),
      ),
    ),
  ),
);

Future<Uint8List?> _captureStoryCard(GlobalKey cardKey) async {
  await WidgetsBinding.instance.endOfFrame;
  final boundary = cardKey.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary || boundary.size.width <= 0) {
    return null;
  }
  return captureCommunityBadgePng(
    cardKey,
    pixelRatio: 1080 / boundary.size.width,
  );
}

Future<void> showCommunityBadgeClaimCelebration(
  BuildContext context,
  CommunityBadgeClaim claim, {
  BadgeAccount? account,
  ValueChanged<List<CommunityBadgeWearSlot>>? onWearState,
}) async {
  if (!await _confirmOwnBadge(context, claim, account: account) ||
      !context.mounted) {
    return;
  }
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _ClaimCelebrationSheet(
      account: account,
      claim: claim,
      onWearState: onWearState,
    ),
  );
}

Future<bool> _confirmOwnBadge(
  BuildContext context,
  CommunityBadgeClaim claim, {
  BadgeAccount? account,
}) async {
  final slot = (account?.slot ?? TdClient.shared.activeSlot);
  final client = (account?.client ?? TdClient.shared.requestClientId);
  try {
    final me = await badgeAccountMe(account, client);
    if (!context.mounted || !badgeAccountCurrent(account, slot, client)) {
      return false;
    }
    final userId = me.int64('id') ?? 0;
    final ownClaims = claim.onChain
        ? (await CommunityPassportApi.wallet(userId)).items.where((c) => c.held)
        : await (account?.claims() ?? CommunityPassportApi.passport(userId));
    if (!context.mounted || !badgeAccountCurrent(account, slot, client)) {
      return false;
    }
    if (claim.id.isEmpty ||
        !ownClaims.any((own) => own.id == claim.id && own.canWear)) {
      showToast(context, AppStringKeys.communityPassportActionFailed);
      return false;
    }
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStringKeys.communityPassportActionFailed);
    }
    return false;
  }
  return true;
}

class _ClaimCelebrationSheet extends StatefulWidget {
  final BadgeAccount? account;
  final ValueChanged<List<CommunityBadgeWearSlot>>? onWearState;
  const _ClaimCelebrationSheet({
    this.account,
    required this.claim,
    this.onWearState,
  });
  final CommunityBadgeClaim claim;

  @override
  State<_ClaimCelebrationSheet> createState() => _ClaimCelebrationSheetState();
}

class _ClaimCelebrationSheetState extends State<_ClaimCelebrationSheet> {
  bool _wearing = false;
  bool _loadingWearState = true;
  int _wearStateRevision = 0;
  List<CommunityBadgeWearSlot> _wearSlots = const [];
  late final int _slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
  late final int _clientId =
      (widget.account?.client ?? TdClient.shared.requestClientId);
  StreamSubscription<int>? _accountChanges;

  @override
  void initState() {
    super.initState();
    // Capture the originating account before any asynchronous work.
    final slot = _slot;
    final client = _clientId;
    _accountChanges = TdClient.shared.onActiveClientChanged.listen((_) {
      if (mounted && !badgeAccountCurrent(widget.account, slot, client)) {
        setState(() {});
      }
    });
    CommunityBadgeWearResolver.shared.addListener(_loadWearState);
    unawaited(_loadWearState());
  }

  @override
  void dispose() {
    _accountChanges?.cancel();
    CommunityBadgeWearResolver.shared.removeListener(_loadWearState);
    super.dispose();
  }

  Future<void> _loadWearState() async {
    final revision = ++_wearStateRevision;
    final account = widget.account;
    final onWearState = widget.onWearState;
    if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
      return;
    }
    try {
      final me = await badgeAccountMe(account, _clientId);
      if (revision != _wearStateRevision ||
          !badgeAccountCurrent(account, _slot, _clientId)) {
        return;
      }
      final slots =
          await (account?.wearSlots() ??
              CommunityPassportApi.getMyCommunityBadgeWearState(
                tgUserId: me.int64('id') ?? 0,
              ));
      if (revision != _wearStateRevision ||
          !badgeAccountCurrent(account, _slot, _clientId)) {
        return;
      }
      onWearState?.call(slots);
      if (!mounted) return;
      setState(
        () => _wearSlots = slots
            .where((slot) => slot.matches(widget.claim))
            .toList(),
      );
    } catch (_) {
      /* Wear/remove actions query fresh state and handle identity errors. */
    } finally {
      if (mounted && _loadingWearState && revision == _wearStateRevision) {
        setState(() => _loadingWearState = false);
      }
    }
  }

  Future<void> _remove(CommunityBadgeWearScope scope) async {
    if (_wearing || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
      return;
    }
    setState(() => _wearing = true);
    try {
      final me = await badgeAccountMe(widget.account, _clientId);
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      final userId = me.int64('id') ?? 0;
      final slots = await CommunityPassportApi.getMyCommunityBadgeWearState(
        tgUserId: userId,
      );
      for (final slot in slots.where(
        (slot) => slot.scope == scope && slot.matches(widget.claim),
      )) {
        if (!mounted ||
            !badgeAccountCurrent(widget.account, _slot, _clientId)) {
          return;
        }
        await CommunityPassportApi.unequipCommunityBadge(
          tgUserId: userId,
          scope: scope,
          scopeChatId: slot.scopeChatId,
          campaignId: widget.claim.campaign.id,
          claimId: widget.claim.id,
        );
      }
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      // invalidateCurrentAccount already notifies our wear-state listener.
      if (mounted && badgeAccountCurrent(widget.account, _slot, _clientId)) {
        showToast(context, AppStringKeys.communityPassportWearRemoved);
      }
    } on CommunityPassportException catch (error) {
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      if (error.code == 'identity_required') {
        final bound =
            await (widget.account?.bind(context) ??
                showTelegramIdentityBindingSheet(context));
        if (mounted &&
            bound == true &&
            badgeAccountCurrent(widget.account, _slot, _clientId)) {
          setState(() => _wearing = false);
          return _remove(scope);
        }
      } else {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } catch (_) {
      if (mounted && badgeAccountCurrent(widget.account, _slot, _clientId)) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) setState(() => _wearing = false);
    }
  }

  Future<void> _wear() async {
    if (_wearing || widget.claim.id.isEmpty) return;
    if (!badgeAccountCurrent(widget.account, _slot, _clientId)) {
      showToast(context, AppStringKeys.communityPassportAccountChanged);
      return;
    }
    setState(() => _wearing = true);
    try {
      final me = await badgeAccountMe(widget.account, _clientId);
      if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
      final userId = me.int64('id') ?? 0;
      final slots = await CommunityPassportApi.getMyCommunityBadgeWearState(
        tgUserId: userId,
      );
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      final featuredSlots = slots
          .where((slot) => slot.scope == CommunityBadgeWearScope.featured)
          .toList();
      final alreadyFeatured = featuredSlots.any(
        (slot) => slot.matches(widget.claim),
      );
      if (!alreadyFeatured && featuredSlots.length >= 5) {
        showToast(context, AppStringKeys.communityPassportWearLimit);
        return;
      }
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      if (!alreadyFeatured) {
        await CommunityPassportApi.equipCommunityBadge(
          tgUserId: userId,
          claimId: widget.claim.id,
          scope: CommunityBadgeWearScope.featured,
          scopeChatId: 0,
        );
      }
      if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      if (!mounted || alreadyFeatured) return;
      await BadgeWearShareSession(
        claim: widget.claim,
        account: widget.account,
        slot: _slot,
        clientId: _clientId,
        userId: userId,
      ).show(context);
    } on CommunityPassportException catch (error) {
      if (!mounted) return;
      if (error.code.contains('wear_limit')) {
        showToast(context, AppStringKeys.communityPassportWearLimit);
        return;
      }
      if (error.code == 'identity_required') {
        final bound =
            await (widget.account?.bind(context) ??
                showTelegramIdentityBindingSheet(context));
        if (bound == true && mounted) {
          setState(() => _wearing = false);
          return _wear();
        }
      } else if (error.code == 'account_changed') {
        showToast(context, AppStringKeys.communityPassportAccountChanged);
      } else {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) setState(() => _wearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!badgeAccountCurrent(widget.account, _slot, _clientId)) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          AppStrings.t(AppStringKeys.communityPassportAccountChanged),
        ),
      );
    }
    final claim = widget.claim;
    final featured = _wearSlots.any(
      (slot) => slot.scope == CommunityBadgeWearScope.featured,
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              (widget.account == null ? '' : '${widget.account!.name} · ') +
                  AppStrings.t(AppStringKeys.communityPassportCelebrateTitle),
              textAlign: TextAlign.center,
              style: AppTextStyle.display(
                context.colors.textPrimary,
                weight: AppTextWeight.bold,
              ).copyWith(fontSize: AppTextSize.largeDisplay),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t(AppStringKeys.communityPassportCelebrateBody),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(context.colors.textSecondary),
            ),
            const SizedBox(height: 18),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: NavoReveal(
                  celebrate: true,
                  child: CommunityBadgeClaimCompactCard(claim: claim),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ClaimFact(
                    icon: Icons.verified_user_rounded,
                    label: claim.received
                        ? badgeTonText('持有 NFT', 'Owned NFT')
                        : AppStrings.t(
                            AppStringKeys.communityPassportVerifiedMember,
                          ),
                  ),
                  _ClaimFact(
                    icon: Icons.event_available_rounded,
                    label: claim.received
                        ? badgeTonText('链上持有人', 'Current owner')
                        : AppStrings.t(
                            AppStringKeys.communityPassportClaimedOn,
                            {
                              'value1': MaterialLocalizations.of(
                                context,
                              ).formatShortDate(claim.claimedAt.toLocal()),
                            },
                          ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (claim.campaign.tonTestnet)
              BadgeTestnetButton(claim: claim, account: widget.account),
            BadgeWearControl(
              claim: claim,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!featured)
                    NavoGlassButton(
                      onPressed: _wearing || _loadingWearState ? null : _wear,
                      prominent: true,
                      height: 50,
                      icon: const Icon(
                        Icons.workspace_premium_rounded,
                        size: 20,
                      ),
                      label: _wearing
                          ? AppStrings.t(AppStringKeys.communityPassportWearing)
                          : AppStrings.t(
                              AppStringKeys.communityPassportWearAction,
                            ),
                    ),
                  if (_loadingWearState)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(child: NavoBusyIndicator()),
                    ),
                  for (final scope in CommunityBadgeWearScope.values)
                    if (_wearSlots.any((slot) => slot.scope == scope)) ...[
                      const SizedBox(height: 10),
                      NavoGlassButton(
                        onPressed: _wearing ? null : () => _remove(scope),
                        icon: const Icon(NavoGlyph.circleMinus, size: 20),
                        label: AppStrings.t(
                          scope == CommunityBadgeWearScope.featured
                              ? AppStringKeys
                                    .communityPassportWearRemoveFeatured
                              : AppStringKeys.communityPassportWearRemoveChat,
                        ),
                      ),
                    ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            BadgeShareActions(
              campaign: claim.campaign,
              claim: claim,
              account: widget.account,
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(AppStrings.t(AppStringKeys.communityPassportLater)),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClaimFact extends StatelessWidget {
  const _ClaimFact({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: context.colors.searchFill,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: context.colors.action),
        const SizedBox(width: 5),
        Text(label, style: AppTextStyle.caption(context.colors.textSecondary)),
      ],
    ),
  );
}

class BadgeShareActions extends StatelessWidget {
  const BadgeShareActions({
    super.key,
    required this.campaign,
    this.claim,
    this.account,
    this.onShare,
    this.disabled = false,
  });
  final CommunityBadgeCampaign campaign;
  final CommunityBadgeClaim? claim;
  final BadgeAccount? account;
  final VoidCallback? onShare;
  final bool disabled;

  Future<void> _shareChat(BuildContext context) async {
    final slot = account?.slot ?? TdClient.shared.activeSlot;
    final client = account?.client ?? TdClient.shared.requestClientId;
    bool current() =>
        context.mounted && badgeAccountCurrent(account, slot, client);
    if (!current()) return;
    final chat = await NavoRouter.pushPage<ChatSummary>(
      context,
      const ChatPickerView(title: AppStringKeys.chatForwardToTitle),
    );
    if (chat == null || !context.mounted || !current()) return;
    final caption = badgeDistributionCaption(
      campaign,
      personalUrl: claim?.proofUrl,
      serial: claim?.serialNumber,
    );
    final allowed = await confirmDialog(
      context,
      title: chat.title,
      message: caption,
      confirmText: AppStrings.t('composerSend'),
    );
    if (allowed != true || !current()) return;
    try {
      final result = await TdClient.shared.queryTo({
        '@type': 'sendMessage',
        'chat_id': chat.id,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': caption, 'entities': []},
        },
      }, client);
      if (result.type == 'error') throw StateError('send_failed');
      if (context.mounted && current()) showToast(context, 'badgeSendQueued');
    } catch (_) {
      if (context.mounted && current()) {
        showToast(context, AppStringKeys.communityPassportShareFailed);
      }
    }
  }

  Future<void> _bio(BuildContext context) async {
    final slot = account?.slot ?? TdClient.shared.activeSlot;
    final client = account?.client ?? TdClient.shared.requestClientId;
    bool current() =>
        context.mounted && badgeAccountCurrent(account, slot, client);
    var confirmed = false;
    try {
      final me = await badgeAccountMe(account, client);
      if (!current()) return;
      await CommunityBadgeTelegramActions.appendCommunityBadgeToBio(
        campaign: campaign,
        claim: claim,
        userId: me.int64('id')!,
        account: account,
        slot: slot,
        clientId: client,
        confirm: (updated) async {
          if (!current()) return false;
          confirmed =
              await confirmDialog(
                context,
                title: AppStrings.t('badgeBioAction'),
                message: updated,
                confirmText: AppStrings.t('badgeBioAction'),
              ) ==
              true;
          return confirmed && current();
        },
      );
      if (context.mounted && current() && confirmed) {
        showToast(context, 'badgeBioPublished');
      }
    } catch (e) {
      if (context.mounted && current()) {
        showToast(
          context,
          e is CommunityPassportException && e.code == 'bio_no_space'
              ? 'badgeBioNoSpace'
              : 'badgeBioPublishFailed',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = claim?.proofUrl ?? campaign.claimUrl;
    final personal = claim;
    final enabled = !disabled && (account?.valid ?? true);
    Widget action(IconData icon, String key, VoidCallback callback) =>
        TextButton.icon(
          onPressed: enabled ? callback : null,
          icon: Icon(icon, size: 19),
          label: Text(AppStrings.t(key)),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      children: [
        action(
          NavoGlyph.paperPlane,
          'badgeChatShare',
          () => _shareChat(context),
        ),
        action(
          Icons.auto_stories_rounded,
          AppStringKeys.communityPassportStoryAction,
          () {
            if (personal != null) {
              unawaited(
                showCommunityBadgeStorySheet(
                  context,
                  personal,
                  account: account,
                ),
              );
            } else {
              unawaited(
                showGlassSheet<void>(
                  context: context,
                  scrollMode: OverlayScrollMode.content,
                  builder: (_) => _CommunityBadgeStorySheet(
                    account: account,
                    campaign: campaign,
                  ),
                ),
              );
            }
          },
        ),
        action(Icons.edit_note_rounded, 'badgeBioAction', () => _bio(context)),
        action(
          NavoGlyph.share,
          'badgeShareMore',
          onShare ??
              () => shareTextLink(
                context,
                badgeDistributionCaption(
                  campaign,
                  personalUrl: link,
                  serial: personal?.serialNumber,
                ),
              ),
        ),
        action(NavoGlyph.link, 'badgeCopyLink', () async {
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) {
            showToast(context, AppStringKeys.communityPassportLinkCopied);
          }
        }),
      ],
    );
  }
}

Future<void> showCommunityBadgeStorySheet(
  BuildContext context,
  CommunityBadgeClaim claim, {
  BadgeAccount? account,
}) async {
  if (!await _confirmOwnBadge(context, claim, account: account) ||
      !context.mounted) {
    return;
  }
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _CommunityBadgeStorySheet(account: account, claim: claim),
  );
}

class _CommunityBadgeStorySheet extends StatefulWidget {
  final BadgeAccount? account;
  const _CommunityBadgeStorySheet({this.account, this.claim, this.campaign});
  final CommunityBadgeClaim? claim;
  final CommunityBadgeCampaign? campaign;

  @override
  State<_CommunityBadgeStorySheet> createState() =>
      _CommunityBadgeStorySheetState();
}

class _CommunityBadgeStorySheetState extends State<_CommunityBadgeStorySheet> {
  final _cardKey = GlobalKey();
  StreamSubscription<int>? _accountChanges;
  final _caption = TextEditingController();
  int _maxLength = 200;
  int _userId = 0;
  bool _loading = true;
  bool _movie = false;
  bool _publishing = false;
  CommunityBadgeStoryPrivacy _privacy = CommunityBadgeStoryPrivacy.contacts;
  late final int _slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
  late final int _clientId =
      (widget.account?.client ?? TdClient.shared.requestClientId);

  @override
  void initState() {
    super.initState();
    // Force both lazy session fields to capture the account that opened the sheet.
    if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
    _accountChanges = TdClient.shared.onActiveClientChanged.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final me = await badgeAccountMe(widget.account, _clientId);
      if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
      _userId = me.int64('id') ?? 0;
      _maxLength = await CommunityBadgeTelegramActions.optionLimit(
        'story_caption_length_max',
        200,
        clientId: _clientId,
      );
      _privacy = await CommunityBadgeTelegramActions.loadStoryPrivacy(_userId);
      _caption.text = widget.claim == null
          ? badgeDistributionCaption(widget.campaign!, maxLength: _maxLength)
          : buildCommunityBadgeStoryCaption(widget.claim!, _maxLength);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _publish() async {
    if (_publishing || _caption.text.characters.length > _maxLength) return;
    if (!badgeAccountCurrent(widget.account, _slot, _clientId)) {
      showToast(context, AppStringKeys.communityPassportAccountChanged);
      return;
    }
    setState(() => _publishing = true);
    try {
      final bytes = await _captureStoryCard(_cardKey);
      if (bytes == null) throw StateError('capture_failed');
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      final video = _movie
          ? await renderBadgeMovie(
              widget.claim?.campaign ?? widget.campaign!,
              claim: widget.claim,
              portrait: true,
              current: () =>
                  mounted &&
                  badgeAccountCurrent(widget.account, _slot, _clientId),
            )
          : null;
      try {
        await CommunityBadgeTelegramActions.publishCommunityBadgeStory(
          video: video,
          pngBytes: bytes,
          caption: _caption.text,
          privacy: _privacy,
          link: widget.claim?.proofUrl ?? widget.campaign!.claimUrl,
          account: widget.account,
          slot: _slot,
          clientId: _clientId,
        );
      } finally {
        await video?.discard();
      }
      if (!mounted || !badgeAccountCurrent(widget.account, _slot, _clientId)) {
        return;
      }
      showToast(context, AppStringKeys.communityPassportStoryPublished);
      Navigator.of(context).pop();
    } on CommunityPassportException catch (error) {
      if (mounted) showToast(context, _storyErrorKey(error.code));
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  @override
  void dispose() {
    _accountChanges?.cancel();
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      !badgeAccountCurrent(widget.account, _slot, _clientId)
      ? SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              AppStrings.t(AppStringKeys.communityPassportAccountChanged),
            ),
          ),
        )
      : SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  (widget.account == null ? '' : '${widget.account!.name} · ') +
                      AppStrings.t(
                        widget.claim == null
                            ? AppStringKeys.communityPassportStoryAction
                            : AppStringKeys.communityPassportStoryTitle,
                      ),
                  style: AppTextStyle.title(
                    context.colors.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  AppStrings.t(AppStringKeys.communityPassportStoryDuration),
                  style: AppTextStyle.footnote(context.colors.textSecondary),
                ),
                const SizedBox(height: 14),
                if (badgeHasMovie(
                  (widget.claim?.campaign ?? widget.campaign!).artworkUrl,
                ))
                  SwitchListTile(
                    title: Text(badgeTonText('发布动态海报', 'Use video poster')),
                    value: _movie,
                    onChanged: _publishing
                        ? null
                        : (v) => setState(() => _movie = v),
                  ),
                _storyCardPreview(
                  claim: widget.claim,
                  campaign: widget.campaign,
                  cardKey: _cardKey,
                  height: 300,
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<CommunityBadgeStoryPrivacy>(
                  initialValue: _privacy,
                  items: [
                    for (final value in CommunityBadgeStoryPrivacy.values)
                      DropdownMenuItem(
                        value: value,
                        child: Text(_privacyLabel(value)),
                      ),
                  ],
                  onChanged: _loading
                      ? null
                      : (value) => setState(() => _privacy = value ?? _privacy),
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      AppStringKeys.communityPassportStoryPrivacy,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _caption,
                  enabled: !_loading,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: _maxLength,
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      AppStringKeys.communityPassportStoryCaption,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                NavoGlassButton(
                  onPressed: _loading || _publishing ? null : _publish,
                  prominent: true,
                  height: 50,
                  label: _publishing
                      ? AppStrings.t(
                          AppStringKeys.communityPassportStoryPublishing,
                        )
                      : AppStrings.t(
                          AppStringKeys.communityPassportStoryPublish,
                        ),
                ),
              ],
            ),
          ),
        );
}

String _privacyLabel(CommunityBadgeStoryPrivacy value) => switch (value) {
  CommunityBadgeStoryPrivacy.everyone => AppStrings.t(
    AppStringKeys.communityPassportStoryEveryone,
  ),
  CommunityBadgeStoryPrivacy.contacts => AppStrings.t(
    AppStringKeys.communityPassportStoryContacts,
  ),
  CommunityBadgeStoryPrivacy.closeFriends => AppStrings.t(
    AppStringKeys.communityPassportStoryCloseFriends,
  ),
};

String _storyErrorKey(String code) => switch (code) {
  'account_changed' => AppStringKeys.communityPassportAccountChanged,
  'story_premium_required' => AppStringKeys.communityPassportStoryPremium,
  'story_pending' => AppStringKeys.communityPassportStoryPending,
  'story_active_limit' ||
  'story_weekly_limit' ||
  'story_monthly_limit' => AppStringKeys.communityPassportStoryLimit,
  _ => AppStringKeys.communityPassportActionFailed,
};
