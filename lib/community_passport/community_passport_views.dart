import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:Kelivo/core/models/media_creation.dart'
    show RecentImageSource, CreationModelSlot;
import 'package:Kelivo/utils/sandbox_path_resolver.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_gateway.dart';
import '../ai/telegram/preferences.dart';
import '../ai/telegram/runtime.dart';
import '../ai/telegram/settings.dart';
import '../app/navo_router.dart';
import '../auth/account_store.dart';
import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/display_image.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../contacts/contact_picker_view.dart';
import '../l10n/app_localizations.dart';
import '../profile/peer_profile/profile_collectible_grid.dart';
import '../resource/owner_binding_sheet.dart';
import '../resource/owner_session_store.dart';
import '../resource/resource_controller.dart';
import '../summary/summary_controller.dart';
import '../summary/summary_share_card.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart' show Contact, TDParse;
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'badge_account.dart';
import 'badge_ai_session.dart';
import 'badge_creation.dart';
import 'badge_nft_notices.dart';
import 'badge_ton.dart';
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
import 'community_badge_studio.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';

part 'badge_center.dart';
part 'badge_earnings.dart';
part 'badge_transfers.dart';
part 'badge_studio_services.dart';
part 'badge_wallet_panel.dart';

class CommunityBadgeStudioView extends StatefulWidget {
  const CommunityBadgeStudioView({
    super.key,
    required this.account,
    this.services = const BadgeStudioServices(),
    this.nextEdition,
    this.onDraftChanged,
    this.onReloadRequired,
    required this.chatId,
    required this.title,
    required this.username,
    required this.isChannel,
  });

  final BadgeStudioServices services;
  final BadgeAccount account;
  final CommunityBadgeCampaign? nextEdition;
  final ValueChanged<DateTime?>? onDraftChanged;
  final VoidCallback? onReloadRequired;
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
  late final _previewText = ValueNotifier((_title.text, _tagline.text));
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
  final _edits = BadgeStudioEdits();
  bool get _ready => _selection != null || _seriesSource != null;
  bool get _busy => _creating || _generatingArtwork || _pickingCommunityImage;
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
  bool _allowJoin = false, _promote = false;
  bool _tonTestnet = false;
  String? _requestId, _generationId, _generationSignature;
  DateTime? _expiry;
  bool _dirty = false, _leaving = false, _pendingIssue = false;
  int _editVersion = 0;

  String _joinLink = '';
  List<CommunityBadgeCampaign> _campaigns = const [];
  BadgeArtworkSelection? _selection;
  CommunityBadgeArtworkDraft? get _selectedArtwork => _selection?.selected;

