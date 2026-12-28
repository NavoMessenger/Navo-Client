import '../ai/telegram/rules.dart';
//
//  profile_detail_view.dart
//
//  Telegram-style user / bot / self profile: PeerProfileShell with actions,
//  flat info rows, and embedded media / groups-in-common / gifts tabs.
//

import '../chat_tools/tools_ui.dart' as ct;
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../components/modern_ui.dart';
import '../theme/glass_surface_style.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ads/owner_ad_slots_view.dart';
import '../community_passport/profile_badges.dart';
import '../community_passport/community_badge_wear.dart';
import '../ai/smart_reply/smart_reply_controller.dart';
import '../app/navo_router.dart';
import '../app/route_presentation_batch.dart';
import '../app/route_work_owner.dart';
import '../app/route_work_scope.dart';
import '../app/transition_idle_work.dart';
import '../bots/bot_edit_models.dart';
import '../bots/bot_edit_view.dart';
import '../call/call_manager.dart';
import '../call/call_entry_actions.dart';
import '../chat/chat_folder_membership_view.dart';
import '../chat/chat_picker_view.dart';
import '../chat/chat_search_view.dart';
import '../chat/custom_emoji.dart';
import '../chat/full_image_viewer.dart';
import 'bot_permission_sheet.dart';
import '../chat/scheduled_messages_sheet.dart';
import '../chat/shared_media_view.dart';
import '../chats/local_pin_store.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/presentation_change_set.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../contacts/contact_edit_view.dart';
import '../gift/gift_picker_view.dart';
import '../gift/gift_models.dart';
import '../gift/gift_wall.dart';
import '../gift/local_gift_style_store.dart';
import '../gift/upgraded_gift_detail_view.dart';
import '../miniapp/mini_app_launcher.dart';
import '../monetization/bot_ton_view.dart';
import '../monetization/monetization_models.dart';
import '../monetization/monetization_store.dart';
import '../monetization/monetization_view.dart';
import '../premium/profile_accent_colors_store.dart';
import '../chat/chat_invite.dart';
import '../chat/link_handler.dart';
import '../resource/resource_api.dart';
import '../resource/resource_controller.dart';
import '../settings/edit_profile_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/peer_details.dart';
import '../tdlib/td_client.dart';
import '../chat/message_report_sheet.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'my_album_view.dart';
import 'qr_code_view.dart';
import 'peer_profile/groups_in_common_tab.dart';
import 'peer_profile/peer_profile_mode.dart';
import 'peer_profile/profile_pinned_gifts.dart';
import 'peer_profile/peer_profile_shell.dart';
import 'peer_profile/profile_info_rows.dart';
import 'peer_profile/profile_tab_presence.dart';
import 'peer_profile/saved_messages_tab.dart';
import 'peer_profile/profile_api_collection_tab.dart';
import 'peer_status_detail.dart';
import 'profile_detail_controller.dart';
import 'profile_load_coordinator.dart';

class ProfileDetailView extends StatefulWidget {
  const ProfileDetailView({
    super.key,
    required this.userId,
    this.name = '',
    this.showBackButton = true,
    this.onInspectorClose,
    this.folderChatId,
  });
  final int userId;
  final String name;
  final bool showBackButton;
  final VoidCallback? onInspectorClose;

  /// The source conversation, which can be a secret chat with this user.
  final int? folderChatId;

  @override
  State<ProfileDetailView> createState() => _ProfileDetailViewState();
}

class _ProfileDetailViewState extends State<ProfileDetailView> {
  final ProfileDetailController _profile = ProfileDetailController();
  String _name = '';
  List<String> _usernames = const [];
  String _phone = '';
  String _bio = '';
  List<MessageTextEntity> _bioEntities = const [];
  TdFileRef? _photo;
  Map<String, dynamic>? _latestFullInfo;
  bool _hasUserSnapshot = false;
  int? _userPhotoId;
  bool _isPremium = false;
  int _emojiStatusId = 0;
  String _emojiStatusGiftName = '';
  bool _emojiStatusIsCollectible = false;
  int _emojiStatusUpgradedGiftId = 0;
  int _emojiStatusSymbolId = 0;
  int? _giftBackdropCenter;
  int? _giftBackdropEdge;
  int? _giftBackdropSymbol;
  // setProfileAccentColor 的背景 emoji（user.profile_background_custom_emoji_id）：
  // 未穿礼物时官方仍把它作为头栏图案渲染。
  int _profileBackgroundEmojiId = 0;
  int _profileAccentColorId = -1;
  bool _canGetRevenueStatistics = false;
  bool _isBotOwner = false;
  bool _promotionStatusRequested = false;
  int? _meId;
  bool _isVerified = false;
  bool _isScam = false;
  bool _isFake = false;
  int _brandEmojiId = 0;
  String _verificationName = '';
  bool _hasBotVerification = false;
  String _statusText = '';
  int? _chatId;
  List<ProfilePhotoItem> _photos = []; // 精选照片 — profile-photo history

  /// 当前头像为动态（视频/GIF）时，把 getUserProfilePhotos 最新一条的动画文件
  /// 接到头像上，资料页不点开也能直接循环播放（PhotoAvatar 已支持 animation）。
  /// 返回新对象以保持引用稳定，避免重建触发重复加载。
  TdFileRef? _mergeCurrentAnimation(
    TdFileRef? base,
    List<ProfilePhotoItem> photos,
  ) {
    if (base == null) return base;
    final newest = photos.isNotEmpty ? photos.first : null;
    final animation = newest?.animation;
    final emojiId = newest?.image.emojiStickerId ?? 0;
    if ((animation == null || animation.id <= 0) && emojiId <= 0) return base;
    return base.copyWith(animation: animation, emojiStickerId: emojiId);
  }

  String _birthday = '';
  String _location = '';
  int _personalChatId = 0;
  String _personalChannelTitle = '';
  String _lastLocalGiftLog = '';
  String _lastProfileCoverLog = '';
  String _localGiftWallSignature = '';
  bool _isMe = false;
  bool _isContact = true;
  bool _isBot = false;
  bool _hasMainWebApp = false;
  bool _canJoinGroups = false;
  int _giftCount = 0;
  String? _serverMainProfileTab;
  List<ReceivedGiftItem> _profileGiftCandidates = const [];
  int _groupsInCommonCount = 0;
  bool? get _hasBotPreviews =>
      _latestFullInfo?.obj('bot_info')?.boolean('has_media_previews');
  bool get _tabsReady => _profile.tabsReady;
  set _tabsReady(bool value) => _profile.update((it) => it.tabsReady = value);
  List<PeerProfileTabSpec> _visibleTabs = const [];
  int _botActiveUserCount = 0;
  bool _canBeCalled = false;
  bool _supportsVideoCalls = false;
  bool get _isBlocked => _profile.isBlocked;
  set _isBlocked(bool value) => _profile.update((it) => it.isBlocked = value);
  bool _isDeleted = false;
  bool _isRestricted = false;
  bool _canReportChat = false;
  bool get _unavailable =>
      _isDeleted || _isRestricted || widget.userId == 777000;
  bool _isMuted = false;
  bool get _isPinned => _profile.isPinned;
  set _isPinned(bool value) => _profile.update((it) => it.isPinned = value);
  bool _serverPinned = false;
  Map<String, dynamic> _notificationSettings = const {};
  bool get _loading => _profile.loading;
  set _loading(bool value) => _profile.update((it) => it.loading = value);
  String? _loadError;
  String _rawPhone = '';
  StreamSubscription<Map<String, dynamic>>? _subscription;
  StreamSubscription<TelegramEntityChange>? _entitySubscription;
  int _tabProbeRevision = 0;

  /// 已知 userId → private chatId，避免每次打开资料页都等 createPrivateChat。
  static final Map<(int, int?, int), int> _knownChatIds = {};
  late final RouteWorkOwner _work;
  late final RoutePresentationBatch _presentation;
  late final ProfileLoadCoordinator _loader;
  int _loadGeneration = 0;
  late final int _loadSlot;
  late final int? _loadClient;
  (int, int?, int) get _chatCacheKey => (_loadSlot, _loadClient, widget.userId);

  void _supplement(Object key, void Function() work) {
    final current = _work.capture();
    TransitionIdleWork.shared.enqueue(
      work,
      isCurrent: current,
      owner: _work,
      taskKey: key,
    );
  }

