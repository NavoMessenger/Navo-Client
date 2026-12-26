import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
import '../theme/app_theme.dart';
import 'badge_account.dart';
import 'badge_ton.dart';
import 'community_badge_actions.dart';
import 'community_badge_card.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_badge_navigation.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';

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
  final _cardKey = GlobalKey();
  bool _collected = false;
  bool _story = true;
  bool _bio = true;
  bool _wearing = false;
  bool _worn = false;
  String? _storyStatus;
  String? _bioStatus;

  bool get _current =>
      badgeAccountCurrent(widget.account, widget.slot, widget.clientId);

  Future<void> _wear() async {
    if (_wearing || _worn) return;
    if (!_current) {
      showToast(context, AppStringKeys.communityPassportAccountChanged);
      return;
    }
    final story = _story;
    final bio = _bio;
    setState(() => _wearing = true);
    Future<void> equip() => CommunityPassportApi.equipCommunityBadge(
      tgUserId: widget.userId,
      claimId: widget.claim.id,
      scope: CommunityBadgeWearScope.chat,
      scopeChatId: widget.claim.campaign.chatId,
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
      setState(() {
        _worn = true;
        if (story) {
          _storyStatus = AppStringKeys.communityPassportStoryPublishing;
        }
        if (bio) _bioStatus = 'badgeBioPublishing';
      });
      showToast(context, AppStringKeys.communityPassportWearDone);
      await Future.wait<void>([
        if (story) _publishStory(),
        if (bio) _publishBio(),
      ]);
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

  Future<void> _publishStory() async {
    var status = AppStringKeys.communityPassportStoryPublished;
    try {
      final bytes = await _captureStoryCard(_cardKey);
      if (!mounted || !_current) return;
      if (bytes == null) {
        throw const CommunityPassportException('encode_failed');
      }
      final maxLength = await CommunityBadgeTelegramActions.optionLimit(
        'story_caption_length_max',
        200,
        clientId: widget.clientId,
      );
      final privacy = await CommunityBadgeTelegramActions.loadStoryPrivacy(
        widget.userId,
      );
      final claim = widget.claim;
      final link = claim.campaign.isTargeted
          ? claim.proofUrl
          : claim.campaign.claimUrl;
      await CommunityBadgeTelegramActions.publishCommunityBadgeStory(
        pngBytes: bytes,
        caption: buildCommunityBadgeStoryCaption(
          claim,
          maxLength,
          linkOverride: link,
        ),
        privacy: privacy,
        link: link,
        account: widget.account,
        slot: widget.slot,
        clientId: widget.clientId,
      );
    } on CommunityPassportException catch (error) {
      final key = _storyErrorKey(error.code);
      status = key == AppStringKeys.communityPassportActionFailed
          ? 'badgeStoryPublishFailed'
          : key;
    } catch (_) {
      status = 'badgeStoryPublishFailed';
    }
    if (mounted && _current) setState(() => _storyStatus = status);
  }

  Future<void> _publishBio() async {
    var status = 'badgeBioPublished';
    try {
      await CommunityBadgeTelegramActions.appendCommunityBadgeToBio(
        claim: widget.claim,
        userId: widget.userId,
        account: widget.account,
        slot: widget.slot,
        clientId: widget.clientId,
      );
    } on CommunityPassportException catch (error) {
      status = error.code == 'bio_no_space'
          ? 'badgeBioNoSpace'
          : 'badgeBioPublishFailed';
    } catch (_) {
      status = 'badgeBioPublishFailed';
    }
    if (mounted && _current) setState(() => _bioStatus = status);
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_wearing && !_worn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_story)
          _storyCardPreview(claim: widget.claim, cardKey: _cardKey, height: 220)
        else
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
        CheckboxListTile(
          value: _story,
          onChanged: editable
              ? (value) => setState(() => _story = value!)
              : null,
          title: Text(AppStrings.t(AppStringKeys.communityPassportStoryAction)),
          subtitle: Text(AppStrings.t(_storyStatus ?? 'badgeStoryPrivacyHint')),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        CheckboxListTile(
          value: _bio,
          onChanged: editable ? (value) => setState(() => _bio = value!) : null,
          title: Text(AppStrings.t('badgeBioAction')),
          subtitle: Text(AppStrings.t(_bioStatus ?? 'badgeBioPreserveHint')),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        const SizedBox(height: 8),
        NavoGlassButton(
          onPressed: editable ? _wear : null,
          prominent: true,
          height: 50,
          icon: Icon(_worn ? NavoGlyph.check : Icons.workspace_premium_rounded),
          label: AppStrings.t(
            _worn
                ? AppStringKeys.communityPassportWearDone
                : _wearing
                ? AppStringKeys.communityPassportWearing
                : AppStringKeys.communityPassportWearAction,
          ),
        ),
      ],
    );
  }
}

