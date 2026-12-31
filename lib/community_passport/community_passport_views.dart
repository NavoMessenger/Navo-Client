import 'dart:async';
import 'dart:math';

import 'package:Kelivo/navo/features.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart' as browser;

import '../ai/ai_assistant_view.dart';
import '../ai/telegram/settings.dart';
import '../app/navo_router.dart';
import '../auth/account_store.dart';
import '../chat/chat_picker_view.dart';
import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/viewport_visibility.dart';
import '../contacts/contact_picker_view.dart';
import '../l10n/app_localizations.dart';
import '../profile/peer_profile/profile_collectible_grid.dart';
import '../resource/owner_binding_sheet.dart';
import '../resource/owner_session_store.dart';
import '../resource/resource_controller.dart';
import '../summary/summary_share_card.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart' show ChatKind, ChatSummary, Contact, TDParse;
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/navo_motion.dart';
import 'badge_account.dart';
import 'badge_journey_painter.dart';
import 'badge_media_import.dart';
import 'badge_media_view.dart';
import 'badge_motion.dart';
import 'badge_photo.dart';
import 'badge_motion_player.dart' show badgePreviewProvider;
import 'badge_motion_export.dart';
import 'badge_market_value.dart';
import 'badge_sticker_picker.dart';
import 'badge_nft_notices.dart';
import 'badge_ton.dart';
import 'community_badge_card.dart';
import 'community_badge_catalog.dart';
import 'community_badge_claim_actions.dart';
import 'community_badge_collection_tile.dart';
import 'community_badge_distribution_sheet.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_badge_reference.dart';
import 'community_badge_studio.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';

part 'badge_center.dart';
part 'badge_market.dart';
part 'badge_earnings.dart';
part 'badge_guide.dart';
part 'badge_promotion.dart';
part 'badge_transfers.dart';
part 'badge_studio_services.dart';
part 'badge_styles.dart';
part 'badge_motion_editor.dart';
part 'badge_photo_studio.dart';
part 'badge_wallet_panel.dart';

class CommunityBadgeStudioView extends StatefulWidget {
  const CommunityBadgeStudioView({
    super.key,
    required this.account,
    this.services = const BadgeStudioServices(),
    this.nextEdition,
    this.onDraftChanged,
    this.onReloadRequired,
    this.draftId = 0,
  });

  final BadgeStudioServices services;
  final BadgeAccount account;
  final CommunityBadgeCampaign? nextEdition;
  final ValueChanged<DateTime?>? onDraftChanged;
  final VoidCallback? onReloadRequired;
  final int draftId;

  @override
  State<CommunityBadgeStudioView> createState() =>
      _CommunityBadgeStudioViewState();
}

