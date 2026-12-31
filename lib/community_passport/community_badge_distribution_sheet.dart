import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../contacts/contact_picker_view.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'badge_account.dart';
import 'badge_ton.dart';
import 'badge_motion_export.dart';
import 'community_badge_actions.dart';
import 'community_badge_card.dart';
import 'community_badge_claim_actions.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

Future<void> showCommunityBadgeDistribution(
  BuildContext context, {
  BadgeAccount? account,
  required CommunityBadgeCampaign campaign,
  required int ownerId,
  required VoidCallback onNextEdition,
  required VoidCallback onMetrics,
  VoidCallback? onMotion,
  VoidCallback? onEdit,
  VoidCallback? onEnableNft,
  VoidCallback? onPricing,
  bool justPublished = false,
}) => showGlassSheet<void>(
  context: context,
  scrollMode: OverlayScrollMode.content,
  builder: (_) => _DistributionSheet(
    account: account,
    campaign: campaign,
    ownerId: ownerId,
    onNextEdition: onNextEdition,
    onMetrics: onMetrics,
    onMotion: onMotion,
    onEdit: onEdit,
    onEnableNft: onEnableNft,
    onPricing: onPricing,
    justPublished: justPublished,
  ),
);

class _DistributionSheet extends StatefulWidget {
  final BadgeAccount? account;
  const _DistributionSheet({
    this.account,
    required this.campaign,
    required this.ownerId,
    required this.onNextEdition,
    required this.onMetrics,
    required this.onMotion,
    required this.onEdit,
    required this.onEnableNft,
    required this.onPricing,
    required this.justPublished,
  });
  final CommunityBadgeCampaign campaign;
  final int ownerId;
  final VoidCallback onNextEdition;
  final VoidCallback onMetrics;
  final VoidCallback? onMotion, onEdit;
  final VoidCallback? onEnableNft, onPricing;
  final bool justPublished;
  @override
  State<_DistributionSheet> createState() => _DistributionSheetState();
}

class _DistributionSheetState extends State<_DistributionSheet> {
  final _cardKey = GlobalKey();
  late final _caption = TextEditingController(
    text: badgeDistributionCaption(widget.campaign),
  );
  late final int _slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
  late final int _client =
      (widget.account?.client ?? TdClient.shared.requestClientId);
  StreamSubscription<int>? _accounts;
  bool _active = true;
  bool _busy = false;
  bool _movie = false;
  bool _editingCaption = false;
  bool _loading = false;
  int _listRevision = 0;
  String? _error;
  List<Map<String, dynamic>> _recipients = [];
  final Map<int, String> _names = {};
  bool get _current =>
      mounted && _active && badgeAccountCurrent(widget.account, _slot, _client);
  @override
  void initState() {
    super.initState();
    _accounts = TdClient.shared.onActiveClientChanged.listen((_) {
      if (mounted && widget.account == null) setState(() => _active = false);
    });
    if (widget.campaign.isTargeted) unawaited(_loadRecipients());
  }

  @override
  void dispose() {
    _accounts?.cancel();
    _caption.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (!_current) throw const CommunityPassportException('account_changed');
    final td = TdClient.shared;
    final me = await td.queryTo({'@type': 'getMe'}, _client);
    if (!_current || me.int64('id') != widget.ownerId) {
      throw const CommunityPassportException('account_changed');
    }
  }