  @override
  void initState() {
    super.initState();
    final client = TdClient.shared;
    final session = NavoRouter.activeSession;
    _loadSlot = client.activeSlot;
    _loadClient = client.clientId(_loadSlot);
    final recovery = client.recoveryGeneration;
    final parent = RouteWorkScope.read(context);
    _work = RouteWorkOwner(
      currentCheck: () =>
          mounted &&
          identical(session, NavoRouter.activeSession) &&
          client.activeSlot == _loadSlot &&
          client.clientId(_loadSlot) == _loadClient &&
          client.recoveryGeneration == recovery &&
          (parent?.isCurrent ?? true),
      runCheck: () => parent?.canRun ?? true,
      transitionCheck: () => parent?.isTransitioning ?? false,
    );
    _presentation = RoutePresentationBatch(
      owner: _work,
      commit: (mutation) {
        if (mounted) setState(() => _profile.batch(mutation));
      },
    );
    _loader = ProfileLoadCoordinator(
      isCurrent: () => _work.isCurrent,
      schedule: _supplement,
    );
    _name = widget.name;
    // 缓存优先：实体缓存里已有用户/完整资料时直接渲染外壳，网络刷新在
    // 后台进行，不再整页等待。
    final store = TelegramEntityStore.shared;
    final cachedUser = store.cached(TelegramEntityType.user, widget.userId);
    if (cachedUser != null && cachedUser['navo_partial'] != true) {
      _applyUserFields(cachedUser);
      _loading = false;
    }
    final cachedFull = store.cached(
      TelegramEntityType.userFullInfo,
      widget.userId,
    );
    if (cachedFull != null) {
      _applyFullInfoFields(cachedFull);
    }
    final knownChatId = _knownChatIds[_chatCacheKey];
    if (knownChatId != null) _chatId = knownChatId;
    _subscription = TdClient.shared.subscribe().listen((update) {
      if (!TelegramEntityStore.isEntityUpdate(update.type))
        _handleUpdate(update);
    });
    _entitySubscription = store.changes.listen((change) {
      if (!_work.isCurrent ||
          change.accountSlot != _loadSlot ||
          change.id != widget.userId)
        return;
      final update = store.updateForChange(change);
      if (update != null) _handleUpdate(update);
    });
    LocalGiftStyleStore.shared.addListener(_onLocalGiftStyleChanged);
    CommunityBadgeWearResolver.shared.addListener(_onBadgeCollectionChanged);
    _load();
  }

  @override
  void dispose() {
    _loader.dispose();
    _presentation.dispose();
    _work.dispose();
    _subscription?.cancel();
    _entitySubscription?.cancel();
    LocalGiftStyleStore.shared.removeListener(_onLocalGiftStyleChanged);
    CommunityBadgeWearResolver.shared.removeListener(_onBadgeCollectionChanged);
    _profile.dispose();
    super.dispose();
  }

  void _onBadgeCollectionChanged() {
    if (_work.isCurrent && !_isBot && !_isDeleted) {
      _supplement('tabs', () => unawaited(_probeTabs()));
    }
  }

  /// 本地礼物墙变化（添加/移除）时重探 tab：礼物 tab 需在仅本地有墙礼物
  /// 时也显示；回到主页即刷新，不必重开页面。
  void _onLocalGiftStyleChanged() {
    final signature = LocalGiftStyleStore.shared.wallGiftNames.join('\u0001');
    if (signature == _localGiftWallSignature) return;
    _localGiftWallSignature = signature;
    if (_work.isCurrent && _isMe) {
      _supplement('tabs', () => unawaited(_probeTabs()));
    }
  }