Widget _storyCardPreview({
  required CommunityBadgeClaim claim,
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
          child: CommunityBadgeStoryCard(claim: claim),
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
      final featured = await _showWearConfirmation(
        context,
        widget.claim,
        initiallyFeatured: alreadyFeatured || featuredSlots.length < 5,
      );
      if (featured == null || !mounted) return;
      if (!badgeAccountCurrent(widget.account, _slot, _clientId)) {
        showToast(context, AppStringKeys.communityPassportAccountChanged);
        return;
      }
      if (featured && !alreadyFeatured && featuredSlots.length >= 5) {
        showToast(context, AppStringKeys.communityPassportWearLimit);
        return;
      }
      await CommunityPassportApi.equipCommunityBadge(
        tgUserId: userId,
        claimId: widget.claim.id,
        scope: CommunityBadgeWearScope.chat,
        scopeChatId: widget.claim.campaign.chatId,
      );
      if (featured) {
        if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
        await CommunityPassportApi.equipCommunityBadge(
          tgUserId: userId,
          claimId: widget.claim.id,
          scope: CommunityBadgeWearScope.featured,
          scopeChatId: 0,
        );
      }
      if (!featured && alreadyFeatured) {
        for (final slot in featuredSlots.where(
          (slot) => slot.matches(widget.claim),
        )) {
          if (!mounted ||
              !badgeAccountCurrent(widget.account, _slot, _clientId)) {
            return;
          }
          await CommunityPassportApi.unequipCommunityBadge(
            tgUserId: userId,
            scope: CommunityBadgeWearScope.featured,
            scopeChatId: slot.scopeChatId,
            campaignId: widget.claim.campaign.id,
            claimId: widget.claim.id,
          );
        }
      }
      if (!badgeAccountCurrent(widget.account, _slot, _clientId)) return;
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      if (mounted) showToast(context, AppStringKeys.communityPassportWearDone);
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
                        ? badgeTonText('获赠 NFT', 'Received NFT')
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
            if (!claim.campaign.isTargeted && claim.campaign.isAvailable) ...[
              NavoGlassButton(
                onPressed: () => shareCommunityBadgeClaimLink(
                  context,
                  claim.campaign,
                  fromCollector: true,
                ),
                prominent: true,
                icon: const Icon(NavoGlyph.share),
                label: AppStrings.t('badgeInviteToClaim'),
              ),
              const SizedBox(height: 10),
            ],
            BadgeWearControl(
              claim: claim,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NavoGlassButton(
                    onPressed: _wearing || _loadingWearState ? null : _wear,
                    prominent:
                        claim.campaign.isTargeted ||
                        !claim.campaign.isAvailable,
                    height: 50,
                    icon: const Icon(Icons.workspace_premium_rounded, size: 20),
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
            if (!claim.received)
              _ClaimPropagationActions(account: widget.account, claim: claim),
            const SizedBox(height: 10),
            NavoGlassButton(
              onPressed: () => openCommunityBadgeCommunity(
                context,
                claim.campaign,
                account: widget.account,
              ),
              label: AppStrings.t(AppStringKeys.communityPassportOpenCommunity),
            ),
            const SizedBox(height: 10),
            NavoGlassButton(
              onPressed: () => shareTextLink(
                context,
                claim.received
                    ? claim.proofUrl
                    : badgeDistributionCaption(
                        claim.campaign,
                        personalUrl: claim.proofUrl,
                        serial: claim.serialNumber,
                      ),
              ),
              label: AppStrings.t(AppStringKeys.communityPassportShareMine),
            ),
            const SizedBox(height: 10),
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

class _ClaimPropagationActions extends StatelessWidget {
  final BadgeAccount? account;
  const _ClaimPropagationActions({this.account, required this.claim});

  final CommunityBadgeClaim claim;

  @override
  Widget build(BuildContext context) {
    return NavoGlassButton(
      onPressed: () =>
          showCommunityBadgeStorySheet(context, claim, account: account),
      icon: const Icon(Icons.auto_stories_rounded, size: 19),
      label: AppStrings.t(AppStringKeys.communityPassportStoryAction),
    );
  }
}

Future<bool?> _showWearConfirmation(
  BuildContext context,
  CommunityBadgeClaim claim, {
  required bool initiallyFeatured,
  String? replacementTitle,
}) {
  return showGlassSheet<bool>(
    context: context,
    builder: (_) => _WearConfirmation(
      claim: claim,
      initiallyFeatured: initiallyFeatured,
      replacementTitle: replacementTitle,
    ),
  );
}

class _WearConfirmation extends StatefulWidget {
  const _WearConfirmation({
    required this.claim,
    required this.initiallyFeatured,
    this.replacementTitle,
  });
  final CommunityBadgeClaim claim;
  final bool initiallyFeatured;
  final String? replacementTitle;

  @override
  State<_WearConfirmation> createState() => _WearConfirmationState();
}

class _WearConfirmationState extends State<_WearConfirmation> {
  late bool _featured = widget.initiallyFeatured;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t(AppStringKeys.communityPassportWearTitle),
            style: AppTextStyle.title(
              context.colors.textPrimary,
              weight: AppTextWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t(AppStringKeys.communityPassportWearBody, {
              'value1': widget.claim.campaign.chatTitle,
            }),
            style: AppTextStyle.footnote(context.colors.textSecondary),
          ),
          const SizedBox(height: 14),
          NavoGlassSwitchTile(
            contentPadding: EdgeInsets.zero,
            value: _featured,
            onChanged: (value) => setState(() => _featured = value),
            title: Text(
              AppStrings.t(AppStringKeys.communityPassportWearFeatured),
            ),
            subtitle: Text(
              widget.replacementTitle == null
                  ? AppStrings.t(
                      AppStringKeys.communityPassportWearFeaturedHint,
                    )
                  : AppStrings.t(
                      AppStringKeys.communityPassportWearFeaturedReplace,
                      {'value1': widget.replacementTitle},
                    ),
            ),
          ),
          const SizedBox(height: 12),
          NavoGlassButton(
            onPressed: () => Navigator.of(context).pop(_featured),
            prominent: true,
            label: AppStrings.t(AppStringKeys.communityPassportWearConfirm),
          ),
        ],
      ),
    ),
  );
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
  const _CommunityBadgeStorySheet({this.account, required this.claim});
  final CommunityBadgeClaim claim;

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
      _caption.text = buildCommunityBadgeStoryCaption(widget.claim, _maxLength);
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
      await CommunityBadgeTelegramActions.publishCommunityBadgeStory(
        pngBytes: bytes,
        caption: _caption.text,
        privacy: _privacy,
        link: widget.claim.proofUrl,
        account: widget.account,
        slot: _slot,
        clientId: _clientId,
      );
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
                      AppStrings.t(AppStringKeys.communityPassportStoryTitle),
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
                _storyCardPreview(
                  claim: widget.claim,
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
}

String _storyErrorKey(String code) => switch (code) {
  'account_changed' => AppStringKeys.communityPassportAccountChanged,
  'story_premium_required' => AppStringKeys.communityPassportStoryPremium,
  'story_pending' => AppStringKeys.communityPassportStoryPending,
  'story_active_limit' ||
  'story_weekly_limit' ||
  'story_monthly_limit' => AppStringKeys.communityPassportStoryLimit,
  _ => AppStringKeys.communityPassportActionFailed,
};
