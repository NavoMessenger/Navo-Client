import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../app/navo_router.dart';
import '../chat/link_handler.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/display_image.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../profile/peer_profile/profile_collectible_grid.dart';
import '../resource/owner_binding_sheet.dart';
import '../resource/owner_session_store.dart';
import '../resource/resource_controller.dart';
import '../summary/summary_share_card.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'community_badge_card.dart';
import 'community_badge_catalog.dart';
import 'community_badge_claim_actions.dart';
import 'community_badge_collection_tile.dart';
import 'community_badge_distribution_sheet.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_badge_navigation.dart';
import 'community_badge_palette.dart';
import 'community_badge_reference.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';

class CommunityPassportPromotionCard extends StatelessWidget {
  const CommunityPassportPromotionCard({
    super.key,
    required this.chatId,
    required this.title,
    required this.username,
    required this.isChannel,
  });

  final int chatId;
  final String title;
  final String username;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: AppTheme.actionGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.brand.withValues(alpha: .2),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => NavoRouter.pushPage<void>(
            context,
            CommunityBadgeStudioView(
              chatId: chatId,
              title: title,
              username: username,
              isChannel: isChannel,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .18),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Icon(
                    Icons.workspace_premium_rounded,
                    color: Colors.white,
                    size: 29,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              AppStrings.t(
                                AppStringKeys.communityPassportTitle,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: .18),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              AppStrings.t(AppStringKeys.communityPassportFree),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        AppStrings.t(AppStringKeys.communityPassportOwnerPitch),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .84),
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CommunityBadgeStudioView extends StatefulWidget {
  const CommunityBadgeStudioView({
    super.key,
    required this.chatId,
    required this.title,
    required this.username,
    required this.isChannel,
  });

  final int chatId;
  final String title;
  final String username;
  final bool isChannel;

  @override
  State<CommunityBadgeStudioView> createState() =>
      _CommunityBadgeStudioViewState();
}

class _CommunityBadgeStudioViewState extends State<CommunityBadgeStudioView>
    with WidgetsBindingObserver {
  late final _title = TextEditingController(
    text: AppStrings.t(AppStringKeys.communityPassportDefaultBadge),
  );
  late final _tagline = TextEditingController(
    text: AppStrings.t(AppStringKeys.communityPassportDefaultTagline),
  );
  final _creativeBrief = TextEditingController();
  final _studioScroll = ScrollController();
  final _communityElements = TextEditingController();
  CommunityBadgeReference? _communityImage;
  bool _pickingCommunityImage = false;
  CommunityBadgePurpose _purpose = CommunityBadgePurpose.custom;
  bool _isTargeted = false;
  CommunityBadgeCampaign? _seriesSource;
  final _customMood = TextEditingController();
  final _customMaterial = TextEditingController();
  final _customWorld = TextEditingController();
  CommunityBadgeTheme _theme = CommunityBadgeTheme.presets.first;
  String _mood = 'auto';
  String _material = 'auto';
  String _world = 'auto';
  int _step = 0;
  int _draftRevision = 0;
  bool _showMoreMood = false;
  bool _showMoreMaterial = false;
  bool _showMoreWorld = false;
  bool _showCreativeControls = false;
  bool _showThemeControls = false;
  bool _showArtworkOptions = false;
  bool _showIssueOptions = false;
  Timer? _saveTimer;
  int _supply = 500;
  int _expiresDays = 30;
  bool _loading = true;
  bool _creating = false;
  bool _generatingArtwork = false;
  bool _extractingPalette = false;
  bool _savingDraft = false;
  Completer<void>? _draftIdle;
  bool _saveDraftAgain = false;
  bool _draftSaveBlocked = false;
  Object? _loadError;
  bool _needsIdentity = false;
  bool _verifyingIdentity = false;
  int _operation = 0;
  int? _ownerId;
  String? _metricsLoading;
  String _joinLink = '';
  List<CommunityBadgeCampaign> _campaigns = const [];
  CommunityBadgeArtworkJob? _artworkJob;
  CommunityBadgeArtworkDraft? _selectedArtwork;

  Future<void> _showMetrics(CommunityBadgeCampaign campaign) async {
    if (_metricsLoading != null) return;
    setState(() => _metricsLoading = campaign.id);
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    try {
      final owner = await _verifyCurrentOwner(_ownerId);
      if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      final metrics = await CommunityPassportApi.metrics(campaign.id, owner);
      if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      await showNavoGlassDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(AppStrings.t('communityBadgeMetrics')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(campaign.badgeTitle),
                  const SizedBox(height: 16),
                  for (final key in [
                    'claims_total',
                    'wearers_now',
                    if (campaign.isTargeted) 'assigned_total',
                    if (campaign.isTargeted) 'pending_total',
                    'open_community',
                    'view',
                    'open_navo',
                    'download',
                    'share',
                    'claims_30d',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              AppStrings.t('communityBadgeMetric_$key'),
                            ),
                          ),
                          Text('${metrics[key] ?? 0}'),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text(AppStrings.t('communityBadgeMetricsNote')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Icon(Icons.close),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted && TdClient.shared.isClientActiveForSlot(slot, client)) {
        showToast(context, _friendlyError(error));
      }
    } finally {
      if (mounted) setState(() => _metricsLoading = null);
    }
  }

  /// Telegram itself is the source of truth, queried through the currently
  /// authenticated TDLib account. This deliberately checks `creator`, not the
  /// broader administrator role: issuing a community identity belongs to the
  /// chat owner only and doesn't require any bot to join the chat.
  Future<int> _verifyCurrentOwner([int? expectedUserId]) async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    late final Map<String, dynamic> me;
    try {
      me = await TdClient.shared.queryTo({'@type': 'getMe'}, clientId);
    } catch (error) {
      assert(() {
        debugPrint('[community-passport] owner_check stage=getMe error=$error');
        return true;
      }());
      throw const CommunityPassportException('owner_check_failed');
    }
    final userId = me.int64('id');
    if (userId == null ||
        userId <= 0 ||
        (expectedUserId != null && userId != expectedUserId)) {
      throw const CommunityPassportException('owner_check_failed');
    }
    late final Map<String, dynamic> member;
    try {
      member = await TdClient.shared.queryTo({
        '@type': 'getChatMember',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
      }, clientId);
    } catch (error) {
      assert(() {
        debugPrint(
          '[community-passport] owner_check stage=getChatMember '
          'error=$error',
        );
        return true;
      }());
      throw const CommunityPassportException('owner_check_failed');
    }
    if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) {
      assert(() {
        debugPrint('[community-passport] owner_check stage=clientChanged');
        return true;
      }());
      throw const CommunityPassportException('owner_check_failed');
    }
    if (member.obj('status')?.type != 'chatMemberStatusCreator') {
      assert(() {
        debugPrint(
          '[community-passport] owner_check stage=status '
          'type=${member.obj('status')?.type}',
        );
        return true;
      }());
      throw const CommunityPassportException('owner_required');
    }
    return userId;
  }

  Future<String> _readCurrentJoinLink() async {
    if (widget.username.trim().replaceFirst('@', '').isNotEmpty) return '';
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    try {
      final chat = await TdClient.shared.queryTo({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      }, clientId);
      final type = chat.obj('type');
      Map<String, dynamic>? full;
      if (type?.type == 'chatTypeSupergroup') {
        final id = type?.int64('supergroup_id');
        if (id != null) {
          full = await TdClient.shared.queryTo({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': id,
          }, clientId);
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final id = type?.int64('basic_group_id');
        if (id != null) {
          full = await TdClient.shared.queryTo({
            '@type': 'getBasicGroupFullInfo',
            'basic_group_id': id,
          }, clientId);
        }
      }
      if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return '';
      var value =
          full?.obj('invite_link')?.str('invite_link')?.trim() ??
          full?.str('invite_link')?.trim() ??
          '';
      if (value.isEmpty) {
        final created = await TdClient.shared.queryTo({
          '@type': 'createChatInviteLink',
          'chat_id': widget.chatId,
          'name': 'Navo Community Badge',
          'expiration_date': 0,
          'member_limit': 0,
          'creates_join_request': false,
        }, clientId);
        value = created.str('invite_link')?.trim() ?? '';
      }
      if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return '';
      return value.startsWith('https://') ? value : '';
    } catch (_) {
      return '';
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setPurposeTemplate(CommunityBadgePurpose.event);
    for (final controller in [
      _title,
      _tagline,
      _creativeBrief,
      _communityElements,
      _customMood,
      _customMaterial,
      _customWorld,
    ]) {
      controller.addListener(_scheduleDraftSave);
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _operation++;
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _tagline.dispose();
    _creativeBrief.dispose();
    _studioScroll.dispose();
    _communityElements.dispose();
    _customMood.dispose();
    _customMaterial.dispose();
    _customWorld.dispose();
    _saveTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_saveDraft());
    }
  }

  Future<void> _generateArtwork() async {
    final ownerId = _ownerId;
    if (_generatingArtwork ||
        _creating ||
        _pickingCommunityImage ||
        ownerId == null ||
        !_isCreativeBriefValid) {
      return;
    }
    setState(() => _generatingArtwork = true);
    final operation = ++_operation;
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    try {
      final ownerToken = await OwnerSessionStore.token(ownerId);
      if (!mounted ||
          operation != _operation ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return;
      }
      if (ownerToken == null) {
        final bound = await showOwnerBindingSheet(context);
        if (!mounted || operation != _operation || bound != true) return;
      }
      await _verifyCurrentOwner(ownerId);
      if (operation != _operation ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return;
      }
      final job = await CommunityPassportApi.generateArtwork(
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
        idempotencyKey: _newUuid(),
        chatTitle: widget.title,
        brief: _generationBrief,
        communityImage: _communityImage?.dataUrl,
        mood: _mood,
        material: _material,
        world: _world,
        customMood: _mood == 'custom' ? _customMood.text.trim() : '',
        customMaterial: _material == 'custom'
            ? _customMaterial.text.trim()
            : '',
        customWorld: _world == 'custom' ? _customWorld.text.trim() : '',
      );
      if (!mounted ||
          operation != _operation ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return;
      }
      setState(() {
        _artworkJob = job;
        _selectedArtwork = job.drafts.isEmpty ? null : job.drafts.first;
        _showCreativeControls = false;
      });
      if (_selectedArtwork != null && _step == 0) {
        _setStep(1);
      } else {
        _scheduleDraftSave();
      }
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    } finally {
      if (mounted && operation == _operation) {
        setState(() => _generatingArtwork = false);
      }
    }
  }

  Future<void> _load({bool retryIdentity = true}) async {
    final operation = ++_operation;
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    int? checkedOwnerId;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
        _needsIdentity = false;
        _verifyingIdentity = false;
      });
    }
    try {
      final ownerId = await _verifyCurrentOwner();
      checkedOwnerId = ownerId;
      if (mounted && operation == _operation) {
        setState(() => _verifyingIdentity = true);
      }
      final bound = await ResourceController.shared.bindOwnerAutomatically(
        expectedTgUserId: ownerId,
      );
      if (!mounted ||
          operation != _operation ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return;
      }
      setState(() => _verifyingIdentity = false);
      if (!bound) {
        setState(() {
          _ownerId = ownerId;
          _needsIdentity = true;
          _loading = false;
        });
        return;
      }
      final joinLink = await _readCurrentJoinLink();
      final campaigns = await CommunityPassportApi.owned(
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
        joinLink: joinLink,
      );
      CommunityBadgeStudioDraft? draft;
      try {
        draft = await CommunityPassportApi.loadStudioDraft(
          chatId: widget.chatId,
          ownerTgUserId: ownerId,
        );
      } catch (_) {}
      if (!mounted ||
          operation != _operation ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return;
      }
      setState(() {
        _ownerId = ownerId;
        _joinLink = joinLink;
        _campaigns = campaigns;
        _draftSaveBlocked = false;
        _saveDraftAgain = false;
        _draftRevision = 0;
        if (draft != null) _restoreDraft(draft);
        _loadError = null;
        _loading = false;
      });
      if (draft?.payload['classic_artwork'] == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.communityBadgeClassicDraftRemoved),
            );
          }
        });
      }
    } catch (error) {
      if (error is CommunityPassportException &&
          error.code == 'identity_required' &&
          checkedOwnerId != null &&
          operation == _operation &&
          TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        await OwnerSessionStore.remove(checkedOwnerId);
        if (!mounted ||
            operation != _operation ||
            !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
          return;
        }
        if (retryIdentity) {
          await _load(retryIdentity: false);
          return;
        }
      }
      if (mounted &&
          operation == _operation &&
          TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        setState(() {
          _needsIdentity =
              error is CommunityPassportException &&
              error.code == 'identity_required';
          _loadError = _needsIdentity ? null : error;
          _loading = false;
        });
      }
    }
  }

  Future<void> _bindIdentity() async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    final bound = await showTelegramIdentityBindingSheet(context);
    if (!mounted ||
        bound != true ||
        !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
      return;
    }
    await _load();
  }

  void _restoreDraft(CommunityBadgeStudioDraft draft) {
    final value = draft.payload;
    _draftRevision = draft.revision;
    _step = draft.step.clamp(0, 1);
    _creativeBrief.text = '${value['brief'] ?? ''}';
    _purpose = CommunityBadgePurpose.values.firstWhere(
      (v) => v.name == value['purpose'],
      orElse: () => CommunityBadgePurpose.custom,
    );
    _isTargeted = value['distribution'] == 'targeted';
    _communityElements.text = '${value['community_elements'] ?? ''}';
    _communityImage = CommunityBadgeReference.restore(value['community_image']);
    _seriesSource = _campaigns
        .where((c) => c.id == value['series_source_id'])
        .firstOrNull;
    _title.text = '${value['badge_title'] ?? _title.text}';
    _tagline.text = '${value['tagline'] ?? _tagline.text}';
    _mood = '${value['mood'] ?? _mood}';
    _material = '${value['material'] ?? _material}';
    _world = '${value['world'] ?? _world}';
    _customMood.text = '${value['custom_mood'] ?? ''}';
    _customMaterial.text = '${value['custom_material'] ?? ''}';
    _customWorld.text = '${value['custom_world'] ?? ''}';
    _supply = (value['supply'] as num?)?.toInt() ?? _supply;
    _expiresDays = (value['expires_days'] as num?)?.toInt() ?? _expiresDays;
    if (value['card_theme'] is Map) {
      _theme = CommunityBadgeTheme.fromJson(
        Map<String, dynamic>.from(value['card_theme'] as Map),
      );
    }
    final jobId = '${value['artwork_job_id'] ?? ''}';
    final rawDrafts = value['artwork_drafts'];
    if (jobId.isNotEmpty && rawDrafts is List) {
      final drafts = <CommunityBadgeArtworkDraft>[
        for (final item in rawDrafts)
          if (item is Map)
            CommunityBadgeArtworkDraft.fromJson(
              Map<String, dynamic>.from(item),
            ),
      ];
      _artworkJob = CommunityBadgeArtworkJob(
        id: jobId,
        status: 'completed',
        drafts: drafts,
      );
      final selectedId = '${value['selected_artwork_id'] ?? ''}';
      _selectedArtwork = drafts.cast<CommunityBadgeArtworkDraft?>().firstWhere(
        (item) => item?.id == selectedId,
        orElse: () => drafts.isEmpty ? null : drafts.first,
      );
    }
    if (value['classic_artwork'] == true) {
      _step = 0;
      _artworkJob = null;
      _selectedArtwork = null;
    }
  }

  Map<String, dynamic> _draftPayload() => {
    'brief': _creativeBrief.text,
    'purpose': _purpose.name,
    'distribution': _isTargeted ? 'targeted' : 'public',
    'community_elements': _communityElements.text,
    if (_communityImage != null) 'community_image': _communityImage!.dataUrl,
    'series_source_id': _seriesSource?.id,
    'badge_title': _title.text,
    'tagline': _tagline.text,
    'mood': _mood,
    'material': _material,
    'world': _world,
    'custom_mood': _customMood.text,
    'custom_material': _customMaterial.text,
    'custom_world': _customWorld.text,
    'supply': _supply,
    'expires_days': _expiresDays,
    'card_theme': _theme.toJson(),
    'artwork_job_id': _artworkJob?.id,
    'selected_artwork_id': _selectedArtwork?.id,
  };

  void _scheduleDraftSave() {
    if (_loading || _creating || _ownerId == null || _draftSaveBlocked) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(seconds: 1),
      () => unawaited(_saveDraft()),
    );
  }

  Future<void> _saveDraft() async {
    final ownerId = _ownerId;
    if (ownerId == null || _draftSaveBlocked) return;
    if (_creating) return;
    if (_savingDraft) {
      _saveDraftAgain = true;
      return;
    }
    _savingDraft = true;
    _draftIdle = Completer<void>();
    try {
      final saved = await CommunityPassportApi.saveStudioDraft(
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
        expectedRevision: _draftRevision,
        step: _step,
        payload: _draftPayload(),
      );
      if (mounted) _draftRevision = saved.revision;
    } on CommunityPassportException catch (error) {
      if (error.code == 'draft_conflict' && mounted) {
        if (_draftSaveBlocked) return;
        _draftSaveBlocked = true;
        _saveDraftAgain = false;
        _saveTimer?.cancel();
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityPassportDraftConflict),
        );
      }
    } catch (_) {
    } finally {
      _savingDraft = false;
      _draftIdle?.complete();
      if (_saveDraftAgain && mounted && !_draftSaveBlocked) {
        _saveDraftAgain = false;
        unawaited(_saveDraft());
      }
    }
  }

  Future<void> _discardDraft() async {
    final ownerId = _ownerId;
    if (ownerId == null) return;
    final confirmed = await showGlassDialog<bool>(
      context: context,
      title: AppStrings.t(AppStringKeys.communityPassportDiscardDraft),
      message: AppStrings.t(AppStringKeys.communityPassportDiscardDraftBody),
      actions: (dialogContext) => [
        glassDialogAction(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onTap: () => Navigator.of(dialogContext).pop(false),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.communityPassportDiscardDraft),
          emphasized: true,
          onTap: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    try {
      await CommunityPassportApi.discardStudioDraft(
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    }
  }

  Future<void> _create() async {
    final ownerId = _ownerId;
    if (_creating ||
        ownerId == null ||
        _generatingArtwork ||
        _title.text.trim().isEmpty ||
        (_seriesSource == null &&
            (_selectedArtwork == null || _artworkJob == null))) {
      if (mounted && _selectedArtwork == null && _seriesSource == null) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityBadgeArtworkRequired),
        );
      }
      return;
    }
    // Drain an earlier draft write before the server deletes it.
    final issue = (
      title: _title.text.trim(),
      tagline: _tagline.text.trim(),
      theme: _theme,
      supply: _supply,
      purpose: _purpose,
      targeted: _isTargeted,
      source: _seriesSource?.id,
      job: _selectedArtwork == null ? null : _artworkJob?.id,
      asset: _selectedArtwork?.id,
      expires: _expiresDays == 0
          ? null
          : DateTime.now().add(Duration(days: _expiresDays)),
    );
    _saveTimer?.cancel();
    _saveDraftAgain = false;
    setState(() => _creating = true);
    final operation = ++_operation;
    try {
      await _draftIdle?.future;
      if (!mounted || operation != _operation) return;
      final ownerToken = await OwnerSessionStore.token(ownerId);
      if (!mounted || operation != _operation) return;
      if (ownerToken == null) {
        final bound = await showOwnerBindingSheet(context);
        if (!mounted || operation != _operation || bound != true) return;
      }
      await _verifyCurrentOwner(ownerId);
      if (operation != _operation) return;
      final joinLink = _joinLink.isEmpty
          ? await _readCurrentJoinLink()
          : _joinLink;
      if (operation != _operation) return;
      final campaign = await CommunityPassportApi.issueStudioDraft(
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
        chatTitle: widget.title,
        chatUsername: widget.username,
        isChannel: widget.isChannel,
        badgeTitle: issue.title,
        tagline: issue.tagline,
        theme: issue.theme,
        supply: issue.supply,
        artworkJobId: issue.job,
        artworkAssetId: issue.asset,
        joinLink: joinLink,
        purpose: issue.purpose,
        isTargeted: issue.targeted,
        seriesSourceId: issue.source,
        expiresAt: issue.expires,
      );
      if (!mounted || operation != _operation) return;
      setState(() => _campaigns = [campaign, ..._campaigns]);
      CommunityBadgeCatalog.changed(widget.chatId);
      _draftRevision = 0;
      setState(() {
        _artworkJob = null;
        _selectedArtwork = null;
        _seriesSource = null;
        _step = 0;
        _showIssueOptions = false;
      });
      await _distribute(campaign, justPublished: true);
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  String get _generationBrief {
    final base = _creativeBrief.text.trim();
    if (_communityElements.text.trim().isEmpty) return base;
    final elements = _communityElements.text.trim();
    return '${base.characters.take(270)}. Community: ${widget.title.characters.take(40)}. Visual motifs: $elements';
  }

  void _applyPurpose(CommunityBadgePurpose purpose) {
    setState(() => _setPurposeTemplate(purpose));
    _scheduleDraftSave();
  }

  void _setPurposeTemplate(CommunityBadgePurpose purpose) {
    _purpose = purpose;
    if (purpose == CommunityBadgePurpose.custom) return;
    final template = badgePurposeTemplate(purpose, widget.title);
    _title.text = template.title;
    _tagline.text = template.tagline;
    _creativeBrief.text = template.brief;
    _isTargeted = purpose == CommunityBadgePurpose.contribution;
  }

  Future<void> _nextEdition(CommunityBadgeCampaign source) async {
    final yes = await confirmDialog(
      context,
      title: AppStrings.t('badgeSeriesNext'),
      message: AppStrings.t('badgeSeriesConfirm'),
    );
    if (yes != true || !mounted) return;
    try {
      await _verifyCurrentOwner(_ownerId);
      if (!mounted) return;
      setState(() {
        _seriesSource = source;
        _purpose = source.purpose;
        _isTargeted = source.isTargeted;
        _theme = source.theme;
        _supply = source.supply;
        _communityElements.clear();
        _communityImage = null;
        _creativeBrief.text = source.purpose == CommunityBadgePurpose.custom
            ? ''
            : badgePurposeTemplate(source.purpose, widget.title).brief;
        _title.text = source.badgeTitle;
        _tagline.text = source.tagline;
        _artworkJob = null;
        _selectedArtwork = null;
        _step = 1;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _studioScroll.hasClients) _studioScroll.jumpTo(0);
      });
      _scheduleDraftSave();
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    }
  }

  Future<void> _distribute(
    CommunityBadgeCampaign campaign, {
    bool justPublished = false,
  }) async {
    try {
      final owner = await _verifyCurrentOwner(_ownerId);
      if (!mounted) return;
      await showCommunityBadgeDistribution(
        context,
        campaign: campaign,
        ownerId: owner,
        justPublished: justPublished,
        onNextEdition: () => unawaited(_nextEdition(campaign)),
        onMetrics: () => unawaited(_showMetrics(campaign)),
      );
      if (mounted) unawaited(_refreshCampaigns());
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    }
  }

  Future<void> _refreshCampaigns() async {
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    try {
      final owner = await _verifyCurrentOwner(_ownerId);
      final campaigns = await CommunityPassportApi.owned(
        chatId: widget.chatId,
        ownerTgUserId: owner,
      );
      if (mounted && TdClient.shared.isClientActiveForSlot(slot, client)) {
        setState(() => _campaigns = campaigns);
      }
    } catch (_) {}
  }

  Future<void> _pickCommunityImage() async {
    if (_pickingCommunityImage || _generatingArtwork || _creating) return;
    setState(() => _pickingCommunityImage = true);
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    final operation = _operation;
    bool current() =>
        mounted &&
        operation == _operation &&
        TdClient.shared.isClientActiveForSlot(slot, client);
    try {
      XFile? file;
      if (isDesktopPlatform) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
        );
        final path = result?.files.single.path;
        if (path != null) file = XFile(path);
      } else {
        file = await ImagePicker().pickImage(source: ImageSource.gallery);
      }
      if (file == null || !current()) return;
      if (await file.length() > CommunityBadgeReference.maxSourceBytes) {
        if (mounted && current()) {
          showToast(context, AppStrings.t('badgeCommunityImageTooLarge'));
        }
        return;
      }
      final image = await CommunityBadgeReference.prepare(
        await file.readAsBytes(),
      );
      if (!current()) return;
      setState(() => _communityImage = image);
      _scheduleDraftSave();
    } catch (_) {
      if (mounted && current()) {
        showToast(context, AppStrings.t('badgeCommunityImageInvalid'));
      }
    } finally {
      if (mounted) setState(() => _pickingCommunityImage = false);
    }
  }

  Widget _communityImageControls() {
    final busy = _pickingCommunityImage || _generatingArtwork || _creating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_communityImage != null) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              _communityImage!.bytes,
              width: 96,
              height: 96,
              fit: BoxFit.contain,
              semanticLabel: AppStrings.t('badgeCommunityImagePreview'),
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
          ),
        ],
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: busy ? null : _pickCommunityImage,
              icon: _pickingCommunityImage
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_photo_alternate_outlined),
              label: Text(
                AppStrings.t(
                  _communityImage == null
                      ? 'badgeCommunityImageUpload'
                      : 'badgeCommunityImageReplace',
                ),
              ),
            ),
            if (_communityImage != null)
              TextButton.icon(
                onPressed: busy
                    ? null
                    : () {
                        setState(() => _communityImage = null);
                        _scheduleDraftSave();
                      },
                icon: const Icon(Icons.close),
                label: Text(AppStrings.t('badgeCommunityImageRemove')),
              ),
          ],
        ),
        Text(
          AppStrings.t('badgeCommunityImageHelp'),
          style: AppTextStyle.footnote(context.colors.textSecondary),
        ),
      ],
    );
  }

  Widget _purposeControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(AppStrings.t('badgePurposeTitle')),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final purpose in CommunityBadgePurpose.values)
            ChoiceChip(
              label: Text(badgePurposeLabel(purpose)),
              selected: _purpose == purpose,
              onSelected: _generatingArtwork || _creating
                  ? null
                  : (_) => _applyPurpose(purpose),
            ),
        ],
      ),
    ],
  );

  Widget _distributionControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(AppStrings.t('badgeDistributionTitle')),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final targeted in [false, true])
            ChoiceChip(
              label: Text(
                AppStrings.t(
                  targeted
                      ? 'badgeDistribution_targeted'
                      : 'badgeDistribution_public',
                ),
              ),
              selected: _isTargeted == targeted,
              onSelected: (_) {
                setState(() => _isTargeted = targeted);
                _scheduleDraftSave();
              },
            ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        AppStrings.t('badgeDistributionHelp'),
        style: AppTextStyle.footnote(context.colors.textSecondary),
      ),
      const SizedBox(height: 16),
      if (_seriesSource != null) ...[
        Text(
          AppStrings.t('badgeSeriesReusing', {
            'value1': _seriesSource!.badgeTitle,
          }),
        ),
        const SizedBox(height: 12),
      ],
    ],
  );

  void _setStep(int value) {
    if (value == 1 && _selectedArtwork == null && _seriesSource == null) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.communityBadgeArtworkRequired),
      );
      return;
    }
    if (_creating || _step == value) return;
    setState(() => _step = value.clamp(0, 1));
    if (_studioScroll.hasClients) _studioScroll.jumpTo(0);
    _scheduleDraftSave();
  }

  Future<void> _editCustomDimension(
    TextEditingController controller,
    void Function(String value) select,
  ) async {
    final editing = TextEditingController(text: controller.text);
    final value = await showGlassDialog<String>(
      context: context,
      title: AppStrings.t(AppStringKeys.communityPassportAiCustomTitle),
      message: AppStrings.t(AppStringKeys.communityPassportAiCustomHelp),
      content: TextField(
        controller: editing,
        autofocus: true,
        maxLength: 40,
        decoration: _inputDecoration(context),
      ),
      actions: (dialogContext) => [
        glassDialogAction(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onTap: () => Navigator.of(dialogContext).pop(),
        ),
        glassDialogAction(
          label: MaterialLocalizations.of(context).okButtonLabel,
          emphasized: true,
          onTap: () {
            final normalized = editing.text
                .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
                .replaceAll(
                  RegExp(r'https?://\S+|www\.\S+', caseSensitive: false),
                  '',
                )
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
            if (normalized.isNotEmpty) {
              Navigator.of(dialogContext).pop(normalized);
            }
          },
        ),
      ],
    );
    editing.dispose();
    if (value == null || !mounted) return;
    setState(() {
      controller.text = value;
      select('custom');
    });
    _scheduleDraftSave();
  }

  CommunityBadgeTheme _withReadableForeground(CommunityBadgeTheme theme) {
    var luminance = 0.0;
    for (final hex in theme.colors) {
      luminance += _colorFromHex(hex).computeLuminance();
    }
    return theme.copyWith(
      foreground: luminance / theme.colors.length > .56 ? '#000000' : '#FFFFFF',
    );
  }

  void _surpriseTheme() {
    final random = Random.secure();
    final colors = List.generate(3, (index) {
      final hue = (random.nextDouble() * 360 + index * 38) % 360;
      final color = HSLColor.fromAHSL(
        1,
        hue,
        .48 + random.nextDouble() * .3,
        .20 + index * .14,
      ).toColor();
      return _hexFromColor(color);
    });
    setState(() {
      _theme = _withReadableForeground(
        CommunityBadgeTheme(
          presetId: 'custom',
          colors: colors,
          angle: random.nextInt(360).toDouble(),
          pattern: CommunityBadgePattern
              .values[random.nextInt(CommunityBadgePattern.values.length)],
          intensity: .10 + random.nextDouble() * .2,
        ),
      );
    });
    _scheduleDraftSave();
  }

  Future<void> _editThemeColors() async {
    var selectedColors = List<String>.of(_theme.colors);
    final result = await showGlassDialog<List<String>>(
      context: context,
      title: AppStrings.t(AppStringKeys.communityPassportThemeCustom),
      content: _ThemeColorPickerPanel(
        initialColors: selectedColors,
        onChanged: (colors) => selectedColors = colors,
      ),
      actions: (dialogContext) => [
        glassDialogAction(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onTap: () => Navigator.of(dialogContext).pop(),
        ),
        glassDialogAction(
          label: MaterialLocalizations.of(context).okButtonLabel,
          emphasized: true,
          onTap: () => Navigator.of(dialogContext).pop(selectedColors),
        ),
      ],
    );
    if (result == null || !mounted) return;
    setState(() {
      _theme = _withReadableForeground(
        _theme.copyWith(
          presetId: 'custom',
          colors: result.map((value) => value.toUpperCase()).toList(),
        ),
      );
    });
    _scheduleDraftSave();
  }

  Future<void> _extractThemeFromArtwork() async {
    final artwork = _selectedArtwork;
    final url = artwork?.url;
    if (_extractingPalette || url == null || url.isEmpty) return;
    _extractingPalette = true;
    try {
      final data = await NetworkAssetBundle(Uri.parse(url)).load(url);
      if (!mounted || !identical(_selectedArtwork, artwork)) return;
      final colors = await extractCommunityBadgePalette(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      if (!mounted || !identical(_selectedArtwork, artwork)) return;
      if (colors == null) throw StateError('palette');
      setState(() {
        _theme = _withReadableForeground(
          _theme.copyWith(presetId: 'artwork', colors: colors),
        );
      });
      _scheduleDraftSave();
    } catch (_) {
      if (mounted && identical(_selectedArtwork, artwork)) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityPassportThemeExtractFailed),
        );
      }
    } finally {
      _extractingPalette = false;
    }
  }

  CommunityBadgeCampaign get _previewCampaign => CommunityBadgeCampaign(
    id: 'preview',
    publicToken: 'preview',
    chatId: widget.chatId,
    chatTitle: widget.title,
    chatUsername: widget.username,
    isChannel: widget.isChannel,
    badgeTitle: _title.text.trim().isEmpty
        ? AppStrings.t(AppStringKeys.communityPassportDefaultBadge)
        : _title.text.trim(),
    tagline: _tagline.text.trim(),
    style: CommunityBadgeStyle.aurora,
    theme: _theme,
    artworkUrl: _selectedArtwork?.url ?? _seriesSource?.artworkUrl ?? '',
    purpose: _purpose,
    isTargeted: _isTargeted,
    supply: _supply,
    claimedCount: 0,
    status: 'active',
    createdAt: DateTime.now(),
    expiresAt: _expiresDays == 0
        ? null
        : DateTime.now().add(Duration(days: _expiresDays)),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.communityPassportStudioTitle),
              onBack: () {
                unawaited(_saveDraft());
                Navigator.of(context).pop();
              },
            ),
            Expanded(
              child: _loading
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CupertinoActivityIndicator(),
                          if (_verifyingIdentity) ...[
                            const SizedBox(height: 12),
                            Text(
                              AppStrings.t(
                                AppStringKeys.telegramIdentityBindingTitle,
                              ),
                              style: AppTextStyle.footnote(c.textSecondary),
                            ),
                          ],
                        ],
                      ),
                    )
                  : _needsIdentity
                  ? _CenteredMessage(
                      icon: Icons.verified_user_outlined,
                      message: AppStrings.t(
                        AppStringKeys.communityPassportIdentityRequired,
                      ),
                      actionLabel: AppStrings.t(
                        AppStringKeys.resourceBindingStart,
                      ),
                      onAction: _bindIdentity,
                    )
                  : _loadError != null
                  ? _CenteredMessage(
                      icon: Icons.verified_user_outlined,
                      message: _friendlyError(_loadError!),
                      actionLabel: MaterialLocalizations.of(
                        context,
                      ).refreshIndicatorSemanticLabel,
                      onAction: _load,
                    )
                  : ScrollConfiguration(
                      behavior: const DesktopScrollBehavior(),
                      child: ListView(
                        controller: _studioScroll,
                        padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
                        children: [
                          Text(
                            AppStrings.t(
                              AppStringKeys.communityPassportCreateHeadline,
                            ),
                            style: AppTextStyle.display(
                              c.textPrimary,
                              weight: AppTextWeight.bold,
                            ).copyWith(fontSize: 27),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            AppStrings.t(
                              AppStringKeys.communityPassportCreateBody,
                            ),
                            style: AppTextStyle.body(c.textSecondary),
                          ),
                          const SizedBox(height: 20),
                          SettingsCard(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _StudioSteps(
                                      step: _step,
                                      onSelected: _setStep,
                                    ),
                                    const SizedBox(height: 20),
                                    if (_step == 1) ...[
                                      _label(
                                        AppStrings.t(
                                          AppStringKeys
                                              .communityPassportBadgeName,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        controller: _title,
                                        onChanged: (_) => setState(() {}),
                                        maxLength: 32,
                                        decoration: _inputDecoration(context),
                                      ),
                                      _label(
                                        AppStrings.t(
                                          AppStringKeys
                                              .communityPassportTagline,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        controller: _tagline,
                                        onChanged: (_) => setState(() {}),
                                        maxLength: 80,
                                        decoration: _inputDecoration(context),
                                      ),
                                    ],
                                    if (_step == 0) ...[
                                      _purposeControls(),
                                      NavigationRow(
                                        leading: const Icon(Icons.tune_rounded),
                                        title: Text(
                                          AppStrings.t('badgeArtworkOptions'),
                                        ),
                                        trailing: Icon(
                                          _showArtworkOptions ||
                                                  _purpose ==
                                                      CommunityBadgePurpose
                                                          .custom
                                              ? Icons.expand_less_rounded
                                              : Icons.expand_more_rounded,
                                        ),
                                        onTap:
                                            _purpose ==
                                                CommunityBadgePurpose.custom
                                            ? null
                                            : () => setState(
                                                () => _showArtworkOptions =
                                                    !_showArtworkOptions,
                                              ),
                                      ),
                                      if (_showArtworkOptions ||
                                          _purpose ==
                                              CommunityBadgePurpose.custom) ...[
                                        const SizedBox(height: 14),
                                        TextField(
                                          controller: _communityElements,
                                          maxLength: 60,
                                          decoration: _inputDecoration(context)
                                              .copyWith(
                                                labelText: AppStrings.t(
                                                  'badgeCommunityElements',
                                                ),
                                                helperText: AppStrings.t(
                                                  'badgeCommunityElementsHelp',
                                                ),
                                                helperMaxLines: 4,
                                              ),
                                        ),
                                        _communityImageControls(),
                                        const SizedBox(height: 16),
                                        _label(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportAiPromptTitle,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportAiPromptHelp,
                                          ),
                                          style: AppTextStyle.footnote(
                                            c.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        TextField(
                                          controller: _creativeBrief,
                                          minLines: 2,
                                          maxLines: 4,
                                          maxLength: 400,
                                          onChanged: (_) => setState(() {}),
                                          decoration: _inputDecoration(context)
                                              .copyWith(
                                                hintText: AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportAiHint,
                                                ),
                                              ),
                                        ),
                                        if (_creativeBrief.text.isNotEmpty &&
                                            !_isCreativeBriefValid) ...[
                                          const SizedBox(height: 6),
                                          Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiBriefRequired,
                                            ),
                                            style: AppTextStyle.caption(
                                              const Color(0xFFFF3B30),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        Text(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportAiInspiration,
                                          ),
                                          style: AppTextStyle.caption(
                                            c.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 7),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final key in const [
                                              AppStringKeys
                                                  .communityPassportAiIdeaGuardian,
                                              AppStringKeys
                                                  .communityPassportAiIdeaConnection,
                                              AppStringKeys
                                                  .communityPassportAiIdeaGrowth,
                                              AppStringKeys
                                                  .communityPassportAiIdeaKnowledge,
                                            ])
                                              ActionChip(
                                                avatar: const Icon(
                                                  Icons.auto_awesome_rounded,
                                                  size: 16,
                                                ),
                                                label: Text(AppStrings.t(key)),
                                                onPressed: () {
                                                  _creativeBrief.text =
                                                      AppStrings.t(
                                                        '${key}Prompt',
                                                      );
                                                  setState(() {});
                                                },
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 14),
                                        NavigationRow(
                                          minHeight: 64,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          leading: const Icon(
                                            Icons.tune_rounded,
                                          ),
                                          title: Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiArtwork,
                                            ),
                                          ),
                                          subtitle: Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiSummary,
                                              {
                                                'value1': _mood == 'custom'
                                                    ? _customMood.text
                                                    : _aiOptionLabel(_mood),
                                                'value2': _material == 'custom'
                                                    ? _customMaterial.text
                                                    : _aiOptionLabel(_material),
                                                'value3': _world == 'custom'
                                                    ? _customWorld.text
                                                    : _aiOptionLabel(_world),
                                              },
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          trailing: Icon(
                                            _showCreativeControls
                                                ? Icons.expand_less_rounded
                                                : Icons.expand_more_rounded,
                                          ),
                                          onTap: () => setState(
                                            () => _showCreativeControls =
                                                !_showCreativeControls,
                                          ),
                                        ),
                                        if (_showCreativeControls) ...[
                                          const SizedBox(height: 14),
                                          _aiSectionHeader(
                                            context,
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiMoodTitle,
                                            ),
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiMoodHelp,
                                            ),
                                          ),
                                          _CreativeChoiceGroup(
                                            values: const [
                                              'mysterious',
                                              'bold',
                                              'friendly',
                                              'calm',
                                              'elegant',
                                              'playful',
                                              'solemn',
                                              'futuristic',
                                              'nostalgic',
                                            ],
                                            selected: _mood,
                                            customValue: _customMood.text,
                                            expanded: _showMoreMood,
                                            label: _aiOptionLabel,
                                            onSelected: (value) {
                                              setState(() => _mood = value);
                                              _scheduleDraftSave();
                                            },
                                            onMore: () => setState(
                                              () => _showMoreMood =
                                                  !_showMoreMood,
                                            ),
                                            onCustom: () =>
                                                _editCustomDimension(
                                                  _customMood,
                                                  (value) => _mood = value,
                                                ),
                                          ),
                                          const SizedBox(height: 8),
                                          _aiSectionHeader(
                                            context,
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiMaterialTitle,
                                            ),
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiMaterialHelp,
                                            ),
                                          ),
                                          _CreativeChoiceGroup(
                                            values: const [
                                              'enamel',
                                              'metal',
                                              'glass',
                                              'ceramic',
                                              'jade',
                                              'woodcut',
                                              'paper-cut',
                                              'holographic',
                                              'pixel',
                                            ],
                                            selected: _material,
                                            customValue: _customMaterial.text,
                                            expanded: _showMoreMaterial,
                                            label: _aiOptionLabel,
                                            onSelected: (value) {
                                              setState(() => _material = value);
                                              _scheduleDraftSave();
                                            },
                                            onMore: () => setState(
                                              () => _showMoreMaterial =
                                                  !_showMoreMaterial,
                                            ),
                                            onCustom: () =>
                                                _editCustomDimension(
                                                  _customMaterial,
                                                  (value) => _material = value,
                                                ),
                                          ),
                                          const SizedBox(height: 8),
                                          _aiSectionHeader(
                                            context,
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiWorldTitle,
                                            ),
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportAiWorldHelp,
                                            ),
                                          ),
                                          _CreativeChoiceGroup(
                                            values: const [
                                              'space',
                                              'eastern-fantasy',
                                              'nature',
                                              'cyberpunk',
                                              'retro-web',
                                              'ocean',
                                              'ancient-myth',
                                              'urban-night',
                                              'academy-library',
                                              'steampunk',
                                              'dreamscape',
                                              'arena',
                                            ],
                                            selected: _world,
                                            customValue: _customWorld.text,
                                            expanded: _showMoreWorld,
                                            label: _aiOptionLabel,
                                            onSelected: (value) {
                                              setState(() => _world = value);
                                              _scheduleDraftSave();
                                            },
                                            onMore: () => setState(
                                              () => _showMoreWorld =
                                                  !_showMoreWorld,
                                            ),
                                            onCustom: () =>
                                                _editCustomDimension(
                                                  _customWorld,
                                                  (value) => _world = value,
                                                ),
                                          ),
                                        ],
                                      ],
                                      const SizedBox(height: 12),
                                      SizedBox(
                                        width: double.infinity,
                                        child: NavoGlassButton(
                                          onPressed:
                                              _generatingArtwork ||
                                                  _pickingCommunityImage ||
                                                  !_isCreativeBriefValid
                                              ? null
                                              : _generateArtwork,
                                          prominent: _artworkJob == null,
                                          label: AppStrings.t(
                                            _generatingArtwork
                                                ? AppStringKeys
                                                      .communityPassportAiGenerating
                                                : _artworkJob == null
                                                ? AppStringKeys
                                                      .communityPassportAiGenerate
                                                : AppStringKeys
                                                      .communityPassportAiRegenerate,
                                          ),
                                        ),
                                      ),
                                      if (_artworkJob?.drafts.isNotEmpty ==
                                          true) ...[
                                        const SizedBox(height: 14),
                                        LayoutBuilder(
                                          builder: (context, constraints) {
                                            final columns =
                                                constraints.maxWidth >= 620
                                                ? 3
                                                : 1;
                                            final itemWidth =
                                                (constraints.maxWidth -
                                                    (columns - 1) * 8) /
                                                columns;
                                            return Wrap(
                                              spacing: 8,
                                              runSpacing: 10,
                                              children: [
                                                for (final draft
                                                    in _artworkJob!.drafts)
                                                  SizedBox(
                                                    width: itemWidth,
                                                    child: _ArtworkDraftOption(
                                                      draft: draft,
                                                      selected:
                                                          draft.id ==
                                                          _selectedArtwork?.id,
                                                      onTap: () {
                                                        setState(() {
                                                          _selectedArtwork =
                                                              draft;
                                                        });
                                                        _scheduleDraftSave();
                                                      },
                                                    ),
                                                  ),
                                              ],
                                            );
                                          },
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Text(
                                        AppStrings.t(
                                          AppStringKeys
                                              .communityPassportAiGenerateHelp,
                                        ),
                                        style: AppTextStyle.caption(
                                          c.textTertiary,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 10),
                                      SizedBox(
                                        width: double.infinity,
                                        child: NavoGlassButton(
                                          onPressed:
                                              _selectedArtwork == null &&
                                                  _seriesSource == null
                                              ? null
                                              : () => _setStep(1),
                                          prominent: true,
                                          label: AppStrings.t(
                                            AppStringKeys
                                                .communityPassportNextIssue,
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (_step == 1) ...[
                                      NavigationRow(
                                        leading: const Icon(Icons.tune_rounded),
                                        title: Text(
                                          AppStrings.t('badgeIssueOptions'),
                                        ),
                                        trailing: Icon(
                                          _showIssueOptions
                                              ? Icons.expand_less_rounded
                                              : Icons.expand_more_rounded,
                                        ),
                                        onTap: () => setState(
                                          () => _showIssueOptions =
                                              !_showIssueOptions,
                                        ),
                                      ),
                                      if (_showIssueOptions) ...[
                                        _distributionControls(),
                                        const SizedBox(height: 18),
                                        _label(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportSupply,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final value in const [
                                              100,
                                              500,
                                              1000,
                                              5000,
                                            ])
                                              ChoiceChip(
                                                label: Text('$value'),
                                                selected: _supply == value,
                                                onSelected: (_) {
                                                  setState(
                                                    () => _supply = value,
                                                  );
                                                  _scheduleDraftSave();
                                                },
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 18),
                                        _label(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportExpiry,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final option in const [
                                              7,
                                              30,
                                              0,
                                            ])
                                              ChoiceChip(
                                                label: Text(
                                                  option == 0
                                                      ? AppStrings.t(
                                                          AppStringKeys
                                                              .communityPassportNever,
                                                        )
                                                      : AppStrings.t(
                                                          AppStringKeys
                                                              .communityPassportDays,
                                                          {'value1': option},
                                                        ),
                                                ),
                                                selected:
                                                    _expiresDays == option,
                                                onSelected: (_) {
                                                  setState(
                                                    () => _expiresDays = option,
                                                  );
                                                  _scheduleDraftSave();
                                                },
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 18),
                                        _label(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportStyle,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          AppStrings.t(
                                            AppStringKeys
                                                .communityPassportStyleHelp,
                                          ),
                                          style: AppTextStyle.footnote(
                                            c.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        _ThemePresetGrid(
                                          selected: _theme.presetId,
                                          onSelected: (theme) {
                                            setState(() => _theme = theme);
                                            _scheduleDraftSave();
                                          },
                                        ),
                                        const SizedBox(height: 12),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            ActionChip(
                                              avatar: const Icon(
                                                Icons.colorize_rounded,
                                                size: 17,
                                              ),
                                              label: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportThemeFromArtwork,
                                                ),
                                              ),
                                              onPressed:
                                                  _selectedArtwork == null
                                                  ? null
                                                  : _extractThemeFromArtwork,
                                            ),
                                            ActionChip(
                                              avatar: const Icon(
                                                Icons.palette_outlined,
                                                size: 17,
                                              ),
                                              label: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportThemeCustom,
                                                ),
                                              ),
                                              onPressed: _editThemeColors,
                                            ),
                                            ActionChip(
                                              avatar: const Icon(
                                                Icons.casino_outlined,
                                                size: 17,
                                              ),
                                              label: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportThemeSurprise,
                                                ),
                                              ),
                                              onPressed: _surpriseTheme,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        NavigationRow(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          leading: const Icon(
                                            Icons.tune_rounded,
                                          ),
                                          title: Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportThemeCustom,
                                            ),
                                          ),
                                          subtitle: Text(
                                            '${_theme.angle.round()}° · ${_patternLabel(_theme.pattern)}',
                                          ),
                                          trailing: Icon(
                                            _showThemeControls
                                                ? Icons.expand_less_rounded
                                                : Icons.expand_more_rounded,
                                          ),
                                          onTap: () => setState(
                                            () => _showThemeControls =
                                                !_showThemeControls,
                                          ),
                                        ),
                                        if (_showThemeControls) ...[
                                          const SizedBox(height: 8),
                                          Row(
                                            children: [
                                              Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportThemeAngle,
                                                ),
                                              ),
                                              Expanded(
                                                child: NavoGlassSlider(
                                                  value: _theme.angle,
                                                  max: 360,
                                                  divisions: 24,
                                                  label:
                                                      '${_theme.angle.round()}°',
                                                  onChanged: (value) =>
                                                      setState(() {
                                                        _theme = _theme
                                                            .copyWith(
                                                              presetId:
                                                                  'custom',
                                                              angle: value,
                                                            );
                                                      }),
                                                  onChangeEnd: (_) =>
                                                      _scheduleDraftSave(),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          _label(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportThemePattern,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 7,
                                            runSpacing: 7,
                                            children: [
                                              for (final pattern
                                                  in CommunityBadgePattern
                                                      .values)
                                                ChoiceChip(
                                                  label: Text(
                                                    _patternLabel(pattern),
                                                  ),
                                                  selected:
                                                      _theme.pattern == pattern,
                                                  onSelected: (_) {
                                                    setState(
                                                      () => _theme = _theme
                                                          .copyWith(
                                                            presetId: 'custom',
                                                            pattern: pattern,
                                                          ),
                                                    );
                                                    _scheduleDraftSave();
                                                  },
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 12),
                                          Row(
                                            children: [
                                              Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportThemeIntensity,
                                                ),
                                              ),
                                              Expanded(
                                                child: NavoGlassSlider(
                                                  value: _theme.intensity,
                                                  max: .35,
                                                  divisions: 7,
                                                  onChanged: (value) =>
                                                      setState(() {
                                                        _theme = _theme
                                                            .copyWith(
                                                              presetId:
                                                                  'custom',
                                                              intensity: value,
                                                            );
                                                      }),
                                                  onChangeEnd: (_) =>
                                                      _scheduleDraftSave(),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                      const SizedBox(height: 8),
                                      Text(
                                        AppStrings.t('badgeIssueSummary', {
                                          'distribution': AppStrings.t(
                                            _isTargeted
                                                ? 'badgeDistribution_targeted'
                                                : 'badgeDistribution_public',
                                          ),
                                          'supply': _supply,
                                          'expiry': _expiresDays == 0
                                              ? AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportNever,
                                                )
                                              : AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportDays,
                                                  {'value1': _expiresDays},
                                                ),
                                        }),
                                        style: AppTextStyle.footnote(
                                          c.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 380,
                                          ),
                                          child: CommunityBadgeCard(
                                            campaign: _previewCampaign,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        AppStrings.t(
                                          AppStringKeys
                                              .communityPassportPrivacyNote,
                                        ),
                                        textAlign: TextAlign.center,
                                        style: AppTextStyle.footnote(
                                          c.textTertiary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Center(
                                        child: TextButton(
                                          onPressed: _discardDraft,
                                          child: Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .communityPassportDiscardDraft,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (_campaigns.isNotEmpty) ...[
                            const SizedBox(height: 26),
                            _label(
                              AppStrings.t(
                                AppStringKeys.communityPassportIssued,
                              ),
                            ),
                            const SizedBox(height: 10),
                            SettingsCard(
                              children: [
                                for (var i = 0; i < _campaigns.length; i++) ...[
                                  NavigationRow(
                                    minHeight: 62,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    leading: const Icon(
                                      Icons.workspace_premium_rounded,
                                    ),
                                    title: Text(_campaigns[i].badgeTitle),
                                    trailing: NavoGlassIconButton(
                                      tooltip: AppStrings.t(
                                        'communityBadgeMetrics',
                                      ),
                                      icon: _metricsLoading == _campaigns[i].id
                                          ? const SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(Icons.bar_chart_rounded),
                                      onPressed: _metricsLoading == null
                                          ? () => _showMetrics(_campaigns[i])
                                          : null,
                                    ),
                                    subtitle: Text(
                                      '${_campaigns[i].claimedCount}/${_campaigns[i].supply} · ${AppStrings.t('badgeSeriesEdition', {'value1': _campaigns[i].edition})} · ${AppStrings.t(_campaigns[i].isTargeted ? 'badgeDistribution_targeted' : 'badgeDistribution_public')}',
                                    ),
                                    onTap: () => _distribute(_campaigns[i]),
                                  ),
                                  if (i != _campaigns.length - 1)
                                    const InsetDivider(leadingInset: 54),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
            if (!_loading &&
                !_needsIdentity &&
                _loadError == null &&
                _step == 1)
              SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_isTargeted) ...[
                      Text(
                        AppStrings.t('badgePromotionPublishNotice'),
                        textAlign: TextAlign.center,
                        style: AppTextStyle.footnote(c.textSecondary),
                      ),
                      const SizedBox(height: 8),
                    ],
                    NavoGlassButton(
                      height: 50,
                      prominent: true,
                      onPressed:
                          _creating ||
                              _generatingArtwork ||
                              _title.text.trim().isEmpty
                          ? null
                          : _create,
                      label: AppStrings.t(
                        _creating
                            ? AppStringKeys.communityPassportCreating
                            : 'badgePublish',
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) =>
      Text(text, style: const TextStyle(fontWeight: FontWeight.w700));

  bool get _isCreativeBriefValid {
    final brief = _creativeBrief.text.trim();
    final title = widget.title.trim();
    return brief.characters.length >= 8 &&
        brief.toLowerCase() != title.toLowerCase();
  }

  InputDecoration _inputDecoration(BuildContext context) => InputDecoration(
    filled: true,
    fillColor: context.colors.groupedBackground,
    counterText: '',
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    ),
  );
}

class _CreativeChoiceGroup extends StatelessWidget {
  const _CreativeChoiceGroup({
    required this.values,
    required this.selected,
    required this.customValue,
    required this.expanded,
    required this.label,
    required this.onSelected,
    required this.onMore,
    required this.onCustom,
  });

  final List<String> values;
  final String selected;
  final String customValue;
  final bool expanded;
  final String Function(String) label;
  final ValueChanged<String> onSelected;
  final VoidCallback onMore;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          avatar: const Icon(Icons.auto_awesome_rounded, size: 16),
          label: Text(AppStrings.t(AppStringKeys.communityPassportAiAuto)),
          selected: selected == 'auto',
          onSelected: (_) => onSelected('auto'),
        ),
        for (final value in (expanded ? values : values.take(3)))
          ChoiceChip(
            label: Text(label(value)),
            selected: selected == value,
            onSelected: (_) => onSelected(value),
          ),
        ActionChip(
          avatar: Icon(
            expanded ? Icons.expand_less : Icons.add_rounded,
            size: 17,
          ),
          label: Text(
            AppStrings.t(
              expanded
                  ? AppStringKeys.communityPassportAiLess
                  : AppStringKeys.communityPassportAiMore,
            ),
          ),
          onPressed: onMore,
        ),
        ChoiceChip(
          avatar: const Icon(Icons.edit_outlined, size: 16),
          label: Text(
            selected == 'custom' && customValue.isNotEmpty
                ? customValue
                : AppStrings.t(AppStringKeys.communityPassportAiCustom),
          ),
          selected: selected == 'custom',
          onSelected: (_) => onCustom(),
        ),
      ],
    );
  }
}

class _StudioSteps extends StatelessWidget {
  const _StudioSteps({required this.step, required this.onSelected});
  final int step;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var index = 0; index < 2; index++) ...[
          Expanded(
            child: Semantics(
              button: true,
              selected: step == index,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => onSelected(index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: step == index
                        ? context.colors.linkBlue.withValues(alpha: .14)
                        : context.colors.groupedBackground,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${index + 1}  ${AppStrings.t(index == 0 ? AppStringKeys.communityPassportDesignStep : AppStringKeys.communityPassportIssueStep)}',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote(
                      step == index
                          ? context.colors.linkBlue
                          : context.colors.textSecondary,
                      weight: AppTextWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (index == 0) const SizedBox(width: 8),
        ],
      ],
    );
  }
}

class _ThemeColorPickerPanel extends StatefulWidget {
  const _ThemeColorPickerPanel({
    required this.initialColors,
    required this.onChanged,
  });

  final List<String> initialColors;
  final ValueChanged<List<String>> onChanged;

  @override
  State<_ThemeColorPickerPanel> createState() => _ThemeColorPickerPanelState();
}

class _ThemeColorPickerPanelState extends State<_ThemeColorPickerPanel> {
  late final List<String> _colors = List<String>.of(widget.initialColors);
  late final TextEditingController _hexController;
  var _selected = 0;

  HSVColor get _selectedHsv =>
      HSVColor.fromColor(_colorFromHex(_colors[_selected]));

  @override
  void initState() {
    super.initState();
    _hexController = TextEditingController(text: _colors.first);
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _selectColor(int index) {
    if (_selected == index) return;
    setState(() {
      _selected = index;
      _syncHexField();
    });
  }

  void _syncHexField() {
    _hexController.value = TextEditingValue(
      text: _colors[_selected],
      selection: TextSelection.collapsed(offset: _colors[_selected].length),
    );
  }

  void _setSelectedColor(HSVColor hsv, {bool syncHex = true}) {
    final hex = _hexFromColor(hsv.toColor());
    setState(() {
      _colors[_selected] = hex;
      if (syncHex) _syncHexField();
    });
    widget.onChanged(List<String>.unmodifiable(_colors));
  }

  void _updateSaturationValue(Offset position, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final saturation = (position.dx / size.width).clamp(0.0, 1.0);
    final value = (1 - position.dy / size.height).clamp(0.0, 1.0);
    _setSelectedColor(_selectedHsv.withSaturation(saturation).withValue(value));
  }

  void _updateHue(double dx, double width) {
    if (width <= 0) return;
    final hue = (dx / width).clamp(0.0, 1.0) * 360;
    _setSelectedColor(_selectedHsv.withHue(hue == 360 ? 0 : hue));
  }

  void _updateFromHex(String value) {
    final normalized = value.trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(normalized)) return;
    _setSelectedColor(
      HSVColor.fromColor(_colorFromHex('#${normalized.toUpperCase()}')),
      syncHex: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hsv = _selectedHsv;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 58,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              colors: _colors.map(_colorFromHex).toList(),
            ),
            border: Border.all(
              color: context.colors.divider.withValues(alpha: .45),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (var index = 0; index < _colors.length; index++) ...[
              Expanded(child: _colorStop(context, index)),
              if (index != _colors.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(
              constraints.maxWidth,
              (constraints.maxWidth * .52).clamp(170.0, 228.0),
            );
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) =>
                    _updateSaturationValue(details.localPosition, size),
                onPanStart: (details) =>
                    _updateSaturationValue(details.localPosition, size),
                onPanUpdate: (details) =>
                    _updateSaturationValue(details.localPosition, size),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CustomPaint(
                    size: size,
                    painter: _SaturationValuePainter(hsv),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  _updateHue(details.localPosition.dx, constraints.maxWidth),
              onPanStart: (details) =>
                  _updateHue(details.localPosition.dx, constraints.maxWidth),
              onPanUpdate: (details) =>
                  _updateHue(details.localPosition.dx, constraints.maxWidth),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CustomPaint(
                  size: Size(constraints.maxWidth, 28),
                  painter: _HueStripPainter(hsv.hue),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _hexController,
          maxLength: 7,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[#0-9A-Fa-f]')),
          ],
          onChanged: _updateFromHex,
          decoration: InputDecoration(
            filled: true,
            fillColor: context.colors.groupedBackground,
            labelText: 'HEX',
            counterText: '',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            prefixIcon: Padding(
              padding: const EdgeInsets.all(13),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _colorFromHex(_colors[_selected]),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: context.colors.divider.withValues(alpha: .55),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _colorStop(BuildContext context, int index) {
    final selected = index == _selected;
    final color = _colorFromHex(_colors[index]);
    return Semantics(
      button: true,
      selected: selected,
      label: '${index + 1}: ${_colors[index]}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => _selectColor(index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            decoration: BoxDecoration(
              color: selected
                  ? context.colors.linkBlue.withValues(alpha: .12)
                  : context.colors.groupedBackground,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected
                    ? context.colors.linkBlue
                    : context.colors.divider.withValues(alpha: .4),
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: .75),
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(color: Color(0x26000000), blurRadius: 5),
                    ],
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 17,
                          color: readableForeground(color),
                        )
                      : null,
                ),
                const SizedBox(height: 5),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _colors[index],
                    maxLines: 1,
                    style: AppTextStyle.caption(
                      selected
                          ? context.colors.linkBlue
                          : context.colors.textSecondary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SaturationValuePainter extends CustomPainter {
  const _SaturationValuePainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, hueColor],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    final center = Offset(
      hsv.saturation * size.width,
      (1 - hsv.value) * size.height,
    );
    canvas.drawCircle(center, 9, Paint()..color = Colors.white);
    canvas.drawCircle(
      center,
      7,
      Paint()
        ..color = hsv.toColor()
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      9,
      Paint()
        ..color = const Color(0x66000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_SaturationValuePainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

class _HueStripPainter extends CustomPainter {
  const _HueStripPainter(this.hue);

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(rect),
    );
    final dx = (hue / 360) * size.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(dx, size.height / 2),
          width: 7,
          height: 26,
        ),
        const Radius.circular(4),
      ),
      Paint()..color = Colors.white,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(dx, size.height / 2),
          width: 9,
          height: 28,
        ),
        const Radius.circular(5),
      ),
      Paint()
        ..color = const Color(0x66000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_HueStripPainter oldDelegate) => oldDelegate.hue != hue;
}

class _ThemePresetGrid extends StatelessWidget {
  const _ThemePresetGrid({required this.selected, required this.onSelected});
  final String selected;
  final ValueChanged<CommunityBadgeTheme> onSelected;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.55,
      ),
      itemCount: CommunityBadgeTheme.presets.length,
      itemBuilder: (context, index) {
        final theme = CommunityBadgeTheme.presets[index];
        return Tooltip(
          message: _themePresetLabel(theme.presetId),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => onSelected(theme),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: theme.colors.map(_colorFromHex).toList(),
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected == theme.presetId
                      ? Colors.white
                      : Colors.transparent,
                  width: 3,
                ),
              ),
              child: selected == theme.presetId
                  ? const Icon(Icons.check_rounded, color: Colors.white)
                  : null,
            ),
          ),
        );
      },
    );
  }
}

Widget _aiSectionHeader(BuildContext context, String title, String help) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AppTextStyle.body(
            context.colors.textPrimary,
            weight: AppTextWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(help, style: AppTextStyle.caption(context.colors.textSecondary)),
      ],
    ),
  );
}

class _ArtworkDraftOption extends StatelessWidget {
  const _ArtworkDraftOption({
    required this.draft,
    required this.selected,
    required this.onTap,
  });

  final CommunityBadgeArtworkDraft draft;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: _aiOptionLabel(draft.id),
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 126,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected
                      ? context.colors.linkBlue
                      : Colors.transparent,
                  width: 3,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DisplayImage.network(
                    draft.url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: context.colors.card,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: CircleAvatar(
                        radius: 13,
                        backgroundColor: Colors.white,
                        child: Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: context.colors.linkBlue,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _aiOptionLabel(draft.id),
              textAlign: TextAlign.center,
              style: AppTextStyle.caption(
                selected
                    ? context.colors.linkBlue
                    : context.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _aiDirectionDescription(draft.id),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTextStyle.caption(context.colors.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

String _aiOptionLabel(String value) => switch (value) {
  'auto' => AppStrings.t(AppStringKeys.communityPassportAiAuto),
  'mysterious' => AppStrings.t(AppStringKeys.communityPassportAiMysterious),
  'bold' => AppStrings.t(AppStringKeys.communityPassportAiBold),
  'friendly' => AppStrings.t(AppStringKeys.communityPassportAiFriendly),
  'calm' => AppStrings.t(AppStringKeys.communityPassportAiCalm),
  'elegant' => AppStrings.t(AppStringKeys.communityPassportAiElegant),
  'playful' => AppStrings.t(AppStringKeys.communityPassportAiPlayful),
  'solemn' => AppStrings.t(AppStringKeys.communityPassportAiSolemn),
  'futuristic' => AppStrings.t(AppStringKeys.communityPassportAiFuturistic),
  'nostalgic' => AppStrings.t(AppStringKeys.communityPassportAiNostalgic),
  'enamel' => AppStrings.t(AppStringKeys.communityPassportAiEnamel),
  'metal' => AppStrings.t(AppStringKeys.communityPassportAiMetal),
  'glass' => AppStrings.t(AppStringKeys.communityPassportAiGlass),
  'ceramic' => AppStrings.t(AppStringKeys.communityPassportAiCeramic),
  'jade' => AppStrings.t(AppStringKeys.communityPassportAiJade),
  'woodcut' => AppStrings.t(AppStringKeys.communityPassportAiWoodcut),
  'paper-cut' => AppStrings.t(AppStringKeys.communityPassportAiPaperCut),
  'holographic' => AppStrings.t(AppStringKeys.communityPassportAiHolographic),
  'pixel' => AppStrings.t(AppStringKeys.communityPassportAiPixel),
  'space' => AppStrings.t(AppStringKeys.communityPassportAiSpace),
  'eastern-fantasy' => AppStrings.t(
    AppStringKeys.communityPassportAiEasternFantasy,
  ),
  'nature' => AppStrings.t(AppStringKeys.communityPassportAiNature),
  'cyberpunk' => AppStrings.t(AppStringKeys.communityPassportAiCyberpunk),
  'retro-web' => AppStrings.t(AppStringKeys.communityPassportAiRetroWeb),
  'ocean' => AppStrings.t(AppStringKeys.communityPassportAiOcean),
  'ancient-myth' => AppStrings.t(AppStringKeys.communityPassportAiAncientMyth),
  'urban-night' => AppStrings.t(AppStringKeys.communityPassportAiUrbanNight),
  'academy-library' => AppStrings.t(AppStringKeys.communityPassportAiAcademy),
  'steampunk' => AppStrings.t(AppStringKeys.communityPassportAiSteampunk),
  'dreamscape' => AppStrings.t(AppStringKeys.communityPassportAiDreamscape),
  'arena' => AppStrings.t(AppStringKeys.communityPassportAiArena),
  'emblem' => AppStrings.t(AppStringKeys.communityPassportAiEmblem),
  'mascot' => AppStrings.t(AppStringKeys.communityPassportAiMascot),
  'glyph' => AppStrings.t(AppStringKeys.communityPassportAiGlyph),
  _ => value,
};

String _aiDirectionDescription(String value) => switch (value) {
  'emblem' => AppStrings.t(AppStringKeys.communityPassportAiEmblemDescription),
  'mascot' => AppStrings.t(AppStringKeys.communityPassportAiMascotDescription),
  'glyph' => AppStrings.t(AppStringKeys.communityPassportAiGlyphDescription),
  _ => '',
};

Color _colorFromHex(String value) {
  final normalized = value.replaceFirst('#', '');
  return Color(int.tryParse('FF$normalized', radix: 16) ?? 0xFFFFFFFF);
}

String _hexFromColor(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

String _themePresetLabel(String id) => AppStrings.t(switch (id) {
  'aurora' => AppStringKeys.communityPassportStyleAurora,
  'midnight' => AppStringKeys.communityPassportStyleMidnight,
  'sunrise' => AppStringKeys.communityPassportStyleSunrise,
  'ocean' => AppStringKeys.communityPassportStyleOcean,
  'forest' => AppStringKeys.communityPassportStyleForest,
  'candy' => AppStringKeys.communityPassportStyleCandy,
  'mono' => AppStringKeys.communityPassportStyleMono,
  'royal' => AppStringKeys.communityPassportStyleRoyal,
  _ => AppStringKeys.communityPassportThemeCustom,
});

String _patternLabel(CommunityBadgePattern pattern) => AppStrings.t(
  switch (pattern) {
    CommunityBadgePattern.none => AppStringKeys.communityPassportPatternNone,
    CommunityBadgePattern.glow => AppStringKeys.communityPassportPatternGlow,
    CommunityBadgePattern.stars => AppStringKeys.communityPassportPatternStars,
    CommunityBadgePattern.rings => AppStringKeys.communityPassportPatternRings,
    CommunityBadgePattern.grid => AppStringKeys.communityPassportPatternGrid,
    CommunityBadgePattern.grain => AppStringKeys.communityPassportPatternGrain,
  },
);

String _newUuid() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class CommunityBadgeClaimView extends StatefulWidget {
  const CommunityBadgeClaimView({super.key, required this.token});
  final String token;

  @override
  State<CommunityBadgeClaimView> createState() =>
      _CommunityBadgeClaimViewState();
}

class _CommunityBadgeClaimViewState extends State<CommunityBadgeClaimView> {
  CommunityBadgeCampaign? _campaign;
  CommunityBadgeClaim? _claim;
  late ({int slot, int clientId, int userId}) _claimAccount;
  bool _loading = true;
  bool _claiming = false;
  int _operation = 0;
  String? _error;
  int? _joinClient;
  int? _joinSlot;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _operation++;
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _joinClient = null;
      _joinSlot = null;
    });
    try {
      final campaign = await CommunityPassportApi.preview(widget.token);
      if (!mounted) return;
      setState(() => _campaign = campaign);
      if (campaign.isAvailable &&
          !campaign.isTargeted &&
          (campaign.chatUsername.trim().isNotEmpty || campaign.hasJoinLink)) {
        unawaited(_checkJoin(campaign));
      }
    } catch (error) {
      _error = _friendlyError(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _checkJoin(CommunityBadgeCampaign campaign) async {
    final td = TdClient.shared;
    final slot = td.activeSlot;
    final client = td.requestClientId;
    try {
      final membership = await verifyCurrentUserChatMembership(
        chatId: campaign.chatId,
        username: campaign.chatUsername,
        query: (request) => td.queryTo(request, client),
      );
      if (!mounted ||
          _claiming ||
          _claim != null ||
          !identical(campaign, _campaign) ||
          !td.isClientActiveForSlot(slot, client)) {
        return;
      }
      if (membership == CurrentUserChatMembership.notJoined) {
        setState(() {
          _joinSlot = slot;
          _joinClient = client;
        });
      }
    } catch (_) {
      // The claim action still performs its own membership check.
    }
  }

  Future<void> _claimBadge({required bool joinConfirmed}) async {
    final campaign = _campaign;
    if (_claiming || campaign == null) return;
    setState(() {
      _claiming = true;
      _error = null;
    });
    final operation = ++_operation;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    bool current() =>
        mounted &&
        operation == _operation &&
        TdClient.shared.isClientActiveForSlot(slot, client);
    try {
      final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
      final userId = me.int64('id');
      if (!current()) return;
      if (userId == null) {
        throw const CommunityPassportException('invalid_user');
      }
      if (campaign.isTargeted) {
        final bound = await ResourceController.shared.bindOwnerAutomatically(
          expectedTgUserId: userId,
        );
        if (!mounted || !current()) return;
        if (!bound) {
          final manual = await showTelegramIdentityBindingSheet(context);
          if (!current()) return;
          if (manual != true) {
            throw const CommunityPassportException('identity_required');
          }
        }
        if (!current()) return;
        await CommunityPassportApi.checkRecipient(widget.token, userId);
        if (!current()) return;
      }
      final membership = await verifyCurrentUserChatMembership(
        chatId: campaign.chatId,
        username: campaign.chatUsername,
        query: (request) => TdClient.shared.queryTo(request, client),
      );
      if (!current()) return;
      if (membership == CurrentUserChatMembership.notJoined) {
        final joined = await _joinCommunityForClaim(
          campaign,
          slot: slot,
          clientId: client,
          joinConfirmed:
              joinConfirmed && _joinSlot == slot && _joinClient == client,
        );
        if (!joined || !current()) return;
        final refreshed = await verifyCurrentUserChatMembership(
          chatId: campaign.chatId,
          username: campaign.chatUsername,
          query: (request) => TdClient.shared.queryTo(request, client),
        );
        if (!current()) return;
        if (refreshed != CurrentUserChatMembership.joined) {
          throw const CommunityPassportException('membership_required');
        }
      }
      if (membership == CurrentUserChatMembership.unavailable) {
        throw const CommunityPassportException('membership_check_failed');
      }
      final confirmed = await TdClient.shared.queryTo({
        '@type': 'getMe',
      }, client);
      if (confirmed.int64('id') != userId || !current()) return;
      final claim = await CommunityPassportApi.claim(
        token: widget.token,
        tgUserId: userId,
        targeted: campaign.isTargeted,
      );
      if (!mounted || !current()) return;
      setState(() {
        _claim = claim;
        _claimAccount = (slot: slot, clientId: client, userId: userId);
      });
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount();
      CommunityBadgeCatalog.changed(campaign.chatId);
    } catch (error) {
      if (current()) {
        setState(() {
          _error = error is TdError && error.message == 'INVITE_REQUEST_SENT'
              ? AppStrings.t(AppStringKeys.chatJoinRequestPending)
              : _friendlyError(error);
          _joinSlot = null;
          _joinClient = null;
        });
      }
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  Future<bool> _joinCommunityForClaim(
    CommunityBadgeCampaign campaign, {
    required int slot,
    required int clientId,
    required bool joinConfirmed,
  }) async {
    unawaited(
      CommunityPassportApi.recordEvent(campaign.publicToken, 'open_community'),
    );
    final username = campaign.chatUsername.trim().replaceFirst('@', '');
    if (username.isNotEmpty) {
      final chat = await TdClient.shared.queryTo({
        '@type': 'searchPublicChat',
        'username': username,
      }, clientId);
      if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return false;
      }
      final resolvedId = chat.int64('id');
      if (resolvedId != campaign.chatId) {
        throw const CommunityPassportException('membership_check_failed');
      }
      final ok =
          joinConfirmed ||
          await confirmDialog(
            context,
            title: AppStrings.t(AppStringKeys.linkHandlerJoin),
            message: AppStrings.t(
              AppStringKeys.linkHandlerJoinNamedGroupQuestion,
              {'value1': chat.str('title') ?? campaign.chatTitle},
            ),
            confirmText: AppStrings.t(AppStringKeys.linkHandlerJoin),
          );
      if (!ok || !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return false;
      }
      await TdClient.shared.queryTo({
        '@type': 'joinChat',
        'chat_id': resolvedId,
      }, clientId);
      return TdClient.shared.isClientActiveForSlot(slot, clientId);
    }

    if (!campaign.hasJoinLink) {
      throw const CommunityPassportException('membership_required');
    }
    final joinLink = await CommunityPassportApi.communityJoinTarget(
      campaign.publicToken,
    );
    if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
      return false;
    }
    return joinChatInviteWithConfirmation(
      context,
      joinLink,
      openAfterJoin: false,
      propagateJoinErrors: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final campaign = _claim?.campaign ?? _campaign;
    final joinConfirmed =
        _joinSlot == TdClient.shared.activeSlot &&
        _joinClient == TdClient.shared.requestClientId;
    final unavailable = campaign == null || campaign.isAvailable
        ? null
        : campaign.claimedCount >= campaign.supply
        ? AppStringKeys.communityPassportSoldOut
        : campaign.status == 'paused'
        ? AppStringKeys.communityPassportPaused
        : AppStringKeys.communityPassportExpired;
    return _passportScaffold(
      context,
      title: AppStrings.t(AppStringKeys.communityPassportClaimTitle),
      footer: campaign == null || _loading || _claim != null
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
                  if (_error == null &&
                      unavailable == null &&
                      !campaign.isTargeted &&
                      joinConfirmed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        AppStrings.t('badgeClaimJoinHelp', {
                          'value1': campaign.chatTitle,
                        }),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  NavoGlassButton(
                    onPressed: unavailable == null && !_claiming
                        ? () => _claimBadge(joinConfirmed: joinConfirmed)
                        : null,
                    prominent: true,
                    height: 50,
                    label: AppStrings.t(
                      unavailable ??
                          (_claiming
                              ? AppStringKeys.communityPassportClaiming
                              : joinConfirmed
                              ? 'badgeJoinAndClaim'
                              : AppStringKeys.communityPassportClaim),
                    ),
                  ),
                ],
              ),
            ),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : campaign == null
          ? _CenteredMessage(
              message:
                  _error ??
                  AppStrings.t(AppStringKeys.communityPassportUnavailable),
              actionLabel: MaterialLocalizations.of(
                context,
              ).refreshIndicatorSemanticLabel,
              onAction: _load,
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
              children: [
                if (_claim case final claim?)
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: CommunityBadgePostClaimActions(
                        key: ValueKey(claim.id),
                        claim: claim,
                        slot: _claimAccount.slot,
                        clientId: _claimAccount.clientId,
                        userId: _claimAccount.userId,
                      ),
                    ),
                  )
                else ...[
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: CommunityBadgeCard(campaign: campaign),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (campaign.isTargeted) ...[
                    Text(
                      AppStrings.t('badgeTargetedNotice'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                  ],
                  Text(
                    AppStrings.t(AppStringKeys.communityPassportMembershipNote),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote(context.colors.textTertiary),
                  ),
                  if (campaign.chatId != 0) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => unawaited(
                        openCommunityBadgeCommunity(context, campaign),
                      ),
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.communityPassportOpenCommunity,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }
}

Future<void> showCommunityBadgeDetailsSheet(
  BuildContext context, {
  required CommunityBadgeCampaign campaign,
  CommunityBadgeClaim? claim,
  bool isOwnClaim = false,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => CommunityBadgeShareView(
      campaign: campaign,
      claim: claim,
      detailMode: true,
      isOwnClaim: isOwnClaim,
      sheetMode: true,
    ),
  );
}

Future<void> openCommunityBadgeWearDetails(
  BuildContext context,
  CommunityBadgeWear wear,
) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => CommunityBadgeWearDetailView(wear: wear, sheetMode: true),
  );
}

class CommunityBadgeWearDetailView extends StatefulWidget {
  const CommunityBadgeWearDetailView({
    super.key,
    required this.wear,
    this.sheetMode = false,
  });

  final CommunityBadgeWear wear;
  final bool sheetMode;

  @override
  State<CommunityBadgeWearDetailView> createState() =>
      _CommunityBadgeWearDetailViewState();
}

class _CommunityBadgeWearDetailViewState
    extends State<CommunityBadgeWearDetailView> {
  CommunityBadgeClaim? _claim;
  bool _isMine = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    try {
      final uri = Uri.tryParse(widget.wear.claimUrl);
      final token = uri?.queryParameters['claim'] ?? '';
      if (token.isEmpty) {
        throw const CommunityPassportException('not_found');
      }
      final results = await Future.wait<Object>([
        CommunityPassportApi.claimPreview(token),
        TdClient.shared.queryTo({'@type': 'getMe'}, client),
      ]);
      if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      final claim = results.first as CommunityBadgeClaim;
      final me = results.last as Map<String, dynamic>;
      setState(() {
        _claim = claim;
        _isMine = me.int64('id') == widget.wear.userId;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final claim = _claim;
    if (claim != null) {
      return CommunityBadgeShareView(
        campaign: claim.campaign,
        claim: claim,
        detailMode: true,
        isOwnClaim: _isMine,
        sheetMode: widget.sheetMode,
      );
    }
    if (widget.sheetMode) {
      return _CommunityBadgeSheetFrame(
        title: AppStrings.t(AppStringKeys.communityPassportViewCard),
        child: _error == null
            ? const Center(child: CupertinoActivityIndicator())
            : _CenteredMessage(
                icon: Icons.workspace_premium_outlined,
                message: _friendlyError(_error!),
              ),
      );
    }
    return _passportScaffold(
      context,
      title: AppStrings.t(AppStringKeys.communityPassportViewCard),
      child: _error == null
          ? const Center(child: CupertinoActivityIndicator())
          : _CenteredMessage(
              icon: Icons.workspace_premium_outlined,
              message: _friendlyError(_error!),
            ),
    );
  }
}

class CommunityBadgeShareView extends StatefulWidget {
  const CommunityBadgeShareView({
    super.key,
    required this.campaign,
    this.claim,
    this.detailMode = false,
    this.isOwnClaim = false,
    this.sheetMode = false,
  });
  final CommunityBadgeCampaign campaign;
  final CommunityBadgeClaim? claim;
  final bool detailMode;
  final bool isOwnClaim;
  final bool sheetMode;

  @override
  State<CommunityBadgeShareView> createState() =>
      _CommunityBadgeShareViewState();
}

class _CommunityBadgeShareViewState extends State<CommunityBadgeShareView> {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;

  bool _canManage = false;
  bool _ownershipReady = false;
  int _ownershipRevision = 0;
  StreamSubscription<int>? _accountChanges;

  @override
  void initState() {
    super.initState();
    _accountChanges = TdClient.shared.onActiveClientChanged.listen(
      (_) => _checkOwnership(),
    );
    unawaited(_checkOwnership());
  }

  Future<void> _checkOwnership() async {
    final revision = ++_ownershipRevision;
    if (mounted) {
      setState(() {
        _canManage = false;
        _ownershipReady = false;
      });
    }
    final claim = widget.claim;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    bool owns = false;
    try {
      if (claim != null && widget.isOwnClaim && claim.id.isNotEmpty) {
        final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
        if (!mounted ||
            revision != _ownershipRevision ||
            !TdClient.shared.isClientActiveForSlot(slot, client)) {
          return;
        }
        final userId = me.int64('id') ?? 0;
        if (userId > 0) {
          final ownClaims = await CommunityPassportApi.passport(userId);
          owns = ownClaims.any((own) => own.id == claim.id);
        }
      }
    } catch (_) {
      // Unknown ownership enables neither management nor a misleading claim CTA.
      return;
    }
    if (mounted &&
        revision == _ownershipRevision &&
        TdClient.shared.isClientActiveForSlot(slot, client)) {
      setState(() {
        _canManage = owns;
        _ownershipReady = true;
      });
    }
  }

  @override
  void dispose() {
    ++_ownershipRevision;
    _accountChanges?.cancel();
    super.dispose();
  }

  String get _shareUrl => widget.claim?.proofUrl ?? widget.campaign.claimUrl;

  Future<void> _shareImage() async {
    unawaited(
      CommunityPassportApi.recordEvent(widget.campaign.publicToken, 'share'),
    );
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final bytes = await captureCommunityBadgePng(_cardKey);
      if (bytes == null || bytes.isEmpty) throw StateError('encode_failed');
      final error = await shareSummaryPng(
        bytes,
        suggestedName: 'navo-${widget.campaign.badgeTitle}.png',
      );
      if (error == 'unavailable' && mounted) {
        await Clipboard.setData(ClipboardData(text: _shareUrl));
        if (mounted) {
          showToast(context, AppStringKeys.communityPassportLinkCopied);
        }
      } else if (error != null && error != 'cancelled' && mounted) {
        showToast(context, AppStringKeys.communityPassportShareFailed);
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportShareFailed);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = AppStrings.t(
      widget.detailMode
          ? AppStringKeys.communityPassportViewCard
          : AppStringKeys.communityPassportShareTitle,
    );
    final content = ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: RepaintBoundary(
              key: _cardKey,
              child: CommunityBadgeCard(
                campaign: widget.campaign,
                serialNumber: widget.claim?.serialNumber,
                personalUrl: widget.claim?.proofUrl,
              ),
            ),
          ),
        ),
        if (!widget.detailMode) ...[
          const SizedBox(height: 18),
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.colors.linkBlue.withValues(alpha: .12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.campaign_rounded,
                        color: context.colors.linkBlue,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t(
                              AppStringKeys.communityPassportShareReady,
                            ),
                            style: AppTextStyle.body(
                              context.colors.textPrimary,
                              weight: AppTextWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            AppStrings.t(
                              widget.claim == null
                                  ? AppStringKeys
                                        .communityPassportShareOwnerBody
                                  : AppStringKeys
                                        .communityPassportShareMemberBody,
                            ),
                            style: AppTextStyle.footnote(
                              context.colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            AppStrings.t(
                              AppStringKeys.communityPassportCardClaimed,
                              {
                                'value1': widget.campaign.claimedCount,
                                'value2': widget.campaign.supply,
                              },
                            ),
                            style: AppTextStyle.caption(
                              context.colors.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: NavoGlassButton(
            onPressed: _sharing ? null : _shareImage,
            prominent: !widget.detailMode || _canManage,
            height: 50,
            label: _sharing
                ? AppStrings.t(AppStringKeys.communityPassportGeneratingCard)
                : AppStrings.t(AppStringKeys.communityPassportShareCard),
          ),
        ),
        const SizedBox(height: 10),
        NavoGlassButton(
          onPressed: () {
            unawaited(
              CommunityPassportApi.recordEvent(
                widget.campaign.publicToken,
                'share',
              ),
            );
            shareTextLink(
              context,
              badgeDistributionCaption(
                widget.campaign,
                personalUrl: widget.claim?.proofUrl,
                serial: widget.claim?.serialNumber,
              ),
            );
          },
          label: AppStrings.t(AppStringKeys.communityPassportShareLink),
        ),
        if (widget.claim != null && _ownershipReady && _canManage) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: () =>
                showCommunityBadgeClaimCelebration(context, widget.claim!),
            icon: const Icon(Icons.workspace_premium_rounded, size: 19),
            label: AppStrings.t(AppStringKeys.communityPassportManageMine),
          ),
        ],
        if (widget.claim != null && _ownershipReady && !_canManage) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: widget.campaign.isAvailable
                ? () => NavoRouter.pushPage<void>(
                    context,
                    CommunityBadgeClaimView(token: widget.campaign.publicToken),
                  )
                : null,
            prominent: true,
            icon: const Icon(Icons.add_task_rounded, size: 19),
            label: AppStrings.t(AppStringKeys.communityPassportCardClaimYours),
          ),
        ],
        if (widget.campaign.chatId != 0) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: () => unawaited(
              openCommunityBadgeCommunity(context, widget.campaign),
            ),
            label: AppStrings.t(AppStringKeys.communityPassportOpenCommunity),
          ),
        ],
      ],
    );
    if (widget.sheetMode) {
      return _CommunityBadgeSheetFrame(title: title, child: content);
    }
    return _passportScaffold(context, title: title, child: content);
  }
}

class CommunityPassportView extends StatefulWidget {
  const CommunityPassportView({super.key});

  @override
  State<CommunityPassportView> createState() => _CommunityPassportViewState();
}

class _CommunityPassportViewState extends State<CommunityPassportView> {
  bool _loading = true;
  List<CommunityBadgeClaim> _claims = const [];
  List<CommunityBadgeWearSlot> _wearSlots = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    if (mounted) setState(() => _loading = true);
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final id = me.int64('id');
      if (id != null) {
        final claims = await CommunityPassportApi.passport(id);
        var wearSlots = <CommunityBadgeWearSlot>[];
        try {
          wearSlots = await CommunityPassportApi.getMyCommunityBadgeWearState(
            tgUserId: id,
          );
        } catch (_) {
          // A passport remains useful before the optional public-wear
          // identity session has been established.
        }
        if (!mounted ||
            !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
          return;
        }
        _claims = claims;
        _wearSlots = wearSlots;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  bool _isFeatured(CommunityBadgeClaim claim) => _wearSlots.any(
    (slot) =>
        slot.scope == CommunityBadgeWearScope.featured &&
        slot.campaignId == claim.campaign.id,
  );

  bool _isContextual(CommunityBadgeClaim claim) => _wearSlots.any(
    (slot) =>
        slot.scope == CommunityBadgeWearScope.chat &&
        slot.scopeChatId == claim.campaign.chatId &&
        slot.campaignId == claim.campaign.id,
  );

  void _openClaim(CommunityBadgeClaim claim) {
    unawaited(
      showCommunityBadgeDetailsSheet(
        context,
        campaign: claim.campaign,
        claim: claim,
        isOwnClaim: true,
      ),
    );
  }

  Future<void> _manageWear(
    CommunityBadgeClaim claim, {
    required bool featured,
    required bool contextual,
  }) async {
    final accountSlot = TdClient.shared.activeSlot;
    final accountClient = TdClient.shared.clientId(accountSlot);
    if (accountClient == null) return;
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      title: AppStringKeys.communityPassportWearManageTitle,
      actions: [
        const NavoGlassAction(
          label: AppStringKeys.communityPassportManageMine,
          value: 'manage',
          icon: Icon(Icons.workspace_premium_rounded),
        ),
        if (contextual)
          const NavoGlassAction(
            label: AppStringKeys.communityPassportWearRemoveChat,
            value: 'remove_chat',
            icon: Icon(Icons.remove_circle_outline_rounded),
          ),
        if (featured)
          const NavoGlassAction(
            label: AppStringKeys.communityPassportWearRemoveFeatured,
            value: 'remove_featured',
            icon: Icon(Icons.hide_source_rounded),
          ),
      ],
    );
    if (!mounted ||
        action == null ||
        !TdClient.shared.isClientActiveForSlot(accountSlot, accountClient)) {
      return;
    }
    if (action == 'manage') {
      await showCommunityBadgeClaimCelebration(context, claim);
      if (mounted) await _load();
      return;
    }
    try {
      final me = await TdClient.shared.queryTo({
        '@type': 'getMe',
      }, accountClient);
      if (!mounted ||
          !TdClient.shared.isClientActiveForSlot(accountSlot, accountClient)) {
        return;
      }
      final userId = me.int64('id') ?? 0;
      await CommunityPassportApi.unequipCommunityBadge(
        campaignId: claim.campaign.id,
        tgUserId: userId,
        scope: action == 'remove_chat'
            ? CommunityBadgeWearScope.chat
            : CommunityBadgeWearScope.featured,
        scopeChatId: action == 'remove_chat'
            ? claim.campaign.chatId
            : _wearSlots
                  .firstWhere(
                    (slot) =>
                        slot.scope == CommunityBadgeWearScope.featured &&
                        slot.campaignId == claim.campaign.id,
                  )
                  .scopeChatId,
      );
      if (!mounted ||
          !TdClient.shared.isClientActiveForSlot(accountSlot, accountClient)) {
        return;
      }
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount();
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportWearRemoved);
        await _load();
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _passportScaffold(
      context,
      title: AppStrings.t(AppStringKeys.communityPassportMine),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : _claims.isEmpty
          ? _CenteredMessage(
              icon: Icons.workspace_premium_outlined,
              message: AppStrings.t(AppStringKeys.communityPassportEmpty),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: LayoutBuilder(
                builder: (context, constraints) => CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                      sliver: SliverToBoxAdapter(
                        child: _PassportCollectionHeader(
                          count: _claims.length,
                          featuredClaim: _claims.where(_isFeatured).firstOrNull,
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 32),
                      sliver: SliverGrid(
                        gridDelegate: profileCollectibleGrid(
                          constraints.maxWidth - 8,
                          labelScale:
                              MediaQuery.textScalerOf(context).scale(14) / 14,
                        ),
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final claim = _claims[index];
                          final featured = _isFeatured(claim);
                          final contextual = _isContextual(claim);
                          return ProfileBadgeCollectionTile(
                            claim: claim,
                            worn: featured,
                            contextual: contextual,
                            showManage: true,
                            onOpen: () => _openClaim(claim),
                            onManage: () => unawaited(
                              _manageWear(
                                claim,
                                featured: featured,
                                contextual: contextual,
                              ),
                            ),
                          );
                        }, childCount: _claims.length),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _PassportCollectionHeader extends StatelessWidget {
  const _PassportCollectionHeader({
    required this.count,
    required this.featuredClaim,
  });

  final int count;
  final CommunityBadgeClaim? featuredClaim;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: LinearGradient(
        colors: [
          AppTheme.brand.withValues(alpha: .2),
          AppTheme.brand.withValues(alpha: .10),
          context.colors.card.withValues(alpha: .82),
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(color: surfaceBorder(context)),
    ),
    child: Row(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: AppTheme.brand.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(17),
          ),
          child: Icon(
            Icons.auto_awesome_rounded,
            color: AppTheme.brand,
            size: 28,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t(AppStringKeys.communityPassportCollectionSummary, {
                  'value1': count,
                }),
                style: AppTextStyle.title(
                  context.colors.textPrimary,
                  weight: AppTextWeight.bold,
                ),
              ),
              if (featuredClaim != null) ...[
                const SizedBox(height: 5),
                Text(
                  '${AppStrings.t(AppStringKeys.communityPassportFeaturedStatus)}'
                  ' · ${featuredClaim!.campaign.badgeTitle} '
                  '#${featuredClaim!.serialNumber.toString().padLeft(4, '0')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote(context.colors.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _CommunityBadgeSheetFrame extends StatelessWidget {
  const _CommunityBadgeSheetFrame({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final height = min(MediaQuery.sizeOf(context).height * .88, 820.0);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(
                color: context.colors.textTertiary.withValues(alpha: .38),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.title(
                  context.colors.textPrimary,
                  weight: AppTextWeight.bold,
                ),
              ),
            ),
            Divider(height: 1, color: context.colors.divider),
            Expanded(
              child: ScrollConfiguration(
                behavior: const DesktopScrollBehavior(),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _passportScaffold(
  BuildContext context, {
  required String title,
  required Widget child,
  Widget? footer,
}) {
  return Scaffold(
    backgroundColor: opaqueSurfaceColor(context),
    body: ChatWallpaperLayer(
      child: Column(
        children: [
          NavHeader(title: title, onBack: () => Navigator.of(context).pop()),
          Expanded(
            child: ScrollConfiguration(
              behavior: const DesktopScrollBehavior(),
              child: child,
            ),
          ),
          ?footer,
        ],
      ),
    ),
  );
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({
    required this.message,
    this.icon = Icons.error_outline_rounded,
    this.actionLabel,
    this.onAction,
  });
  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: context.colors.textTertiary),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppTextStyle.body(context.colors.textSecondary),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              NavoGlassButton(
                onPressed: onAction,
                prominent: true,
                label: actionLabel!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _friendlyError(Object error) {
  final code = error is CommunityPassportException ? error.code : 'network';
  return switch (code) {
    'device_required' || 'device_invalid' || 'device_registration_failed' =>
      AppStrings.t('badgeDeviceRegistrationFailed'),
    'device_restricted' => AppStrings.t('badgeDeviceRestricted'),
    'invalid_community_image' => AppStrings.t('badgeCommunityImageInvalid'),
    'community_image_unsupported' => AppStrings.t(
      'badgeCommunityImageUnsupported',
    ),
    'recipient_required' => AppStrings.t('badgeRecipientRequired'),
    'series_unavailable' => AppStrings.t('badgeSeriesUnavailable'),
    'grant_limit' => AppStrings.t('badgeGrantLimit'),
    'invalid_recipients' => AppStrings.t('badgeInvalidRecipients'),
    'owner_required' => AppStrings.t(
      AppStringKeys.communityPassportOwnerRequired,
    ),
    'owner_check_failed' || 'owner_verification_required' => AppStrings.t(
      AppStringKeys.communityPassportOwnerCheckFailed,
    ),
    'membership_required' => AppStrings.t(
      AppStringKeys.communityPassportMembershipRequired,
    ),
    'membership_check_failed' => AppStrings.t(
      AppStringKeys.communityPassportNetworkError,
    ),
    'sold_out' => AppStrings.t(AppStringKeys.communityPassportSoldOut),
    'expired' => AppStrings.t(AppStringKeys.communityPassportExpired),
    'not_active' => AppStrings.t(AppStringKeys.communityPassportPaused),
    'campaign_limit' => AppStrings.t(
      AppStringKeys.communityPassportCampaignLimit,
    ),
    'rate_limited' ||
    'daily_limit' ||
    'chat_daily_limit' ||
    'owner_daily_limit' ||
    'daily_budget_reached' => AppStrings.t(
      AppStringKeys.communityPassportAiLimit,
    ),
    'generation_in_progress' => AppStrings.t(
      AppStringKeys.communityPassportAiInProgress,
    ),
    'content_not_allowed' => AppStrings.t(
      AppStringKeys.communityPassportAiContentBlocked,
    ),
    'identity_required' => AppStrings.t(
      AppStringKeys.communityPassportIdentityRequired,
    ),
    'artwork_required' || 'artwork_unavailable' || 'invalid_artwork' =>
      AppStrings.t(AppStringKeys.communityBadgeArtworkRequired),
    'not_found' => AppStrings.t(AppStringKeys.communityPassportUnavailable),
    _ => AppStrings.t(AppStringKeys.communityPassportNetworkError),
  };
}