  String get _artworkSignature => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            _generationBrief,
            _communityElements.text.trim(),
            _communityImage?.digest,
            _mood,
            _material,
            _world,
            if (_mood == 'custom') _customMood.text.trim(),
            if (_material == 'custom') _customMaterial.text.trim(),
            if (_world == 'custom') _customWorld.text.trim(),
          ]),
        ),
      )
      .toString();

  Future<int> _verifyCurrentOwner([int? expectedUserId]) async {
    if (expectedUserId != null && widget.account.userId != expectedUserId) {
      throw const CommunityPassportException('account_changed');
    }
    await widget.account.requireOwner(widget.chatId);
    return widget.account.userId;
  }

  Future<String> _createInvite() async {
    final read = widget.account.query;
    final chat = await read({'@type': 'getChat', 'chat_id': widget.chatId});
    final type = chat.obj('type');
    final group = type?.int64('supergroup_id');
    bool approval = false;
    if (group != null) {
      final info = await read({
        '@type': 'getSupergroup',
        'supergroup_id': group,
      });
      final full = await read({
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': group,
      });
      approval =
          info.boolean('join_by_request') == true ||
          full.obj('invite_link')?.boolean('creates_join_request') == true;
    }
    final result = await read({
      '@type': 'createChatInviteLink',
      'chat_id': widget.chatId,
      'name': 'Navo Badge ${_requestId!.substring(0, 8)}',
      'expiration_date': (_expiry?.millisecondsSinceEpoch ?? 0) ~/ 1000,
      'member_limit': 0,
      'creates_join_request': approval,
    });
    final link = result.str('invite_link') ?? '';
    if (link.isEmpty) throw const CommunityPassportException('invite_failed');
    return link;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ai = widget.services.assistant(
      widget.account,
      context.read<SummaryController>(),
    );
    for (final controller in [
      _title,
      _tagline,
      _creativeBrief,
      _communityElements,
      _customMood,
      _customMaterial,
      _customWorld,
    ]) {
      listenForBadgeTextEdits(controller, () {
        if (controller == _title || controller == _tagline) {
          _previewText.value = (_title.text, _tagline.text);
        }
        _scheduleDraftSave();
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _operation++;
    WidgetsBinding.instance.removeObserver(this);
    _ai.dispose();
    _instruction.dispose();
    _previewText.dispose();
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

  late final BadgeAiSession _ai;
  BadgeModels? _models;
  final _instruction = TextEditingController();
  BadgeChangeHistory _history = BadgeChangeHistory();
  bool _editing = false, _reviewAudience = false, _restored = false;
  String? _aiError;
  String? _designPrompt, _designInput;
  String? _pendingSignature;
  CommunityBadgeReference? _pendingArt;
  bool _pendingReplacement = false;

  BadgeFields get _values => {
    BadgeStudioField.title: _title.text,
    BadgeStudioField.tagline: _tagline.text,
    BadgeStudioField.supply: _supply,
    BadgeStudioField.expiry: _expiresDays,
    BadgeStudioField.distribution: _isTargeted,
    BadgeStudioField.theme: _theme,
  };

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
    BadgeStudioField.distribution => tgText('领取方式', 'Claim method'),
    BadgeStudioField.theme => AppStrings.t(
      AppStringKeys.communityPassportStyle,
    ),
    BadgeStudioField.brief => tgText('设计描述', 'Design'),
  };

  void _manual(BadgeStudioField field) {
    _edits.mark(field);
    _history.manual(field);
    if (field == BadgeStudioField.distribution) _reviewAudience = false;
  }

  void _write(BadgeFields fields) {
    for (final entry in fields.entries) {
      final value = entry.value;
      switch (entry.key) {
        case BadgeStudioField.title:
          _title.text = value as String;
        case BadgeStudioField.tagline:
          _tagline.text = value as String;
        case BadgeStudioField.supply:
          _supply = value as int;
        case BadgeStudioField.expiry:
          _expiresDays = value as int;
        case BadgeStudioField.distribution:
          _isTargeted = value as bool;
          if (_isTargeted) _promote = false;
          _reviewAudience = false;
        case BadgeStudioField.theme:
          _theme = value as CommunityBadgeTheme;
        case BadgeStudioField.brief:
          break;
      }
    }
    _scheduleDraftSave();
  }

  String _explain(Object e) {
    if (e is CommunityPassportException) return _friendlyError(e);
    if (e is FormatException) {
      return switch (e.message) {
        'supply' => tgText(
          '请把发行数量设为 10 到 100000 枚。',
          'Choose a supply of 10 to 100,000.',
        ),
        'expiry' || 'expires_days' => tgText(
          '请填写有效天数或选择不限期。',
          'Choose valid days or no expiry.',
        ),
        'empty_edit' => tgText(
          '请说明要改的内容，例如「简介再短一点」。',
          'Specify a change, such as “Shorten the description”.',
        ),
        _ => tgText(
          'AI 返回的内容不完整，请调整描述或重试。',
          'Incomplete AI response. Rephrase or retry.',
        ),
      };
    }
    if (e is StateError) {
      if (e.message == 'ai_paused') {
        return tgText(
          'AI 请求已暂停。请在 AI 助手中恢复，或使用已有图片。',
          'AI is paused. Resume in the assistant or use existing artwork.',
        );
      }
      if (e.message == 'model_changed') {
        return tgText(
          '模型已变化，请核对后重试。',
          'Model changed. Check your selection and retry.',
        );
      }
      if ([
        'ai_in_use',
        'stale_ai_session',
        'ai_locked',
        'ai_not_ready',
      ].contains(e.message)) {
        return tgText(
          '当前账号的 AI 会话不可用，请稍后重试或手动编辑。',
          'AI session unavailable for this account. Retry or edit manually.',
        );
      }
    }
    if (e is AiGatewayException &&
        [AiErrorKind.auth, AiErrorKind.quota].contains(e.kind)) {
      return tgText(
        '请检查 AI 助手中的模型授权和可用额度。',
        'Check model access and quota in the assistant.',
      );
    }
    return tgText(
      '请求未完成，已保留当前内容。请检查模型或网络后重试。',
      'Request failed. Your work is kept. Check the model or connection.',
    );
  }

  Future<void> _refreshModels() async {
    final op = _operation;
    try {
      final models = await _ai.models();
      if (_current(op)) setState(() => _models = models);
    } catch (_) {
      // Manual imports and draft recovery must work without a model.
      if (_current(op)) setState(() => _models = null);
    }
  }

  Future<void> _configure(bool image) async {
    final op = _operation;
    try {
      final openProviders = await _ai.use((session, settings, s) async {
        final texts = TelegramRuntime.choices(settings);
        final pictures = BadgeAiSession.images(settings);
        if (!_current(op)) return false;
        final index = await showGlassSheet<int>(
          context: context,
          useSafeArea: true,
          showDragHandle: true,
          builder: (ctx) => ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(
                  image
                      ? tgText('选择图像模型', 'Choose image model')
                      : tgText('选择徽章文字模型', 'Choose badge text model'),
                ),
                subtitle: Text(
                  '${widget.account.name} · ${image ? tgText("AI 助手默认生图模型", "Assistant image default") : tgText("选择后启用 AI 文字助手", "Choosing enables text assistance")}',
                ),
              ),
              if (image)
                for (final (i, m) in pictures.indexed)
                  ListTile(
                    title: Text(m.spec.id),
                    subtitle: Text(m.provider.name),
                    onTap: () => Navigator.pop(ctx, i),
                  )
              else
                for (final (i, m) in texts.indexed)
                  ListTile(
                    title: Text(m.id),
                    subtitle: Text(m.label),
                    onTap: () => Navigator.pop(ctx, i),
                  ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text(tgText('配置 AI 服务商', 'Configure AI providers')),
                onTap: () => Navigator.pop(ctx, -1),
              ),
            ],
          ),
        );
        if (index == null || !_current(op)) return false;
        session.access.check();
        if (index < 0) return true;
        if (image) {
          final m = pictures[index];
          await settings.setCreationModel(CreationModelSlot.image, (
            providerKey: m.provider.id,
            modelId: m.spec.id,
          ));
        } else {
          final m = texts[index];
          if (s.telegram.defaultModel == null) await s.telegram.select(m);
          session.access.check();
          if (!_current(op)) return false;
          await s.telegram.select(m, task: TelegramTask.badge);
          session.access.check();
          if (_current(op)) s.enabled = true;
        }
        return false;
      });
      if (!_current(op)) return;
      if (openProviders) {
        final owner = await _ai.owner();
        if (!mounted || !_current(op)) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                BadgeProviderPage(owner: owner, account: widget.account),
          ),
        );
        if (!_current(op)) return;
        await _configure(image);
        return;
      }
      await _refreshModels();
      if (_current(op)) setState(() => _aiError = null);
    } catch (e) {
      if (_current(op)) setState(() => _aiError = _explain(e));
    }
  }

  Future<BadgeModels?> _checkedModels({
    required bool text,
    required bool image,
  }) async {
    final op = _operation;
    final shown = _models;
    final now = await _ai.models();
    if (!_current(op)) return null;
    setState(() => _models = now);
    if (image && now.image == null || text && now.text == null) {
      await _configure(image && now.image == null);
      return null;
    }
    if (shown == null || !now.sameAs(shown)) throw StateError('model_changed');
    return now;
  }

  Future<bool> _confirmPublic() => confirmDialog(
    context,
    title: tgText('改为公开领取？', 'Allow all members to claim?'),
    message: tgText(
      '包括新加入的成员都可以领取，不再限于指定账号。',
      'All community members, including new members, will be eligible.',
    ),
    confirmText: AppStrings.t('badgeDistribution_public'),
  );

  Future<void> _editWithAi() async {
    final request = _instruction.text.trim();
    if (_busy ||
        _editing ||
        request.isEmpty ||
        !_ready ||
        _draftSaveBlocked ||
        _pendingIssue) {
      return;
    }
    final op = ++_operation;
    final versions = _history.snapshot();
    final artAtStart = _selectedArtwork;
    final designAtStart = _artworkSignature;
    final initial = _values;
    setState(() {
      _editing = true;
      _aiError = null;
    });
    String? redraw;
    try {
      await _verifyCurrentOwner(_ownerId);
      if (!_current(op)) return;
      final models = await _checkedModels(text: true, image: false);
      if (models == null || !_current(op)) return;
      final proposal = await _ai.propose(
        model: models.text!,
        request: request,
        create: false,
        context: {
          'current': {
            for (final e in BadgeProposal.fieldNames.entries)
              e.key: switch (e.value) {
                BadgeStudioField.distribution =>
                  initial[e.value] == true ? 'targeted' : 'public',
                BadgeStudioField.theme =>
                  (initial[e.value] as CommunityBadgeTheme).presetId,
                _ => initial[e.value],
              },
          },
        },
      );
      if (!_current(op)) return;
      final fields = Map.of(proposal.fields);
      if (_isTargeted &&
          fields[BadgeStudioField.distribution] == false &&
          _history.unchanged(versions, BadgeStudioField.distribution) &&
          !await _confirmPublic()) {
        fields.remove(BadgeStudioField.distribution);
      }
      if (!_current(op)) return;
      final review =
          proposal.reviewAudience &&
          _history.unchanged(versions, BadgeStudioField.distribution);
      final patch = _history.apply(_values, fields, versions);
      if (proposal.art != null &&
          identical(_selectedArtwork, artAtStart) &&
          designAtStart == _artworkSignature) {
        if (_seriesSource == null) {
          redraw = proposal.art;
        } else {
          _aiError = tgText(
            '续发沿用原图。请新建徽章来修改图案。',
            'Editions reuse the original artwork. Start a new badge to redesign it.',
          );
        }
      }
      setState(() {
        if (patch.isNotEmpty) _write(patch);
        if (review) {
          _reviewAudience = true;
          _scheduleDraftSave();
        }
        if (patch.isEmpty && redraw == null) {
          _aiError ??= tgText(
            '没有可应用的修改，已保留手动编辑。',
            'No applicable changes. Manual edits were kept.',
          );
        }
        if (redraw == null &&
            patch.isNotEmpty &&
            _instruction.text.trim() == request) {
          _instruction.clear();
        }
      });
    } catch (e) {
      if (_current(op)) setState(() => _aiError = _explain(e));
    } finally {
      if (mounted && op == _operation) setState(() => _editing = false);
    }
    if (redraw != null && _current(op)) {
      await _generateArtwork(redraw: redraw);
      if (mounted &&
          _selectedArtwork != artAtStart &&
          _instruction.text.trim() == request) {
        _instruction.clear();
      }
    }
  }

  Future<CommunityBadgeReference?> _personalImage(
    bool Function() current, {
    String? redraw,
  }) async {
    final creating = !_ready && !_restored && _designInput != _artworkSignature;
    final models = await _checkedModels(text: creating, image: true);
    if (!current() || models == null) return null;
    CommunityBadgeReference? reference = _communityImage;
    if (redraw != null) {
      final url = _selectedArtwork!.url;
      final uri = Uri.parse(url);
      if (uri.scheme != 'https') throw const FormatException('artwork');
      final data = await NetworkAssetBundle(uri).load(url);
      if (!current()) return null;
      reference = await CommunityBadgeReference.prepare(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }
    if (!current()) return null;
    if (!models.supports(reference == null ? 0 : 1)) {
      if (!mounted) return null;
      final choice = await showNavoGlassActionSheet<int>(
        context: context,
        title: tgText('模型不支持当前参考图设置', 'Incompatible reference settings'),
        actions: [
          NavoGlassAction(
            label: tgText('切换图像模型', 'Switch image model'),
            value: 0,
          ),
          if (reference != null && models.supports(0))
            NavoGlassAction(
              label: tgText('不发送图片，重新创作', 'Recreate without sending the image'),
              value: 1,
            ),
        ],
      );
      if (!current() || choice == null) return null;
      if (choice == 0) {
        await _configure(true);
        return null;
      }
      reference = null;
    }
    if (_ready) {
      if (!mounted) return null;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(tgText('重新设计图案', 'Redesign artwork')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (reference != null)
                Image.memory(reference.bytes, width: 112, height: 112),
              Text(
                '${models.image}\n${redraw ?? _generationBrief}\n${reference == null ? tgText("仅发送描述，使用个人额度。", "Send the description using your quota.") : tgText("将发送上图和描述，使用个人额度。", "Send this image and description using your quota.")}',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                reference == null
                    ? tgText('重新创作', 'Redraw')
                    : tgText('用此图修改', 'Edit with this image'),
              ),
            ),
          ],
        ),
      );
      if (ok != true || !current()) return null;
    }
    if (creating) {
      final proposal = await _ai.propose(
        model: models.text!,
        request: _creativeBrief.text.trim(),
        create: true,
        context: {'community': widget.title, 'purpose': _purpose.name},
      );
      if (!current()) return null;
      final fields = Map.of(proposal.fields);
      if (_isTargeted &&
          fields[BadgeStudioField.distribution] == false &&
          !await _confirmPublic()) {
        fields.remove(BadgeStudioField.distribution);
      }
      if (!current()) return null;
      setState(() {
        _designInput = _artworkSignature;
        _designPrompt = proposal.art;
        _purpose = proposal.purpose!;
        _history.recommended
          ..clear()
          ..addAll(proposal.recommended.where(fields.containsKey));
        _write(fields);
        _reviewAudience = proposal.reviewAudience;
      });
    }
    final design =
        redraw ??
        (_designInput == _artworkSignature ? _designPrompt : null) ??
        _generationBrief;
    final prompt =
        'Create one square collectible badge, centered, no lettering. $design. ${_communityElements.text.trim()}. ${_mood == "custom" ? _customMood.text : _mood}, ${_material == "custom" ? _customMaterial.text : _material}, ${_world == "custom" ? _customWorld.text : _world}.';
    try {
      return await _ai.draw(models.imageId!, prompt, reference);
    } catch (e) {
      if (current()) {
        setState(
          () => _aiError = tgText(
            '图像请求未完成，可能已消耗额度。已保留文案，可以重试或使用已有图片。',
            'Image request incomplete. Quota may have been used. Retry or use existing artwork.',
          ),
        );
      }
      return null;
    }
  }

  Future<void> _generateArtwork({
    CommunityBadgeReference? upload,
    String? redraw,
    bool retry = false,
  }) async {
    final ownerId = _ownerId;
    if (_busy ||
        _editing ||
        _pendingIssue ||
        _draftSaveBlocked ||
        ownerId == null ||
        retry && _pendingArt == null ||
        !retry && upload == null && redraw == null && !_isCreativeBriefValid) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _generatingArtwork = true;
      _aiError = null;
    });
    final operation = ++_operation;
    final slot = widget.account.slot;
    final clientId = widget.account.client;
    try {
      final ownerToken = await OwnerSessionStore.token(ownerId);
      if (!mounted ||
          operation != _operation ||
          !badgeAccountCurrent(widget.account, slot, clientId)) {
        return;
      }
      if (ownerToken == null) {
        final bound = await widget.account.bind(context);
        if (!mounted || operation != _operation || bound != true) return;
      }
      await _verifyCurrentOwner(ownerId);
      if (operation != _operation ||
          !badgeAccountCurrent(widget.account, slot, clientId)) {
        return;
      }
      final signature = retry ? _pendingSignature! : _artworkSignature;
      bool current() =>
          mounted &&
          operation == _operation &&
          badgeAccountCurrent(widget.account, slot, clientId) &&
          _current(operation) &&
          (retry || signature == _artworkSignature);
      if (!mounted || !current()) return;
      if (upload == null && !retry) {
        try {
          await widget.services.check(widget.chatId, ownerId);
        } on CommunityPassportException catch (error) {
          if (mounted && current()) showToast(context, _friendlyError(error));
          return;
        } catch (_) {
          if (mounted && current()) {
            showToast(
              context,
              tgText(
                '未能验证社群所有权或上传服务，未调用图像模型。',
                'Could not verify ownership or upload service. No image request was made.',
              ),
            );
          }
          return;
        }
        if (!current()) return;
      }
      final art = retry
          ? _pendingArt
          : upload ?? await _personalImage(current, redraw: redraw);
      if (art == null || !current()) return;
      if (!retry && _ready) {
        if (!mounted) return;
        final use = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(tgText('选用新图案？', 'Use the new artwork?')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Image.network(
                        _selectedArtwork!.url,
                        height: 116,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Image.memory(art.bytes, height: 116)),
                  ],
                ),
                Text(
                  tgText(
                    '选用后保存到私有草稿。',
                    'Your selection will be saved in the private draft.',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tgText('保留原图', 'Keep original')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tgText('使用新图', 'Use new artwork')),
              ),
            ],
          ),
        );
        if (use != true || !current()) return;
      }
      if (art.digest != _pendingArt?.digest) _generationId = null;
      _pendingArt = art;
      _pendingSignature = signature;
      _pendingReplacement = _ready;
      if (_generationSignature != signature) {
        _generationSignature = signature;
        _generationId = null;
      }
      final job = await widget.services.upload(
        widget.chatId,
        ownerId,
        _generationId ??= _newUuid(),
        art.dataUrl,
      );
      if (!mounted ||
          operation != _operation ||
          !badgeAccountCurrent(widget.account, slot, clientId)) {
        return;
      }
      if (!current()) return;
      final result = BadgeArtworkSelection.fromJob(job, signature);
      if (result == null) {
        if (job.status == 'generating' || job.status == 'pending') {
          throw const CommunityPassportException('generation_in_progress');
        }
        throw const CommunityPassportException('generation_failed');
      }
      setState(() {
        _generationId = null;
        _pendingArt = null;
        _pendingSignature = null;
        _selection = result;
        _showArtEditorPanel = false;
        _showCreativeControls = false;
        _showArtworkOptions = false;
        _showIssueOptions = false;
      });
      if (_studioScroll.hasClients) _studioScroll.jumpTo(0);
      _scheduleDraftSave();
    } catch (error) {
      if (error is CommunityPassportException &&
          error.code == 'generation_failed') {
        _generationId = null;
      }
      if (_current(operation)) {
        setState(
          () => _aiError = _pendingArt != null
              ? tgText(
                  '图片上传未完成。可直接重试上传，无需重新生成。',
                  'Upload incomplete. Retry without regenerating.',
                )
              : _explain(error),
        );
      }
    } finally {
      if (mounted && operation == _operation) {
        setState(() => _generatingArtwork = false);
      }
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
      final draft = await widget.services.load(widget.chatId, ownerId);
      final campaigns = draft?.payload['series_source_id'] == null
          ? const <CommunityBadgeCampaign>[]
          : await CommunityPassportApi.owned(
              chatId: widget.chatId,
              ownerTgUserId: ownerId,
            );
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
      unawaited(_refreshModels());
      if (widget.nextEdition != null) {
        await _nextEdition(widget.nextEdition!);
      }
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
    final value = draft.payload;
    _draftRevision = draft.revision;
    _history = BadgeChangeHistory();
    _restored =
        value['assistant_version'] != 1 || value['preserve_settings'] == true;
    _allowJoin = false;
    _promote = false;
    _joinLink = '';
    _requestId = null;
    _selection = null;
    _reviewAudience = value['review_audience'] == true;
    _designInput = value['design_input'] as String?;
    _designPrompt = value['design_prompt'] as String?;
    final recommendations = value['recommended'];
    if (recommendations is List) {
      _history.recommended.addAll(
        BadgeStudioField.values.where((f) => recommendations.contains(f.name)),
      );
    }
    _edits.restore(value['edited_fields']);
    _creativeBrief.text = '${value['brief'] ?? ''}';
    _purpose = CommunityBadgePurpose.values.firstWhere(
      (v) => v.name == value['purpose'],
      orElse: () => CommunityBadgePurpose.custom,
    );
    _isTargeted = value['distribution'] == 'targeted';
    _tonTestnet = value['ton_testnet'] == true;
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
      final job = CommunityBadgeArtworkJob(
        id: jobId,
        status: 'completed',
        drafts: drafts,
      );
      final selectedId = '${value['selected_artwork_id'] ?? ''}';
      if (value['classic_artwork'] != true && _seriesSource == null) {
        _selection = BadgeArtworkSelection.fromJob(
          job,
          value['artwork_signature'] as String? ?? _artworkSignature,
          selectedId: selectedId,
        );
      }
    }
    _showArtworkOptions =
        _communityImage != null || _communityElements.text.isNotEmpty;
  }

  Map<String, dynamic> _draftPayload() => {
    'assistant_version': 1,
    if (_restored) 'preserve_settings': true,
    if (_designInput != null) 'design_input': _designInput,
    if (_designPrompt != null) 'design_prompt': _designPrompt,
    if (_reviewAudience) 'review_audience': true,
    'recommended': _history.recommended.map((e) => e.name).toList(),
    'edited_fields': _edits.toJson(),
    if (_tonTestnet) 'ton_testnet': true,
    'artwork_signature': _selection?.signature,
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
    _dirty = true;
    _editVersion++;
    _requestId = null;
    _joinLink = '';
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
    _savingDraft = true;
    _draftIdle = Completer<void>();
    try {
      final saved = await widget.services.save(
        widget.chatId,
        ownerId,
        _draftRevision,
        _ready ? 1 : 0,
        _draftPayload(),
      );
      if (mounted) {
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
            '图片尚未上传，离开后需要重新选择或生成。',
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

  Future<void> _reloadConflict() async {
    if (_editing || _busy || _pendingIssue) return;
    try {
      final remote = await widget.services.load(
        widget.chatId,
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
              chatId: widget.chatId,
              ownerTgUserId: widget.account.userId,
            );
      if (!mounted || !widget.account.valid) return;
      setState(() {
        _loading = true;
        _campaigns = campaigns;
        _dirty = false;
        _pendingArt = null;
        _aiError = null;
        _instruction.clear();
        _restoreDraft(remote);
        _draftSaveBlocked = false;
        _loading = false;
      });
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
        chatId: widget.chatId,
        ownerTgUserId: ownerId,
      );
      widget.onDraftChanged?.call(null);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _create() async {
    final ownerId = _ownerId;
    if (_busy ||
        _editing ||
        _reviewAudience ||
        _pendingArt != null ||
        _leaving ||
        ownerId == null ||
        _title.text.trim().isEmpty ||
        !_ready) {
      if (mounted && _selectedArtwork == null && _seriesSource == null) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityBadgeArtworkRequired),
        );
      }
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
    if (_requestId == null) {
      _requestId = _newUuid();
      _expiry = _expiresDays == 0
          ? null
          : DateTime.now().add(Duration(days: _expiresDays));
    }
    final issue = (
      title: _title.text.trim(),
      tagline: _tagline.text.trim(),
      theme: _theme,
      supply: _supply,
      purpose: _purpose,
      targeted: _isTargeted,
      tonTestnet: _tonTestnet,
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
      final current = await BadgeCommunity.read(
        widget.account.query,
        widget.chatId,
      );
      if (current == null ||
          current.username != widget.username ||
          current.channel != widget.isChannel) {
        throw const CommunityPassportException('owner_required');
      }
      if (_draftSaveBlocked) {
        throw const CommunityPassportException('draft_conflict');
      }
      if (_allowJoin && _joinLink.isEmpty) {
        try {
          _joinLink = await _createInvite();
        } catch (_) {
          throw const CommunityPassportException('invite_failed');
        }
      }
      if (!mounted || operation != _operation) return;
      _pendingIssue = true;
      final campaign = await CommunityPassportApi.issueStudioDraft(
        requestId: _requestId!,
        allowJoin: _allowJoin,
        promote: _promote && _allowJoin && !issue.targeted && !issue.tonTestnet,
        tonTestnet: issue.tonTestnet,
        draftRevision: _draftRevision,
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
        joinLink: _allowJoin ? _joinLink : '',
        purpose: issue.purpose,
        isTargeted: issue.targeted,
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
              'artwork_unavailable',
              'artwork_required',
              'series_unavailable',
              'issue_conflict',
              'issue_abandoned',
              'owner_required',
            }.contains(error.code);
        try {
          final committed = await _resolveIssue(abandon: rejected);
          if (committed != null && mounted) {
            await _published(committed);
            return;
          }
        } catch (_) {
          // Never revoke an invitation while the transaction outcome is unknown.
        }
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
      chatId: widget.chatId,
      owner: account.userId,
      requestId: _requestId!,
      abandon: abandon,
    );
    if (campaign == null && abandon) {
      if (_joinLink.isNotEmpty) {
        await account.query({
          '@type': 'revokeChatInviteLink',
          'chat_id': widget.chatId,
          'invite_link': _joinLink,
        });
      }
      _joinLink = '';
      _pendingIssue = false;
      _requestId = null;
    }
    return campaign;
  }

  Future<void> _published(CommunityBadgeCampaign campaign) async {
    widget.account.check();
    _dirty = false;
    _pendingIssue = false;
    _requestId = null;
    _joinLink = '';
    _allowJoin = false;
    _promote = false;
    _tonTestnet = false;
    widget.onReloadRequired?.call();
    CommunityBadgeCatalog.changed(widget.chatId);
    _draftRevision = 0;
    setState(() {
      _creating = false;
      _selection = null;
      _seriesSource = null;
      _history = BadgeChangeHistory();
      _designInput = null;
      _designPrompt = null;
      _restored = false;
      _reviewAudience = false;
      _instruction.clear();
      _showIssueOptions = false;
    });
    if (campaign.awaitingTestnetIssue) {
      CommunityBadgeCampaign? active;
      try {
        active = await completeTestnetIssue(context, widget.account, campaign);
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

  String get _generationBrief => _creativeBrief.text.trim();

  void _applyPurpose(CommunityBadgePurpose purpose) {
    if (purpose == _purpose && _creativeBrief.text.trim().isNotEmpty) return;
    setState(() {
      _designInput = null;
      _designPrompt = null;
      _aiError = null;
      _setPurposeTemplate(purpose);
      if (_creativeBrief.text.trim().isEmpty) {
        _creativeBrief.text = badgePurposeTemplate(purpose, widget.title).brief;
      }
    });
    _scheduleDraftSave();
  }

  void _setPurposeTemplate(CommunityBadgePurpose purpose) {
    _purpose = purpose;
    final template = _edits.template(
      purpose,
      widget.title,
      targeted: _isTargeted,
    );
    if (template.title != null) _title.text = template.title!;
    if (template.tagline != null) _tagline.text = template.tagline!;
    if (template.brief != null) _creativeBrief.text = template.brief!;
    _isTargeted = _edits.edited(BadgeStudioField.distribution)
        ? template.targeted
        : purpose == CommunityBadgePurpose.contribution;
    if (_isTargeted) _promote = false;
    _showArtworkOptions =
        _communityImage != null || _communityElements.text.isNotEmpty;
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
        _allowJoin = false;
        _promote = false;
        _history = BadgeChangeHistory();
        _restored = true;
        _designPrompt = null;
        _designInput = null;
        _instruction.clear();
        _reviewAudience = false;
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
        _selection = null;
        _edits.restore(null);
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

  Future<void> _pickCommunityImage({bool finished = false}) async {
    if (_busy ||
        _editing ||
        _pendingIssue ||
        _draftSaveBlocked ||
        _pendingArt != null) {
      return;
    }
    setState(() => _pickingCommunityImage = true);
    final slot = widget.account.slot;
    final client = widget.account.client;
    final operation = _operation;
    bool current() =>
        mounted &&
        operation == _operation &&
        badgeAccountCurrent(widget.account, slot, client);
    try {
      final source = finished
          ? await showNavoGlassActionSheet<BadgeImageSource>(
              context: context,
              title: tgText('使用已有图片', 'Use existing artwork'),
              message: tgText(
                '选择后保存到私有草稿，无需生图。不会发送给 AI。',
                'Save to your private draft without sending the image to AI.',
              ),
              actions: [
                if (!isDesktopPlatform)
                  NavoGlassAction(
                    label: tgText('从相册选择', 'Photo library'),
                    value: BadgeImageSource.gallery,
                  ),
                NavoGlassAction(
                  label: tgText('从文件选择', 'Files'),
                  value: BadgeImageSource.file,
                ),
                NavoGlassAction(
                  label: tgText('AI 助手素材库', 'AI creations'),
                  value: BadgeImageSource.library,
                ),
              ],
            )
          : isDesktopPlatform
          ? BadgeImageSource.file
          : BadgeImageSource.gallery;
      if (source == null || !current()) return;
      if (!mounted) return;
      final image = await widget.services.choose(context, source, _ai, current);
      if (image == null) return;
      if (!current()) return;
      if (finished) {
        setState(() => _pickingCommunityImage = false);
        await _generateArtwork(upload: image);
        return;
      }
      setState(() => _communityImage = image);
      _scheduleDraftSave();
    } catch (e) {
      if (mounted && current()) {
        showToast(
          context,
          e is StateError
              ? _explain(e)
              : AppStrings.t('badgeCommunityImageInvalid'),
        );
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
            borderRadius: BorderRadius.circular(AppRadius.control),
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
                icon: const Icon(NavoGlyph.xmark),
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
      _label(tgText("快捷用途", "Quick starts")),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final purpose in const [
            CommunityBadgePurpose.event,
            CommunityBadgePurpose.founding,
            CommunityBadgePurpose.anniversary,
            CommunityBadgePurpose.contribution,
          ])
            ChoiceChip(
              avatar: Icon(switch (purpose) {
                CommunityBadgePurpose.event => Icons.celebration_outlined,
                CommunityBadgePurpose.founding => Icons.flag_outlined,
                CommunityBadgePurpose.anniversary => Icons.cake_outlined,
                CommunityBadgePurpose.contribution =>
                  Icons.volunteer_activism_outlined,
                CommunityBadgePurpose.custom => Icons.edit_outlined,
              }, size: 17),
              label: Text(badgePurposeLabel(purpose)),
              selected: _purpose == purpose,
              onSelected: _busy ? null : (_) => _applyPurpose(purpose),
            ),
        ],
      ),
    ],
  );

  Widget _distributionControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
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
              onSelected: (_) async {
                if (!targeted && _isTargeted && !await _confirmPublic()) return;
                if (!mounted || _pendingIssue || _creating) return;
                _manual(BadgeStudioField.distribution);
                setState(() {
                  _expandedSetting = null;
                  _isTargeted = targeted;
                  if (targeted) _promote = false;
                });
                _scheduleDraftSave();
              },
            ),
        ],
      ),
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
      _manual(BadgeStudioField.theme);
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
      _manual(BadgeStudioField.theme);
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
        _manual(BadgeStudioField.theme);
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

  Widget _modelRow(bool image) {
    final m = _models;
    final label = image
        ? m?.image
        : m?.text == null
        ? null
        : displayModel(m!.text);
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: _busy || _editing ? null : () => _configure(image),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(
              image ? Icons.image_outlined : Icons.auto_awesome_outlined,
              size: 18,
              color: context.colors.action,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label ??
                    (image
                        ? tgText('配置图像模型', 'Configure image model')
                        : tgText('配置文字助手', 'Configure text assistant')),
                style: AppTextStyle.footnote(context.colors.textSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _status() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_aiError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _aiError!,
              style: AppTextStyle.footnote(context.colors.danger),
            ),
          ),
        if (_pendingArt != null && !_generatingArtwork) ...[
          Center(child: Image.memory(_pendingArt!.bytes, height: 100)),
          NavoGlassButton(
            prominent: true,
            onPressed: () => _generateArtwork(retry: true),
            label: tgText('重试上传', 'Retry upload'),
          ),
          TextButton(
            onPressed: () => setState(() {
              _pendingArt = null;
              _generationId = null;
              _aiError = null;
            }),
            child: Text(
              _pendingReplacement
                  ? tgText('保留原图', 'Keep original')
                  : tgText('放弃这张图片', 'Discard image'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _generationButton() {
    final blocked = _busy || _editing || _pendingArt != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_ready) ...[
          _status(),
          if (!_restored && _designInput != _artworkSignature) _modelRow(false),
          _modelRow(true),
          Text(
            _communityImage == null
                ? tgText(
                    '使用个人额度，发送社群名称和创作描述。生成的图案将保存到私有草稿。',
                    'Uses your quota and sends the community name and description. Artwork is saved privately.',
                  )
                : tgText(
                    '使用个人额度，发送社群名称、描述和参考图。生成的图案将保存到私有草稿。',
                    'Uses your quota and sends the community name, description and reference image. Artwork is saved privately.',
                  ),
            style: AppTextStyle.caption(context.colors.textSecondary),
          ),
        ],
        const SizedBox(height: 12),
        NavoGlassButton(
          onPressed: blocked || !_isCreativeBriefValid
              ? null
              : _generateArtwork,
          prominent: !_ready,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: _generatingArtwork
              ? tgText('处理中…', 'Working…')
              : _ready
              ? tgText('按描述重新创作', 'Redraw from description')
              : _designInput == _artworkSignature
              ? tgText('继续生成图案', 'Resume artwork')
              : tgText('AI 生成徽章', 'Generate badge'),
        ),
        if (!_ready)
          TextButton.icon(
            onPressed: blocked
                ? null
                : () => _pickCommunityImage(finished: true),
            icon: const Icon(Icons.photo_outlined),
            label: Text(tgText('使用已有图片', 'Use existing artwork')),
          ),
      ],
    );
  }

  Widget _editBar() {
    final changed = _history.undoable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _status(),
        if (changed.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Text(
                  '${tgText("已修改", "Updated")} ${changed.map(_fieldLabel).join(" · ")}',
                  style: AppTextStyle.footnote(context.colors.textSecondary),
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.undo, size: 16),
                onPressed: _editing
                    ? null
                    : () => setState(() => _write(_history.undo())),
                label: Text(tgText('撤销', 'Undo')),
              ),
            ],
          ),
        _modelRow(false),
        TextField(
          controller: _instruction,
          minLines: 1,
          maxLines: 4,
          maxLength: 400,
          decoration: _inputDecoration(context).copyWith(
            hintText: tgText('告诉 AI 你想修改什么…', 'Ask AI for a change…'),
            suffixIcon: _editing
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: tgText('应用修改', 'Apply changes'),
                    onPressed: _pendingArt == null ? _editWithAi : null,
                    icon: Icon(
                      Icons.arrow_circle_up_rounded,
                      color: context.colors.action,
                      size: 30,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          tgText(
            '将发送指令和当前文案、发行设置，使用个人额度。改图前会另行确认。',
            'Sends the instruction, current text and settings using your quota. Image edits require confirmation.',
          ),
          style: AppTextStyle.caption(context.colors.textSecondary),
        ),
      ],
    );
  }

  bool get _artworkChanged =>
      _selection != null && _selection!.signature != _artworkSignature;

  Widget _copyFields() {
    final empty = _title.text.trim().isEmpty;
    return Column(
      children: [
        TextField(
          controller: _title,
          onChanged: (value) {
            final undo = _history.undoable.contains(BadgeStudioField.title);
            _manual(BadgeStudioField.title);
            if (undo || empty != value.trim().isEmpty) setState(() {});
          },
          maxLength: 32,
          decoration: _inputDecoration(context).copyWith(
            labelText: _fieldLabel(BadgeStudioField.title),
            errorText: empty ? AppStrings.t('badgeNameRequired') : null,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tagline,
          onChanged: (_) {
            final undo = _history.undoable.contains(BadgeStudioField.tagline);
            _manual(BadgeStudioField.tagline);
            if (undo) setState(() {});
          },
          minLines: 1,
          maxLines: 3,
          maxLength: 80,
          decoration: _inputDecoration(
            context,
          ).copyWith(labelText: _fieldLabel(BadgeStudioField.tagline)),
        ),
      ],
    );
  }

  Widget _designControls(BuildContext context, bool changed) {
    final valid = _isCreativeBriefValid;
    void updateBrief() {
      if (valid != _isCreativeBriefValid ||
          changed != _artworkChanged ||
          _designInput != null) {
        setState(() {});
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_ready) ...[
          _label(tgText('想制作什么样的徽章？', 'Describe your badge')),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _creativeBrief,
          minLines: 3,
          maxLines: 6,
          maxLength: 400,
          onChanged: (_) {
            _manual(BadgeStudioField.brief);
            updateBrief();
          },
          decoration: _inputDecoration(context).copyWith(
            hintText: tgText(
              '例如，给群成立一周年做一枚金色徽章，限量 500 枚。',
              'A gold first anniversary badge for our group, limited to 500.',
            ),
            errorText: !valid && _creativeBrief.text.trim().isNotEmpty
                ? AppStrings.t(AppStringKeys.communityPassportAiBriefRequired)
                : null,
          ),
        ),
        if (!_ready) ...[const SizedBox(height: 16), _purposeControls()],
        NavigationRow(
          showChevron: false,
          padding: EdgeInsets.zero,
          leading: const Icon(NavoGlyph.sliders),
          title: Text(AppStrings.t('badgeArtworkOptions')),
          trailing: Icon(
            _showArtworkOptions ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
          ),
          onTap: () =>
              setState(() => _showArtworkOptions = !_showArtworkOptions),
        ),
        if (_showArtworkOptions) ...[
          TextField(
            controller: _communityElements,
            maxLength: 60,
            onChanged: (_) => updateBrief(),
            decoration: _inputDecoration(context).copyWith(
              labelText: AppStrings.t('badgeDetails'),
              hintText: AppStrings.t('badgeDetailsHint'),
            ),
          ),
          const SizedBox(height: 12),
          _communityImageControls(),
          const SizedBox(height: 14),
          NavigationRow(
            showChevron: false,
            padding: EdgeInsets.zero,
            minHeight: 64,
            leading: const Icon(NavoGlyph.sliders),
            title: Text(AppStrings.t(AppStringKeys.communityPassportAiArtwork)),
            subtitle: Text(
              AppStrings.t(AppStringKeys.communityPassportAiSummary, {
                'value1': _mood == 'custom'
                    ? _customMood.text
                    : _aiOptionLabel(_mood),
                'value2': _material == 'custom'
                    ? _customMaterial.text
                    : _aiOptionLabel(_material),
                'value3': _world == 'custom'
                    ? _customWorld.text
                    : _aiOptionLabel(_world),
              }),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Icon(
              _showCreativeControls
                  ? NavoGlyph.chevronUp
                  : NavoGlyph.chevronDown,
            ),
            onTap: () =>
                setState(() => _showCreativeControls = !_showCreativeControls),
          ),
          if (_showCreativeControls) ...[
            const SizedBox(height: 14),
            _aiSectionHeader(
              context,
              AppStrings.t(AppStringKeys.communityPassportAiMoodTitle),
              AppStrings.t(AppStringKeys.communityPassportAiMoodHelp),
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
              onMore: () => setState(() => _showMoreMood = !_showMoreMood),
              onCustom: () =>
                  _editCustomDimension(_customMood, (value) => _mood = value),
            ),
            const SizedBox(height: 8),
            _aiSectionHeader(
              context,
              AppStrings.t(AppStringKeys.communityPassportAiMaterialTitle),
              AppStrings.t(AppStringKeys.communityPassportAiMaterialHelp),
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
              onMore: () =>
                  setState(() => _showMoreMaterial = !_showMoreMaterial),
              onCustom: () => _editCustomDimension(
                _customMaterial,
                (value) => _material = value,
              ),
            ),
            const SizedBox(height: 8),
            _aiSectionHeader(
              context,
              AppStrings.t(AppStringKeys.communityPassportAiWorldTitle),
              AppStrings.t(AppStringKeys.communityPassportAiWorldHelp),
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
              onMore: () => setState(() => _showMoreWorld = !_showMoreWorld),
              onCustom: () =>
                  _editCustomDimension(_customWorld, (value) => _world = value),
            ),
          ],
        ],

        _generationButton(),
      ],
    );
  }

  Future<void> _number(BadgeStudioField field) async {
    final supply = field == BadgeStudioField.supply;
    final bound = supply ? '10 – 100000' : '1 – 36500';
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_fieldLabel(field)),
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
                    return n != null &&
                            n > 0 &&
                            BadgeProposal.validNumber(field, n)
                        ? null
                        : bound;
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
      _chooseNumber(field, result);
    }
  }

  void _chooseNumber(BadgeStudioField field, int value) {
    setState(() {
      _manual(field);
      _expandedSetting = null;
      _write({field: value});
    });
  }

  BadgeStudioField? _expandedSetting;

  Widget _settingRow(BadgeStudioField field) {
    final supply = field == BadgeStudioField.supply;
    final audience = field == BadgeStudioField.distribution;
    final current = supply ? _supply : _expiresDays;
    final presets = supply ? const [100, 500, 1000, 5000] : const [7, 30, 0];
    String label(int n) => supply
        ? '$n'
        : n == 0
        ? AppStrings.t(AppStringKeys.communityPassportNever)
        : AppStrings.t(AppStringKeys.communityPassportDays, {'value1': n});
    final value = audience
        ? AppStrings.t(
            _isTargeted
                ? 'badgeDistribution_targeted'
                : 'badgeDistribution_public',
          )
        : supply
        ? tgText('$current 枚', '$current badges')
        : label(current);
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
                Expanded(child: _settingTitle(field)),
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
                          selected: current == n,
                          onSelected: (_) => _chooseNumber(field, n),
                        ),
                      ChoiceChip(
                        avatar: const Icon(Icons.edit_outlined, size: 15),
                        label: Text(tgText('自定义', 'Custom')),
                        selected: !presets.contains(current),
                        onSelected: (_) => _number(field),
                      ),
                    ],
                  ),
          ),
        Divider(height: 1, color: context.colors.divider),
      ],
    );
  }

  Widget _settingTitle(BadgeStudioField field) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _label(_fieldLabel(field)),
      if (_history.recommended.contains(field))
        Text(
          tgText('AI 推荐', 'Suggested'),
          style: AppTextStyle.caption(context.colors.action),
        ),
    ],
  );
  Widget _issueControls(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _settingRow(BadgeStudioField.supply),
        _settingRow(BadgeStudioField.expiry),
        _settingRow(BadgeStudioField.distribution),
        if (_reviewAudience)
          Text(
            tgText(
              '请点选领取方式。系统不能按入群顺序或活跃度自动选人。',
              'Choose a claim method. Join order and activity cannot be filtered automatically.',
            ),
            style: AppTextStyle.footnote(c.danger),
          ),
        NavigationRow(
          showChevron: false,
          padding: EdgeInsets.zero,
          leading: const Icon(NavoGlyph.sliders),
          title: Text(tgText('更多设置', 'More settings')),
          trailing: Icon(
            _showIssueOptions ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
          ),
          onTap: () => setState(() => _showIssueOptions = !_showIssueOptions),
        ),
        if (_showIssueOptions) ...[
          if (badgeTestnetOrigin != null || _tonTestnet)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                badgeTonText(
                  '可升级为 NFT · TON 测试网',
                  'Optional NFT · TON testnet',
                ),
              ),
              subtitle: Text(
                badgeTestnetOrigin == null
                    ? badgeTonText(
                        '此版本未启用测试网。请关闭此选项后发行普通徽章。',
                        'Testnet is unavailable. Turn off to issue a regular badge.',
                      )
                    : badgeTonText(
                        '发行预付 0.15 测试 TON，另付网络费。名称与图案公开，领取免费。下一步设置升级价格，创建者分得 $badgeCreatorPercent%。',
                        'Issuing sends 0.15 test coins plus network fees. Public name and art. Claims stay free. Set the upgrade price next and receive $badgeCreatorPercent%.',
                      ),
              ),
              value: _tonTestnet,
              onChanged: _creating
                  ? null
                  : (v) {
                      setState(() {
                        _tonTestnet = v;
                        if (v) _promote = false;
                      });
                      _scheduleDraftSave();
                    },
            ),
          if (widget.username.isEmpty) ...[
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(AppStrings.t('badgeJoin')),
              subtitle: Text(AppStrings.t('badgeJoinHint')),
              value: _allowJoin,
              onChanged: (v) {
                setState(() {
                  _allowJoin = v;
                  if (!v) _promote = false;
                });
                _scheduleDraftSave();
              },
            ),
            if (_allowJoin && !_isTargeted && !_tonTestnet)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(AppStrings.t('badgePromote')),
                subtitle: Text(AppStrings.t('badgePromoteHint')),
                value: _promote,
                onChanged: (v) {
                  setState(() => _promote = v);
                  _scheduleDraftSave();
                },
              ),
          ],
          _label(AppStrings.t(AppStringKeys.communityPassportStyle)),
          const SizedBox(height: 4),
          Text(
            AppStrings.t(AppStringKeys.communityPassportStyleHelp),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          const SizedBox(height: 10),
          _ThemePresetGrid(
            selected: _theme.presetId,
            onSelected: (theme) {
              setState(() {
                _manual(BadgeStudioField.theme);
                _theme = theme;
              });
              _scheduleDraftSave();
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.colorize_rounded, size: 17),
                label: Text(
                  AppStrings.t(AppStringKeys.communityPassportThemeFromArtwork),
                ),
                onPressed: _selectedArtwork == null
                    ? null
                    : _extractThemeFromArtwork,
              ),
              ActionChip(
                avatar: const Icon(Icons.palette_outlined, size: 17),
                label: Text(
                  AppStrings.t(AppStringKeys.communityPassportThemeCustom),
                ),
                onPressed: _editThemeColors,
              ),
              ActionChip(
                avatar: const Icon(Icons.casino_outlined, size: 17),
                label: Text(
                  AppStrings.t(AppStringKeys.communityPassportThemeSurprise),
                ),
                onPressed: _surpriseTheme,
              ),
            ],
          ),
          const SizedBox(height: 12),
          NavigationRow(
            showChevron: false,
            padding: EdgeInsets.zero,
            leading: const Icon(NavoGlyph.sliders),
            title: Text(
              AppStrings.t(AppStringKeys.communityPassportThemeCustom),
            ),
            subtitle: Text(
              '${_theme.angle.round()}° · ${_patternLabel(_theme.pattern)}',
            ),
            trailing: Icon(
              _showThemeControls ? NavoGlyph.chevronUp : NavoGlyph.chevronDown,
            ),
            onTap: () =>
                setState(() => _showThemeControls = !_showThemeControls),
          ),
          if (_showThemeControls) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(AppStrings.t(AppStringKeys.communityPassportThemeAngle)),
                Expanded(
                  child: NavoGlassSlider(
                    value: _theme.angle,
                    max: 360,
                    divisions: 24,
                    label: '${_theme.angle.round()}°',
                    onChanged: (value) => setState(() {
                      _manual(BadgeStudioField.theme);
                      _theme = _theme.copyWith(
                        presetId: 'custom',
                        angle: value,
                      );
                    }),
                    onChangeEnd: (_) => _scheduleDraftSave(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _label(AppStrings.t(AppStringKeys.communityPassportThemePattern)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final pattern in CommunityBadgePattern.values)
                  ChoiceChip(
                    label: Text(_patternLabel(pattern)),
                    selected: _theme.pattern == pattern,
                    onSelected: (_) {
                      _manual(BadgeStudioField.theme);
                      setState(
                        () => _theme = _theme.copyWith(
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
                  AppStrings.t(AppStringKeys.communityPassportThemeIntensity),
                ),
                Expanded(
                  child: NavoGlassSlider(
                    value: _theme.intensity,
                    max: .35,
                    divisions: 7,
                    onChanged: (value) => setState(() {
                      _manual(BadgeStudioField.theme);
                      _theme = _theme.copyWith(
                        presetId: 'custom',
                        intensity: value,
                      );
                    }),
                    onChangeEnd: (_) => _scheduleDraftSave(),
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  bool _showArtEditorPanel = false;
  void _showArtEditor() =>
      setState(() => _showArtEditorPanel = !_showArtEditorPanel);

  Widget _result(BuildContext context, bool changed) {
    final c = context.colors;
    final selection = _selection;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: SizedBox(
            width: MediaQuery.sizeOf(context).width < 600 ? 200 : 248,
            child: FittedBox(
              child: ListenableBuilder(
                listenable: _previewText,
                builder: (_, _) =>
                    CommunityBadgeCard(campaign: _previewCampaign),
              ),
            ),
          ),
        ),
        if (selection != null && selection.job.drafts.length > 1) ...[
          const SizedBox(height: 16),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: BadgeArtworkPicker(
                selection: selection,
                onSelected: (chosen) {
                  setState(() => _selection = chosen);
                  _scheduleDraftSave();
                },
              ),
            ),
          ),
        ],
        if (selection != null) ...[
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                  label: Text(tgText('修改图案', 'Edit artwork')),
                  onPressed: _editing || _pendingArt != null
                      ? null
                      : _showArtEditor,
                ),
                TextButton.icon(
                  icon: const Icon(Icons.photo_outlined, size: 17),
                  label: Text(tgText('更换图片', 'Replace image')),
                  onPressed: _editing || _pendingArt != null
                      ? null
                      : () => _pickCommunityImage(finished: true),
                ),
              ],
            ),
          ),
          if (changed)
            Text(
              AppStrings.t('badgeUnapplied'),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          if (_showArtEditorPanel) ...[
            _modelRow(true),
            _designControls(context, changed),
            const SizedBox(height: 16),
          ],
        ],
        const SizedBox(height: 12),
        _copyFields(),
        const SizedBox(height: 18),
        _issueControls(context),
        const SizedBox(height: 12),
        _editBar(),
        const SizedBox(height: 16),
        Text(
          '${widget.account.name} · ${widget.title}',
          textAlign: TextAlign.center,
          style: AppTextStyle.footnote(c.textPrimary),
        ),
        if (_tonTestnet || _allowJoin || _promote)
          Text(
            [
              if (_tonTestnet) 'TON Testnet',
              if (_allowJoin) AppStrings.t('badgeJoin'),
              if (_promote) tgText('免费推广', 'Promotion'),
            ].join(' · '),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        const SizedBox(height: 6),
        Text(
          AppStrings.t(
            _isTargeted
                ? 'badgeLockTargeted'
                : widget.username.isEmpty && !_promote
                ? 'badgeLockPrivate'
                : 'badgeLockPublic',
          ),
          textAlign: TextAlign.center,
          style: AppTextStyle.footnote(c.textSecondary),
        ),
        const SizedBox(height: 8),
        NavoGlassButton(
          height: 50,
          prominent: true,
          onPressed:
              (_tonTestnet && badgeTestnetOrigin == null) ||
                  _editing ||
                  _pendingArt != null ||
                  _reviewAudience ||
                  _draftSaveBlocked ||
                  _creating ||
                  _generatingArtwork ||
                  _title.text.trim().isEmpty
              ? null
              : _create,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _tonTestnet && !_creating
                  ? badgeTonText('继续到测试网钱包', 'Continue to testnet wallet')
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

        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeSlot = context.select<SummaryController, int>(
      (s) => s.accountScope.slot,
    );
    if (activeSlot != widget.account.slot || !widget.account.valid) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Text(
            AppStrings.t(AppStringKeys.communityPassportAccountChanged),
          ),
        ),
      );
    }
    final changed = _artworkChanged;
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
              NavHeader(
                title: AppStrings.t(_ready ? 'badgePreview' : 'badgeDesign'),
                onBack: _leave,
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
                                _BadgeSteps(
                                  step: _ready ? 3 : 2,
                                  subtitle:
                                      '${widget.account.name} · ${widget.title}',
                                ),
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
                                              if (_ready)
                                                _result(context, changed),
                                              if (!_ready)
                                                _designControls(
                                                  context,
                                                  changed,
                                                ),
                                              if (_ready) ...[
                                                const SizedBox(height: 16),
                                                Text(
                                                  AppStrings.t('badgePrivacy'),
                                                  textAlign: TextAlign.center,
                                                  style: AppTextStyle.footnote(
                                                    c.textTertiary,
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                Center(
                                                  child: TextButton(
                                                    onPressed: _editing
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

  bool get _isCreativeBriefValid {
    final brief = _creativeBrief.text.trim();
    final title = widget.title.trim();
    return brief.characters.length >= 2 &&
        brief.toLowerCase() != title.toLowerCase();
  }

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
          avatar: const Icon(NavoGlyph.wandMagicSparkles, size: 16),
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
            expanded ? NavoGlyph.chevronUp : NavoGlyph.plus,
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
          avatar: const Icon(NavoGlyph.pen, size: 16),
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
            borderRadius: BorderRadius.circular(AppRadius.card),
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
                  borderRadius: BorderRadius.circular(AppRadius.control),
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
                borderRadius: BorderRadius.circular(AppRadius.control),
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
            labelText: 'HEX',
            counterText: '',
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
          borderRadius: BorderRadius.circular(AppRadius.control),
          onTap: () => _selectColor(index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            decoration: BoxDecoration(
              color: selected
                  ? context.colors.linkBlue.withValues(alpha: .12)
                  : context.colors.groupedBackground,
              borderRadius: BorderRadius.circular(AppRadius.control),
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
                          NavoGlyph.check,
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
            borderRadius: BorderRadius.circular(AppRadius.control),
            onTap: () => onSelected(theme),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: theme.colors.map(_colorFromHex).toList(),
                ),
                borderRadius: BorderRadius.circular(AppRadius.control),
                border: Border.all(
                  color: selected == theme.presetId
                      ? Colors.white
                      : Colors.transparent,
                  width: 3,
                ),
              ),
              child: selected == theme.presetId
                  ? const Icon(NavoGlyph.check, color: Colors.white)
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

class BadgeArtworkPicker extends StatelessWidget {
  const BadgeArtworkPicker({
    super.key,
    required this.selection,
    required this.onSelected,
  });
  final BadgeArtworkSelection selection;
  final ValueChanged<BadgeArtworkSelection> onSelected;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final draft in selection.job.drafts)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: _ArtworkDraftOption(
              draft: draft,
              selected: draft.id == selection.selected.id,
              onTap: () => onSelected(selection.choose(draft.id)),
            ),
          ),
        ),
    ],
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
      child: Tooltip(
        message: _aiDirectionDescription(draft.id),
        child: InkWell(
          onTap: onTap,
          child: Column(
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.card),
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
                              NavoGlyph.check,
                              size: 18,
                              color: context.colors.linkBlue,
                            ),
                          ),
                        ),
                    ],
                  ),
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
            ],
          ),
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
  final BadgeAccount? account;
  const CommunityBadgeClaimView({this.account, super.key, required this.token});
  final String token;

  @override
  State<CommunityBadgeClaimView> createState() =>
      _CommunityBadgeClaimViewState();
}