class _CommunityBadgeStudioViewState extends State<CommunityBadgeStudioView>
    with WidgetsBindingObserver {
  late final _title = TextEditingController(
    text: AppStrings.t(AppStringKeys.communityPassportDefaultBadge),
  );
  late final _tagline = TextEditingController();
  late final _previewText = ValueNotifier((_title.text, _tagline.text));
  final _studioScroll = ScrollController();
  bool _pickingCommunityImage = false;
  CommunityBadgePurpose _purpose = CommunityBadgePurpose.custom;
  bool _isTargeted = false;
  bool _listed = true;
  CommunityBadgeCampaign? _seriesSource;
  CommunityBadgeTheme _theme = CommunityBadgeTheme.presets.first;
  bool get _ready => _selection != null || _seriesSource != null;
  bool get _busy =>
      _pricingOpen ||
      _flushing ||
      _creating ||
      _uploading ||
      _pickingCommunityImage;
  late int _draftId = widget.draftId;
  int _draftRevision = 0;
  bool _flushing = false, _saveFailed = false;
  DateTime? _fixedExpiry;
  DateTime? get _deadline =>
      _fixedExpiry ??
      (_expiresDays == 0
          ? null
          : DateTime.now().add(Duration(days: _expiresDays)));
  bool _showIssueOptions = false;
  Timer? _saveTimer;
  int _supply = 500;
  int _expiresDays = 30;
  bool _loading = true;
  bool _creating = false;
  bool _uploading = false;
  bool _savingDraft = false;
  Completer<void>? _draftIdle;
  bool _saveDraftAgain = false;
  bool _draftSaveBlocked = false;
  Object? _loadError;
  bool _needsIdentity = false;
  bool _verifyingIdentity = false;
  int _operation = 0;
  int? _ownerId;
  final _promotion = TextEditingController();
  bool _showPromotion = false;
  bool _directNft = false;
  bool _pricingOpen = false;
  List<Object> _pricingDesigns = const [];
  BadgePriceDraft? _priceDraft;
  BadgeIssuePrice? _confirmedPrice;
  // Remember the standard badge switch while comparing the two formats.
  bool _optionalUpgrade = false;
  bool get _tonTestnet => _directNft || _optionalUpgrade;
  bool get _canList => !_reviewAudience && !_isTargeted && !_tonTestnet;
  bool get _willList => _canList && _listed;

  String? _requestId, _uploadId, _uploadError;
  CommunityBadgeReference? _pendingArt;
  PhotoEdit? _pendingPhoto;
  CommunityBadgeReference? _videoSource;
  bool _showPoster = false;
  bool _reviewAudience = false;
  DateTime? _expiry;
  bool _dirty = false, _leaving = false, _pendingIssue = false;
  int _editVersion = 0;

  List<CommunityBadgeCampaign> _campaigns = const [];
  final _styles = _StyleDraft();
  final _photos = <String, PhotoEdit>{};
  final _localProducts = <String, CommunityBadgeReference>{};
  final _photoQueue = <String>{};
  bool _photoDraft = false;
  bool _appendPending = false;
  String? _progress;
  BadgeArtworkSelection? get _selection => _styles.art.firstOrNull;
  CommunityBadgeArtworkDraft? get _selectedArtwork =>
      _styles.art.elementAtOrNull(_styles.active)?.selected;
  int get _totalSupply => _styles.multiple ? _styles.total : _supply;
  void _refreshPhoto(VoidCallback change) {
    if (mounted) setState(change);
  }

  void _editStyles(VoidCallback change) {
    if (_current(_operation) && !_busy) setState(change);
  }

  Future<int> _verifyCurrentOwner([int? expectedUserId]) async {
    if (expectedUserId != null && widget.account.userId != expectedUserId) {
      throw const CommunityPassportException('account_changed');
    }
    await widget.account.verify();
    return widget.account.userId;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    for (final controller in [_title, _tagline, _promotion]) {
      listenForBadgeTextEdits(controller, () {
        _previewText.value = (_title.text, _tagline.text);
        _scheduleDraftSave();
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _operation++;
    WidgetsBinding.instance.removeObserver(this);
    _previewText.dispose();
    _title.dispose();
    _tagline.dispose();
    _promotion.dispose();
    _studioScroll.dispose();
    _saveTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _saveFailed && _dirty)
      unawaited(_saveDraft());
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_saveDraft());
    }
  }

  bool _current(int operation) =>
      mounted &&
      operation == _operation &&
      widget.account.valid &&
      !_draftSaveBlocked &&
      !_pendingIssue &&
      !_leaving;

  String _fieldLabel(BadgeStudioField field) => switch (field) {
    BadgeStudioField.title => AppStrings.t(
      AppStringKeys.communityPassportBadgeName,
    ),
    BadgeStudioField.tagline => AppStrings.t(
      AppStringKeys.communityPassportTagline,
    ),
    BadgeStudioField.supply => AppStrings.t(
      AppStringKeys.communityPassportSupply,
    ),
    BadgeStudioField.expiry => AppStrings.t(
      AppStringKeys.communityPassportExpiry,
    ),
    BadgeStudioField.distribution => AppStrings.t('badgeAudienceTitle'),
  };
  String _audienceLabel(bool targeted) => AppStrings.t(
    targeted ? 'badgeAudienceSelected' : 'privacyVisibilityEveryone',
  );

  Future<bool> _confirmPublic() => confirmDialog(
    context,
    title: AppStrings.t('badgeAudienceOpenTitle'),
    message: AppStrings.t('badgeAudienceOpenHint'),
    confirmText: AppStrings.t('badgeAudienceOpenAction'),
  );

  Future<void> _upload(
    CommunityBadgeReference image, {
    bool batch = false,
    PhotoEdit? photo,
  }) async {
    final owner = _ownerId;
    if (owner == null || (_busy && !batch) || !_current(_operation)) return;
    FocusScope.of(context).unfocus();
    final op = batch ? _operation : ++_operation;
    final slot = widget.account.slot;
    final client = widget.account.client;
    bool active() =>
        _current(op) && badgeAccountCurrent(widget.account, slot, client);
    setState(() {
      _uploading = true;
      _uploadError = null;
      if (_pendingArt?.digest != image.digest) _uploadId = _newUuid();
      _pendingArt = image;
      _pendingPhoto = photo;
    });
    try {
      final token = await OwnerSessionStore.token(owner);
      if (!mounted || !active()) return;
      if (token == null && await widget.account.bind(context) != true) return;
      if (!active()) return;
      await _verifyCurrentOwner(owner);
      if (!active()) return;
      final job = await widget.services.upload(
        0,
        owner,
        _uploadId ??= _newUuid(),
        image,
      );
      if (!mounted || !active()) return;
      final selection = BadgeArtworkSelection.fromJob(job, image.digest);
      if (selection == null) {
        if (job.status == 'failed') _uploadId = null;
        throw const CommunityPassportException('artwork_unavailable');
      }
      final previous = _selectedArtwork;
      setState(() {
        if (image.photoFit) _photoDraft = true;
        if (_appendPending || _styles.art.isEmpty) {
          _styles.add(selection, _supply);
        } else {
          _styles.art[_styles.active] = selection;
          if (photo == null || previous?.mediaUrl != null) {
            _styles.looks[_styles.active] = [
              selection.selected.mediaUrl == null ? 'glow' : 'original',
            ];
          }
        }
        _appendPending = false;
        _showPoster =
            _videoSource != null &&
            identical(image.mediaBytes, _videoSource?.mediaBytes);
        _videoSource = const ['webm', 'mp4'].contains(image.mediaKind)
            ? image
            : null;
        _pendingArt = null;
        _pendingPhoto = null;
        _uploadId = null;
        if (photo != null) _photos[selection.job.id] = photo;
      });
      _scheduleDraftSave();
      if (photo != null) {
        await rememberPhoto(owner, _draftId, selection.job.id, photo);
      }
    } catch (error) {
      if (active()) {
        if (error is CommunityPassportException &&
            error.code == 'generation_failed')
          _uploadId = null;
        setState(
          () => _uploadError = error is CommunityPassportException
              ? _friendlyError(error)
              : AppStrings.t('badgeUploadFailed'),
        );
      }
    } finally {
      if (mounted && op == _operation) setState(() => _uploading = false);
    }
  }

  Future<void> _load({bool retryIdentity = true}) async {
    final operation = ++_operation;
    final slot = widget.account.slot;
    final clientId = widget.account.client;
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
      final bound = await widget.account.authorize();
      if (!mounted ||
          operation != _operation ||
          !badgeAccountCurrent(widget.account, slot, clientId)) {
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
      final draft = await widget.services.load(_draftId, ownerId);
      final campaigns = draft?.payload['series_source_id'] == null
          ? const <CommunityBadgeCampaign>[]
          : await CommunityPassportApi.owned(chatId: 0, ownerTgUserId: ownerId);
      if (!mounted ||
          operation != _operation ||
          !badgeAccountCurrent(widget.account, slot, clientId)) {
        return;
      }
      setState(() {
        _ownerId = ownerId;
        _campaigns = campaigns;
        _draftSaveBlocked = false;
        _saveDraftAgain = false;
        _draftRevision = 0;
        if (draft != null) _restoreDraft(draft);
        _loadError = null;
        _loading = false;
      });
      if (draft != null && draft.payload['photo_version'] == 2) {
        await _restorePhotos(ownerId, draft, operation);
        if (!_current(operation)) return;
      }
      if (widget.nextEdition != null) {
        await _nextEdition(widget.nextEdition!);
      }
      if (draft?.payload['classic_artwork'] == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            showToast(
              context,
              tgText(
                '已保留发行设置，请重新上传图片。',
                'Settings restored. Upload a new image.',
              ),
            );
          }
        });
      }
    } catch (error) {
      if (error is CommunityPassportException &&
          error.code == 'identity_required' &&
          checkedOwnerId != null &&
          operation == _operation &&
          badgeAccountCurrent(widget.account, slot, clientId)) {
        await OwnerSessionStore.remove(checkedOwnerId);
        if (!mounted ||
            operation != _operation ||
            !badgeAccountCurrent(widget.account, slot, clientId)) {
          return;
        }
        if (retryIdentity) {
          await _load(retryIdentity: false);
          return;
        }
      }
      if (mounted &&
          operation == _operation &&
          badgeAccountCurrent(widget.account, slot, clientId)) {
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
    final slot = widget.account.slot;
    final clientId = widget.account.client;
    final bound = await widget.account.bind(context);
    if (!mounted ||
        bound != true ||
        !badgeAccountCurrent(widget.account, slot, clientId)) {
      return;
    }
    await _load();
  }

  void _restoreDraft(CommunityBadgeStudioDraft draft) {
    _photos.clear();
    _localProducts.clear();
    _photoQueue.clear();
    final value = draft.payload;
    _photoDraft = value['photo_version'] == 2;
    _draftRevision = draft.revision;
    _promotion.text = value['promotion_url'] as String? ?? '';
    _showPromotion =
        _promotion.text.isNotEmpty ||
        (value['tagline'] as String? ?? '').isNotEmpty;
    _requestId = null;
    _styles.clear();
    _appendPending = false;
    _videoSource = null;
    _showPoster = false;

    _uploadError = null;
    _uploadId = null;
    _pendingArt = null;
    _pendingPhoto = null;
    _reviewAudience = value['review_audience'] == true;
    _expandedSetting = null;
    _purpose = CommunityBadgePurpose.values.firstWhere(
      (v) => v.name == value['purpose'],
      orElse: () => CommunityBadgePurpose.custom,
    );
    _isTargeted = value['distribution'] == 'targeted';
    final nft = value['ton_testnet'] == true;
    _directNft = nft && value['direct_nft'] == true;
    _optionalUpgrade = nft && !_directNft;
    _listed = _canList && value['listed'] == true;
    _seriesSource = _campaigns
        .where((c) => c.id == value['series_source_id'])
        .firstOrNull;
    _title.text = '${value['badge_title'] ?? _title.text}';
    _tagline.text = '${value['tagline'] ?? _tagline.text}';
    _supply = (value['supply'] as num?)?.toInt() ?? _supply;
    _fixedExpiry = DateTime.tryParse(
      value['expires_at']?.toString() ?? '',
    )?.toLocal();
    _saveFailed = false;
    _expiresDays = (value['expires_days'] as num?)?.toInt() ?? _expiresDays;
    if (value['card_theme'] is Map) {
      _theme = CommunityBadgeTheme.fromJson(
        Map<String, dynamic>.from(value['card_theme'] as Map),
      );
    }
    if (value['series_source_id'] != null &&
        _seriesSource == null &&
        value['styles'] != null) {
      throw const CommunityPassportException('series_unavailable');
    }
    _styles.restore(value, _seriesSource);
    if (_fixedExpiry != null) _showIssueOptions = true;
    if (_styles.multiple) {
      _styles.restoreMotion(value);
      return;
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
      final job = CommunityBadgeArtworkJob(
        id: jobId,
        status: 'completed',
        drafts: drafts,
      );
      final selectedId = '${value['selected_artwork_id'] ?? ''}';
      if (value['classic_artwork'] != true && _seriesSource == null) {
        final item = BadgeArtworkSelection.fromJob(
          job,
          job.id,
          selectedId: selectedId,
        );
        if (item != null) _styles.add(item, _supply);
      }
    }
    _styles.restoreMotion(value);
  }

  Map<String, dynamic> _draftPayload() => {
    if (_photoDraft) 'photo_version': 2,
    'local_photos': [
      for (final item in _styles.art.indexed)
        if (_photoQueue.contains(item.$2.job.id)) item.$1,
    ],
    if (_styles.motion != null) 'motion': _styles.motion,
    'promotion_url': _promotion.text.trim(),
    if (_reviewAudience) 'review_audience': true,
    if (_tonTestnet) 'ton_testnet': true,
    if (_tonTestnet && _directNft) 'direct_nft': true,
    'purpose': _purpose.name,
    'listed': _willList,
    'distribution': _isTargeted ? 'targeted' : 'public',
    'series_source_id': _seriesSource?.id,
    'badge_title': _title.text,
    'tagline': _tagline.text,
    'supply': _totalSupply,
    if (_styles.multiple) ...{
      'styles': _styles.specs,
      'style_mode': _styles.choice ? 'choice' : 'random',
    },
    'expires_days': _fixedExpiry == null ? _expiresDays : 0,
    if (_fixedExpiry != null)
      'expires_at': _fixedExpiry!.toUtc().toIso8601String(),
    'card_theme': _theme.toJson(),
    'artwork_job_id': _selection?.job.id,
    'selected_artwork_id': _selectedArtwork?.id,
  };

  void _scheduleDraftSave() {
    if (_loading ||
        _creating ||
        _pendingIssue ||
        _ownerId == null ||
        _draftSaveBlocked) {
      return;
    }
    if (!_dirty || _saveFailed)
      setState(() {
        _dirty = true;
        _saveFailed = false;
      });
    _editVersion++;
    _requestId = null;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(seconds: 1),
      () => unawaited(_saveDraft()),
    );
  }

  Future<void> _saveDraft() async {
    final ownerId = _ownerId;
    if (ownerId == null || _draftSaveBlocked) return;
    if (_creating || _pendingIssue || !_dirty || !widget.account.valid) return;
    if (_savingDraft) {
      _saveDraftAgain = true;
      return;
    }
    final version = _editVersion;
    setState(() {
      _savingDraft = true;
      _saveFailed = false;
    });
    _draftIdle = Completer<void>();
    try {
      final saved = await widget.services.save(
        _draftId,
        ownerId,
        _draftRevision,
        _ready ? 1 : 0,
        _draftPayload(),
      );
      if (mounted && widget.account.valid && ownerId == widget.account.userId) {
        widget.onDraftChanged?.call(saved.updatedAt.toLocal());
        _draftRevision = saved.revision;
        if (version == _editVersion) _dirty = false;
      }
    } on CommunityPassportException catch (error) {
      if (error.code == 'draft_conflict' && mounted) {
        widget.onReloadRequired?.call();
        if (_draftSaveBlocked) return;
        setState(() {
          _draftSaveBlocked = true;
        });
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
      if (mounted)
        setState(() {
          _saveFailed = _dirty && !_draftSaveBlocked && version == _editVersion;
        });
      _draftIdle?.complete();
      if (_saveDraftAgain && mounted && !_draftSaveBlocked) {
        _saveDraftAgain = false;
        unawaited(_saveDraft());
      }
    }
  }

  Future<void> _leave() async {
    if (_busy || _leaving) return;
    if (_pendingArt != null &&
        !await confirmDialog(
          context,
          title: AppStrings.t('badgeUnsaved'),
          message: tgText(
            '图片尚未上传，离开后需要重新选择。',
            'The image is not uploaded. Leaving discards this image.',
          ),
        )) {
      return;
    }
    if (!mounted) return;
    if (!widget.account.valid) {
      if (!_dirty ||
          await confirmDialog(
            context,
            title: AppStrings.t(AppStringKeys.communityPassportAccountChanged),
            message: AppStrings.t('badgeLeave'),
          )) {
        if (mounted) Navigator.pop(context);
      }
      return;
    }
    setState(() => _leaving = true);
    try {
      if (_pendingIssue) {
        final committed = await _resolveIssue(abandon: true);
        if (!mounted) return;
        if (committed != null) {
          await _published(committed);
          return;
        }
      }
      _saveTimer?.cancel();
      await _draftIdle?.future;
      if (!mounted) return;
      await _saveDraft();
      await _draftIdle?.future;
      if (!mounted) return;
      if (_dirty) {
        final discard = await confirmDialog(
          context,
          title: AppStrings.t('badgeUnsaved'),
          message: AppStrings.t('badgeLeave'),
        );
        if (discard != true || !mounted) {
          if (mounted) unawaited(_saveDraft());
          return;
        }
      }
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _saveCopy() async {
    if (_busy || _savingDraft || _pendingIssue || !widget.account.valid) return;
    setState(() {
      _draftId = _newBadgeDraftId();
      _draftRevision = 0;
      _draftSaveBlocked = false;
      _dirty = true;
      _requestId = null;
    });
    final target = _draftId;
    for (final item in _styles.art) {
      final id = item.job.id;
      final photo = _photos[id];
      if (photo != null)
        await rememberPhoto(widget.account.userId, target, id, photo);
      if (!mounted || !widget.account.valid || _draftId != target) return;
    }
    widget.onReloadRequired?.call();
    await _saveDraft();
    if (mounted && !_dirty)
      showToast(context, tgText('已保存为独立草稿', 'Saved as a separate draft'));
  }

  Future<void> _reloadConflict() async {
    if (_busy || _pendingIssue) return;
    try {
      final remote = await widget.services.load(
        _draftId,
        widget.account.userId,
      );
      if (!mounted || !widget.account.valid) return;
      if (remote == null) {
        showToast(context, tgText('远端草稿已删除', 'Remote draft removed'));
        return;
      }
      if (!await confirmDialog(
        context,
        title: tgText('载入远端草稿？', 'Load remote draft?'),
        message:
            "${remote.payload['badge_title']} · ${remote.payload['supply']}\n${remote.payload['tagline']}\n${tgText('未保存的本地编辑将被替换。', 'Unsaved local edits will be replaced.')}",
        confirmText: tgText('载入', 'Load'),
      )) {
        return;
      }
      if (!mounted) return;
      final campaigns = remote.payload['series_source_id'] == null
          ? const <CommunityBadgeCampaign>[]
          : await CommunityPassportApi.owned(
              chatId: 0,
              ownerTgUserId: widget.account.userId,
            );
      if (!mounted || !widget.account.valid) return;
      setState(() {
        _loading = true;
        _campaigns = campaigns;
        _dirty = false;
        _pendingArt = null;
        _restoreDraft(remote);
        _draftSaveBlocked = false;
        _loading = false;
      });
      if (_photoDraft)
        await _restorePhotos(widget.account.userId, remote, _operation);
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    }
  }

  Future<void> _discardDraft() async {
    final ownerId = _ownerId;
    if (ownerId == null) return;
    final confirmed = await showGlassDialog<bool>(
      context: context,
      title: AppStrings.t(AppStringKeys.communityPassportDiscardDraft),
      message: tgText(
        '将删除未发行的徽章草稿和图片。',
        'Delete this unpublished badge draft and its image?',
      ),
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
    if (confirmed != true || !mounted || _busy) return;
    setState(() => _creating = true);
    try {
      _saveTimer?.cancel();
      _saveDraftAgain = false;
      await _draftIdle?.future;
      if (!mounted || _draftSaveBlocked) return;
      widget.account.check();
      await CommunityPassportApi.discardStudioDraft(
        expectedRevision: _draftRevision,
        chatId: _draftId,
        ownerTgUserId: ownerId,
      );
      _dropLocalPhotos();
      widget.onDraftChanged?.call(null);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<BadgeIssuePrice?> _reviewPricing() async {
    final source = _seriesSource;
    // Prices follow the reviewed order. A replacement, split, or reorder must
    // never silently assign a price to a different collectible.
    final designs = <Object>[
      _directNft,
      if (source != null) source else ..._styles.art,
      if (_styles.multiple) ..._styles.looks,
    ];
    if (!listEquals(designs, _pricingDesigns)) {
      _pricingDesigns = designs;
      _priceDraft = BadgePriceDraft();
    }
    setState(() => _pricingOpen = true);
    try {
      return await reviewBadgeIssuePrice(
        context,
        title: _title.text.trim(),
        direct: _directNft,
        styleUrls: !_styles.multiple
            ? const []
            : source != null
            ? source.styles.map((s) => s.url).toList()
            : _styles.art.map((s) => s.selected.url).toList(),
        draft: _priceDraft!,
      );
    } finally {
      // A background draft save may have rebuilt the editor while the sheet
      // was visible. Re-enable the fields even if the user just dismissed it.
      if (mounted) setState(() => _pricingOpen = false);
    }
  }

  Future<void> _create() async {
    final ownerId = _ownerId;
    if (_busy ||
        (_tonTestnet && badgeTestnetOrigin == null) ||
        _reviewAudience ||
        _pendingArt != null ||
        _leaving ||
        ownerId == null ||
        _title.text.trim().isEmpty ||
        _styles.missing ||
        _totalSupply > 100000 ||
        !_ready) {
      if (mounted && _selectedArtwork == null && _seriesSource == null) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityBadgeArtworkRequired),
        );
      }
      return;
    }
    final url = normalizeBadgePromotion(_promotion.text);
    if (url == null) {
      setState(() => _showPromotion = true);
      showToast(context, 'badgeBadLink');
      return;
    }
    // Drain an earlier draft write before the server deletes it.
    FocusScope.of(context).unfocus();
    if (_draftSaveBlocked) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.communityPassportDraftConflict),
      );
      return;
    }
    // The issue endpoint consumes the draft. Until the issuer confirms the
    // price, back, swipe and dismiss must all return to this same editor.
    if (_tonTestnet && !_pendingIssue) {
      final version = _editVersion;
      final op = _operation;
      final reviewed = await _reviewPricing();
      if (reviewed == null || !_current(op) || version != _editVersion) return;
      _confirmedPrice = reviewed;
    }
    if (_fixedExpiry != null &&
        !_fixedExpiry!.isAfter(DateTime.now()) &&
        !_pendingIssue) {
      setState(() {
        _showIssueOptions = true;
        _expandedSetting = BadgeStudioField.expiry;
      });
      showToast(context, tgText('请重新选择领取截止时间', 'Choose a future deadline'));
      return;
    }
    if (!_pendingIssue && !await _publishPhotos(ownerId)) return;
    // A publish must target the exact revision that the user reviewed.
    if (_draftId > 0 && !_pendingIssue) {
      final version = _editVersion;
      _saveTimer?.cancel();
      _saveDraftAgain = false;
      setState(() => _flushing = true);
      try {
        await _draftIdle?.future;
        if (!mounted || !widget.account.valid) return;
        await _saveDraft();
        if (!mounted ||
            !widget.account.valid ||
            _leaving ||
            version != _editVersion ||
            _draftSaveBlocked)
          return;
        if (_dirty || _draftRevision == 0) {
          showToast(
            context,
            tgText('请先重试同步草稿', 'Retry syncing this draft first'),
          );
          return;
        }
      } finally {
        if (mounted) setState(() => _flushing = false);
      }
    }
    if (_requestId == null) {
      _requestId = _newUuid();
      _expiry = _deadline;
    }
    final issue = (
      title: _title.text.trim(),
      tagline: _tagline.text.trim(),
      theme: _theme,
      supply: _totalSupply,
      styles: _styles.specs,
      chooseStyle: _styles.choice,
      purpose: _purpose,
      targeted: _isTargeted,
      listed: _willList,
      tonTestnet: _tonTestnet,
      directNft: _tonTestnet && _directNft,
      source: _seriesSource?.id,
      job: _selection?.job.id,
      asset: _selectedArtwork?.id,
      expires: _expiry,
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
        final bound = await widget.account.bind(context);
        if (!mounted || operation != _operation || bound != true) return;
      }
      await _verifyCurrentOwner(ownerId);
      if (operation != _operation) return;
      if (_draftSaveBlocked) {
        throw const CommunityPassportException('draft_conflict');
      }
      if (!mounted || operation != _operation) return;
      _pendingIssue = true;
      final campaign = await CommunityPassportApi.issueStudioDraft(
        requestId: _requestId!,
        promotionUrl: url,
        draftId: _draftId,
        tonTestnet: issue.tonTestnet,
        directNft: issue.directNft,
        draftRevision: _draftRevision,
        ownerTgUserId: ownerId,
        badgeTitle: issue.title,
        tagline: issue.tagline,
        theme: issue.theme,
        supply: issue.supply,
        motion: _styles.motion,
        styles: issue.styles,
        chooseStyle: issue.chooseStyle,
        artworkJobId: issue.job,
        artworkAssetId: issue.asset,
        purpose: issue.purpose,
        isTargeted: issue.targeted,
        listed: issue.listed,
        seriesSourceId: issue.source,
        expiresAt: issue.expires,
      );
      if (!mounted || operation != _operation) return;
      await _published(campaign);
    } catch (error) {
      if (_pendingIssue && mounted && widget.account.valid) {
        final rejected =
            error is CommunityPassportException &&
            const {
              'invalid_input',
              'campaign_limit',
              'invalid_artwork',
              'invalid_styles',
              'artwork_unavailable',
              'artwork_required',
              'series_unavailable',
              'issue_conflict',
              'issue_abandoned',
              'draft_conflict',
              'invalid_promotion',
            }.contains(error.code);
        try {
          final committed = await _resolveIssue(abandon: rejected);
          if (committed != null && mounted) {
            await _published(committed);
            return;
          }
        } catch (_) {
          // Keep the request ID for a safe retry.
        }
      }
      if (error is CommunityPassportException &&
          error.code == 'draft_conflict' &&
          mounted &&
          !_pendingIssue) {
        widget.onReloadRequired?.call();
        setState(() => _draftSaveBlocked = true);
      }
      if (error is CommunityPassportException &&
          error.code == 'identity_required' &&
          mounted &&
          widget.account.valid) {
        await widget.account.bind(context);
      } else if (mounted) {
        showToast(context, _friendlyError(error));
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<CommunityBadgeCampaign?> _resolveIssue({required bool abandon}) async {
    final account = widget.account;
    account.check();
    final campaign = await CommunityPassportApi.resolveIssue(
      chatId: 0,
      owner: account.userId,
      requestId: _requestId!,
      abandon: abandon,
    );
    if (campaign == null && abandon) {
      _pendingIssue = false;
      _requestId = null;
    }
    return campaign;
  }

  Future<void> _published(CommunityBadgeCampaign campaign) async {
    widget.account.check();
    _dropLocalPhotos();
    _photoDraft = false;
    final confirmedPrice = _confirmedPrice;
    _confirmedPrice = null;
    _priceDraft = null;
    _pricingDesigns = const [];
    _dirty = false;
    _pendingIssue = false;
    _requestId = null;

    _optionalUpgrade = false;
    _directNft = false;
    widget.onReloadRequired?.call();
    CommunityBadgeCatalog.changed(campaign.chatId);
    _draftRevision = 0;
    setState(() {
      _creating = false;
      _styles.clear();
      _videoSource = null;
      _showPoster = false;
      _seriesSource = null;
      _reviewAudience = false;
      _showIssueOptions = false;
    });
    if (campaign.awaitingTestnetIssue) {
      CommunityBadgeCampaign? active;
      try {
        active = await completeTestnetIssue(
          context,
          widget.account,
          campaign,
          confirmedPrice: confirmedPrice,
        );
      } catch (error) {
        if (mounted) showToast(context, _friendlyError(error));
      }
      if (!mounted) return;
      if (active == null) {
        Navigator.of(context).pop();
        return;
      }
      campaign = active;
      CommunityBadgeCatalog.changed(campaign.chatId);
    }
    await _distribute(campaign, justPublished: true);
  }

  Future<void> _nextEdition(CommunityBadgeCampaign source) async {
    final yes = await confirmDialog(
      context,
      title: AppStrings.t('badgeSeriesNext'),
      message: tgText(
        '沿用上期图案，替换当前草稿。名称、数量和期限可修改。',
        'Reuse the previous artwork and replace this draft? You can edit the name, supply and expiry.',
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await _verifyCurrentOwner(_ownerId);
      if (!mounted) return;
      setState(() {
        _reviewAudience = false;
        _seriesSource = source;
        _purpose = source.purpose;
        _isTargeted = source.isTargeted;
        _listed = false;
        _theme = source.theme;
        _supply = source.supply;
        _title.text = source.badgeTitle;
        _tagline.text = source.tagline;
        _promotion.text = source.promotionUrl;
        _showPromotion = _tagline.text.isNotEmpty || _promotion.text.isNotEmpty;
        _styles.reuse(source);
        _videoSource = null;
        _showPoster = false;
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
      var next = false;
      await showCommunityBadgeDistribution(
        context,
        campaign: campaign,
        account: widget.account,
        ownerId: owner,
        justPublished: justPublished,
        onNextEdition: () => next = true,
        onMetrics: () =>
            unawaited(_showMetrics(context, widget.account, campaign)),
      );
      if (!mounted) return;
      if (next) {
        await _nextEdition(campaign);
      } else if (justPublished) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    }
  }

  Future<void> _pickImage({bool append = false}) async {
    if (_busy || !_current(_operation)) return;
    final op = _operation;
    final slot = widget.account.slot;
    final client = widget.account.client;
    bool current() =>
        _current(op) && badgeAccountCurrent(widget.account, slot, client);
    setState(() => _pickingCommunityImage = true);
    final adding = append || !_ready;
    try {
      final platform = Theme.of(context).platform;
      final source = await showNavoGlassActionSheet<BadgeImageSource>(
        context: context,
        title: AppStrings.t('badgeCommunityImageUpload'),
        actions: [
          if (platform == TargetPlatform.iOS ||
              platform == TargetPlatform.android)
            NavoGlassAction(
              label: AppStrings.t('badgeFromPhotos'),
              value: BadgeImageSource.gallery,
            ),
          NavoGlassAction(
            label: AppStrings.t('badgeFromStickers'),
            value: BadgeImageSource.sticker,
          ),
          NavoGlassAction(
            label: AppStrings.t('badgeFromFiles'),
            value: BadgeImageSource.file,
          ),
          if (_ready && ClientFeatures.enabled)
            NavoGlassAction(
              label: AppStrings.t('badgeOpenAssistant'),
              value: BadgeImageSource.assistant,
            ),
        ],
      );
      if (source == null || !mounted || !current()) return;
      if (source == BadgeImageSource.assistant) {
        setState(() => _pickingCommunityImage = false);
        await _openAssistant();
        return;
      }
      final limit = adding ? 100 - _styles.count : 1;
      final List<Future<CommunityBadgeReference> Function()> files;
      if (source == BadgeImageSource.sticker) {
        final sticker = await pickBadgeSticker(
          context,
          widget.account,
          current,
        );
        if (sticker == null) return;
        files = [() async => sticker];
      } else {
        files = await widget.services.choose(context, source, current, limit);
      }
      if (files.length > limit) throw const FormatException('style_limit');
      for (int i = 0; i < files.length; i++) {
        if (!current()) return;
        if (files.length > 1) {
          setState(() => _progress = '${i + 1} / ${files.length}');
        }
        final image = await files[i]();
        if (!mounted || !current()) return;
        if (_styles.art.indexed.any(
          (item) =>
              (adding || item.$1 != _styles.active) &&
              item.$2.signature == image.digest,
        )) {
          showToast(context, tgText('已跳过重复素材', 'Duplicate design skipped'));
          continue;
        }
        if ((image.mediaKind == null || image.mediaKind == 'hd') &&
            source != BadgeImageSource.sticker &&
            !image.isSwatch) {
          final photo = await identifyPhoto(
            image.mediaBytes ?? image.bytes,
            deferSubject: files.length == 1,
          );
          if (!current()) return;
          if (!photo.transparent) {
            final choice = files.length > 1
                ? photo
                : await editBadgePhoto(context, photo);
            if (!current() || choice == null) return;
            await _applyPhoto(
              choice,
              adding,
              localOnly: files.length > 1 || choice.keep,
            );
            if (!current() || _pendingArt != null) break;
            continue;
          }
        }
        _appendPending = adding;
        await _upload(image, batch: true);
        if (!mounted || !current() || _pendingArt != null) break;
      }
    } catch (e) {
      if (mounted && current()) {
        if (e is FormatException && e.message == 'style_limit') {
          showToast(
            context,
            tgText('每次发行最多 100 款', 'Up to 100 designs per release'),
          );
          return;
        }
        showToast(
          context,
          AppStrings.t(switch (e is FormatException ? e.message : '') {
            'size' || 'duration' => 'badgeMediaLimit',
            'download' => 'badgeMediaDownload',
            _ => 'badgeMediaInvalid',
          }),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _pickingCommunityImage = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _changeCover() async {
    final source = _videoSource;
    if (source == null || _busy || !_current(_operation)) return;
    final op = _operation;
    setState(() => _pickingCommunityImage = true);
    CommunityBadgeReference? cover;
    try {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'png',
          'jpg',
          'jpeg',
          'webp',
          'heic',
          'heif',
          'svg',
        ],
      );
      final path = file?.files.single.path;
      if (path == null || !_current(op)) return;
      cover = await BadgeMediaImport.read(XFile(path));
    } catch (_) {
      if (mounted && _current(op))
        showToast(context, AppStrings.t('badgeCommunityImageInvalid'));
    } finally {
      if (mounted) setState(() => _pickingCommunityImage = false);
    }
    if (cover != null && _current(op) && identical(source, _videoSource)) {
      _appendPending = false;
      await _upload(cover.withMedia(source.mediaKind!, source.mediaBytes!));
    }
  }

  Future<void> _openAssistant() async {
    if (_busy || !_current(_operation)) return;
    FocusScope.of(context).unfocus();
    unawaited(_saveDraft());
    await NavoRouter.pushPage<void>(context, const AiAssistantView());
  }

  Future<void> _changeAudience(bool targeted) async {
    final operation = _operation;
    if (!_current(operation) || _busy) return;
    if (!_reviewAudience && _isTargeted == targeted) {
      setState(() => _expandedSetting = null);
      return;
    }
    if (!targeted && !await _confirmPublic()) return;
    if (!_current(operation) || _busy) return;
    setState(() {
      _expandedSetting = null;
      _reviewAudience = false;
      _isTargeted = targeted;
      // Widening eligibility never opts a previously restricted badge into Discover.
      _listed = false;
    });
    _scheduleDraftSave();
  }

  Widget _distributionControls() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final targeted in [false, true])
        ChoiceChip(
          label: Text(_audienceLabel(targeted)),
          selected: !_reviewAudience && _isTargeted == targeted,
          onSelected: _busy || !_current(_operation)
              ? null
              : (_) => _changeAudience(targeted),
        ),
    ],
  );

  CommunityBadgeCampaign get _previewCampaign => CommunityBadgeCampaign(
    id: 'preview',
    publicToken: 'preview',
    chatId: 0,
    chatTitle: AppStrings.t('badgePersonal'),
    chatUsername: '',
    isChannel: false,
    badgeTitle: _title.text.trim().isEmpty
        ? AppStrings.t(AppStringKeys.communityPassportDefaultBadge)
        : _title.text.trim(),
    tagline: _tagline.text.trim(),
    style: CommunityBadgeStyle.aurora,
    theme: _theme,
    artworkUrl: badgeLook(
      _selectedArtwork?.url ??
          _seriesSource?.styles.elementAtOrNull(_styles.active)?.url ??
          _seriesSource?.artworkUrl ??
          '',
      _showPoster ? 'original' : _styles.activeLooks.first,
    ),
    purpose: _purpose,
    isTargeted: _isTargeted,
    supply: _totalSupply,
    claimedCount: 0,
    status: 'active',
    createdAt: DateTime.now(),
    expiresAt: _deadline,
  );

  Widget _nameField() {
    final empty = _title.text.trim().isEmpty;
    return TextField(
      controller: _title,
      onChanged: (value) {
        if (empty != value.trim().isEmpty) setState(() {});
      },
      maxLength: 32,
      decoration: _inputDecoration(context).copyWith(
        labelText: _fieldLabel(BadgeStudioField.title),
        errorText: empty ? AppStrings.t('badgeNameRequired') : null,
      ),
    );
  }

  Future<void> _number(BadgeStudioField field, {int? styleIndex}) async {
    final supply = field == BadgeStudioField.supply;
    final cap = styleIndex != null
        ? 100000 - _styles.total + _styles.amount(styleIndex)
        : supply
        ? 100000
        : 36500;
    final bound = '1 – $cap';
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          styleIndex == null
              ? _fieldLabel(field)
              : tgText(
                  '第 ${styleIndex + 1} 款发行量',
                  'Copies of design ${styleIndex + 1}',
                ),
        ),
        scrollable: true,
        content: Form(
          child: Builder(
            builder: (inner) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: _inputDecoration(context).copyWith(
                    hintText: bound,
                    suffixText: supply
                        ? tgText('枚', 'badges')
                        : tgText('天', 'days'),
                  ),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n != null && n > 0 && n <= cap ? null : bound;
                  },
                  onSaved: (v) => Navigator.pop(ctx, int.parse(v!)),
                  onFieldSubmitted: (_) {
                    if (Form.of(inner).validate()) Form.of(inner).save();
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(
                        MaterialLocalizations.of(ctx).cancelButtonLabel,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        if (Form.of(inner).validate()) Form.of(inner).save();
                      },
                      child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null && !_pendingIssue && !_creating) {
      if (styleIndex != null) {
        _editStyles(() {
          _styles.custom = true;
          _styles.quantities[styleIndex] = result;
          _scheduleDraftSave();
        });
      } else {
        _chooseNumber(field, result);
      }
    }
  }

  void _chooseNumber(BadgeStudioField field, int value) {
    setState(() {
      _expandedSetting = null;
      if (field == BadgeStudioField.supply) {
        _supply = value;
      } else {
        _fixedExpiry = null;
        _expiresDays = value;
      }
      _scheduleDraftSave();
    });
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final last = now.add(const Duration(days: 3650));
    final initial = _deadline ?? now.add(const Duration(days: 7));
    final day = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: last,
      initialDate: initial.isBefore(now) || initial.isAfter(last)
          ? now
          : initial,
    );
    if (!mounted || day == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted ||
        time == null ||
        _busy ||
        _pendingIssue ||
        !widget.account.valid)
      return;
    final value = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    if (!value.isAfter(DateTime.now())) {
      showToast(context, tgText('请选择未来的时间', 'Choose a future deadline'));
      return;
    }
    setState(() {
      _fixedExpiry = value;
      _expandedSetting = null;
      _scheduleDraftSave();
    });
  }

  BadgeStudioField? _expandedSetting;

  Widget _settingRow(BadgeStudioField field) {
    final supply = field == BadgeStudioField.supply;
    final audience = field == BadgeStudioField.distribution;
    final current = supply ? _supply : _expiresDays;
    final presets = supply ? const [1, 100, 500, 1000, 5000] : const [7, 30, 0];
    String label(int n) => supply
        ? '$n'
        : n == 0
        ? AppStrings.t(AppStringKeys.communityPassportNever)
        : AppStrings.t(AppStringKeys.communityPassportDays, {'value1': n});
    final value = audience
        ? _reviewAudience
              ? tgText('请选择', 'Choose')
              : _audienceLabel(_isTargeted)
        : supply
        ? tgText('$current 枚', '$current badges')
        : _fixedExpiry == null
        ? label(current)
        : '${MaterialLocalizations.of(context).formatShortDate(_fixedExpiry!)} ${TimeOfDay.fromDateTime(_fixedExpiry!).format(context)}';
    final open = _expandedSetting == field || audience && _reviewAudience;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: ValueKey('badge-setting-${field.name}'),
          onTap: () => setState(() => _expandedSetting = open ? null : field),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(child: _label(_fieldLabel(field))),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    value,
                    style: AppTextStyle.body(context.colors.action),
                    textAlign: TextAlign.end,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  open ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
                  size: 16,
                  color: context.colors.textSecondary,
                ),
              ],
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: audience
                ? _distributionControls()
                : Wrap(
                    spacing: 7,
                    runSpacing: 4,
                    children: [
                      for (final n in presets)
                        ChoiceChip(
                          label: Text(label(n)),
                          selected:
                              (supply || _fixedExpiry == null) && current == n,
                          onSelected: (_) => _chooseNumber(field, n),
                        ),
                      ChoiceChip(
                        avatar: const Icon(Icons.edit_outlined, size: 15),
                        label: Text(tgText('自定义', 'Custom')),
                        selected:
                            (supply || _fixedExpiry == null) &&
                            !presets.contains(current),
                        onSelected: (_) => _number(field),
                      ),
                      if (!supply)
                        ActionChip(
                          avatar: const Icon(Icons.event_outlined, size: 16),
                          label: Text(tgText('指定时间', 'Set deadline')),
                          onPressed: _pickDeadline,
                        ),
                    ],
                  ),
          ),
        Divider(height: 1, color: context.colors.divider),
      ],
    );
  }

  void _changeFormat({required bool direct, required bool upgrade}) {
    if (_busy || _pendingIssue || _draftSaveBlocked) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _directNft = direct;
      _optionalUpgrade = upgrade;
    });
    _scheduleDraftSave();
  }

  Widget _issueFormat(BuildContext context) {
    final colors = context.colors;
    final disabled = _busy || _pendingIssue || _draftSaveBlocked;
    final note = AppTextStyle.footnote(colors.textSecondary);
    const t = badgeTonText;
    final standard = t('普通徽章', 'Standard badge');
    final collectible = t('NFT 收藏品', 'NFT collectible');
    if (badgeTestnetOrigin == null) {
      // A draft from another device must not silently lose its wallet mode.
      return NavigationRow(
        padding: EdgeInsets.zero,
        title: _label(
          _directNft
              ? collectible
              : t('普通徽章 · 可升级 NFT', 'Standard badge · NFT upgrade'),
        ),
        subtitle: Text(
          t(
            '此版本未启用测试网。可在支持的设备继续，或点此改为普通徽章并关闭 NFT 升级。',
            'Testnet unavailable. Continue on a supported device or tap to use a standard badge without NFT upgrades.',
          ),
          style: note,
        ),
        onTap: disabled
            ? null
            : () => _changeFormat(direct: false, upgrade: false),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label(t('发行方式', 'Format')),
          const SizedBox(height: 8),
          CupertinoSlidingSegmentedControl<bool>(
            key: const ValueKey('badge-nft-mode'),
            groupValue: _directNft,
            disabledChildren: disabled ? const {false, true} : const {},
            children: {
              for (final direct in [false, true])
                direct: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    direct ? collectible : standard,
                    textAlign: TextAlign.center,
                  ),
                ),
            },
            onValueChanged: (value) {
              if (value == null || value == _directNft) return;
              _changeFormat(direct: value, upgrade: _optionalUpgrade);
            },
          ),
          if (!_directNft)
            SwitchListTile.adaptive(
              key: const ValueKey('badge-nft-at-issue'),
              contentPadding: EdgeInsets.zero,
              title: Text(t('允许持有人升级为 NFT', 'Allow NFT upgrades')),
              subtitle: Text(
                _optionalUpgrade
                    ? t(
                        '免费领取，升级时才需钱包。',
                        'Claim for free. Holders choose whether to mint at the upgrade price.',
                      )
                    : t(
                        '免费领取，发行后也可开启。',
                        'Free to issue and claim. No wallet needed. You can enable upgrades later.',
                      ),
                style: note,
              ),
              value: _optionalUpgrade,
              onChanged: disabled
                  ? null
                  : (v) => _changeFormat(direct: false, upgrade: v),
            )
          else ...[
            const SizedBox(height: 10),
            Text(
              t(
                '用钱包直接领取 NFT。可设为免费，仍需支付链上费用。',
                'Collectors mint with a wallet. You can set the price to zero. Network costs still apply.',
              ),
              style: note,
            ),
          ],
          if (_tonTestnet) ...[
            const SizedBox(height: 6),
            Text(
              t(
                '预付 0.15 测试 TON，另付网络费。作品公开上链，不上广场。测试币无实际价值。',
                'Creating a collection requires 0.15 test TON plus network fees. Artwork is public on-chain. Testnet badges stay off Explore. Test coins have no cash value.',
              ),
              style: note,
            ),
          ],
          const SizedBox(height: 8),
          Divider(height: 1, color: colors.divider),
        ],
      ),
    );
  }

  Widget _issueControls(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NavigationRow(
          key: const ValueKey('badge-promotion'),
          showChevron: false,
          padding: EdgeInsets.zero,
          leading: const Icon(Icons.link_rounded),
          title: Text(AppStrings.t('badgePromoAdd')),
          subtitle:
              !_showPromotion &&
                  (_tagline.text.trim().isNotEmpty ||
                      _promotion.text.trim().isNotEmpty)
              ? Text(
                  [
                    _tagline.text.trim(),
                    _promotion.text.trim(),
                  ].where((v) => v.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : null,
          trailing: Icon(
            _showPromotion ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
          ),
          onTap: () {
            FocusScope.of(context).unfocus();
            setState(() => _showPromotion = !_showPromotion);
          },
        ),
        if (_showPromotion)
          _PromotionFields(tagline: _tagline, link: _promotion),
        if (_reviewAudience || _isTargeted && !_showIssueOptions)
          _settingRow(BadgeStudioField.distribution),
        if (badgeTestnetOrigin != null || _tonTestnet) _issueFormat(context),
        if (_canList)
          SwitchListTile.adaptive(
            key: const ValueKey('badge-list-on-plaza'),
            contentPadding: EdgeInsets.zero,
            title: _label(badgeTonText('展示在徽章广场', 'Show in Discover')),
            subtitle: Text(
              AppStrings.t(
                _willList ? 'badgeDiscoverOnHint' : 'badgeDiscoverOffHint',
              ),
              style: AppTextStyle.footnote(context.colors.textSecondary),
            ),
            value: _willList,
            onChanged: _busy || !_current(_operation)
                ? null
                : (v) {
                    setState(() => _listed = v);
                    _scheduleDraftSave();
                  },
          ),
        NavigationRow(
          showChevron: false,
          padding: EdgeInsets.zero,
          leading: const Icon(NavoGlyph.sliders),
          title: Text(AppStrings.t('badgeMoreSettings')),
          trailing: Icon(
            _showIssueOptions ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
          ),
          onTap: () => setState(() => _showIssueOptions = !_showIssueOptions),
        ),
        if (_showIssueOptions) ...[
          if (!_styles.multiple) _settingRow(BadgeStudioField.supply),
          _settingRow(BadgeStudioField.expiry),
          if (!_reviewAudience) _settingRow(BadgeStudioField.distribution),
        ],
      ],
    );
  }

  Widget _artworkTools() {
    final c = context.colors;
    final selected = _selectedArtwork;
    final local = _photoQueue.contains(
      _styles.art.elementAtOrNull(_styles.active)?.job.id,
    );
    final missing = selected == null || selected.url.isEmpty;
    Widget action(String id, IconData icon, String label, VoidCallback onTap) =>
        Expanded(
          child: Semantics(
            button: true,
            child: InkWell(
              key: ValueKey(id),
              borderRadius: BorderRadius.circular(12),
              onTap: _busy || _draftSaveBlocked ? null : onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 3,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 22, color: c.action),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: AppTextStyle.footnote(c.textPrimary),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return Column(
      children: [
        if (local)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              missing
                  ? tgText(
                      '照片仅在制作设备上，请回原设备继续或重新选图。',
                      'Photo on another device. Continue there or replace it.',
                    )
                  : tgText(
                      '仅在本机，确认发行后上传成品',
                      'Local only until you confirm issuance',
                    ),
              style: AppTextStyle.footnote(c.textSecondary),
              textAlign: TextAlign.center,
            ),
          ),
        const SizedBox(height: 14),
        Material(
          color: c.searchFill,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                if (!missing && selected.mediaUrl == null)
                  action(
                    'badge-photo-adjust',
                    Icons.tune_rounded,
                    tgText('调整照片', 'Adjust photo'),
                    _adjustPhoto,
                  ),
                action(
                  'badge-art-replace',
                  Icons.photo_library_outlined,
                  AppStrings.t('badgeCommunityImageReplace'),
                  _pickImage,
                ),
                if (!_styles.missing && _styles.count < 100)
                  action(
                    'badge-style-add',
                    Icons.add_rounded,
                    tgText('添加款式', 'Add design'),
                    () => _pickImage(append: true),
                  ),
              ],
            ),
          ),
        ),
        if (_videoSource != null)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              TextButton.icon(
                onPressed: _changeCover,
                icon: const Icon(Icons.image_outlined),
                label: Text(AppStrings.t('badgeChangeCover')),
              ),
              IconButton(
                tooltip: AppStrings.t(
                  _showPoster ? 'badgePlayVideo' : 'badgeViewCover',
                ),
                onPressed: () => setState(() => _showPoster = !_showPoster),
                icon: Icon(
                  _showPoster
                      ? Icons.play_circle_outline
                      : Icons.pause_circle_outline,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _uploadForm(BuildContext context) {
    final c = context.colors;
    final pending = _pendingArt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pending != null)
          Center(
            child: Image.memory(
              pending.bytes,
              height: 112,
              fit: BoxFit.contain,
            ),
          )
        else if (_ready)
          Center(
            child: SizedBox(
              width: 158,
              child: FittedBox(
                child: ListenableBuilder(
                  listenable: _previewText,
                  builder: (_, _) => CommunityBadgeCard(
                    campaign: _previewCampaign,
                    draftMedia: _showPoster ? null : _selectedArtwork?.mediaUrl,
                  ),
                ),
              ),
            ),
          )
        else
          Material(
            color: c.searchFill,
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: InkWell(
              key: const ValueKey('badge-upload'),
              borderRadius: BorderRadius.circular(AppRadius.card),
              onTap: _draftSaveBlocked ? null : _pickImage,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 18,
                  horizontal: 8,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.add_photo_alternate_outlined,
                      color: c.action,
                      size: 32,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('badgeCommunityImageUpload'),
                      style: AppTextStyle.body(c.action),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      AppStrings.t('badgeCommunityImageHelp'),
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_progress != null) Center(child: Text(_progress!)),
        if (_uploading || _pickingCommunityImage)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                const CupertinoActivityIndicator(),
                if (_uploading)
                  Text(
                    pending?.photoFit == true
                        ? tgText('正在上传成品…', 'Uploading artwork…')
                        : tgText('正在上传…', 'Uploading…'),
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
              ],
            ),
          )
        else if (pending != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _uploadError ?? AppStrings.t('badgeNotUploaded'),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(c.danger),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              NavoGlassButton(
                key: const ValueKey('badge-upload-retry'),
                prominent: true,
                onPressed: () => _upload(pending, photo: _pendingPhoto),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: AppStrings.t('badgeRetryUpload'),
              ),
              if (_pendingPhoto != null)
                TextButton(
                  onPressed: _adjustPhoto,
                  child: Text(tgText('调整照片', 'Adjust photo')),
                ),
              TextButton(
                onPressed: () => setState(() {
                  _appendPending = false;
                  _pendingArt = null;
                  _pendingPhoto = null;
                  _uploadId = null;
                  _uploadError = null;
                }),
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                  style: TextStyle(color: c.textSecondary),
                ),
              ),
            ],
          ),
        ] else if (_seriesSource != null)
          Text(
            AppStrings.t('badgeSeriesReusing', {
              'value1': _seriesSource!.badgeTitle,
            }),
            textAlign: TextAlign.center,
          )
        else if (_ready)
          _artworkTools()
        else if (ClientFeatures.enabled)
          TextButton.icon(
            onPressed: _openAssistant,
            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
            label: Text(AppStrings.t('badgeOpenAssistant')),
          ),
        const SizedBox(height: 8),
        if (_ready && pending == null && !_styles.missing) _motionControl(),
        if (_styles.multiple && pending == null) _styleControls(),
        _nameField(),
        const SizedBox(height: 8),
        _issueControls(context),
        if (_ready)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final part in [
                  tgText('共 $_totalSupply 枚', '$_totalSupply copies'),
                  if (_reviewAudience)
                    tgText('请选择领取对象', 'Choose who can claim')
                  else if (_isTargeted)
                    AppStrings.t('badgeDistribution_targeted')
                  else if (_canList)
                    AppStrings.t(
                      _willList
                          ? 'badgeDiscoverWillList'
                          : 'badgeDiscoverStayOff',
                    ),
                  if (_tonTestnet) ...[
                    tgText('TON 测试网', 'TON testnet'),
                    _directNft
                        ? tgText('钱包领取', 'Wallet mint')
                        : tgText('免费领取 · 可升级 NFT', 'Free claim · NFT upgrade'),
                  ],
                  if (_styles.multiple)
                    _styles.choice
                        ? tgText('自由选择', 'Choice')
                        : tgText('随机领取', 'Random'),
                ])
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.searchFill,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 10,
                      ),
                      child: Text(
                        part,
                        style: AppTextStyle.footnote(c.textSecondary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          AppStrings.t(_isTargeted ? 'badgeLockTargeted' : 'badgePromoHint'),
          textAlign: TextAlign.center,
          style: AppTextStyle.footnote(c.textSecondary),
        ),
        const SizedBox(height: 8),
        NavoGlassButton(
          height: 50,
          prominent: true,
          onPressed:
              (_tonTestnet && badgeTestnetOrigin == null) ||
                  !_ready ||
                  _styles.missing ||
                  _totalSupply > 100000 ||
                  _pendingArt != null ||
                  _reviewAudience ||
                  _draftSaveBlocked ||
                  _flushing ||
                  _creating ||
                  _uploading ||
                  _title.text.trim().isEmpty
              ? null
              : _create,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _tonTestnet && !_creating
                  ? _directNft
                        ? badgeTonText('设置领取价', 'Set mint price')
                        : badgeTonText('设置升级价', 'Set upgrade price')
                  : AppStrings.t(
                      _creating
                          ? AppStringKeys.communityPassportCreating
                          : _isTargeted
                          ? 'badgePublishTargeted'
                          : 'badgePublish',
                    ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = context.select<AccountStore, (int, int?)>(
      (s) => (s.activeSlot, s.activeSummary?.userId),
    );
    if (active != (widget.account.slot, widget.account.userId) ||
        !widget.account.valid) {
      return Scaffold(
        appBar: NavoGlassAppBar(title: Text(AppStrings.t('badgePublish'))),
        body: Center(
          child: Text(
            AppStrings.t(AppStringKeys.communityPassportAccountChanged),
          ),
        ),
      );
    }
    final c = context.colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_leave());
      },
      child: Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Column(
            children: [
              NavHeader(title: AppStrings.t('badgePublish'), onBack: _leave),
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
                    : Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: ScrollConfiguration(
                            behavior: const DesktopScrollBehavior(),
                            child: ListView(
                              controller: _studioScroll,
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                18,
                                16,
                                32,
                              ),
                              children: [
                                SettingsCard(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: AbsorbPointer(
                                        absorbing: _busy || _leaving,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (_draftSaveBlocked) ...[
                                              Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .communityPassportDraftConflict,
                                                ),
                                              ),
                                              NavoGlassButton(
                                                onPressed: _saveCopy,
                                                icon: const Icon(
                                                  Icons.copy_all_outlined,
                                                ),
                                                label: tgText(
                                                  '另存为副本',
                                                  'Save a copy',
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: _reloadConflict,
                                                child: Text(
                                                  tgText(
                                                    '查看远端草稿',
                                                    'View remote draft',
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (_pendingIssue) ...[
                                              Text(
                                                AppStrings.t('badgePending'),
                                              ),
                                              const SizedBox(height: 12),
                                              NavoGlassButton(
                                                onPressed: _create,
                                                label: AppStrings.t(
                                                  'badgeRetryIssue',
                                                ),
                                                prominent: true,
                                              ),
                                            ] else ...[
                                              if (!_draftSaveBlocked &&
                                                  _pendingArt == null &&
                                                  (_dirty ||
                                                      _draftRevision > 0 ||
                                                      _savingDraft))
                                                Align(
                                                  alignment:
                                                      AlignmentDirectional
                                                          .centerEnd,
                                                  child: _saveFailed
                                                      ? TextButton.icon(
                                                          onPressed: _saveDraft,
                                                          icon: const Icon(
                                                            Icons
                                                                .cloud_off_outlined,
                                                            size: 17,
                                                          ),
                                                          label: Text(
                                                            tgText(
                                                              '同步失败，点此重试',
                                                              'Sync failed · Retry',
                                                            ),
                                                          ),
                                                        )
                                                      : Semantics(
                                                          liveRegion: true,
                                                          child: Padding(
                                                            padding:
                                                                const EdgeInsets.only(
                                                                  bottom: 6,
                                                                ),
                                                            child: Text(
                                                              _savingDraft
                                                                  ? tgText(
                                                                      '正在同步…',
                                                                      'Syncing…',
                                                                    )
                                                                  : _dirty
                                                                  ? tgText(
                                                                      '等待同步',
                                                                      'Waiting to sync',
                                                                    )
                                                                  : tgText(
                                                                      '已同步',
                                                                      'Synced',
                                                                    ),
                                                              style: AppTextStyle.footnote(
                                                                context
                                                                    .colors
                                                                    .textSecondary,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                ),
                                              _uploadForm(context),
                                              if (_ready ||
                                                  _dirty ||
                                                  _draftRevision > 0)
                                                Center(
                                                  child: TextButton(
                                                    onPressed: _draftSaveBlocked
                                                        ? null
                                                        : _discardDraft,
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
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) =>
      Text(text, style: const TextStyle(fontWeight: FontWeight.w700));

  InputDecoration _inputDecoration(BuildContext context) => InputDecoration(
    filled: true,
    fillColor: context.colors.searchFill,
    counterText: '',
    hintStyle: AppTextStyle.body(context.colors.textSecondary),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.control),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.control),
      borderSide: BorderSide(color: context.colors.action),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  );
}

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
  final BadgeAccount? account;
  const CommunityBadgeClaimView({
    this.account,
    super.key,
    required this.token,
    this.preferredAppearance,
    this.preferredStyle,
  });
  final String? preferredAppearance;
  final int? preferredStyle;
  final String token;

  @override
  State<CommunityBadgeClaimView> createState() =>
      _CommunityBadgeClaimViewState();
}

class _CommunityBadgeClaimViewState extends State<CommunityBadgeClaimView> {
  CommunityBadgeCampaign? _campaign;
  CommunityBadgeClaim? _claim;
  CommunityBadgeClaim? _originalClaim;
  int? _style;
  String? _look;
  List<String> _options(CommunityBadgeCampaign c) =>
      c.looks.elementAtOrNull(_style ?? 0) ?? const [];
  String? _chosen(CommunityBadgeCampaign c) {
    final keys = _options(c);
    final requested = _look ?? widget.preferredAppearance;
    if (c.motionMode != 'choice') return null;
    return keys.contains(requested) ? requested : keys.firstOrNull;
  }

  String _chosenArt(CommunityBadgeCampaign c) => badgeLook(
    c.styles.elementAtOrNull(_style ?? 0)?.url ?? c.artworkUrl,
    c.motionDisplay ?? _chosen(c),
  );
  late ({int slot, int clientId, int userId}) _claimAccount;
  bool _loading = true;
  bool _claiming = false;
  int _operation = 0;
  String? _error;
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
    });
    try {
      final campaign = await CommunityPassportApi.preview(widget.token);
      if (!mounted) return;
      await _restoreOriginalClaim(campaign);
      if (!mounted || _originalClaim != null) return;
      setState(() {
        _campaign = campaign;
        _style = campaign.availableDesign(_style ?? widget.preferredStyle);
      });
    } catch (error) {
      _error = _friendlyError(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // An old invite can be the only link a holder kept. A closed edition can
  // still be opened without going through the join or claim endpoints again.
  Future<void> _restoreOriginalClaim(CommunityBadgeCampaign campaign) async {
    final account = widget.account;
    final slot = account?.slot ?? TdClient.shared.activeSlot;
    final client = account?.client ?? TdClient.shared.requestClientId;
    bool current() => mounted && badgeAccountCurrent(account, slot, client);
    try {
      final me = await badgeAccountMe(account, client);
      final id = me.int64('id');
      if (!current() || id == null || id <= 0) return;
      final claims =
          await (account?.claims() ?? CommunityPassportApi.passport(id));
      if (!current()) return;
      for (final claim in claims) {
        if (claim.campaign.id == campaign.id &&
            claim.canWear &&
            claim.publicToken.isNotEmpty &&
            claim.campaign.publicToken == campaign.publicToken) {
          _originalClaim = claim;
          return;
        }
      }
    } catch (_) {
      // Keep the public preview available if the personal collection is offline.
    }
  }

  Future<void> _claimBadge() async {
    final campaign = _campaign;
    if (_claiming || campaign == null) return;
    if (campaign.chooseStyle &&
        campaign.styles.isNotEmpty &&
        (_style == null || campaign.styles[_style!].remaining <= 0)) {
      return;
    }
    setState(() {
      _claiming = true;
      _error = null;
    });
    final operation = ++_operation;
    final slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
    final client = (widget.account?.client ?? TdClient.shared.requestClientId);
    bool current() =>
        mounted &&
        operation == _operation &&
        badgeAccountCurrent(widget.account, slot, client);
    try {
      final me = await badgeAccountMe(widget.account, client);
      final userId = me.int64('id');
      if (!current()) return;
      if (userId == null) {
        throw const CommunityPassportException('invalid_user');
      }
      if (campaign.isTargeted ||
          campaign.tonTestnet ||
          _chosen(campaign) != null) {
        final bound =
            await (widget.account?.authorize() ??
                ResourceController.shared.bindOwnerAutomatically(
                  expectedTgUserId: userId,
                ));
        if (!mounted || !current()) return;
        if (!bound) {
          final manual =
              await (widget.account?.bind(context) ??
                  showTelegramIdentityBindingSheet(context));
          if (!current()) return;
          if (manual != true) {
            throw const CommunityPassportException('identity_required');
          }
        }
        if (!current()) return;
        if (campaign.isTargeted) {
          await CommunityPassportApi.checkRecipient(widget.token, userId);
        }
        if (!current()) return;
      }
      final confirmed = await badgeAccountMe(widget.account, client);
      if (confirmed.int64('id') != userId || !current()) return;
      final claim = campaign.directNft
          ? await claimDirectNft(
              context,
              campaign,
              userId,
              _style,
              current,
              appearance: _chosen(campaign),
            )
          : await CommunityPassportApi.claim(
              token: widget.token,
              tgUserId: userId,
              targeted: campaign.isTargeted,
              appearance: _chosen(campaign),
              styleIndex: campaign.chooseStyle ? _style : null,
              tonTestnet: campaign.tonTestnet,
            );
      if (!mounted || !current() || claim == null) return;
      setState(() {
        _claim = claim;
        _claimAccount = (slot: slot, clientId: client, userId: userId);
      });
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      CommunityBadgeCatalog.changed(campaign.chatId);
    } catch (error) {
      if (current() &&
          error is CommunityPassportException &&
          ['style_sold_out', 'sold_out'].contains(error.code)) {
        await _load();
      }
      if (current()) {
        setState(() {
          _error = _friendlyError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_originalClaim case final original?) {
      return CommunityBadgeShareView(
        account: widget.account,
        campaign: original.campaign,
        claim: original,
        isOwnClaim: true,
        detailMode: true,
      );
    }
    final campaign = _claim?.campaign ?? _campaign;
    final picking =
        campaign != null && campaign.styles.isNotEmpty && campaign.chooseStyle;
    final needStyle =
        picking && (_style == null || campaign.styles[_style!].remaining <= 0);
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
                  NavoGlassButton(
                    onPressed:
                        unavailable == null &&
                            !_claiming &&
                            !needStyle &&
                            (!campaign.directNft || badgeTestnetOrigin != null)
                        ? _claimBadge
                        : null,
                    prominent: true,
                    height: 50,
                    label: campaign.directNft && badgeTestnetOrigin == null
                        ? tgText('此版本未启用测试网', 'Testnet unavailable')
                        : campaign.directNft &&
                              !needStyle &&
                              unavailable == null &&
                              !_claiming
                        ? tgText('前往钱包领取 NFT', 'Mint NFT in wallet')
                        : needStyle && unavailable == null
                        ? tgText('请选择可领取的款式', 'Choose an available design')
                        : AppStrings.t(
                            unavailable ??
                                (_claiming
                                    ? AppStringKeys.communityPassportClaiming
                                    : 'badgeClaimDirect'),
                          ),
                  ),
                ],
              ),
            ),
      child: _loading
          ? const Center(child: NavoBusyIndicator())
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
                        account: widget.account,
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
                      child: campaign.styles.isEmpty
                          ? CommunityBadgeCard(
                              campaign: campaign,
                              previewArtwork: _chosenArt(campaign),
                            )
                          : SizedBox(
                              width: 186,
                              child: FittedBox(
                                child: CommunityBadgeCard(
                                  campaign: campaign,
                                  previewArtwork: _chosenArt(campaign),
                                ),
                              ),
                            ),
                    ),
                  ),
                  if (_options(campaign).length > 1) ...[
                    Text(
                      campaign.motionMode == 'choice'
                          ? badgeTonText('选择外观', 'Choose a look')
                          : badgeTonText('随机获得一种外观', 'Random look'),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final k in _options(campaign))
                          ChoiceChip(
                            label: Text(_effectName(k)),
                            selected: _chosen(campaign) == k,
                            avatar: SizedBox.square(
                              dimension: 28,
                              child: BadgeMediaView(
                                badgeLook(_chosenArt(campaign), k),
                                enabled: false,
                                fallback: Image.network(
                                  badgeCover(_chosenArt(campaign)),
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            onSelected:
                                campaign.motionMode == 'choice' && !_claiming
                                ? (_) => setState(() => _look = k)
                                : null,
                          ),
                      ],
                    ),
                  ],
                  if (campaign.styles.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      picking
                          ? widget.preferredStyle != null &&
                                    campaign.availableDesign(
                                          widget.preferredStyle,
                                        ) ==
                                        null &&
                                    campaign.isAvailable
                                ? tgText(
                                    '分享的款式已领完，请选择其他款式',
                                    'Shared design sold out. Choose another design.',
                                  )
                                : _style != null &&
                                      _style == widget.preferredStyle
                                ? tgText(
                                    '已选中同款 · 每人限领一枚',
                                    'Shared design selected · One per person',
                                  )
                                : tgText(
                                    '选择款式 · 每人限领一枚',
                                    'Choose a design · One per person',
                                  )
                          : tgText(
                              '随机领取 · 点按款式仅供预览',
                              'Random draw · Tap a design to preview',
                            ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    BadgeStyleStrip(
                      urls: campaign.styles.map((v) => v.url).toList(),
                      active: _style,
                      soldOut: (i) => campaign.styles[i].remaining == 0,
                      label: (i) {
                        final left = campaign.styles[i].remaining;
                        return left == 0
                            ? tgText('已领完', 'Sold out')
                            : campaign.stylePrices.isNotEmpty
                            ? '$left · ${badgeTonAmount(campaign.priceAt(i))} TON'
                            : tgText('余 $left', '$left left');
                      },
                      onTap: (i) {
                        if (!_claiming) {
                          setState(() {
                            _style = i;
                            _error = null;
                          });
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (campaign.tonTestnet)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        campaign.directNft
                            ? directBadgeCost(campaign, _style)
                            : !campaign.isAvailable
                            ? badgeTonText(
                                '领取已停止。已领取者仍可从「我领取的」升级 NFT。',
                                'Claims are closed. Existing holders can still upgrade from their collection.',
                              )
                            : badgeTonText(
                                'TON 测试网 · 免费领取，之后可自愿升级为 NFT。',
                                'TON testnet · Claim free. Upgrade to NFT later if you wish.',
                              ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (campaign.isTargeted) ...[
                    Text(
                      AppStrings.t('badgeTargetedNotice'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                  ],
                  _PromotionLink(campaign),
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
  BadgeAccount? account,
  ValueChanged<List<CommunityBadgeWearSlot>>? onWearState,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => CommunityBadgeShareView(
      account: account,
      campaign: campaign,
      claim: claim,
      detailMode: true,
      isOwnClaim: isOwnClaim,
      onWearState: onWearState,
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
    required CommunityBadgeWear wear,
    this.sheetMode = false,
  }) : wear = wear,
       proofToken = null;

  const CommunityBadgeWearDetailView.proof({super.key, required String token})
    : proofToken = token,
      wear = null,
      sheetMode = false;

  final CommunityBadgeWear? wear;
  final String? proofToken;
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
      final token =
          widget.proofToken ??
          Uri.tryParse(widget.wear!.claimUrl)?.queryParameters['claim'] ??
          '';
      if (token.isEmpty) {
        throw const CommunityPassportException('not_found');
      }
      final claim = await CommunityPassportApi.claimPreview(token);
      if (!mounted) return;
      if (!TdClient.shared.isClientActiveForSlot(slot, client)) {
        throw const CommunityPassportException('account_changed');
      }
      // Public links carry no ownership assertion. The detail view checks
      // the active user's collection before showing any owner controls.
      bool mine = false;
      if (widget.wear != null) {
        final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
        if (!mounted) return;
        if (!TdClient.shared.isClientActiveForSlot(slot, client)) {
          throw const CommunityPassportException('account_changed');
        }
        mine = me.int64('id') == widget.wear!.userId;
      }
      setState(() {
        _claim = claim;
        _isMine = mine;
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
            ? const Center(child: NavoBusyIndicator())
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
          ? const Center(child: NavoBusyIndicator())
          : _CenteredMessage(
              icon: Icons.workspace_premium_outlined,
              message: _friendlyError(_error!),
            ),
    );
  }
}

class CommunityBadgeShareView extends StatefulWidget {
  final BadgeAccount? account;
  final ValueChanged<List<CommunityBadgeWearSlot>>? onWearState;
  const CommunityBadgeShareView({
    this.account,
    this.onWearState,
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

class _CommunityBadgeShareViewState extends State<CommunityBadgeShareView>
    with WidgetsBindingObserver {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;

  late CommunityBadgeCampaign _campaign = widget.campaign;

  Future<void> _refreshDetails() async {
    final slot = widget.account?.slot ?? TdClient.shared.activeSlot;
    final client = widget.account?.client ?? TdClient.shared.requestClientId;
    try {
      // A campaign preview is the series cover, never a personal receipt.
      final claim = widget.claim;
      final fresh = claim == null || claim.publicToken.isEmpty
          ? await CommunityPassportApi.preview(_campaign.publicToken)
          : (await CommunityPassportApi.claimPreview(
              claim.publicToken,
              recordView: false,
            )).campaign;
      if (mounted &&
          badgeAccountCurrent(widget.account, slot, client) &&
          fresh.id == _campaign.id &&
          fresh.motionRevision >= _campaign.motionRevision &&
          fresh.promotionVersion >= _campaign.promotionVersion) {
        setState(() => _campaign = fresh);
      }
    } catch (_) {
      // A saved proof stays available offline.
    }
  }

  CommunityBadgeClaim? _privateItem;
  CommunityBadgeClaim? _myEdition;
  bool _recipientEligible = false;
  bool _canManage = false;
  bool _ownershipReady = false;
  int _ownershipRevision = 0;
  StreamSubscription<int>? _accountChanges;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isOwnClaim && widget.detailMode) unawaited(_refreshDetails());
    _accountChanges = TdClient.shared.onActiveClientChanged.listen((_) {
      if (widget.account?.valid != true) unawaited(_checkOwnership());
    });
    unawaited(_checkOwnership());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        ModalRoute.isCurrentOf(context) != false &&
        widget.claim != null) {
      _syncProof();
    }
  }

  void _syncProof() {
    unawaited(_refreshDetails());
    unawaited(_checkOwnership(fresh: true));
  }

  Future<void> _claimFromProof() async {
    await NavoRouter.pushPage<void>(
      context,
      CommunityBadgeClaimView(
        account: widget.account,
        token: _campaign.publicToken,
        preferredAppearance: _campaign.appearance,
        preferredStyle: _campaign.styleIndex,
      ),
    );
    if (mounted && widget.account?.valid != false) _syncProof();
  }

  Future<void> _checkOwnership({bool fresh = false}) async {
    final revision = ++_ownershipRevision;
    if (mounted) {
      setState(() {
        _privateItem = null;
        _myEdition = null;
        _recipientEligible = false;
        _canManage = false;
        _ownershipReady = false;
      });
    }
    final claim = widget.claim;
    final slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
    final client = (widget.account?.client ?? TdClient.shared.requestClientId);
    CommunityBadgeClaim? personal;
    bool owns = false;
    CommunityBadgeClaim? mine;
    bool eligible = !_campaign.isTargeted;
    try {
      if (claim != null && claim.id.isNotEmpty) {
        final me = await badgeAccountMe(widget.account, client);
        if (!mounted ||
            revision != _ownershipRevision ||
            !badgeAccountCurrent(widget.account, slot, client)) {
          return;
        }
        final userId = me.int64('id') ?? 0;
        if (userId > 0) {
          final ownClaims =
              await (widget.account?.claims(forDisplay: !fresh) ??
                  CommunityPassportApi.passport(userId));
          mine = ownClaims
              .where(
                (item) => item.campaign.id == claim.campaign.id && item.canWear,
              )
              .firstOrNull;
          if (claim.onChain && widget.isOwnClaim) {
            personal = claim.held && widget.account != null
                ? claim
                : await CommunityPassportApi.ownedItem(userId, claim);
            owns = personal != null;
          } else {
            owns = ownClaims.any((item) => item.id == claim.id && item.canWear);
          }
          if (!eligible &&
              !owns &&
              mine == null &&
              await OwnerSessionStore.token(userId) != null) {
            try {
              await CommunityPassportApi.checkRecipient(
                _campaign.publicToken,
                userId,
              );
              eligible = true;
            } on CommunityPassportException {
              eligible = false;
            }
          }
        }
      }
    } catch (_) {
      // Keep the public preview reachable while the collection is offline.
      // The claim page checks ownership and eligibility again before issuance.
      owns = false;
      personal = null;
    }
    if (mounted &&
        revision == _ownershipRevision &&
        badgeAccountCurrent(widget.account, slot, client)) {
      setState(() {
        _privateItem = personal;
        _myEdition = mine;
        _recipientEligible = eligible;
        _canManage = owns;
        _ownershipReady = true;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_ownershipRevision;
    _accountChanges?.cancel();
    super.dispose();
  }

  String get _shareUrl => widget.claim?.proofUrl ?? _campaign.claimUrl;

  Future<void> _shareMovie(bool portrait) async {
    if (_sharing) return;
    final slot = widget.account?.slot ?? TdClient.shared.activeSlot;
    final client = widget.account?.client ?? TdClient.shared.requestClientId;
    bool current() =>
        mounted && badgeAccountCurrent(widget.account, slot, client);
    setState(() => _sharing = true);
    try {
      await shareBadgeMovie(
        context,
        _campaign,
        widget.claim,
        portrait,
        current,
      );
    } catch (_) {
      if (mounted && current()) {
        showToast(context, AppStringKeys.communityPassportShareFailed);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _shareImage() async {
    unawaited(CommunityPassportApi.recordEvent(_campaign.publicToken, 'share'));
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final bytes = await captureCommunityBadgePng(_cardKey);
      if (bytes == null || bytes.isEmpty) throw StateError('encode_failed');
      final error = await shareSummaryPng(
        bytes,
        suggestedName: 'navo-${_campaign.badgeTitle}.png',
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
                campaign: _campaign,
                serialNumber: widget.claim?.serialNumber,
                personalUrl: widget.claim?.proofUrl,
              ),
            ),
          ),
        ),
        _PromotionLink(_campaign),
        if (widget.claim != null &&
            _ownershipReady &&
            !_canManage &&
            !_recipientEligible &&
            _myEdition == null) ...[
          const SizedBox(height: 10),
          Text(
            AppStrings.t('badgeTargetedNotice'),
            textAlign: TextAlign.center,
          ),
        ],
        if (widget.claim != null &&
            _ownershipReady &&
            !_canManage &&
            !(widget.isOwnClaim && widget.claim!.onChain)) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: _myEdition != null
                ? () => NavoRouter.pushPage<void>(
                    context,
                    CommunityBadgeShareView(
                      account: widget.account,
                      campaign: _myEdition!.campaign,
                      claim: _myEdition,
                      isOwnClaim: true,
                      detailMode: true,
                    ),
                  )
                : _campaign.isAvailable
                ? _claimFromProof
                : null,
            prominent: true,
            icon: const Icon(Icons.add_task_rounded, size: 19),
            label:
                _myEdition == null &&
                    _campaign.isAvailable &&
                    _recipientEligible &&
                    _campaign.styleIndex != null &&
                    !_campaign.chooseStyle
                ? tgText('随机领取一款', 'Claim a random design')
                : AppStrings.t(
                    _myEdition != null
                        ? 'badgeMine'
                        : _campaign.isAvailable
                        ? (_recipientEligible ? 'badgeSame' : 'badgeRecheck')
                        : _campaign.claimedCount >= _campaign.supply
                        ? AppStringKeys.communityPassportSoldOut
                        : _campaign.status == 'paused'
                        ? AppStringKeys.communityPassportPaused
                        : AppStringKeys.communityPassportExpired,
                  ),
          ),
        ],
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
                                'value1': _campaign.claimedCount,
                                'value2': _campaign.supply,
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
        if (_personalMarket &&
            widget.claim?.onChain == true &&
            !(_privateItem ?? widget.claim!).held)
          _MarketEntry(claim: widget.claim!, account: widget.account),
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
        if (badgeHasMovie(_campaign.artworkUrl))
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final portrait in [false, true])
                TextButton.icon(
                  onPressed: _sharing ? null : () => _shareMovie(portrait),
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
                ),
            ],
          ),
        const SizedBox(height: 10),
        NavoGlassButton(
          onPressed: () {
            unawaited(
              CommunityPassportApi.recordEvent(_campaign.publicToken, 'share'),
            );
            shareTextLink(
              context,
              badgeDistributionCaption(
                _campaign,
                personalUrl: widget.claim?.proofUrl,
                serial: widget.claim?.serialNumber,
              ),
            );
          },
          label: AppStrings.t(AppStringKeys.communityPassportShareLink),
        ),
        if (widget.claim != null && _ownershipReady && _campaign.tonTestnet)
          BadgeTestnetButton(
            claim: _privateItem ?? widget.claim!,
            account: widget.account,
            publicView:
                !_canManage &&
                !(widget.isOwnClaim &&
                    widget.claim!.onChain &&
                    !widget.claim!.received),
          ),
        if (widget.claim != null && _ownershipReady && _canManage) ...[
          const SizedBox(height: 10),
          BadgeWearControl(
            claim: _privateItem ?? widget.claim!,
            child: NavoGlassButton(
              onPressed: () => showCommunityBadgeClaimCelebration(
                context,
                _privateItem ?? widget.claim!,
                account: widget.account,
                onWearState: widget.onWearState,
              ),
              icon: const Icon(Icons.workspace_premium_rounded, size: 19),
              label: AppStrings.t(AppStringKeys.communityPassportManageMine),
            ),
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
  final BadgeAccount? account;
  const CommunityPassportView({this.account, super.key});

  @override
  State<CommunityPassportView> createState() => _CommunityPassportViewState();
}

class _CommunityPassportViewState extends State<CommunityPassportView> {
  BadgeWallet? _wallet;
  int _filter = 0;
  String _search = '';
  final _searchText = TextEditingController();
  @override
  void dispose() {
    _searchText.dispose();
    super.dispose();
  }

  bool _walletLoading = false;
  Future<void> _acceptWallet(BadgeWallet wallet) async {
    if (!mounted) return;
    await _pending;
    if (!mounted) return;
    if (_filter != 0) setState(() => _filter = 0);
    await _load(snapshot: wallet);
  }

  Future<void> _sync() async {
    final account = widget.account;
    if (_walletLoading) return;
    if (account == null ||
        badgeTestnetOrigin == null ||
        _wallet?.address.isNotEmpty != true) {
      return _load();
    }
    _walletLoading = true;
    try {
      final data = await CommunityPassportApi.wallet(
        account.userId,
        action: 'sync',
      );
      if (mounted && account.valid) await _acceptWallet(data);
    } catch (_) {
      if (mounted && account.valid) await _load();
    } finally {
      _walletLoading = false;
    }
  }

  bool _loading = true;
  Object? _passportError;
  List<CommunityBadgeClaim> _claims = const [];
  List<CommunityBadgeWearSlot> _wearSlots = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void>? _pending;
  final _age = Stopwatch();
  int _wearRevision = 0;

  Future<void> _refreshAfterReturn() async {
    final pending = _pending;
    if (pending != null) await pending;
    if (!mounted || widget.account?.valid == false) return;
    await _load();
  }

  void _refreshIfStale() {
    if (_passportError != null ||
        _age.elapsed >= const Duration(seconds: 20) ||
        (widget.account != null &&
            BadgeNftInbox.shared
                .unread(widget.account!.userId)
                .any((key) => !key.startsWith("transfer:")))) {
      unawaited(_load());
    }
  }

  Future<void> _load({BadgeWallet? snapshot}) =>
      _pending ??= _fetch(snapshot).whenComplete(() => _pending = null);

  Future<void> _fetch(BadgeWallet? snapshot) async {
    final account = widget.account;
    final slot = account?.slot ?? TdClient.shared.activeSlot;
    final client = account?.client ?? TdClient.shared.requestClientId;
    bool current() => mounted && badgeAccountCurrent(account, slot, client);
    final revision = _wearRevision;
    try {
      final me = await badgeAccountMe(account, client);
      if (!current()) return;
      final id = me.int64('id');
      if (id == null) throw const CommunityPassportException('account_changed');
      var claims =
          await (account?.claims() ?? CommunityPassportApi.passport(id));
      if (!current()) return;
      if (badgeTestnetOrigin != null && account != null) {
        try {
          _wallet = snapshot ?? await CommunityPassportApi.wallet(id);
        } catch (_) {
          _wallet = null;
        }
        if (!current()) return;
        claims = _wallet?.merge(claims) ?? claims;
      }
      if (!current()) return;
      List<CommunityBadgeWearSlot>? slots;
      if (_wallet?.slots != null) {
        slots = _wallet!.slots;
      } else if (claims.isEmpty) {
        slots = const [];
      } else {
        try {
          slots =
              await (account?.wearSlots() ??
                  CommunityPassportApi.getMyCommunityBadgeWearState(
                    tgUserId: id,
                  ));
        } catch (_) {
          // Public wear is optional and may require a separate identity session.
        }
      }
      if (!current()) return;
      final inbox = BadgeNftInbox.shared;
      final notices = claims
          .where((c) => c.supportsNft && (c.nftNotice || c.received && c.held))
          .map((c) => c.noticeKey)
          .toSet();
      final highlighted = notices.intersection(inbox.unread(id));
      _claims = highlighted.isEmpty
          ? claims
          : [
              ...claims.where((c) => highlighted.contains(c.noticeKey)),
              ...claims.where((c) => !highlighted.contains(c.noticeKey)),
            ];
      BadgeNftSync.seed(claims);
      inbox.opened(id, notices);
      if (revision == _wearRevision && slots != null) _wearSlots = slots;
      _passportError = null;
      _age
        ..reset()
        ..start();
    } catch (error) {
      if (!mounted || !current()) return;
      if (!_age.isRunning ||
          (error is CommunityPassportException &&
              (error.code == 'account_changed' ||
                  error.code == 'identity_required'))) {
        _claims = const [];
        _wearSlots = const [];
        _age.stop();
        _passportError = error;
      } else {
        showToast(context, _friendlyError(error));
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  void _updateWear(List<CommunityBadgeWearSlot> slots) {
    _wearRevision++;
    final before = {
      for (final s in _wearSlots)
        (s.claimId, s.campaignId, s.scope, s.scopeChatId),
    };
    if (before.length == slots.length &&
        slots.every(
          (s) => before.contains((
            s.claimId,
            s.campaignId,
            s.scope,
            s.scopeChatId,
          )),
        )) {
      return;
    }
    setState(() => _wearSlots = slots);
  }

  bool _isFeatured(CommunityBadgeClaim claim) => _wearSlots.any(
    (slot) =>
        slot.scope == CommunityBadgeWearScope.featured && slot.matches(claim),
  );

  bool _isContextual(CommunityBadgeClaim claim) => _wearSlots.any(
    (slot) =>
        slot.scope == CommunityBadgeWearScope.chat &&
        slot.scopeChatId == claim.campaign.chatId &&
        slot.matches(claim),
  );

  void _openClaim(CommunityBadgeClaim claim) {
    final slot = widget.account?.slot ?? TdClient.shared.activeSlot;
    final client = widget.account?.client ?? TdClient.shared.requestClientId;
    unawaited(
      showCommunityBadgeDetailsSheet(
        context,
        account: widget.account,
        campaign: claim.campaign,
        claim: claim,
        isOwnClaim: true,
        onWearState: _wearListener(slot, client),
      ).whenComplete(() {
        if (mounted &&
            claim.supportsNft &&
            (BadgeNftSync.watch(claim).value != claim.nftState ||
                _age.elapsed >= const Duration(minutes: 1)) &&
            badgeAccountCurrent(widget.account, slot, client)) {
          unawaited(_load());
        }
      }),
    );
  }

  ValueChanged<List<CommunityBadgeWearSlot>> _wearListener(
    int slot,
    int client,
  ) {
    var revision = _wearRevision;
    return (slots) {
      if (mounted &&
          revision == _wearRevision &&
          badgeAccountCurrent(widget.account, slot, client)) {
        _updateWear(slots);
        revision = _wearRevision;
      }
    };
  }

  Future<void> _manageWear(
    CommunityBadgeClaim claim, {
    required bool featured,
    required bool contextual,
  }) async {
    final accountSlot = (widget.account?.slot ?? TdClient.shared.activeSlot);
    final accountClient =
        widget.account?.client ?? TdClient.shared.clientId(accountSlot);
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
            icon: Icon(NavoGlyph.circleMinus),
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
        !badgeAccountCurrent(widget.account, accountSlot, accountClient)) {
      return;
    }
    if (action == 'manage') {
      await showCommunityBadgeClaimCelebration(
        context,
        claim,
        account: widget.account,
        onWearState: _wearListener(accountSlot, accountClient),
      );
      return;
    }
    try {
      final me = await badgeAccountMe(widget.account, accountClient);
      if (!mounted ||
          !badgeAccountCurrent(widget.account, accountSlot, accountClient)) {
        return;
      }
      final userId = me.int64('id') ?? 0;
      await CommunityPassportApi.unequipCommunityBadge(
        campaignId: claim.campaign.id,
        claimId: claim.id,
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
                        slot.matches(claim),
                  )
                  .scopeChatId,
      );
      if (!mounted ||
          !badgeAccountCurrent(widget.account, accountSlot, accountClient)) {
        return;
      }
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
      _updateWear(
        _wearSlots
            .where(
              (slot) =>
                  !slot.matches(claim) ||
                  (action == 'remove_chat'
                      ? slot.scope != CommunityBadgeWearScope.chat ||
                            slot.scopeChatId != claim.campaign.chatId
                      : slot.scope != CommunityBadgeWearScope.featured),
            )
            .toList(),
      );
      showToast(context, AppStringKeys.communityPassportWearRemoved);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final showWallet = badgeTestnetOrigin != null && widget.account != null;
    final filtered = _claims
        .where(
          (c) =>
              _search.isEmpty ||
              '${c.campaign.badgeTitle} #${c.serialNumber.toString().padLeft(4, '0')} ${c.campaign.publicToken.substring(0, min(6, c.campaign.publicToken.length))}'
                  .toLowerCase()
                  .contains(_search),
        )
        .where(
          (c) => switch (_filter) {
            1 => !c.onChain,
            2 => c.held,
            3 => c.onChain && !c.held && c.nftState == BadgeNftState.gifted,
            _ => true,
          },
        )
        .toList();
    final filters = [
      badgeTonText('全部', 'All'),
      badgeTonText('普通徽章', 'Regular'),
      'NFT',
      badgeTonText('已转出', 'Sent'),
    ];
    final content = _loading
        ? const Center(child: NavoBusyIndicator())
        : _passportError != null
        ? SingleChildScrollView(
            child: _CenteredMessage(
              message: _friendlyError(_passportError!),
              actionLabel: AppStrings.t('badgeCatalogRetry'),
              onAction: _load,
            ),
          )
        : RefreshIndicator(
            onRefresh: _sync,
            child: LayoutBuilder(
              builder: (context, constraints) => CustomScrollView(
                primary: false,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (filtered.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                      sliver: SliverToBoxAdapter(
                        child: _PassportCollectionHeader(
                          count: filtered.length,
                          preview: filtered.first,
                          featuredClaim: filtered
                              .where(_isFeatured)
                              .firstOrNull,
                        ),
                      ),
                    ),
                  if (showWallet)
                    SliverToBoxAdapter(
                      child: BadgeWalletPanel(
                        key: ValueKey(widget.account),
                        account: widget.account!,
                        wallet: _wallet,
                        onChanged: _acceptWallet,
                        transferEntry: BadgeTransfersEntry(
                          account: widget.account!,
                          onReturn: _load,
                        ),
                      ),
                    ),
                  if (_claims.length >= 6 || _search.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                        child: TextField(
                          key: const ValueKey('badge-collection-search'),
                          controller: _searchText,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: badgeTonText(
                              '搜索名称、编号或作品 ID',
                              'Name, number or badge ID',
                            ),
                            prefixIcon: const Icon(Icons.search_rounded),
                            filled: true,
                            fillColor: context.colors.searchFill,
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            suffixIcon: _searchText.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: MaterialLocalizations.of(
                                      context,
                                    ).clearButtonTooltip,
                                    onPressed: () {
                                      _searchText.clear();
                                      setState(() => _search = '');
                                    },
                                    icon: const Icon(Icons.cancel_outlined),
                                  ),
                          ),
                          onChanged: (v) =>
                              setState(() => _search = v.trim().toLowerCase()),
                        ),
                      ),
                    ),
                  if (showWallet &&
                      (_claims.any((c) => c.onChain) || _filter != 0))
                    SliverToBoxAdapter(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            for (var i = 0; i < filters.length; i++)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 8,
                                ),
                                child: ChoiceChip(
                                  selected: _filter == i,
                                  showCheckmark: false,
                                  label: Text(filters[i]),
                                  onSelected: (_) =>
                                      setState(() => _filter = i),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (filtered.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _CenteredMessage(
                        icon: Icons.workspace_premium_outlined,
                        message: AppStrings.t(
                          _filter == 0 && _search.isEmpty
                              ? AppStringKeys.communityPassportEmpty
                              : 'badgeNoMatch',
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
                      sliver: SliverGrid(
                        gridDelegate: profileCollectibleGrid(
                          constraints.maxWidth - 24,
                          labelScale:
                              MediaQuery.textScalerOf(context).scale(14) / 14,
                        ),
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final claim = filtered[index];
                          final featured = _isFeatured(claim);
                          final contextual = _isContextual(claim);
                          return ProfileBadgeCollectionTile(
                            claim: claim,
                            worn: featured,
                            contextual: contextual,
                            showManage: claim.canWear,
                            onOpen: () => _openClaim(claim),
                            onManage: () => unawaited(
                              _manageWear(
                                claim,
                                featured: featured,
                                contextual: contextual,
                              ),
                            ),
                          );
                        }, childCount: filtered.length),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
    return widget.account != null
        ? content
        : _passportScaffold(
            context,
            title: AppStrings.t(AppStringKeys.communityPassportMine),
            child: content,
          );
  }
}

class _PassportCollectionHeader extends StatelessWidget {
  const _PassportCollectionHeader({
    required this.count,
    required this.featuredClaim,
    required this.preview,
  });

  final int count;
  final CommunityBadgeClaim? featuredClaim;
  final CommunityBadgeClaim preview;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(AppRadius.sheet),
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
        ProfileBadgeImage(
          size: 58,
          url: (featuredClaim ?? preview).campaign.artworkThumbUrl.isEmpty
              ? (featuredClaim ?? preview).campaign.artworkUrl
              : (featuredClaim ?? preview).campaign.artworkThumbUrl,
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
  VoidCallback? onBack,
}) {
  return Scaffold(
    backgroundColor: opaqueSurfaceColor(context),
    body: ChatWallpaperLayer(
      child: Column(
        children: [
          NavHeader(
            title: title,
            onBack: onBack ?? () => Navigator.of(context).pop(),
          ),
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
    this.icon = NavoGlyph.warning,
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
    'issuer_required' || 'owner_required' || 'owner_verification_required' =>
      tgText('请使用发行这枚徽章的账号。', 'Use the account that issued this badge.'),
    'owner_check_failed' => AppStrings.t(
      AppStringKeys.communityPassportNetworkError,
    ),
    'order_busy' => tgText(
      '该款正在等待付款，请稍后重试或选择其他款式。',
      'Reserved for payment. Try later or choose another design.',
    ),
    'payment_pending' => tgText(
      '等待链上确认，请勿重复付款。确认后会自动加入「我领取的」。',
      'Awaiting confirmation. Do not pay again. Check your collection later.',
    ),
    'direct_required' => tgText(
      '请在新版 Navo 里通过钱包领取 NFT。',
      'Use the latest Navo app to mint via wallet.',
    ),
    'price_locked' => tgText(
      '定价已锁定，请重新打开合集确认。',
      'Prices are locked. Reopen the collection.',
    ),
    'style_sold_out' => tgText(
      '该款刚刚领完了，请选择其他款式。',
      'This design just sold out. Choose another.',
    ),
    'style_required' => tgText('请先选择一款徽章。', 'Choose a design first.'),
    'invalid_styles' => tgText(
      '请检查款式和发行数量。',
      'Check the designs and quantities.',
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
    'daily_budget_reached' => tgText(
      '操作过于频繁，请稍后再试。',
      'Too many requests. Try later.',
    ),
    'generation_in_progress' => tgText(
      '图片正在处理，请稍后重试。',
      'Image processing. Try again later.',
    ),
    'content_not_allowed' => tgText('请换一张图片再试。', 'Choose another image.'),
    'identity_required' => AppStrings.t(
      AppStringKeys.communityPassportIdentityRequired,
    ),
    'invalid_photo' => tgText(
      '抠图成品校验失败，请重新调整照片。',
      'Could not verify the photo. Adjust it and try again.',
    ),
    'invalid_media_request' => tgText(
      '图片传输不完整，请重试上传。',
      'Incomplete upload. Please retry.',
    ),
    'invalid_artwork' => tgText(
      '图片格式或大小不符合要求，请重新选图。',
      'Unsupported image format or size. Choose another image.',
    ),
    'artwork_unavailable' => tgText(
      '无法加载已上传的图片，请重试上传。',
      'The uploaded image is unavailable. Please retry.',
    ),
    'artwork_required' => AppStrings.t(
      AppStringKeys.communityBadgeArtworkRequired,
    ),
    'not_found' => AppStrings.t(AppStringKeys.communityPassportUnavailable),
    _ => AppStrings.t(AppStringKeys.communityPassportNetworkError),
  };
}