  String _message(Object error) => AppStrings.t(
    switch (error is CommunityPassportException ? error.code : '') {
      'grant_limit' => 'badgeGrantLimit',
      'invalid_recipients' => 'badgeInvalidRecipients',
      'owner_required' => 'communityPassportOwnerRequired',
      'not_active' => 'communityPassportPaused',
      _ => 'communityPassportActionFailed',
    },
  );
  Future<void> _loadRecipients() async {
    if (!_current) return;
    final revision = ++_listRevision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _verify();
      final list = await CommunityPassportApi.grants(
        widget.campaign,
        widget.ownerId,
      );
      if (_current && revision == _listRevision) {
        setState(() => _recipients = list);
        unawaited(_resolveNames(list));
      }
    } catch (e) {
      if (_current && revision == _listRevision) {
        setState(() => _error = _message(e));
      }
    } finally {
      if (_current && revision == _listRevision) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _resolveNames(List<Map<String, dynamic>> list) async {
    final ids = list
        .map((r) => r.int64('tg_user_id') ?? 0)
        .where((id) => id > 0 && !_names.containsKey(id))
        .toList();
    for (var start = 0; start < ids.length; start += 10) {
      if (!_current) return;
      final batch = ids.skip(start).take(10);
      final names = await Future.wait(
        batch.map((id) async {
          try {
            final user = await TdClient.shared.queryTo({
              '@type': 'getUser',
              'user_id': id,
            }, _client);
            return MapEntry(id, TDParse.userName(user));
          } catch (_) {
            return MapEntry(id, '$id');
          }
        }),
      );
      if (!_current) return;
      setState(() => _names.addEntries(names));
    }
  }

  Future<void> _revoke(int recipient) async {
    if (_busy || !_current) return;
    final yes = await confirmDialog(
      context,
      title:
          (widget.account == null ? '' : '${widget.account!.name} · ') +
          AppStrings.t('badgeGrantRevoke'),
      message: AppStrings.t('badgeGrantRevokeConfirm', {
        'value1': _names[recipient] ?? '$recipient',
      }),
    );
    if (yes != true || !_current) return;
    setState(() => _busy = true);
    try {
      await _verify();
      await CommunityPassportApi.revokeGrant(
        widget.campaign,
        widget.ownerId,
        recipient,
      );
      if (_current) await _loadRecipients();
    } catch (e) {
      if (mounted && _current) {
        showToast(context, _message(e));
        await _loadRecipients();
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _chooseRecipients() async {
    if (_busy || !_current) return;
    await NavoRouter.pushPage<void>(
      context,
      Builder(
        builder: (pickerContext) => ContactPickerView(
          query: widget.account?.query,
          title:
              (widget.account == null ? '' : '${widget.account!.name} · ') +
              AppStrings.t('badgeChooseRecipients'),
          onDone: (selected) async {
            if (!_current) return;
            if (selected.length > 100) {
              showToast(pickerContext, AppStrings.t('badgeInvalidRecipients'));
              return;
            }
            final confirmed = await confirmDialog(
              pickerContext,
              title:
                  (widget.account == null ? '' : '${widget.account!.name} · ') +
                  AppStrings.t('badgeChooseRecipients'),
              message:
                  '${AppStrings.t('badgeGrantConfirm', {'value1': selected.length})}\n\n${selected.map((c) => c.name).join('、')}',
            );
            if (confirmed != true || !_current) return;
            setState(() => _busy = true);
            try {
              await _verify();
              for (final contact in selected) {
                final user = await TdClient.shared.queryTo({
                  '@type': 'getUser',
                  'user_id': contact.id,
                }, _client);
                if (!_current) return;
                if (user.obj('type')?.type != 'userTypeRegular') {
                  throw const CommunityPassportException('invalid_recipients');
                }
              }
              if (!_current) return;
              await CommunityPassportApi.grant(
                widget.campaign,
                widget.ownerId,
                selected.map((c) => c.id).toList(),
              );
              if (!mounted || !_current || !pickerContext.mounted) return;
              _names.addEntries(selected.map((c) => MapEntry(c.id, c.name)));
              Navigator.pop(pickerContext);
              showToast(context, AppStrings.t('badgeGrantSaved'));
              await _loadRecipients();
            } catch (e) {
              if (pickerContext.mounted && _current) {
                showToast(pickerContext, _message(e));
              }
            } finally {
              if (_current) setState(() => _busy = false);
            }
          },
        ),
      ),
    );
  }

  String? _captionForDistribution() {
    final caption = badgeCaptionWithClaimLink(
      _caption.text,
      widget.campaign.claimUrl,
    );
    if (caption.length > 1024) {
      showToast(
        context,
        MaterialLocalizations.of(
          context,
        ).remainingTextFieldCharacterCount(1024 - caption.length),
      );
      return null;
    }
    return caption;
  }

  void _shareClaimLink() {
    if (_busy || !_current) return;
    final caption = _captionForDistribution();
    if (caption == null) return;
    unawaited(
      shareCommunityBadgeClaimLink(context, widget.campaign, caption: caption),
    );
  }

  Future<void> _send({int? recipient}) async {
    if (_busy || !_current) return;
    final caption = _captionForDistribution();
    if (caption == null) return;
    if (recipient == null) return;
    final destination = _names[recipient] ?? '$recipient';
    final yes = await confirmDialog(
      context,
      title:
          (widget.account == null ? '' : '${widget.account!.name} · ') +
          AppStrings.t('badgeSendDirect'),
      message:
          '${AppStrings.t('badgeSendConfirm', {'value1': destination})}\n\n$caption',
    );
    if (yes != true || !_current || _busy) return;
    setState(() => _busy = true);
    try {
      await _verify();
      final chat = await TdClient.shared.queryTo({
        '@type': 'createPrivateChat',
        'user_id': recipient,
        'force': false,
      }, _client);
      final chatId = chat.int64('id') ?? 0;
      if (!mounted || !_current || chatId == 0) return;
      if (widget.campaign.artworkUrl.isNotEmpty) {
        Object? loadError;
        await precacheImage(
          NetworkImage(widget.campaign.artworkUrl),
          context,
          onError: (e, stack) {
            loadError = e;
          },
        );
        if (loadError != null) throw loadError!;
      }
      if (!_current) return;
      final bytes = await captureCommunityBadgePng(_cardKey);
      if (bytes == null) throw StateError('encode_failed');
      if (!_current) return;
      final video = _movie
          ? await renderBadgeMovie(
              widget.campaign,
              portrait: false,
              current: () => _current,
            )
          : null;
      try {
        await CommunityBadgeTelegramActions.sendClaimCard(
          video: video,
          chatId: chatId,
          account: widget.account,
          slot: _slot,
          clientId: _client,
          userId: widget.ownerId,
          pngBytes: bytes,
          caption: caption,
        );
      } finally {
        await video?.discard();
      }
      if (!mounted || !_current) return;
      unawaited(
        CommunityPassportApi.recordEvent(widget.campaign.publicToken, 'share'),
      );
      showToast(context, AppStrings.t('badgeSendQueued'));
    } catch (e) {
      if (mounted && _current) showToast(context, _message(e));
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(AppStrings.t('communityPassportActionFailed')),
      );
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .88,
          maxWidth: 600,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              AppStrings.t(
                widget.justPublished
                    ? 'badgePublishedTitle'
                    : 'badgeDistributionTitle',
              ),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (widget.account != null)
              Text('${widget.account!.name} · ${widget.campaign.chatTitle}'),
            if (widget.onMotion != null)
              TextButton.icon(
                icon: const Icon(Icons.auto_awesome_outlined),
                label: Text(badgeTonText('动画效果', 'Animation')),
                onPressed: _busy
                    ? null
                    : () {
                        if (!_current) return;
                        Navigator.pop(context);
                        widget.onMotion!();
                      },
              ),
            if (widget.onEdit != null)
              TextButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: Text(AppStrings.t('badgePromoEdit')),
                onPressed: _busy
                    ? null
                    : () {
                        if (!_current) return;
                        Navigator.pop(context);
                        widget.onEdit!();
                      },
              ),
            if (widget.onPricing != null)
              NavoGlassButton(
                onPressed: _busy
                    ? null
                    : () {
                        if (!_current) return;
                        Navigator.pop(context);
                        widget.onPricing!();
                      },
                child: Text(
                  badgeTonText(
                    '定价管理 · TON 测试网',
                    'Manage pricing · TON testnet',
                  ),
                ),
              ),
            if (widget.onEnableNft != null) ...[
              const SizedBox(height: 12),
              BadgeNftActivationButton(
                campaign: widget.campaign,
                onPressed: _busy
                    ? null
                    : () {
                        if (!_current) return;
                        Navigator.pop(context);
                        widget.onEnableNft!();
                      },
              ),
              const SizedBox(height: 8),
            ],
            if (widget.campaign.isAvailable) ...[
              Text(
                widget.campaign.isTargeted
                    ? AppStrings.t('badgeTargetedNotice')
                    : AppStrings.t('badgeNoJoin'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              BadgeShareActions(
                campaign: widget.campaign,
                account: widget.account,
                onShare: _busy ? null : _shareClaimLink,
                disabled: _busy,
              ),
              const SizedBox(height: 8),
            ],
            if (badgeHasMovie(widget.campaign.artworkUrl))
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final portrait in [false, true])
                    TextButton.icon(
                      icon: Icon(
                        portrait
                            ? Icons.stay_current_portrait
                            : Icons.movie_outlined,
                      ),
                      label: Text(
                        portrait
                            ? badgeTonText('动态海报', 'Video poster')
                            : badgeTonText('分享视频', 'Share video'),
                      ),
                      onPressed: _busy
                          ? null
                          : () async {
                              if (!_current) return;
                              setState(() => _busy = true);
                              try {
                                await shareBadgeMovie(
                                  context,
                                  widget.campaign,
                                  null,
                                  portrait,
                                  () => _current,
                                );
                              } catch (e) {
                                if (_current) showToast(context, _message(e));
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                    ),
                ],
              ),
            if (widget.campaign.isTargeted) ...[
              if (badgeHasMovie(widget.campaign.artworkUrl))
                SwitchListTile(
                  title: Text(badgeTonText('发送动态视频', 'Send as video')),
                  value: _movie,
                  onChanged: _busy ? null : (v) => setState(() => _movie = v),
                ),
              if (!widget.campaign.isAvailable)
                Text(AppStrings.t('badgeTargetedNotice')),
              const SizedBox(height: 8),
              Text(AppStrings.t('badgeGrantHelp')),
              const SizedBox(height: 12),
              NavoGlassButton(
                onPressed: _busy ? null : _chooseRecipients,
                label: AppStrings.t('badgeChooseRecipients'),
                prominent: true,
              ),
              const SizedBox(height: 12),
            ],
            Center(
              child: SizedBox(
                height: 260,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: RepaintBoundary(
                    key: _cardKey,
                    child: SizedBox(
                      width: 360,
                      child: CommunityBadgeCard(campaign: widget.campaign),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _editingCaption = !_editingCaption),
              child: Text(AppStrings.t('badgeCaptionLabel')),
            ),
            if (_editingCaption) ...[
              TextField(
                controller: _caption,
                maxLength: 1024,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: AppStrings.t('badgeCaptionLabel'),
                ),
              ),
              NavoGlassButton(
                onPressed: _busy
                    ? null
                    : () async {
                        final caption = _captionForDistribution();
                        if (caption == null) return;
                        await Clipboard.setData(ClipboardData(text: caption));
                        if (context.mounted) {
                          showToast(
                            context,
                            AppStringKeys.topicPostContentCopied,
                          );
                        }
                      },
                label: AppStrings.t('badgeCopyCaption'),
              ),
            ],
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: _busy ? null : widget.onMetrics,
                    child: Text(AppStrings.t('communityBadgeMetrics')),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.onNextEdition();
                          },
                    child: Text(AppStrings.t('badgeSeriesNext')),
                  ),
                ),
              ],
            ),
            if (_loading) const Center(child: NavoBusyIndicator()),
            if (_error != null)
              TextButton(onPressed: _loadRecipients, child: Text(_error!)),
            if (_recipients.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(child: Text(AppStrings.t('badgeGrantList'))),
                  NavoGlassIconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).refreshIndicatorSemanticLabel,
                    onPressed: _loading || _busy ? null : _loadRecipients,
                    icon: const Icon(NavoGlyph.arrowsRotate),
                  ),
                ],
              ),
              for (final row in _recipients)
                ListTile(
                  title: Text(
                    _names[row.int64('tg_user_id')] ?? '${row['tg_user_id']}',
                  ),
                  subtitle: Text(
                    AppStrings.t(
                      row['claimed'] == true
                          ? 'badgeGrantClaimed'
                          : 'badgeGrantPending',
                    ),
                  ),
                  trailing: NavoActionRow(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (row['claimed'] != true)
                        NavoGlassIconButton(
                          tooltip: AppStrings.t('badgeGrantRevoke'),
                          onPressed: _busy
                              ? null
                              : () => _revoke(row.int64('tg_user_id') ?? 0),
                          icon: const Icon(Icons.person_remove_outlined),
                        ),
                      NavoGlassIconButton(
                        tooltip: AppStrings.t('communityPassportShareCard'),
                        onPressed: _busy
                            ? null
                            : () => _send(recipient: row.int64('tg_user_id')),
                        icon: const Icon(NavoGlyph.paperPlane),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