class _CommunityBadgeClaimViewState extends State<CommunityBadgeClaimView> {
  CommunityBadgeCampaign? _campaign;
  CommunityBadgeClaim? _claim;
  CommunityBadgeClaim? _originalClaim;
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
      if (campaign.tonExisting &&
          campaign.tonTestnet &&
          badgeTestnetOrigin != null) {
        await _restoreOriginalClaim(campaign);
        if (!mounted || _originalClaim != null) return;
      }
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
            claim.campaign.tonTestnet &&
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

  Future<void> _checkJoin(CommunityBadgeCampaign campaign) async {
    final td = TdClient.shared;
    final slot = (widget.account?.slot ?? td.activeSlot);
    final client = (widget.account?.client ?? td.requestClientId);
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
          !badgeAccountCurrent(widget.account, slot, client)) {
        return;
      }
      if (membership == CurrentUserChatMembership.notJoined &&
          (campaign.chatUsername.isNotEmpty || campaign.hasJoinLink)) {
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
      if (campaign.isTargeted || campaign.tonTestnet) {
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
      final membership = await verifyCurrentUserChatMembership(
        chatId: campaign.chatId,
        username: campaign.chatUsername,
        query: (request) => TdClient.shared.queryTo(request, client),
      );
      if (!current()) return;
      if (membership == CurrentUserChatMembership.notJoined) {
        final joined = await _joinCommunityForClaim(
          campaign,
          userId: userId,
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
      final confirmed = await badgeAccountMe(widget.account, client);
      if (confirmed.int64('id') != userId || !current()) return;
      final claim = await CommunityPassportApi.claim(
        token: widget.token,
        tgUserId: userId,
        targeted: campaign.isTargeted,
        tonTestnet: campaign.tonTestnet,
      );
      if (!mounted || !current()) return;
      setState(() {
        _claim = claim;
        _claimAccount = (slot: slot, clientId: client, userId: userId);
      });
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
        widget.account?.slot,
      );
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
    required int userId,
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
      if (!mounted || !badgeAccountCurrent(widget.account, slot, clientId)) {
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
      if (!ok || !badgeAccountCurrent(widget.account, slot, clientId)) {
        return false;
      }
      await TdClient.shared.queryTo({
        '@type': 'joinChat',
        'chat_id': resolvedId,
      }, clientId);
      return badgeAccountCurrent(widget.account, slot, clientId);
    }

    if (!campaign.hasJoinLink) {
      throw const CommunityPassportException('membership_required');
    }
    final joinLink = await CommunityPassportApi.communityJoinTarget(
      campaign.publicToken,
      targetedUserId: campaign.isTargeted ? userId : null,
    );
    if (!mounted || !badgeAccountCurrent(widget.account, slot, clientId)) {
      return false;
    }
    return joinChatInviteWithConfirmation(
      context,
      joinLink,
      openAfterJoin: false,
      expectedChatId: campaign.chatId,
      scopedClient: widget.account?.client,
      scopedCurrent: widget.account == null
          ? null
          : () => widget.account!.valid,
      accountName: widget.account?.name,
      propagateJoinErrors: true,
    );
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
    final joinConfirmed =
        _joinSlot == (widget.account?.slot ?? TdClient.shared.activeSlot) &&
        _joinClient ==
            (widget.account?.client ?? TdClient.shared.requestClientId);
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
                      child: CommunityBadgeCard(campaign: campaign),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (campaign.tonTestnet)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        !campaign.isAvailable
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
                  Text(
                    AppStrings.t(AppStringKeys.communityPassportMembershipNote),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote(context.colors.textTertiary),
                  ),
                  if (campaign.chatId != 0 &&
                      (campaign.chatUsername.isNotEmpty ||
                          campaign.hasJoinLink ||
                          _claim != null)) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => unawaited(
                        openCommunityBadgeCommunity(
                          context,
                          campaign,
                          account: widget.account,
                        ),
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

class _CommunityBadgeShareViewState extends State<CommunityBadgeShareView> {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;

  CommunityBadgeClaim? _privateItem;
  bool _canManage = false;
  bool _ownershipReady = false;
  int _ownershipRevision = 0;
  StreamSubscription<int>? _accountChanges;

  @override
  void initState() {
    super.initState();
    _accountChanges = TdClient.shared.onActiveClientChanged.listen((_) {
      if (widget.account?.valid != true) unawaited(_checkOwnership());
    });
    unawaited(_checkOwnership());
  }

  Future<void> _checkOwnership() async {
    final revision = ++_ownershipRevision;
    if (mounted) {
      setState(() {
        _privateItem = null;
        _canManage = false;
        _ownershipReady = false;
      });
    }
    final claim = widget.claim;
    final slot = (widget.account?.slot ?? TdClient.shared.activeSlot);
    final client = (widget.account?.client ?? TdClient.shared.requestClientId);
    CommunityBadgeClaim? personal;
    bool owns = false;
    try {
      if (claim != null && widget.isOwnClaim && claim.id.isNotEmpty) {
        final me = await badgeAccountMe(widget.account, client);
        if (!mounted ||
            revision != _ownershipRevision ||
            !badgeAccountCurrent(widget.account, slot, client)) {
          return;
        }
        final userId = me.int64('id') ?? 0;
        if (userId > 0) {
          if (claim.onChain) {
            personal = claim.held && widget.account != null
                ? claim
                : await CommunityPassportApi.ownedItem(userId, claim);
            owns = personal != null;
          } else {
            final ownClaims =
                await (widget.account?.claims(forDisplay: true) ??
                    CommunityPassportApi.passport(userId));
            owns = ownClaims.any((own) => own.id == claim.id && own.canWear);
          }
        }
      }
    } catch (_) {
      // Unknown ownership enables neither management nor a misleading claim CTA.
      return;
    }
    if (mounted &&
        revision == _ownershipRevision &&
        badgeAccountCurrent(widget.account, slot, client)) {
      setState(() {
        _privateItem = personal;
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
        if (widget.claim != null &&
            _ownershipReady &&
            widget.campaign.tonTestnet)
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
        if (widget.claim != null &&
            _ownershipReady &&
            !_canManage &&
            !(widget.isOwnClaim && widget.claim!.onChain)) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: widget.campaign.isAvailable
                ? () => NavoRouter.pushPage<void>(
                    context,
                    CommunityBadgeClaimView(
                      account: widget.account,
                      token: widget.campaign.publicToken,
                    ),
                  )
                : null,
            prominent: true,
            icon: const Icon(Icons.add_task_rounded, size: 19),
            label: AppStrings.t(AppStringKeys.communityPassportCardClaimYours),
          ),
        ],
        if (widget.campaign.chatId != 0 &&
            (widget.campaign.chatUsername.isNotEmpty ||
                widget.campaign.hasJoinLink ||
                widget.isOwnClaim)) ...[
          const SizedBox(height: 10),
          NavoGlassButton(
            onPressed: () => unawaited(
              openCommunityBadgeCommunity(
                context,
                widget.campaign,
                account: widget.account,
              ),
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
  final BadgeAccount? account;
  const CommunityPassportView({this.account, super.key});

  @override
  State<CommunityPassportView> createState() => _CommunityPassportViewState();
}

class _CommunityPassportViewState extends State<CommunityPassportView> {
  BadgeWallet? _wallet;
  int _filter = 0;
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

  void _refreshIfStale() {
    if (_passportError != null ||
        _age.elapsed >= const Duration(minutes: 1) ||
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
                          AppStringKeys.communityPassportEmpty,
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                      sliver: SliverToBoxAdapter(
                        child: _PassportCollectionHeader(
                          count: filtered.length,
                          featuredClaim: filtered
                              .where(_isFeatured)
                              .firstOrNull,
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
  });

  final int count;
  final CommunityBadgeClaim? featuredClaim;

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
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: context.colors.action.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Icon(
            NavoGlyph.wandMagicSparkles,
            color: context.colors.action,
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
    'invite_failed' => AppStrings.t('badgeInviteFailed'),
    'owner_required' => AppStrings.t(
      AppStringKeys.communityPassportOwnerRequired,
    ),
    'owner_verification_required' => tgText(
      '请确认当前账号是社群创建者，且 Navo 验证机器人有权限查看成员。',
      'Check that you created this community and that the Navo verification bot can see members.',
    ),
    'owner_check_failed' => AppStrings.t(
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