  Future<Map<String, dynamic>?> _safeQuery(Map<String, dynamic> request) async {
    try {
      return await _queryOwned(request);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _queryOwned(Map<String, dynamic> request) async {
    final current = _work.capture();
    if (!current() || _loadClient == null) {
      throw StateError('Stale profile owner');
    }
    final result = await TdClient.shared.queryTo(request, _loadClient);
    if (!current()) throw StateError('Stale profile response');
    return result;
  }

  Future<Map<String, dynamic>?> _safeEntity(
    Future<Map<String, dynamic>> future,
  ) async {
    final current = _work.capture();
    try {
      final value = await future;
      return current() ? value : null;
    } catch (_) {
      return null;
    }
  }

  void _applyUserFields(Map<String, dynamic> user) {
    final userType = user.obj('type');
    final isBot = userType?.type == 'userTypeBot';
    if (isBot && !_promotionStatusRequested) {
      _promotionStatusRequested = true;
      // Only bots need promotion status; the resource catalog stays lazy.
      _supplement('bot-promotion', () {
        final current = _work.capture();
        unawaited(
          ResourceController.shared.syncRemoteSubmissions().then((_) {
            if (current()) _presentation.add('bot-promotion', () {});
          }),
        );
      });
    }
    final deleted = TDParse.isDeletedUser(user);
    final reason = user.str('restriction_reason')?.trim() ?? '';
    _name = TDParse.userName(user);
    _usernames = TDParse.allActiveUsernames(user);
    _rawPhone = user.str('phone_number') ?? '';
    _phone = TDParse.formatPhone(_rawPhone);
    _hasUserSnapshot = true;
    _userPhotoId = user.obj('profile_photo')?.int64('id');
    _photo = _mergeCurrentAnimation(
      TDParse.smallPhoto(user.obj('profile_photo')),
      _photos,
    );
    _isPremium = deleted ? false : (user.boolean('is_premium') ?? false);
    _isContact = _isMe || (user.boolean('is_contact') ?? false);
    _isBot = isBot;
    _isDeleted = deleted;
    _isRestricted =
        !deleted &&
        (reason.isNotEmpty ||
            user.boolean('have_access') == false ||
            (user.objects('restriction_reasons') ??
                    const <Map<String, dynamic>>[])
                .any(
                  (entry) => (entry.str('reason') ?? entry.str('text') ?? '')
                      .trim()
                      .isNotEmpty,
                ));
    _hasMainWebApp = isBot && (userType?.boolean('has_main_web_app') ?? false);
    _canJoinGroups = isBot && (userType?.boolean('can_join_groups') ?? false);
    _botActiveUserCount = isBot ? TDParse.botActiveUserCount(user) : 0;
    // 所有者门控：can_be_edited 随 user 对象即达（不再等 full info），
    // full info 到达后还会用 edit-links 兜底合并（见 _applyFullInfoFields）。
    _isBotOwner = isBot && botCanBeEdited(user);
    final emoji = TDParse.peerEmojiStatus(user);
    _emojiStatusId = deleted ? 0 : emoji.customEmojiId;
    _emojiStatusGiftName = deleted ? '' : emoji.giftName;
    _emojiStatusIsCollectible = !deleted && emoji.isCollectible;
    _emojiStatusUpgradedGiftId = deleted ? 0 : emoji.upgradedGiftId;
    _applyGiftBackdrop(deleted ? PeerEmojiStatus.empty : emoji, user);
    _profileAccentColorId = user.integer('profile_accent_color_id') ?? -1;
    _profileBackgroundEmojiId =
        user.int64('profile_background_custom_emoji_id') ??
        user.integer('profile_background_custom_emoji_id') ??
        0;
    // 预解析礼物 model / 图案符号 / profile 背景 emoji，首帧即命中缓存。
    if (_emojiStatusId != 0) CustomEmojiCenter.shared.request(_emojiStatusId);
    if (_emojiStatusSymbolId != 0) {
      CustomEmojiCenter.shared.request(_emojiStatusSymbolId);
    }
    if (_profileBackgroundEmojiId != 0) {
      CustomEmojiCenter.shared.request(_profileBackgroundEmojiId);
    }
    final badges = TDParse.verificationBadges(user);
    _isVerified = !deleted && badges.verified;
    _isScam = !deleted && badges.scam;
    _isFake = !deleted && badges.fake;
    _brandEmojiId = deleted ? 0 : badges.brandEmojiId;
    // displayLabel comes from userFullInfo.bot_verification, not user
    _statusText = deleted
        ? AppStrings.t(AppStringKeys.deletedAccountStatus)
        : (isBot
              ? TDParse.botMonthlyActiveUsersLabelForCount(_botActiveUserCount)
              : TDParse.userStatus(user));
    // Full info may arrive before the user now that requests settle independently.
    // Reconcile dependent permissions and the animated avatar in either order.
    final full = _latestFullInfo;
    if (full != null) _applyFullInfoFields(full);
  }

  void _applyFullInfoFields(Map<String, dynamic> full) {
    _latestFullInfo = full;
    final botInfo = full.obj('bot_info');
    // userFullInfo.photo 是 chatPhoto：带视频/GIF 动画与动态表情贴纸
    // （profilePhoto 只有 has_animation 标志），优先用它做头像数据源。
    final fullPhoto = TDParse.chatPhotoAvatarRef(full.obj('photo'));
    if (fullPhoto != null &&
        (!_hasUserSnapshot ||
            (_userPhotoId != null &&
                full.obj('photo')?.int64('id') == _userPhotoId))) {
      _photo = _mergeCurrentAnimation(fullPhoto, _photos);
    }
    final bioFt = _isBot ? null : full.obj('bio');
    _bio = TDParse.profileAboutText(full, isBot: _isBot);
    _bioEntities = bioFt != null ? TDParse.textEntities(bioFt) : const [];
    _birthday = _formatBirthday(full.obj('birthdate'));
    _location =
        full.obj('business_info')?.obj('location')?.str('address') ?? '';
    _personalChatId = full.int64('personal_chat_id') ?? 0;
    final calls = PeerDetailsParser.privateCalls(full);
    _canBeCalled = calls.voice;
    _supportsVideoCalls = calls.video;
    _isBlocked = full.obj('block_list')?.type == 'blockListMain';
    _giftCount = full.int64('gift_count') ?? full.integer('gift_count') ?? 0;
    _groupsInCommonCount = full.integer('group_in_common_count') ?? 0;
    _serverMainProfileTab = full.obj('main_profile_tab')?.type;
    final botVerif = TDParse.botVerificationInfo(full);
    _hasBotVerification = botVerif != null;
    _verificationName = botVerif?.displayLabel ?? '';
    _canGetRevenueStatistics =
        botInfo?.boolean('can_get_revenue_statistics') ?? false;
    _isBotOwner = _isBotOwner || botInfoHasEditLinks(botInfo);
    if (kDebugMode) {
      debugPrint(
        '[bot-revenue] userId=${widget.userId} isBot=$_isBot '
        'isBotOwner=$_isBotOwner '
        'canGetRevenueStatistics=$_canGetRevenueStatistics',
      );
    }
    if (_isBot && _isBotOwner) {
      _supplement(
        'bot-revenue',
        () => unawaited(
          MonetizationStore.shared.refreshOwner(widget.userId, isChat: false),
        ),
      );
      _supplement(
        'bot-ton',
        () => unawaited(MonetizationStore.shared.refreshBotTon(widget.userId)),
      );
    }
  }

  Future<Map<String, dynamic>?> _profilePhotoHistory(
    bool Function() current,
  ) async {
    final photos = <Map<String, dynamic>>[];
    final seen = <int>{};
    var offset = 0;
    while (current()) {
      final result = await _safeQuery({
        '@type': 'getUserProfilePhotos',
        'user_id': widget.userId,
        'offset': offset,
        'limit': 100,
      });
      if (!current()) return null;
      if (result == null && offset == 0) return null;
      final batch = result?.objects('photos') ?? const <Map<String, dynamic>>[];
      if (batch.isEmpty) break;
      final before = photos.length;
      for (final photo in batch) {
        final id = photo.int64('id');
        if (id == null || seen.add(id)) photos.add(photo);
      }
      offset += batch.length;
      final total = result?.integer('total_count') ?? 0;
      if (photos.length == before ||
          (total > 0 ? offset >= total : batch.length < 100))
        break;
    }
    return {'@type': 'chatPhotos', 'photos': photos};
  }

  Future<void> _load() {
    final generation = ++_loadGeneration;
    bool current() => _work.isCurrent && generation == _loadGeneration;
    final store = TelegramEntityStore.shared;
    var loadedAny =
        store.cached(TelegramEntityType.user, widget.userId) != null;
    return _loader.load(
      primary: {
        ProfileLoadPart.user: () => _safeEntity(store.getUser(widget.userId)),
        ProfileLoadPart.full: () =>
            _safeEntity(store.getUserFullInfo(widget.userId)),
        ProfileLoadPart.me: () => _safeQuery({'@type': 'getMe'}),
      },
      supplementary: {
        ProfileLoadPart.photos: () => _profilePhotoHistory(current),
        ProfileLoadPart.chat: () async {
          final chat = await _safeQuery({
            '@type': 'createPrivateChat',
            'user_id': widget.userId,
            'force': false,
          });
          if (!current()) return null;
          await LocalPinStore.shared.ensureSlotLoaded();
          return current() ? chat : null;
        },
        ProfileLoadPart.gifts: _loadProfileGiftCandidates,
      },
      onResult: (part, result) {
        if (result == null || !current()) return;
        if (part == ProfileLoadPart.user || part == ProfileLoadPart.full) {
          loadedAny = true;
        }
        final supplementary =
            part == ProfileLoadPart.photos ||
            part == ProfileLoadPart.chat ||
            part == ProfileLoadPart.gifts;
        _presentation.add(part, () {
          if (!current()) return;
          switch (part) {
            case ProfileLoadPart.user:
              _applyUserFields(result);
              _loading = false;
            case ProfileLoadPart.full:
              _applyFullInfoFields(result);
              final personalId = _personalChatId;
              if (personalId == 0) {
                _personalChannelTitle = '';
              } else {
                _supplement('personal-channel', () async {
                  final personal = await _safeQuery({
                    '@type': 'getChat',
                    'chat_id': personalId,
                  });
                  if (current() && _personalChatId == personalId) {
                    _presentation.add('personal-channel', () {
                      if (_personalChatId == personalId) {
                        _personalChannelTitle = personal?.str('title') ?? '';
                      }
                    });
                  }
                });
              }
            case ProfileLoadPart.me:
              _meId = result.int64('id');
              _isMe = _meId == widget.userId;
              if (_isMe) _isContact = true;
            case ProfileLoadPart.photos:
              final refs = TDParse.profilePhotoItems(result);
              _photos = refs;
              _photo = _mergeCurrentAnimation(_photo, refs);
            case ProfileLoadPart.chat:
              final chatId = result.int64('id') ?? 0;
              final positions = result.objects('positions') ?? const [];
              _serverPinned =
                  positions.any(
                    (position) =>
                        position.obj('list')?.type == 'chatListMain' &&
                        position.boolean('is_pinned') == true,
                  ) ||
                  result.boolean('is_pinned') == true;
              _canReportChat = result.boolean('can_be_reported') == true;
              final previousChatId = _chatId;
              _chatId = chatId == 0 ? null : chatId;
              if (_isBot && previousChatId != _chatId && !_loading) {
                _supplement('tabs', () => unawaited(_probeTabs()));
              }
              _notificationSettings = Map<String, dynamic>.of(
                result.obj('notification_settings') ?? const {},
              );
              _isMuted = (_notificationSettings.integer('mute_for') ?? 0) > 0;
              _isPinned =
                  _serverPinned ||
                  (chatId != 0 &&
                      LocalPinStore.shared.isPinned(
                        LocalPinStore.mainKey,
                        chatId,
                      ));
              if (chatId != 0) _knownChatIds[_chatCacheKey] = chatId;
            case ProfileLoadPart.gifts:
              _applyProfileGiftCandidates(result);
          }
        }, supplementary: supplementary);
      },
      onPrimaryComplete: () {
        _presentation.add('primary-complete', () {
          if (!current()) return;
          _loading = false;
          _loadError = loadedAny
              ? null
              : AppStringKeys.groupManagementLoadFailed;
          _supplement('tabs', () => unawaited(_probeTabs()));
        }, supplementary: false);
      },
    );
  }

  Future<Map<String, dynamic>?> _loadProfileGiftCandidates() async {
    final gifts = <Map<String, dynamic>>[];
    final seenOffsets = <String>{};
    var offset = '';
    var totalCount = 0;
    // TDLib may return fewer items than the requested limit. Pinned gifts are
    // normally near the front, but that ordering isn't an API guarantee, so a
    // single page can miss the exact objects painted by the official client.
    // Stop as soon as all six cover slots can be filled; otherwise follow the
    // bounded cursor to avoid turning profile open into an unbounded download.
    final generation = _loadGeneration;
    bool current() => _work.isCurrent && generation == _loadGeneration;
    for (var page = 0; page < 10; page++) {
      if (!current()) return null;
      final base = <String, dynamic>{
        '@type': 'getReceivedGifts',
        'business_connection_id': '',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
        'collection_id': 0,
        // Keep this broad and filter locally. Combining all category excludes
        // has returned an empty page on otherwise supported TDLib builds.
        'exclude_unsaved': false,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'sort_by_price': false,
        'offset': offset,
        'limit': 100,
      };
      Map<String, dynamic>? result;
      try {
        result = await _queryOwned({
          ...base,
          'exclude_without_colors': false,
          'exclude_hosted': false,
        });
      } catch (error) {
        // TDLib before these filters still exposes pinned upgraded gifts.
        try {
          result = await _queryOwned(base);
        } catch (fallbackError) {
          if (kDebugMode) {
            debugPrint(
              '[profile-gifts-cover] query failed '
              'primary=$error fallback=$fallbackError',
            );
          }
          return gifts.isEmpty
              ? null
              : <String, dynamic>{
                  '@type': 'receivedGifts',
                  'total_count': totalCount,
                  'gifts': gifts,
                  'next_offset': offset,
                };
        }
      }
      final pageGifts = result.objects('gifts') ?? const [];
      gifts.addAll(pageGifts);
      totalCount =
          result.integer('total_count') ??
          result.int64('total_count') ??
          totalCount;
      final parsed = gifts
          .map(GiftParse.receivedGift)
          .whereType<ReceivedGiftItem>();
      if (selectProfilePinnedGifts(
            parsed,
            wornUpgradedGiftId: _emojiStatusUpgradedGiftId,
          ).length >=
          6) {
        offset = result.str('next_offset') ?? '';
        break;
      }
      final next = result.str('next_offset') ?? '';
      if (next.isEmpty || !seenOffsets.add(next)) {
        offset = next;
        break;
      }
      offset = next;
    }
    return <String, dynamic>{
      '@type': 'receivedGifts',
      'total_count': totalCount,
      'gifts': gifts,
      'next_offset': offset,
    };
  }

  Future<void> _openPinnedProfileGift(ReceivedGiftItem gift) async {
    final changes = await openReceivedGiftDetail(
      context,
      gift: gift,
      isOwner: _isMe,
    );
    PresentationChangeDiagnostics.recordClose(changed: changes.changed);
    if (!_work.isCurrent || !changes.changed) return;
    await _applyProfileGiftChanges(changes);
  }

  Future<void> _applyProfileGiftChanges(GiftDetailChangeSet changes) async {
    if (!mounted || !changes.changed) return;
    var affectsCover = false;
    final next = List<ReceivedGiftItem>.of(_profileGiftCandidates);
    for (final mutation in changes.mutations) {
      final index = next.indexWhere(
        (gift) => gift.receivedGiftId == mutation.id,
      );
      switch (mutation.kind) {
        case PresentationMutationKind.created:
          final value = mutation.value;
          if (value != null && value.isPinned && index < 0) {
            next.insert(0, value);
            affectsCover = true;
          }
          break;
        case PresentationMutationKind.updated:
          final value = mutation.value;
          if (value == null) break;
          final wasPinned = index >= 0 && next[index].isPinned;
          if (index >= 0) {
            next[index] = value;
          } else if (value.isPinned) {
            next.insert(0, value);
          }
          affectsCover = affectsCover || wasPinned || value.isPinned;
          break;
        case PresentationMutationKind.removed:
          if (index >= 0) {
            affectsCover = affectsCover || next[index].isPinned;
            next.removeAt(index);
          }
          break;
        case PresentationMutationKind.reordered:
          affectsCover = true;
          break;
      }
    }
    if (affectsCover) setState(() => _profileGiftCandidates = next);
    if (changes.requiresReconcile) await _refreshPinnedProfileGifts();
  }

  Future<void> _refreshPinnedProfileGifts() async {
    final current = _work.capture();
    final refreshed = await _loadProfileGiftCandidates();
    if (!current() || refreshed == null) return;
    _presentation.add(
      ProfileLoadPart.gifts,
      () => _applyProfileGiftCandidates(refreshed),
    );
  }

  void _applyProfileGiftCandidates(Map<String, dynamic> refreshed) {
    final parsed = <ReceivedGiftItem>[];
    for (final raw in refreshed.objects('gifts') ?? const []) {
      final item = GiftParse.receivedGift(raw);
      if (item != null) parsed.add(item);
    }
    if (kDebugMode) {
      final selected = selectProfilePinnedGifts(
        parsed,
        wornUpgradedGiftId: _emojiStatusUpgradedGiftId,
      );
      debugPrint(
        '[profile-gifts-cover] received=${parsed.length} '
        'pinned=${parsed.where((gift) => gift.isPinned).length} '
        'upgraded=${parsed.where((gift) => gift.isUpgraded).length} '
        'selected=${selected.length}',
      );
    }
    _profileGiftCandidates = parsed;
  }

  Future<void> _probeTabs() async {
    final revision = ++_tabProbeRevision;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.clientId(slot);
    bool isCurrent() =>
        _work.isCurrent &&
        revision == _tabProbeRevision &&
        client != null &&
        TdClient.shared.isClientActiveForSlot(slot, client);
    if (!isCurrent()) return;
    final mode = _isMe
        ? PeerProfileMode.myProfile
        : (_isBot ? PeerProfileMode.bot : PeerProfileMode.user);
    final chatId = _chatId ?? 0;
    final allowGifts = !_isBot && !_isDeleted;
    final candidates = profileTabsFor(
      mode: mode,
      showGifts: allowGifts,
      showGroupsInCommon: !_isMe && !_isDeleted,
    );

    // Gifts only need userId (GiftWallSection); do not gate the whole TabBar
    // on private-chat creation succeeding.
    if (chatId == 0 && !_isBot) {
      if (!isCurrent()) return;
      final badgeCountFuture = !_isBot && !_isDeleted
          ? probeUserBadgeCount(widget.userId)
          : Future<int>.value(0);
      var hasGifts = allowGifts && _giftCount > 0;
      if (allowGifts && !hasGifts) {
        final count = await probeUserGiftCount(widget.userId);
        hasGifts = count > 0;
      }
      // 本地礼物墙（仅自己）：即使服务端 0 个礼物也要显示礼物 tab。
      if (allowGifts && _isMe) {
        hasGifts =
            hasGifts || LocalGiftStyleStore.shared.wallGiftNames.isNotEmpty;
      }
      final badgeCount = await badgeCountFuture;
      if (!isCurrent()) return;
      final tabs = <PeerProfileTabSpec>[
        if (badgeCount > 0)
          const PeerProfileTabSpec(
            kind: PeerProfileTabKind.badges,
            labelKey: AppStringKeys.peerProfileTabBadges,
          ),
        if (hasGifts)
          const PeerProfileTabSpec(
            kind: PeerProfileTabKind.gifts,
            labelKey: AppStringKeys.peerProfileTabGifts,
          ),
      ];
      _presentation.add('tabs', () {
        if (!isCurrent()) return;
        _tabsReady = true;
        _visibleTabs = tabs;
      });
      return;
    }

    // Known bot content can render while message counts are in flight.
    if (_isBot && !_tabsReady && chatId != 0 && _hasBotPreviews == true) {
      _presentation.add('tabs', () {
        if (!isCurrent()) return;
        _visibleTabs = filterProfileTabs(candidates, {
          PeerProfileTabKind.botPreviews,
          if (_groupsInCommonCount > 0) PeerProfileTabKind.groupsInCommon,
        });
        _tabsReady = true;
      });
    }

    final present = await probeProfileTabs(
      mode: mode,
      chatId: chatId,
      userId: _isDeleted ? 0 : widget.userId,
      giftCount: _giftCount,
      groupsInCommonCount: _groupsInCommonCount,
      allowGifts: allowGifts,
      allowGroupsInCommon: !_isMe && !_isDeleted,
      hasBotPreviews: _hasBotPreviews,
      hasLocalWallGifts:
          _isMe && LocalGiftStyleStore.shared.wallGiftNames.isNotEmpty,
    );
    if (!isCurrent()) return;

    final tabs = prioritizeProfileTab(
      filterProfileTabs(candidates, present),
      _isBot ? null : _serverMainProfileTab,
    );

    _presentation.add('tabs', () {
      if (!isCurrent()) return;
      _tabsReady = true;
      _visibleTabs = tabs;
    });
  }

  // MARK: - Actions

  Future<void> _call(bool isVideo) async {
    if (_unavailable ||
        _isBlocked ||
        _isBot ||
        _isMe ||
        !_canBeCalled ||
        (isVideo && !_supportsVideoCalls))
      return;
    await startDirectCallFromUi(
      context,
      context.read<CallManager>(),
      widget.userId,
      video: isVideo,
    );
  }

  Future<void> _openMainMiniApp() async {
    await openMiniAppMainWebApp(
      context,
      botUserId: widget.userId,
      chatId: _chatId ?? 0,
      title: _name,
    );
  }

  Future<void> _addToContacts() async {
    // 对齐官方：添加也走统一联系人编辑器（ContactAddActivity 双模式）。
    final saved = await NavoRouter.pushPage<bool>(
      context,
      ContactEditView(
        userId: widget.userId,
        isNew: true,
        title: _name.trim().isNotEmpty ? _name.trim() : widget.name,
      ),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }

  Future<int?> _ensureChatId() async {
    final existing = _chatId;
    if (existing != null) return existing;
    try {
      final chat = await _queryOwned({
        '@type': 'createPrivateChat',
        'user_id': widget.userId,
        'force': false,
      });
      final cid = chat.int64('id');
      if (!mounted || cid == null) return cid;
      setState(() => _chatId = cid);
      return cid;
    } catch (_) {
      return null;
    }
  }

  Future<void> _openChatFolders() async {
    if (!_work.isCurrent) return;
    final chatId = widget.folderChatId ?? await _ensureChatId();
    if (!mounted || !_work.isCurrent) return;
    if (chatId == null) {
      showToast(context, AppStringKeys.chatInfoLoadFoldersFailed);
      return;
    }
    await NavoRouter.pushPage<void>(
      context,
      ChatFolderMembershipView(chatId: chatId),
    );
  }

  Future<void> _searchChat() async {
    final current = _work.capture();
    final cid = await _ensureChatId();
    if (!mounted || !current()) return;
    if (cid == null) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    final id = await NavoRouter.pushPage<int>(
      context,
      ChatSearchView(chatId: cid, title: _name),
    );
    if (!mounted || !current() || id == null || id == 0) return;
    NavoRouter.openChatById(
      context,
      chatId: cid,
      title: _name,
      messageId: id,
      replace: true,
    );
  }

  Future<void> _openChat() async {
    final cid = await _ensureChatId();
    if (!mounted) return;
    if (cid == null) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    final title = _name;
    // Dismiss profile first. Re-setting the same split selection while this
    // page is still on top looks like a dead "发消息" button.
    NavoRouter.openChatById(context, chatId: cid, title: title, replace: true);
  }

  Future<void> _startSecretChat() async {
    try {
      if (_unavailable || _isBlocked || _isMe || _isBot) return;
      final chat = await _queryOwned({
        '@type': 'createNewSecretChat',
        'user_id': widget.userId,
      });
      final cid = chat.int64('id');
      if (cid == null || !mounted) return;
      final title = _name.trim().isNotEmpty
          ? _name.trim()
          : AppStrings.t(AppStringKeys.secretChatTitle);
      NavoRouter.openChatById(context, chatId: cid, title: title);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.secretChatFailed);
    }
  }

  void _openEditProfile() {
    NavoRouter.pushPage<void>(
      context,
      EditProfileView(showBackButton: widget.showBackButton),
    );
  }

  void _shareCard() {
    final firstUsername = _usernames.isNotEmpty ? _usernames.first : null;
    final link = firstUsername != null && firstUsername.isNotEmpty
        ? ChatInvite.public(firstUsername).url
        : 'tg://user?id=${widget.userId}';
    unawaited(shareTextLink(context, link));
  }

  Future<void> _moreMenu() async {
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      actions: [
        const NavoGlassAction(
          label: AppStringKeys.topicChatShare,
          value: 'share',
        ),
        if (!_isMe)
          NavoGlassAction(
            label: _isBlocked
                ? AppStringKeys.privacyUnblock
                : AppStringKeys.messageActionBlock,
            value: 'block',
            destructive: !_isBlocked,
          ),
        if (!_isMe)
          const NavoGlassAction(
            label: AppStringKeys.messageActionReport,
            value: 'report',
            destructive: true,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'share':
        _shareCard();
      case 'block':
        await _setBlocked(!_isBlocked);
      case 'report':
        await _reportChat();
    }
  }

  Future<void> _setBlocked(bool blocked) async {
    final current = _work.capture();
    if (blocked) {
      final confirmed = await confirmDialog(
        context,
        title: AppStrings.t(
          _isBot
              ? AppStringKeys.peerProfileBlockBot
              : AppStringKeys.chatActionBarBlockConfirmTitle,
        ),
        message: AppStrings.t(AppStringKeys.chatActionBarBlockConfirmMessage),
        confirmText: _isBot
            ? AppStringKeys.peerProfileBlockBot
            : AppStringKeys.chatBlockUserConfirm,
        destructive: true,
      );
      if (!confirmed || !mounted || !current() || _isBlocked) return;
    }
    try {
      await _queryOwned({
        '@type': 'setMessageSenderBlockList',
        'sender_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
        'block_list': blocked ? {'@type': 'blockListMain'} : null,
      });
      if (!mounted || !current()) return;
      setState(() => _isBlocked = blocked);
    } catch (_) {
      if (mounted && current())
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    }
  }

  Future<void> _openBotPrivacy() async {
    final current = _work.capture();
    final full =
        _latestFullInfo ??
        await _safeQuery({
          '@type': 'getUserFullInfo',
          'user_id': widget.userId,
        });
    if (!mounted || !current()) return;
    final info = full?.obj('bot_info');
    if (info == null) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    final policy = botPrivacyLink(info);
    if (policy != null) {
      await openLink(context, policy);
      return;
    }
    // A bot command sends a real message. Require an explicit Send action.
    if (_isBlocked) {
      showToast(context, AppStringKeys.chatPeerBlockedMessage);
      return;
    }
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.aboutPrivacyPolicy),
      message: '$_name · /privacy',
      confirmText: AppStringKeys.composerSend,
    );
    if (!confirmed || !mounted || !current() || _isBlocked) return;
    final cid = await _ensureChatId();
    if (!mounted || !current() || _isBlocked) return;
    try {
      if (cid == null) throw StateError('Missing bot chat');
      await _queryOwned({
        '@type': 'sendMessage',
        'chat_id': cid,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': '/privacy'},
        },
      });
      if (mounted && current()) await _openChat();
    } catch (_) {
      if (mounted && current())
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    }
  }

  Future<void> _reportChat() async {
    // 加载速度优化后资料页先渲染外壳，_chatId 可能尚未解析：按需解析，
    // 避免“更多→举报”静默失效；仍失败给用户明确提示。
    var chatId = _chatId;
    if (chatId == null) {
      chatId = await _ensureChatId();
      if (!mounted) return;
    }
    if (chatId == null) {
      showToast(context, AppStringKeys.chatReportFailed);
      return;
    }
    try {
      final clientId = TdClient.shared.requestClientId;
      final submitted = await showChatReportFlow(
        context,
        chatId: chatId,
        query: (request) => TdClient.shared.queryTo(request, clientId),
      );
      if (mounted && submitted)
        showToast(context, AppStringKeys.chatReportSent);
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.chatReportFailed);
    }
  }

  void _handleUpdate(Map<String, dynamic> update) {
    if (!_work.isCurrent) return;
    switch (update.type) {
      case 'updateUser':
        final user = update.obj('user');
        if (user == null || user.int64('id') != widget.userId) return;
        _presentation.add(
          ProfileLoadPart.user,
          () => _applyUserFields(user),
          supplementary: false,
        );
      case 'updateChatNotificationSettings':
        if (update.int64('chat_id') != _chatId || _chatId == null) return;
        final settings = update.obj('notification_settings');
        if (settings == null) return;
        _presentation.add('mute', () {
          _notificationSettings = Map.of(settings);
          _isMuted = (settings.integer('mute_for') ?? 0) > 0;
        }, supplementary: false);
      case 'updateChatBlockList':
        if (update.int64('chat_id') != _chatId || _chatId == null) return;
        _presentation.add('block', () {
          _isBlocked = update.obj('block_list')?.type == 'blockListMain';
        }, supplementary: false);
      case 'updateUserStatus':
        if (update.int64('user_id') != widget.userId) return;
        final status = update.obj('status');
        _presentation.add('user-status', () {
          if (!_isBot) {
            _statusText = TDParse.userStatusFromStatus(status);
          }
        }, supplementary: false);
      case 'updateUserFullInfo':
        if (update.int64('user_id') != widget.userId) return;
        final full = update.obj('user_full_info');
        if (full == null) return;
        _presentation.add(ProfileLoadPart.full, () {
          final previousGroups = _groupsInCommonCount;
          final previousPreviews = _hasBotPreviews;
          _applyFullInfoFields(full);
          if (_isBot &&
              (previousGroups != _groupsInCommonCount ||
                  previousPreviews != _hasBotPreviews)) {
            _supplement('tabs', () => unawaited(_probeTabs()));
          }
          final personalId = _personalChatId;
          if (personalId == 0) {
            _personalChannelTitle = '';
          } else {
            _supplement(
              'personal-channel',
              () => unawaited(_loadPersonalChannelTitle(personalId)),
            );
          }
        }, supplementary: false);
    }
  }

  Future<void> _loadPersonalChannelTitle(int chatId) async {
    final current = _work.capture();
    final chat = await _safeQuery({'@type': 'getChat', 'chat_id': chatId});
    if (!current() || _personalChatId != chatId || chat == null) return;
    _presentation.add('personal-channel', () {
      if (_personalChatId == chatId)
        _personalChannelTitle = chat.str('title') ?? '';
    });
  }

  Future<void> _openPersonalChannel() async {
    if (_personalChatId == 0) return;
    final title = _personalChannelTitle.trim().isNotEmpty
        ? _personalChannelTitle.trim()
        : AppStrings.t(AppStringKeys.editProfilePersonalChannel);
    NavoRouter.openChatById(
      context,
      chatId: _personalChatId,
      title: title,
      replace: true,
    );
  }

  /// 资料页点头像：全屏预览全部头像，动态头像页直接播放动画（官方同款）。
  void _openAvatarAlbum() {
    if (_photos.isEmpty) return;
    showAdaptiveMediaRoute<void>(
      context: context,
      maxWidthFraction: 0.86,
      maxHeightFraction: 0.9,
      builder: (_) =>
          FullImageViewer.profilePhotos(photos: _photos, startIndex: 0),
    );
  }

  // MARK: - Build

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _profile,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final mode = _isMe
        ? PeerProfileMode.myProfile
        : (_isBot ? PeerProfileMode.bot : PeerProfileMode.user);
    final layout = profileActionLayoutFor(
      mode: mode,
      isMember: true,
      isMuted: _isMuted,
      isBlocked: _isBlocked,
      unavailable: _unavailable,
      canReport: _canReportChat,
      canCall: !_isMe && !_isBot && _canBeCalled,
      canVideoCall: !_isMe && !_isBot && _supportsVideoCalls,
      canGift: !_isMe && !_isBot && !_isDeleted,
      canJoinGroups: _isBot && _canJoinGroups,
      // Bot 主始终显示入口：未收录为「推广」，已收录为「刷新资料」。
      canPromote: _isBot,
      canRefreshListing:
          _isBot &&
          ResourceController.shared.hasActiveSubmission(widget.userId),
    );
    final localGift = _isMe ? context.watch<LocalGiftStyleStore>() : null;
    final localProfile = localGift?.profile;
    final useLocalBackdrop = localProfile?.hasBackdrop ?? false;
    if (kDebugMode && _isMe) {
      final sig =
          'name=${localProfile?.giftName} '
          'model=${localProfile?.modelEmojiId} '
          'center=${localProfile?.centerColor} '
          'edge=${localProfile?.edgeColor} '
          'symbol=${localProfile?.symbolEmojiId}';
      if (sig != _lastLocalGiftLog) {
        _lastLocalGiftLog = sig;
        debugPrint(
          '[profile-local-gift] enabled=${localProfile?.enabled} '
          '$sig useBackdrop=$useLocalBackdrop',
        );
      }
    }
    final useLocalSolid =
        (localProfile?.hasSolidColor ?? false) && !useLocalBackdrop;
    // 礼物状态（collectible emoji status）优先；未穿礼物但有
    // setProfileAccentColor 的背景 emoji 时，官方仍渲染渐变 + 图案。
    final hasGiftTheme =
        _giftBackdropCenter != null ||
        _giftBackdropEdge != null ||
        _emojiStatusSymbolId != 0;
    final useProfileBgEmoji =
        !useLocalBackdrop &&
        !useLocalSolid &&
        !hasGiftTheme &&
        _profileBackgroundEmojiId != 0;
    final accentInfo = _profileAccentColorId >= 0
        ? context.watch<ProfileAccentColorsStore>()[_profileAccentColorId]
        : null;
    final profilePalette =
        Theme.of(context).brightness == Brightness.dark &&
            (accentInfo?.darkColors.isNotEmpty ?? false)
        ? accentInfo!.darkColors
        : (accentInfo?.colors ?? const <Color>[]);
    final defaultBgCenter = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF2E3B52)
        : AppTheme.brand;
    final defaultBgEdge =
        Color.lerp(
          defaultBgCenter,
          Colors.black,
          Theme.of(context).brightness == Brightness.dark ? 0.6 : 0.45,
        ) ??
        defaultBgCenter;
    // profileAccentColors.background_colors are [edge, center] in TDLib.
    final profileBgCenter = profilePalette.isNotEmpty
        ? profilePalette.last
        : defaultBgCenter;
    final profileBgEdge = profilePalette.length > 1
        ? profilePalette.first
        : (profilePalette.isNotEmpty ? profilePalette.first : defaultBgEdge);
    final profileBgCenterRaw = profileBgCenter.toARGB32() & 0xFFFFFF;
    final profileBgEdgeRaw = profileBgEdge.toARGB32() & 0xFFFFFF;
    final backdropCenter = useLocalBackdrop
        ? localProfile!.centerColor
        : (useProfileBgEmoji ? profileBgCenterRaw : _giftBackdropCenter);
    final backdropEdge = useLocalBackdrop
        ? localProfile!.edgeColor
        : (useProfileBgEmoji ? profileBgEdgeRaw : _giftBackdropEdge);
    final backdropSymbol = useLocalBackdrop
        ? localProfile!.symbolColor
        : (useProfileBgEmoji ? 0xFFFFFF : _giftBackdropSymbol);
    final backdropSymbolEmoji = useLocalBackdrop
        ? localProfile!.symbolEmojiId
        : (useProfileBgEmoji
              ? _profileBackgroundEmojiId
              : _emojiStatusSymbolId);
    final localModelEmoji = useLocalBackdrop
        ? (localProfile?.modelEmojiId ?? 0)
        : 0;
    final effectiveEmojiStatusId = localModelEmoji != 0
        ? localModelEmoji
        : _emojiStatusId;
    final effectiveGiftName =
        useLocalBackdrop && (localProfile?.giftName.isNotEmpty ?? false)
        ? localProfile!.giftName
        : _emojiStatusGiftName;
    final effectiveIsCollectible =
        useLocalBackdrop || _emojiStatusIsCollectible;
    final localBrandEmoji = useLocalBackdrop
        ? 0
        : (useLocalSolid || (localProfile?.isActive ?? false)
              ? (localProfile?.emojiId ?? 0)
              : 0);
    final effectiveBrandEmoji = localBrandEmoji != 0
        ? localBrandEmoji
        : _brandEmojiId;
    final effectiveProfileAccent = useLocalSolid
        ? localProfile!.colorId
        : (useLocalBackdrop ? -1 : _profileAccentColorId);
    final pinnedProfileGifts = selectProfilePinnedGifts(
      _profileGiftCandidates,
      wornUpgradedGiftId: _emojiStatusUpgradedGiftId,
    );
    if (kDebugMode) {
      final signature =
          'accent=$effectiveProfileAccent palette=${profilePalette.length} '
          'candidates=${_profileGiftCandidates.length} '
          'pinned=${_profileGiftCandidates.where((gift) => gift.isPinned).length} '
          'upgraded=${_profileGiftCandidates.where((gift) => gift.isUpgraded).length} '
          'worn=${_emojiStatusUpgradedGiftId != 0} '
          'mounted=${pinnedProfileGifts.length}';
      if (signature != _lastProfileCoverLog) {
        _lastProfileCoverLog = signature;
        debugPrint('[profile-cover-state] $signature');
      }
    }

    return glass.GlassPage(
      enableBackgroundSampling: false,
      child: Scaffold(
        // Match the bright profile header without falling back to a flat
        // white sheet. The shared elevated token stays opaque and preserves
        // enough separation for the glass action and information cards.
        backgroundColor: opaqueSurfaceColor(context, elevated: true),
        body: ChatWallpaperLayer(
          child: PeerProfileShell(
            flightId: widget.onInspectorClose == null
                ? widget.folderChatId ?? widget.userId
                : null,
            title: _name,
            subtitle: _statusText,
            photo: _photo,
            actions: layout.primary,
            onAction: (kind) => _onProfileAction(kind, layout.overflow),
            prominentAction: (_isBot && _hasMainWebApp)
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: NavoGlassButton(
                        prominent: true,
                        onPressed: () => unawaited(_openMainMiniApp()),
                        child: Text(
                          AppStrings.t(AppStringKeys.miniAppOpenApp),
                          style: const TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                    ),
                  )
                : null,
            infoRows: _telegramInfoRows(),
            tabs: _tabsReady ? _visibleTabs : const [],
            botProfile: _isBot,
            preferredInitialTabKind: _isBot
                ? PeerProfileTabKind.botPreviews
                : null,
            tabBuilder: _buildProfileTab,
            onBack: widget.showBackButton
                ? widget.onInspectorClose ??
                      () => Navigator.of(context).maybePop()
                : null,
            onAvatarTap: _photos.isEmpty ? null : _openAvatarAlbum,
            onAppBarAction: _isMe
                ? _openEditProfile
                : ((_isBot && _isBotOwner)
                      ? _openBotEdit
                      : ((_isContact && !_isBot && !_isDeleted)
                            ? _openContactEdit
                            : null)),
            appBarActionIcon: _isMe ? HeroAppIcons.pen : HeroAppIcons.gear,
            isPremium: _isPremium || useLocalBackdrop,
            emojiStatusId: effectiveEmojiStatusId,
            emojiStatusIsCollectible: effectiveIsCollectible,
            isVerified: _isVerified,
            isScam: _isScam,
            isFake: _isFake,
            brandEmojiId: effectiveBrandEmoji,
            communityBadgeUserId: widget.userId,
            backdropCenterColor: backdropCenter,
            backdropEdgeColor: backdropEdge,
            backdropSymbolColor: backdropSymbol,
            backdropSymbolEmojiId: backdropSymbolEmoji,
            profileAccentColorId: effectiveProfileAccent,
            pinnedGifts: pinnedProfileGifts,
            onPinnedGiftTap: (gift) => unawaited(_openPinnedProfileGift(gift)),
            onEmojiStatusTap: effectiveEmojiStatusId == 0
                ? null
                : () => unawaited(
                    showPeerStatusDetail(
                      context,
                      ownerName: _name,
                      emojiStatusId: effectiveEmojiStatusId,
                      giftName: effectiveGiftName,
                      isCollectible: effectiveIsCollectible,
                      isOwner: _isMe,
                    ),
                  ),
            loading: _loading,
            errorKey: _loadError,
            onRetry: () {
              setState(() {
                _loading = true;
                _loadError = null;
                _tabsReady = false;
                _visibleTabs = const [];
              });
              unawaited(_load());
            },
          ),
        ),
      ),
    );
  }

  List<ProfileInfoRowData> _telegramInfoRows() {
    final rows = <ProfileInfoRowData>[];
    if (_chatId != null &&
        ct.ToolFlags.memory &&
        ct.tools.notes.values.any((n) => n['chat'] == _chatId!)) {
      rows.add(
        ProfileInfoRowData(
          title: ct.tr('Pending'),
          showChevron: true,
          onTap: () => ct.showNotes(context, _chatId!),
        ),
      );
    }
    if (_bio.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(
            _isBot ? AppStringKeys.aboutTitle : AppStringKeys.profileDetailBio,
          ),
          value: _bio,
          entities: _bioEntities.isNotEmpty
              ? _bioEntities
              : scanPlainTextEntities(_bio),
          multiline: true,
        ),
      );
    }
    if (_phone.isNotEmpty && !_isBot) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.editProfilePhone),
          value: _phone,
          accentValue: true,
          copyable: true,
        ),
      );
    }
    if (_usernames.isNotEmpty) {
      rows.insert(
        _isBot ? 0 : rows.length,
        ProfileInfoRowData.publicUsernames(
          usernames: _usernames,
          onQr: () => NavoRouter.pushPage<void>(
            context,
            QRCodeView(
              name: _name,
              invite: ChatInvite.public(_usernames.first),
              profilePhoto: _photo,
            ),
          ),
          onOpen: (url) => unawaited(openLink(context, url)),
        ),
      );
    }
    if (_isVerified || _hasBotVerification) {
      final isTelegramOnly = _isVerified && !_hasBotVerification;
      final isBotWithLabel =
          _hasBotVerification && _verificationName.isNotEmpty;
      if (isTelegramOnly) {
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.profileDetailVerification),
            value: AppStrings.t(AppStringKeys.profileDetailVerifiedByTelegram),
            accentValue: true,
          ),
        );
      } else if (isBotWithLabel) {
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.profileDetailVerification),
            value: _verificationName,
            accentValue: true,
          ),
        );
      }
      // Fallback: bot-verified without description → badge in header is enough
    }
    if (_birthday.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.profileDetailBirthday),
          value: _birthday,
        ),
      );
    }
    if (_location.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.profileDetailLocation),
          value: _location,
        ),
      );
    }
    if (_personalChatId != 0 && _personalChannelTitle.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.editProfilePersonalChannel),
          value: _personalChannelTitle,
          accentValue: true,
          showChevron: true,
          onTap: _openPersonalChannel,
        ),
      );
    }
    if (!_isMe && !_isDeleted && _chatId != null) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.chatInfoPinChat),
          trailingSwitch: (
            value: _isPinned,
            onChanged: (v) => unawaited(_setPinned(v)),
          ),
        ),
      );
    }
    rows.add(
      ProfileInfoRowData(
        title: AppStrings.t(AppStringKeys.chatInfoChatFolders),
        showChevron: true,
        onTap: _openChatFolders,
      ),
    );
    if (!_isMe && !_isBot && !_unavailable && !_isBlocked && _chatId != null) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.composerScheduledMessages),
          showChevron: true,
          onTap: () =>
              unawaited(showScheduledMessagesSheet(context, chatId: _chatId!)),
        ),
      );
    }
    if (!_isMe && !_isBot && !_unavailable && !_isBlocked && _chatId != null) {
      final smart = context.watch<SmartReplyController>();
      if (smart.integrated) {
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.smartReplyChatToggle),
            value: modeLabel(smart.behaviorFor(_chatId!)),
            showChevron: true,
            onTap: () => unawaited(chooseReplyMode(context, _chatId!)),
          ),
        );
      } else if (smart.available) {
        final masterOn = smart.enabled;
        final enabled = masterOn && smart.isChatEnabled(_chatId!);
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.smartReplyChatToggle),
            trailingSwitch: (
              value: enabled,
              onChanged: masterOn
                  ? (v) => smart.setChatEnabled(_chatId!, v)
                  : null,
            ),
          ),
        );
      }
    }
    if (!_isMe && !_isContact && !_isBot && !_unavailable && !_isBlocked) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.profileDetailAddFriend),
          accentValue: true,
          onTap: () => unawaited(_addToContacts()),
        ),
      );
    }
    if (widget.userId > 0) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.chatInfoPeerId),
          value: '${widget.userId}',
          copyable: true,
        ),
      );
    }
    // 机器人收益入口：仅所有者可查看（botInfo 的 BotFather 编辑链接只在
    // 所有者会话下下发，比 can_get_revenue_statistics 更可靠）；两行入口。
    if (_isBot && _isBotOwner) {
      final monetization = context.watch<MonetizationStore>();
      final status = monetization.starStatusFor(widget.userId);
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.monetizationStarsBalance),
          value: status != null && status.available > 0
              ? '⭐ ${status.available}'
              : '',
          showChevron: true,
          onTap: _openMonetization,
        ),
      );
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.monetizationTonBalance),
          value: (() {
            final ton = monetization.tonStatusFor(widget.userId);
            return ton != null && ton.available > 0
                ? '${formatTon(ton.available)} TON'
                : '';
          })(),
          showChevron: true,
          onTap: _openBotTon,
        ),
      );
    }
    return rows;
  }

  void _openBotTon() {
    NavoRouter.pushPage<void>(context, BotTonView(userId: widget.userId));
  }

  void _openBotEdit() {
    NavoRouter.pushPage<void>(
      context,
      BotEditView(
        userId: widget.userId,
        title: _name,
        ownerAdEntry: _isBotOwner && _meId != null
            ? OwnerAdEntry(chatId: widget.userId, ownerTg: _meId!)
            : null,
      ),
    );
  }

  Future<void> _openContactEdit() async {
    final changed = await NavoRouter.pushPage<bool>(
      context,
      ContactEditView(userId: widget.userId, title: _name),
    );
    if (changed == true && mounted) {
      await _load();
    }
  }

  void _openMonetization() {
    NavoRouter.pushPage<void>(
      context,
      MonetizationView(userId: widget.userId, title: _name),
    );
  }

  Widget _buildProfileTab(BuildContext context, PeerProfileTabKind kind) {
    if (kind == PeerProfileTabKind.badges) {
      return ProfileBadgesTab(userId: widget.userId, isMe: _isMe);
    }
    final cid = _chatId;
    final mediaTab = switch (kind) {
      PeerProfileTabKind.media => 0,
      PeerProfileTabKind.files => 1,
      PeerProfileTabKind.links => 2,
      PeerProfileTabKind.voice => 3,
      PeerProfileTabKind.music => 5,
      PeerProfileTabKind.gifs => 6,
      PeerProfileTabKind.polls => 7,
      _ => null,
    };
    if (mediaTab != null) {
      if (cid == null) {
        return const EmptyState(
          title: AppStringKeys.sharedMediaEmpty,
          icon: HeroAppIcons.images,
          compact: true,
        );
      }
      return SharedMediaView(
        chatId: cid,
        title: _name,
        initialTab: mediaTab,
        lockedTab: true,
        embedded: true,
        hideInternalTabs: true,
        showBackButton: false,
      );
    }
    if (kind == PeerProfileTabKind.groupsInCommon) {
      return GroupsInCommonTab(userId: widget.userId);
    }
    if (kind == PeerProfileTabKind.stories && cid != null) {
      return ProfileApiCollectionTab.stories(chatId: cid);
    }
    if (kind == PeerProfileTabKind.botPreviews) {
      return ProfileApiCollectionTab.botPreviews(userId: widget.userId);
    }
    if (kind == PeerProfileTabKind.savedMessages && cid != null) {
      return SavedMessagesTab(sourceChatId: _isMe ? null : cid);
    }
    if (kind == PeerProfileTabKind.similarBots) {
      return ProfileApiCollectionTab.similarBots(userId: widget.userId);
    }
    if (kind == PeerProfileTabKind.gifts) {
      // NestedScrollView supplies the profile header overlap through
      // MediaQuery on phones. GiftWall is already below the pinned tab bar;
      // consuming that top inset again made its first row sit noticeably
      // lower than media/files. Keep the same baseline as the other tabs.
      return MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: ListView(
          primary: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 48),
          children: [
            GiftWallSection(
              key: ValueKey('gifts-${widget.userId}'),
              userId: widget.userId,
              isMe: _isMe,
              onProfileGiftsChanged: (changes) =>
                  unawaited(_applyProfileGiftChanges(changes)),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Future<void> _setPinned(bool value) async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.clientId(slot);
    if (clientId == null) return;
    bool isCurrentAccount() =>
        mounted &&
        TdClient.shared.activeSlot == slot &&
        TdClient.shared.clientId(slot) == clientId;
    // 同样按需解析 _chatId：未解析时先解析成功再翻转开关，避免置顶
    // 开关在资料页外壳首帧“点了没反应”。
    final existing = _chatId;
    final chatId = (existing == null || existing == 0)
        ? await _ensureChatId()
        : existing;
    if (!isCurrentAccount()) return;
    if (chatId == null || chatId == 0) return;
    setState(() => _isPinned = value);
    final store = LocalPinStore.shared;
    await store.ensureSlotLoaded(slot: slot);
    if (!isCurrentAccount()) return;
    if (!value) {
      await store.setPinned(LocalPinStore.mainKey, chatId, false, slot: slot);
      if (!isCurrentAccount()) return;
      if (!_serverPinned) {
        if (mounted) setState(() => _isPinned = false);
        return;
      }
      try {
        await TdClient.shared.queryTo({
          '@type': 'toggleChatIsPinned',
          'chat_list': {'@type': 'chatListMain'},
          'chat_id': chatId,
          'is_pinned': false,
        }, clientId);
        if (!isCurrentAccount()) return;
        setState(() {
          _serverPinned = false;
          _isPinned = false;
        });
      } catch (e) {
        if (!isCurrentAccount()) return;
        setState(() => _isPinned = true);
        showToast(context, e.toString());
      }
      return;
    }
    try {
      await TdClient.shared.queryTo({
        '@type': 'toggleChatIsPinned',
        'chat_list': {'@type': 'chatListMain'},
        'chat_id': chatId,
        'is_pinned': true,
      }, clientId);
      if (!isCurrentAccount()) return;
      setState(() {
        _serverPinned = true;
        _isPinned = true;
      });
    } catch (e) {
      if (isServerPinLimitError(e)) {
        await store.setPinned(LocalPinStore.mainKey, chatId, true, slot: slot);
        if (!isCurrentAccount()) return;
        setState(() => _isPinned = true);
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatListLocalPinOnlyNotice),
        );
        return;
      }
      if (!isCurrentAccount()) return;
      setState(() {
        _isPinned =
            _serverPinned ||
            store.isPinned(LocalPinStore.mainKey, chatId, slot: slot);
      });
      showToast(context, e.toString());
    }
  }

  void _onProfileAction(
    ProfileActionKind kind,
    List<ProfileActionSpec> overflow,
  ) {
    switch (kind) {
      case ProfileActionKind.message:
        unawaited(_openChat());
      case ProfileActionKind.mute:
        unawaited(_setMuted(true));
      case ProfileActionKind.unmute:
        unawaited(_setMuted(false));
      case ProfileActionKind.call:
        _call(false);
      case ProfileActionKind.video:
        _call(true);
      case ProfileActionKind.gift:
        unawaited(_openSendGift());
      case ProfileActionKind.share:
        _shareCard();
      case ProfileActionKind.botPrivacy:
        unawaited(_openBotPrivacy());
      case ProfileActionKind.search:
        unawaited(_searchChat());
      case ProfileActionKind.unblock:
        unawaited(_setBlocked(false));
      case ProfileActionKind.stop:
      case ProfileActionKind.block:
        unawaited(_setBlocked(true));
      case ProfileActionKind.secretChat:
        unawaited(_startSecretChat());
      case ProfileActionKind.report:
        unawaited(_reportChat());
      case ProfileActionKind.more:
        _showOverflowMenu(overflow);
      case ProfileActionKind.openApp:
        unawaited(_openMainMiniApp());
      case ProfileActionKind.refreshListing:
        unawaited(openLink(context, botRefreshLink(widget.userId)));
      case ProfileActionKind.promote:
        // 首次投稿仍通过 hisou_bot 完成归属校验。
        unawaited(
          openLink(
            context,
            botSubmitLink(_usernames.isNotEmpty ? _usernames.first : ''),
          ),
        );
      case ProfileActionKind.addToGroupOrChannel:
        unawaited(_addBotToChat());
      case ProfileActionKind.setPhoto:
        NavoRouter.pushPage<void>(context, MyAlbumView(userId: widget.userId));
      case ProfileActionKind.editInfo:
      case ProfileActionKind.editUsername:
      case ProfileActionKind.settings:
        _openEditProfile();
      default:
        break;
    }
  }

  Future<void> _addBotToChat() async {
    final picked = await NavoRouter.pushPage<ChatPickerResult>(
      context,
      ChatPickerView(
        title: AppStringKeys.peerProfileActionAddToGroupOrChannel,
        alwaysReturnPickerResult: true,
        chatFilter: (chat) =>
            chat.kind == ChatKind.group || chat.kind == ChatKind.channel,
      ),
    );
    if (picked == null || !mounted) return;
    final added = await showBotPermissionSheet(
      context,
      botUserId: widget.userId,
      botTitle: _name,
      chat: picked.chat,
    );
    if (added == true && mounted) {
      showToast(context, AppStringKeys.botPermAdded);
    }
  }

  Future<void> _showOverflowMenu(List<ProfileActionSpec> overflow) async {
    if (overflow.isEmpty) {
      _moreMenu();
      return;
    }
    final action = await showNavoGlassActionSheet<ProfileActionKind>(
      context: context,
      actions: [
        for (final item in overflow)
          NavoGlassAction(
            label: item.labelKey,
            value: item.kind,
            destructive: item.destructive,
          ),
      ],
    );
    if (action != null && mounted) _onProfileAction(action, const []);
  }

  Future<void> _setMuted(bool muted) async {
    final cid = await _ensureChatId();
    if (!mounted || !_work.isCurrent || cid == null) return;
    final previous = Map<String, dynamic>.of(_notificationSettings);
    final next = TdRequestBuilders.notificationSettingsWithMute(
      _notificationSettings,
      muted: muted,
    );
    setState(() {
      _isMuted = muted;
      _notificationSettings = next;
    });
    try {
      await _queryOwned({
        '@type': 'setChatNotificationSettings',
        'chat_id': cid,
        'notification_settings': next,
      });
    } catch (_) {
      if (!mounted ||
          !_work.isCurrent ||
          !identical(_notificationSettings, next))
        return;
      setState(() {
        _isMuted = !muted;
        _notificationSettings = previous;
      });
      showToast(context, AppStringKeys.topicPostContentActionFailed);
    }
  }

  String _formatBirthday(Map<String, dynamic>? bd) {
    if (bd == null) return '';
    final d = bd.integer('day') ?? 0;
    final m = bd.integer('month') ?? 0;
    final y = bd.integer('year') ?? 0;
    if (d == 0 || m == 0) return '';
    final md = AppStrings.t(AppStringKeys.profileDetailMonthDayDate, {
      'value1': m,
      'value2': d,
    });
    return y > 0
        ? AppStrings.t(AppStringKeys.profileDetailYearMonthDate, {
            'value1': y,
            'value2': md,
          })
        : md;
  }

  /// Apply collectible emoji-status backdrop, with `user.upgraded_gift_colors`
  /// as fallback for the symbol pattern / accent colors.
  /// Local gift style (self only) overrides server collectible when enabled.
  void _applyGiftBackdrop(PeerEmojiStatus emoji, Map<String, dynamic> user) {
    if (_isMe) {
      final local = LocalGiftStyleStore.shared.profile;
      if (local.hasBackdrop) {
        _emojiStatusSymbolId = local.symbolEmojiId;
        _giftBackdropCenter = local.centerColor;
        _giftBackdropEdge = local.edgeColor;
        _giftBackdropSymbol = local.symbolColor;
        return;
      }
      if (local.hasSolidColor) {
        // Solid local palette is applied via profileAccentColorId in build.
        _emojiStatusSymbolId = 0;
        _giftBackdropCenter = null;
        _giftBackdropEdge = null;
        _giftBackdropSymbol = null;
        return;
      }
    }
    if (!emoji.isCollectible) {
      _emojiStatusSymbolId = 0;
      _giftBackdropCenter = null;
      _giftBackdropEdge = null;
      _giftBackdropSymbol = null;
      return;
    }
    _emojiStatusSymbolId = emoji.symbolCustomEmojiId;
    _giftBackdropCenter = emoji.backdropCenterColor;
    _giftBackdropEdge = emoji.backdropEdgeColor;
    _giftBackdropSymbol = emoji.backdropSymbolColor;

    final giftColors = user.obj('upgraded_gift_colors');
    if (kDebugMode &&
        giftColors == null &&
        _emojiStatusSymbolId == 0 &&
        _giftBackdropCenter == null &&
        _giftBackdropEdge == null) {
      debugPrint(
        '[profile-backdrop] collectible emoji status missing backdrop data: '
        'giftName=${emoji.giftName}',
      );
    }
    if (giftColors == null) return;
    if (_emojiStatusSymbolId == 0) {
      _emojiStatusSymbolId = giftColors.int64('symbol_custom_emoji_id') ?? 0;
    }
    // Prefer dark theme palette when backdrop RGB missing.
    if (_giftBackdropCenter == null || _giftBackdropEdge == null) {
      final colors = <int>[];
      final raw = giftColors['dark_theme_colors'];
      if (raw is List) {
        for (final v in raw) {
          if (v is int) {
            colors.add(v);
          } else if (v is num) {
            colors.add(v.toInt());
          } else if (v is String) {
            final parsed = int.tryParse(v);
            if (parsed != null) colors.add(parsed);
          }
        }
      }
      if (colors.isNotEmpty) {
        _giftBackdropEdge ??= colors.first;
        _giftBackdropCenter ??= colors.length > 1 ? colors[1] : colors.first;
      } else {
        _giftBackdropCenter ??= giftColors.integer('dark_theme_accent_color');
        _giftBackdropEdge ??= giftColors.integer('dark_theme_accent_color');
      }
    }
  }

  Future<void> _openSendGift() async {
    await GiftPickerView.show(context, userId: widget.userId, userName: _name);
  }
}
