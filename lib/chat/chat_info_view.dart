import '../tdlib/user_read_refresh.dart';
//
//  chat_info_view.dart
//
//  Telegram-style chat info for groups/channels/secret chats: collapsing
//  header, type-specific action bar, flat info rows, and embedded shared-media
//  / members tabs via PeerProfileShell.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ads/owner_ad_slots_view.dart';
import '../ai/smart_reply/smart_reply_controller.dart';
import '../app/navo_router.dart';
import '../auth/account_store.dart';
import '../boost/chat_boost_view.dart';
import '../bots/bot_edit_models.dart';
import '../bots/bot_edit_view.dart';
import '../call/group/group_call_ui.dart';
import '../chat/custom_emoji.dart';
import '../chats/local_pin_store.dart';
import '../community_passport/community_badge_catalog.dart';
import '../community_passport/community_badge_models.dart';
import '../community_passport/community_badges_tab.dart';
import '../community_passport/community_passport_api.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/presentation_change_set.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../gift/gift_picker_view.dart';
import '../gift/gift_wall.dart';
import '../l10n/telegram_language_controller.dart';
import '../monetization/bot_ton_view.dart';
import '../monetization/monetization_models.dart';
import '../monetization/monetization_store.dart';
import '../monetization/monetization_view.dart';
import '../profile/peer_profile/embedded_members_tab.dart';
import '../profile/peer_profile/peer_profile_mode.dart';
import '../profile/peer_profile/peer_profile_shell.dart';
import '../profile/peer_profile/profile_api_collection_tab.dart';
import '../profile/peer_profile/profile_info_rows.dart';
import '../profile/peer_profile/profile_tab_presence.dart';
import '../profile/peer_profile/saved_messages_tab.dart';
import '../profile/profile_detail_view.dart';
import '../profile/qr_code_view.dart';
import '../resource/resource_api.dart';
import '../resource/resource_controller.dart';
import '../settings/edit_field_view.dart';
import '../settings/translation_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/peer_details.dart';
import '../tdlib/td_client.dart';
import 'invite_preview.dart';
import 'message_report_sheet.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'auto_translate_chat_store.dart';
import 'channel_direct_messages.dart';
import 'channel_management_view.dart';
import 'chat_data_provider.dart';
import 'chat_folder_membership_view.dart';
import 'chat_invite.dart';
import 'chat_state_store.dart';
import 'chat_search_view.dart';
import 'group_management_view.dart';
import 'link_handler.dart';
import 'message_delete_options_sheet.dart';
import 'pinned_messages_view.dart';
import 'scheduled_messages_sheet.dart';
import 'shared_media_view.dart';

class ChatMember {
  ChatMember(this.id, this.name, this.photo);
  final int id;
  final String name;
  final TdFileRef? photo;
}

bool canStartVideoChatForStatus(Map<String, dynamic>? status) =>
    status?.type == 'chatMemberStatusCreator' ||
    (status?.type == 'chatMemberStatusAdministrator' &&
        status?.obj('rights')?.boolean('can_manage_video_chats') == true);

class ChatInfoView extends StatefulWidget {
  const ChatInfoView({
    super.key,
    required this.chatId,
    required this.title,
    this.onInspectorClose,
  });
  final void Function([int?])? onInspectorClose;
  final int chatId;
  final String title;

  @override
  State<ChatInfoView> createState() => _ChatInfoViewState();
}

class _ChatInfoViewState extends State<ChatInfoView>
    with WidgetsBindingObserver {
  late final ChatInfoViewModel _vm = ChatInfoViewModel(
    chatId: widget.chatId,
    title: widget.title,
    chatData: context.read<ChatDataProvider>(),
  );
  late final _badgeCatalog = CommunityBadgeCatalog(loadPage: _loadBadgePage);
  StreamSubscription<int>? _badgeAccounts;
  bool _badgesStarted = false;

  Future<CommunityBadgePage> _loadBadgePage(String? cursor) async {
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
    final page = await CommunityPassportApi.communityCampaigns(
      chatId: widget.chatId,
      viewerTgUserId: me.int64('id') ?? 0,
      cursor: cursor,
    );
    if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, client)) {
      throw const CommunityPassportException('account_changed');
    }
    return page;
  }

  void _onBadgeCatalog() {
    if (mounted) setState(() {});
  }

  void _refreshBadges() {
    if (_badgesStarted) unawaited(_badgeCatalog.refresh());
  }

  PresentationChangeTracker<int>? _managementChanges;

  void _onBadgeEvent() {
    if (CommunityBadgeCatalog.changes.value.$1 != widget.chatId) return;
    final changes = _managementChanges;
    if (changes == null) {
      _refreshBadges();
    } else {
      changes.markAffected(widget.chatId);
    }
  }

  Future<void> _manage(Widget page) async {
    if (_managementChanges != null) return;
    final changes = _managementChanges = PresentationChangeTracker<int>();
    try {
      await NavoRouter.pushPage<void>(context, page);
    } finally {
      _managementChanges = null;
      if (mounted && changes.changed) _refreshBadges();
    }
  }

  void _maybeLoadBadges() {
    if (_badgesStarted || _vm.isLoading || (!_vm.isGroup && !_vm.isChannel))
      return;
    _badgesStarted = true;
    _refreshBadges();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshBadges();
  }

  bool _tabsReady = false;
  List<PeerProfileTabSpec> _visibleTabs = const [];
  bool _hasSimilarChannels = false;
  int _probeGen = 0;
  bool _probeInFlight = false;
  PeerProfileMode get _mode {
    if (_vm.isSecret) return PeerProfileMode.secret;
    if (_vm.isChannel) return PeerProfileMode.channel;
    if (_vm.isGroup) return PeerProfileMode.group;
    if (_vm.userKind == PeerUserKind.selfUser ||
        (_vm.peerUserId != null &&
            _vm.peerUserId ==
                context.read<AccountStore?>()?.activeSummary?.userId)) {
      return PeerProfileMode.saved;
    }
    return _vm.isBot ? PeerProfileMode.bot : PeerProfileMode.user;
  }

  ({
    PeerProfileMode mode,
    bool canViewMembers,
    int memberCount,
    bool allowGifts,
  })?
  _lastProbeInputs;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _badgeCatalog.addListener(_onBadgeCatalog);
    CommunityBadgeCatalog.changes.addListener(_onBadgeEvent);
    _badgeAccounts = TdClient.shared.onActiveClientChanged.listen((_) {
      _badgeCatalog.reset();
      _refreshBadges();
    });
    // 确保申请/活动数据已同步，资料页的推广入口才能准确判断“已收录”。
    unawaited(ResourceController.shared.syncRemoteSubmissions());
    ResourceController.shared.addListener(_onResourceChanged);
    _vm.addListener(() {
      final notice = _vm.takeNotice();
      if (notice != null && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showToast(context, notice);
        });
      }
      if (mounted) {
        setState(() {});
        _maybeProbeTabs();
        _maybeLoadBadges();
      }
    });
    _vm.load();
  }

  void _onResourceChanged() {
    if (mounted) setState(() {});
  }

  ({
    PeerProfileMode mode,
    bool canViewMembers,
    int memberCount,
    bool allowGifts,
  })
  _probeInputs() => (
    mode: _mode,
    canViewMembers: _vm.canViewMembers,
    memberCount: _vm.memberCount,
    allowGifts: _vm.isChannel || _vm.isGroup,
  );

  /// 输入指纹驱动探测：群/频道的成员数与查看权限是后台渐进填充的，首次
  /// notify 时可能还是默认值；只有输入变化才重新探测（_probeGen 保证最后
  /// 一次生效，_probeInFlight 防重入），避免一次性探测把成员 tab 永远隐藏。
  void _maybeProbeTabs() {
    if (!mounted || _vm.isLoading || _vm.loadError != null) return;
    if (_probeInFlight) return;
    final inputs = _probeInputs();
    if (_lastProbeInputs == inputs) return;
    _lastProbeInputs = inputs;
    _probeInFlight = true;
    unawaited(_probeTabsAndSimilar());
  }

  Future<void> _probeTabsAndSimilar() async {
    final gen = ++_probeGen;
    try {
      final mode = _mode;
      final present = await probeProfileTabs(
        mode: mode,
        chatId: widget.chatId,
        userId: _vm.peerUserId ?? 0,
        canViewMembers: _vm.canViewMembers,
        memberCount: _vm.memberCount,
        allowGifts: _vm.isChannel || _vm.isGroup,
      );
      final similar = present.contains(PeerProfileTabKind.similarChannels);
      if (!mounted || gen != _probeGen) return;
      final candidates = profileTabsFor(
        mode: mode,
        canViewMembers: _vm.canViewMembers,
        showGifts: _vm.isChannel || _vm.isGroup,
      );
      setState(() {
        _tabsReady = true;
        _visibleTabs = filterProfileTabs(candidates, present);
        _hasSimilarChannels = similar;
      });
    } finally {
      _probeInFlight = false;
      // 探测期间输入又变化时（成员数/权限后台填充晚到），立即再探测一次。
      _maybeProbeTabs();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _badgeAccounts?.cancel();
    CommunityBadgeCatalog.changes.removeListener(_onBadgeEvent);
    _badgeCatalog.removeListener(_onBadgeCatalog);
    _badgeCatalog.dispose();
    ResourceController.shared.removeListener(_onResourceChanged);
    _vm.dispose();
    super.dispose();
  }

  /// Opens a child route that may return a message id to jump to. Bubbles the
  /// id up to the underlying [ChatView] via [Navigator.pop].
  Future<void> _openJumpTarget(Widget page) async {
    final messageId = await NavoRouter.pushPage<int>(context, page);
    if (!mounted || messageId == null || messageId == 0) return;
    _closeInfo(messageId);
  }

  void _closeInfo([int? messageId]) {
    final close = widget.onInspectorClose;
    if (close != null) {
      close(messageId);
    } else {
      Navigator.of(context).pop(messageId);
    }
  }

  void _openChatFolders() {
    NavoRouter.pushPage<void>(
      context,
      ChatFolderMembershipView(chatId: widget.chatId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final circleGroups = context.watch<ThemeController>().circularGroupAvatars;
    final mode = _mode;
    // A direct info route may resolve after navigation. Reuse the private
    // profile so its contact and bot actions have the same handlers.
    final userId = _vm.peerUserId;
    if (!_vm.isLoading &&
        _vm.kind == ChatPeerKind.privateChat &&
        mode != PeerProfileMode.saved &&
        userId != null) {
      return ProfileDetailView(
        userId: userId,
        name: _vm.title,
        folderChatId: widget.chatId,
        onInspectorClose: widget.onInspectorClose == null
            ? null
            : () => _closeInfo(),
      );
    }
    final alreadySubmitted = ResourceController.shared.hasActiveSubmission(
      widget.chatId,
    );
    // 右上角设置入口：群/频道管理员打开管理页；Bot 所有者打开原生编辑器，
    // 非所有者跳到 @BotFather 配置。
    final canOpenSettings = (_vm.isChannel || _vm.isGroup)
        ? _vm.canManageGroup
        : _vm.isBot;
    final layout = profileActionLayoutFor(
      mode: mode,
      isMember: _vm.isMember || (!_vm.isGroup && !_vm.isChannel),
      isMuted: _vm.isMuted,
      canJoin: _vm.canJoin,
      canLeave: _vm.canLeave,
      canReport: _vm.canReport,
      canShare: _vm.invite != null,
      unavailable:
          _vm.userKind == PeerUserKind.deleted ||
          _vm.userKind == PeerUserKind.system,
      hasDiscuss: _vm.linkedChatId != 0,
      canBoost:
          _vm.supergroupId != null &&
          _vm.isMember &&
          !_vm.isDirectMessagesGroup,
      canGift: _vm.isGroup || _vm.isChannel,
      hasSimilarChannels: _vm.isChannel && _hasSimilarChannels,
      // 群主/频道主始终显示入口：未收录为「推广」，已收录为「刷新资料」。
      canPromote:
          ((_vm.isGroup || _vm.isChannel) && _vm.isCreator) || _vm.isBot,
      canRefreshListing:
          ((_vm.isGroup || _vm.isChannel) &&
              _vm.isCreator &&
              alreadySubmitted) ||
          (_vm.isBot && alreadySubmitted),
      canDm:
          _vm.isChannel &&
          _vm.hasDirectMessages &&
          !_vm.isCreator &&
          _vm.membershipState != MembershipState.administrator,
    );
    return NavoGlassScaffold(
      // The profile header already uses the brighter navigation surface.
      // Keep the reading canvas in the same tonal family so the light theme
      // does not split into a white header and a cold grey body.
      backgroundColor: opaqueSurfaceColor(context, elevated: true),
      body: ChatWallpaperLayer(
        child: PeerProfileShell(
          flightId: widget.onInspectorClose == null ? widget.chatId : null,
          preferredInitialTabKind: PeerProfileTabKind.badges,
          title: mode == PeerProfileMode.saved
              ? AppStrings.t(AppStringKeys.savedMessagesTitle)
              : _vm.title,
          subtitle: mode == PeerProfileMode.saved ? '' : _profileSubtitle(),
          photo: _vm.photo,
          actions: _vm.isLoading ? const [] : layout.primary,
          onAction: (kind) => _onProfileAction(kind, layout.overflow),
          infoRows: [
            ..._profileInfoRows(),
            if (_badgesStarted &&
                _badgeCatalog.failed &&
                _badgeCatalog.items.isEmpty)
              ProfileInfoRowData(
                title: AppStrings.t('peerProfileTabBadges'),
                value: AppStrings.t('badgeCatalogRetry'),
                onTap: _refreshBadges,
                showChevron: true,
              ),
            if (_badgesStarted &&
                _badgeCatalog.canVerifyIdentity &&
                _badgeCatalog.items.isEmpty)
              ProfileInfoRowData(
                title: AppStrings.t('badgeCatalogBind'),
                onTap: () => bindCommunityBadgeIdentity(context, _badgeCatalog),
                showChevron: true,
              ),
          ],
          tabs: [
            if (_badgeCatalog.items.isNotEmpty)
              const PeerProfileTabSpec(
                kind: PeerProfileTabKind.badges,
                labelKey: AppStringKeys.peerProfileTabBadges,
              ),
            if (_tabsReady) ..._visibleTabs,
          ],
          tabBuilder: _buildProfileTab,
          onBack: _closeInfo,
          onAppBarAction: canOpenSettings ? _openSettings : null,
          appBarActionIcon: canOpenSettings ? HeroAppIcons.gear : null,
          isPremium: _vm.isPremium,
          emojiStatusId: _vm.emojiStatusId,
          emojiStatusIsCollectible: _vm.emojiStatusIsCollectible,
          isVerified: _vm.isVerified,
          isScam: _vm.isScam,
          isFake: _vm.isFake,
          brandEmojiId: _vm.brandEmojiId,
          squareAvatar: _vm.isGroup && !circleGroups,
          profileAccentColorId: _vm.profileAccentColorId,
          backdropCenterColor: _vm.backdropCenterColor,
          backdropEdgeColor: _vm.backdropEdgeColor,
          backdropSymbolColor: _vm.backdropSymbolColor,
          backdropSymbolEmojiId: _vm.backdropSymbolEmojiId,
          loading: _vm.isLoading,
          errorKey: _vm.loadError,
          onRetry: _vm.retry,
        ),
      ),
    );
  }

  String _profileSubtitle() {
    if (_vm.isSecret) return AppStrings.t(AppStringKeys.secretChatTitle);
    if (_vm.isChannel) {
      return _vm.memberCount > 0
          ? AppStrings.t(AppStringKeys.chatInfoSubscriberCount, {
              'value1': '${_vm.memberCount}',
            })
          : '';
    }
    if (_vm.isGroup) {
      if (_vm.memberCount <= 0) return '';
      return _vm.onlineMemberCount > 0
          ? AppStrings.t(AppStringKeys.chatMemberCountOnline, {
              'value1': '${_vm.memberCount}',
              'value2': '${_vm.onlineMemberCount}',
            })
          : AppStrings.t(AppStringKeys.chatMemberCount, {
              'value1': '${_vm.memberCount}',
            });
    }
    if (_vm.isBot) {
      return TDParse.botMonthlyActiveUsersLabelForCount(_vm.botActiveUserCount);
    }
    if (_vm.username?.isNotEmpty ?? false) return '@${_vm.username}';
    return '';
  }

  List<ProfileInfoRowData> _profileInfoRows() {
    final rows = <ProfileInfoRowData>[];
    final peerId = _vm.peerUserId;
    final saved = _mode == PeerProfileMode.saved;
    if ((saved || _vm.isSecret) && peerId != null) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(
            saved
                ? AppStringKeys.topicChatMyProfile
                : AppStringKeys.peerColorTabProfile,
          ),
          showChevron: true,
          onTap: () => NavoRouter.openUserProfile(
            context,
            userId: peerId,
            folderChatId: saved ? widget.chatId : null,
          ),
        ),
      );
    }
    if ((_vm.isGroup || _vm.isChannel) && _vm.canStartVideoChat) {
      rows.add(
        ProfileInfoRowData(
          title: gc(context, _vm.isChannel ? 'Live' : 'VideoChat'),
          showChevron: true,
          onTap: () => unawaited(openGroupCall(context, widget.chatId)),
        ),
      );
    }
    if (!_vm.isSecret) {
      final autoTranslateStore = context.watch<AutoTranslateChatStore>();
      final translation = context.watch<TranslationController>();
      final translationAvailable = translation.enabled;
      final accountId = context.read<AccountStore?>()?.activeSummary?.userId;
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.translationChatAutoTranslate),
          subtitle: translationAvailable
              ? null
              : AppStrings.t(AppStringKeys.translationAutoTranslateGlobalOff),
          trailingSwitch: (
            value:
                translationAvailable &&
                autoTranslateStore.isChatEnabled(
                  widget.chatId,
                  defaultEnabled: translation.autoTranslateEnabled,
                  accountId: accountId,
                ),
            onChanged: translationAvailable
                ? (value) {
                    autoTranslateStore.setChatEnabled(
                      widget.chatId,
                      value,
                      accountId: accountId,
                    );
                    if (value) {
                      showToast(
                        context,
                        AppStringKeys.translationAutoTranslateHint,
                        visibleFor: const Duration(milliseconds: 2200),
                      );
                    }
                  }
                : null,
          ),
        ),
      );
    }
    if (_mode != PeerProfileMode.saved &&
        (_vm.description.isNotEmpty || _vm.canChangeInfo)) {
      final desc = _vm.description;
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(
            _vm.isBot
                ? AppStringKeys.aboutTitle
                : AppStringKeys.chatInfoSection,
          ),
          value: desc.isNotEmpty
              ? desc
              : AppStrings.t(AppStringKeys.chatInfoCreate),
          entities: desc.isNotEmpty ? scanPlainTextEntities(desc) : const [],
          multiline: true,
          onTap: _vm.canChangeInfo ? _editGroupDescription : null,
        ),
      );
    }
    if (_mode != PeerProfileMode.saved && _vm.usernames.isNotEmpty) {
      rows.add(
        ProfileInfoRowData.publicUsernames(
          usernames: _vm.usernames,
          onOpen: (url) => unawaited(openLink(context, url)),
          onQr: _openQR,
        ),
      );
    } else if (_vm.inviteLink.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.chatInfoShareLink),
          value: _vm.inviteLink,
          onQr: _openQR,
          accentValue: true,
          copyable: true,
        ),
      );
    }
    if (_vm.isVerified || _vm.hasBotVerification) {
      final isTelegramOnly = _vm.isVerified && !_vm.hasBotVerification;
      final isBotWithLabel =
          _vm.hasBotVerification && _vm.botVerificationLabel.isNotEmpty;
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
            value: _vm.botVerificationLabel,
            accentValue: true,
          ),
        );
      }
      // Fallback: bot-verified without description → badge in header is enough
    }
    if (_vm.groupNumber.isNotEmpty) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.chatInfoPeerId),
          value: _vm.groupNumber,
          copyable: true,
        ),
      );
    }
    if (!_vm.isSecret && (!_vm.isChannel || _vm.canManageGroup) && !_vm.isBot) {
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.composerScheduledMessages),
          showChevron: true,
          onTap: () => unawaited(
            showScheduledMessagesSheet(context, chatId: widget.chatId),
          ),
        ),
      );
    }
    if (!_vm.isGroup &&
        !_vm.isChannel &&
        !_vm.isBot &&
        !_vm.isSecret &&
        _mode != PeerProfileMode.saved) {
      final smart = context.watch<SmartReplyController>();
      final masterOn = smart.enabled;
      final enabled = masterOn && smart.isChatEnabled(widget.chatId);
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.smartReplyChatToggle),
          trailingSwitch: (
            value: enabled,
            onChanged: masterOn
                ? (v) => smart.setChatEnabled(widget.chatId, v)
                : null,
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
    rows.add(
      ProfileInfoRowData(
        title: telegramText(AppStringKeys.chatInfoPinnedHighlights),
        showChevron: true,
        onTap: () => unawaited(
          _openJumpTarget(
            PinnedMessagesView(chatId: widget.chatId, title: widget.title),
          ),
        ),
      ),
    );
    rows.add(
      ProfileInfoRowData(
        title: AppStrings.t(AppStringKeys.chatInfoPinChat),
        trailingSwitch: (
          value: _vm.isPinned,
          onChanged: (v) => _vm.setPinned(v),
        ),
      ),
    );
    if (!_vm.isGroup) {
      if (_vm.canClearHistory) {
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.chatInfoClearHistory),
            destructive: true,
            onTap: _clearHistory,
          ),
        );
      }
      if (_vm.isSecret && _vm.canClearHistory) {
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.secretChatDelete),
            destructive: true,
            onTap: _deleteSecret,
          ),
        );
      }
    }
    // 收益入口：频道单行收益；机器人 Stars 余额 + TON 余额（占位）两行。
    final monetization = context.watch<MonetizationStore>();
    final channelOwner = _vm.isChannel ? widget.chatId : null;
    final botOwner = _vm.isBot ? _vm.peerUserId : null;
    final canSeeRevenue =
        _vm.canGetRevenueStatistics || _vm.canGetStarRevenueStatistics;
    if (canSeeRevenue && channelOwner != null) {
      final starStatus = monetization.starStatusFor(channelOwner);
      final chatAmount = monetization.chatAmountFor(channelOwner);
      final hasStars =
          (starStatus?.available ?? 0) > 0 ||
          monetization.hasStarTransactions(channelOwner);
      final hasChatTon =
          (chatAmount?.available ?? 0) > 0 ||
          monetization.hasChatTransactions(channelOwner);
      if (hasStars || hasChatTon) {
        final parts = <String>[
          if (starStatus != null && starStatus.available > 0)
            '⭐ ${formatStarsCount(starStatus.available)}',
          if (chatAmount != null && chatAmount.available > 0)
            '${formatTon(chatAmount.available)} ${chatAmount.cryptocurrency}',
        ];
        rows.add(
          ProfileInfoRowData(
            title: AppStrings.t(AppStringKeys.monetizationTitle),
            value: parts.join(' · '),
            showChevron: true,
            onTap: _openMonetization,
          ),
        );
      }
    } else if (_vm.isBotOwner && botOwner != null) {
      final starStatus = monetization.starStatusFor(botOwner);
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.monetizationStarsBalance),
          value: starStatus != null && starStatus.available > 0
              ? '⭐ ${starStatus.available}'
              : '',
          showChevron: true,
          onTap: _openMonetization,
        ),
      );
      rows.add(
        ProfileInfoRowData(
          title: AppStrings.t(AppStringKeys.monetizationTonBalance),
          showChevron: true,
          onTap: _openBotTon,
        ),
      );
    }
    return rows;
  }

  void _openBotTon() {
    NavoRouter.pushPage<void>(context, BotTonView(userId: _vm.peerUserId ?? 0));
  }

  void _openMonetization() {
    if (_vm.isChannel) {
      NavoRouter.pushPage<void>(
        context,
        MonetizationView(
          chatId: widget.chatId,
          title: _vm.title,
          isChannel: true,
        ),
      );
      return;
    }
    final userId = _vm.peerUserId;
    if (userId == null) return;
    NavoRouter.pushPage<void>(
      context,
      MonetizationView(userId: userId, title: _vm.title),
    );
  }

  Widget _buildProfileTab(BuildContext context, PeerProfileTabKind kind) {
    if (kind == PeerProfileTabKind.badges)
      return CommunityBadgesTab(catalog: _badgeCatalog);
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
      return SharedMediaView(
        chatId: widget.chatId,
        title: widget.title,
        initialTab: mediaTab,
        lockedTab: true,
        embedded: true,
        hideInternalTabs: true,
        showBackButton: false,
      );
    }
    if (kind == PeerProfileTabKind.members) {
      return EmbeddedMembersTab(
        chatId: widget.chatId,
        title: _vm.title,
        isChannel: _vm.isChannel,
      );
    }
    if (kind == PeerProfileTabKind.stories) {
      return ProfileApiCollectionTab.stories(chatId: widget.chatId);
    }
    if (kind == PeerProfileTabKind.savedMessages) {
      return SavedMessagesTab(
        sourceChatId: _mode == PeerProfileMode.saved ? null : widget.chatId,
        onJump: _mode == PeerProfileMode.saved ? _closeInfo : null,
      );
    }
    if (kind == PeerProfileTabKind.similarChannels) {
      return ProfileApiCollectionTab.similarChannels(chatId: widget.chatId);
    }
    if (kind == PeerProfileTabKind.botPreviews && _vm.peerUserId != null) {
      return ProfileApiCollectionTab.botPreviews(userId: _vm.peerUserId!);
    }
    if (kind == PeerProfileTabKind.similarBots && _vm.peerUserId != null) {
      return ProfileApiCollectionTab.similarBots(userId: _vm.peerUserId!);
    }
    if (kind == PeerProfileTabKind.gifts) {
      return MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: ListView(
          primary: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 48),
          children: [
            GiftWallSection(
              key: ValueKey('gifts-chat-${widget.chatId}'),
              chatId: widget.chatId,
              isMe: false,
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  /// 资料页右上角「设置」：群/频道打开管理页；Bot 所有者打开原生编辑器，
  /// 非所有者跳到 @BotFather 配置。
  void _openSettings() {
    final ownerAdEntry = (_vm.isOwnerAdsEligible && _vm.meId != null)
        ? OwnerAdEntry(chatId: widget.chatId, ownerTg: _vm.meId!)
        : null;
    if (_vm.isChannel) {
      unawaited(
        _manage(
          ChannelManagementView(
            chatId: widget.chatId,
            title: _vm.title,
            ownerAdEntry: ownerAdEntry,
          ),
        ),
      );
      return;
    }
    if (_vm.isGroup) {
      unawaited(
        _manage(
          GroupManagementView(
            chatId: widget.chatId,
            title: _vm.title,
            ownerAdEntry: ownerAdEntry,
          ),
        ),
      );
      return;
    }
    if (_vm.isBot) {
      final userId = _vm.peerUserId;
      if (_vm.isBotOwner && userId != null) {
        NavoRouter.pushPage<void>(
          context,
          BotEditView(
            userId: userId,
            title: _vm.title,
            ownerAdEntry: ownerAdEntry,
          ),
        );
        return;
      }
      unawaited(openLink(context, 'https://t.me/BotFather'));
    }
  }

  void _onProfileAction(
    ProfileActionKind kind,
    List<ProfileActionSpec> overflow,
  ) {
    switch (kind) {
      case ProfileActionKind.search:
        unawaited(
          _openJumpTarget(
            ChatSearchView(
              chatId: widget.chatId,
              title: _vm.title,
              secret: _vm.isSecret,
            ),
          ),
        );
      case ProfileActionKind.message:
        _closeInfo();
      case ProfileActionKind.dmMessage:
        unawaited(_openDirectMessages());
      case ProfileActionKind.mute:
        unawaited(_vm.setMuted(true));
      case ProfileActionKind.unmute:
        unawaited(_vm.setMuted(false));
      case ProfileActionKind.join:
        unawaited(_joinChat());
      case ProfileActionKind.leave:
        unawaited(_leaveChat());
      case ProfileActionKind.report:
        unawaited(_reportChat());
      case ProfileActionKind.share:
        unawaited(_shareChat());
      case ProfileActionKind.discuss:
        unawaited(_openDiscuss());
      case ProfileActionKind.boost:
        unawaited(_boostChat());
      case ProfileActionKind.gift:
        unawaited(_openGift());
      case ProfileActionKind.qrCode:
        _openQR();
      case ProfileActionKind.more:
        _showOverflowMenu(overflow);
      case ProfileActionKind.similarChannels:
        unawaited(_openSimilarChannels());
      case ProfileActionKind.refreshListing:
        unawaited(openLink(context, botRefreshLink(widget.chatId)));
      case ProfileActionKind.promote:
        // 首次投稿仍通过 hisou_bot 完成归属校验。
        unawaited(_openSubmitListing());
      default:
        break;
    }
  }

  Future<void> _openSubmitListing() async {
    await _vm.ensureActionDataResolved();
    if (!mounted) return;
    final username = _vm.username ?? '';
    if (username.isEmpty) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    await openLink(context, botSubmitLink(username));
  }

  Future<void> _openDirectMessages() async {
    await openChannelDirectMessages(
      context,
      chatId: widget.chatId,
      title: _vm.title,
    );
  }

  Future<void> _openGift() async {
    await GiftPickerView.show(
      context,
      chatId: widget.chatId,
      chatTitle: _vm.title,
    );
  }

  Future<void> _openSimilarChannels() async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getChatSimilarChats',
        'chat_id': widget.chatId,
      });
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      if (!mounted) return;
      if (ids.isEmpty) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.peerProfileActionSimilarChannels),
        );
        return;
      }
      final entries = <({int id, String title, TdFileRef? photo})>[];
      for (final id in ids.take(40)) {
        try {
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': id,
          });
          entries.add((
            id: id,
            title: chat.str('title') ?? '$id',
            photo: TDParse.smallPhoto(chat.obj('photo')),
          ));
        } catch (_) {}
      }
      if (!mounted || entries.isEmpty) return;
      await showGlassSheet<void>(
        context: context,
        scrollMode: OverlayScrollMode.content,
        builder: (sheetCtx) {
          final c = sheetCtx.colors;
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    AppStrings.t(
                      AppStringKeys.peerProfileActionSimilarChannels,
                    ),
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                for (final e in entries)
                  ListTile(
                    leading: PhotoAvatar(
                      title: e.title,
                      photo: e.photo,
                      size: 40,
                    ),
                    title: Text(e.title),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      NavoRouter.openChatById(
                        context,
                        chatId: e.id,
                        title: e.title,
                        replace: true,
                      );
                    },
                  ),
              ],
            ),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _showOverflowMenu(List<ProfileActionSpec> overflow) async {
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

  Future<void> _boostChat() async {
    await ChatBoostView.show(context, chatId: widget.chatId, title: _vm.title);
  }

  Future<void> _joinChat() async {
    try {
      await _vm.joinChat();
      if (mounted && _vm.isMember)
        showToast(context, AppStringKeys.resourceJoined);
    } catch (error) {
      if (mounted) showToast(context, inviteJoinNotice(error));
    }
  }

  Future<void> _reportChat() async {
    try {
      final clientId = TdClient.shared.requestClientId;
      final submitted = await showChatReportFlow(
        context,
        chatId: widget.chatId,
        query: (request) => TdClient.shared.queryTo(request, clientId),
      );
      if (mounted && submitted)
        showToast(context, AppStringKeys.chatReportSent);
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }

  Future<void> _shareChat() async {
    // 外壳首帧时 username/inviteLink 可能尚未填充：按需解析后再分享，
    // 避免「分享」按钮静默失效；仍为空给用户明确提示。
    await _vm.ensureActionDataResolved();
    if (!mounted) return;
    final invite = _vm.invite;
    if (invite == null || invite.url.isEmpty) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    await shareTextLink(context, invite.url);
  }

  Future<void> _openDiscuss() async {
    await _vm.ensureActionDataResolved();
    if (!mounted) return;
    if (_vm.linkedChatId == 0) {
      showToast(context, AppStringKeys.groupManagementLoadFailed);
      return;
    }
    NavoRouter.openChatById(
      context,
      chatId: _vm.linkedChatId,
      title: AppStrings.t(AppStringKeys.chatInfoDiscussionGroup),
    );
  }

  Future<void> _deleteSecret() async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.secretChatDelete,
      message: AppStringKeys.secretChatDeleteConfirm,
      confirmText: AppStringKeys.secretChatDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _vm.deleteSecretChat();
      if (mounted) _closeInfo();
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }

  void _openQR() {
    NavoRouter.pushPage<void>(
      context,
      QRCodeView(
        name: _vm.title,
        chatId: widget.chatId,
        isGroup: _vm.isGroup,
        isChannel: _vm.isChannel,
        invite: _vm.invite,
        profilePhoto: _vm.photo,
      ),
    );
  }

  Future<void> _editGroupDescription() async {
    if (!_vm.canChangeInfo) return;
    final value = await NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: AppStringKeys.editProfileBio,
        initial: _vm.description,
        maxLength: 255,
        multiline: true,
      ),
    );
    if (!mounted || value == null || value == _vm.description) return;
    try {
      await TdClient.shared.query({
        '@type': 'setChatDescription',
        'chat_id': _vm.chatId,
        'description': value,
      });
      setState(() => _vm.description = value);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.groupManagementEditFailed);
      }
    }
  }

  Future<void> _clearHistory() async {
    final canRevokeForBoth =
        _vm.kind == ChatPeerKind.privateChat &&
        !_vm.isBot &&
        _vm.userKind != PeerUserKind.selfUser &&
        _vm.userKind != PeerUserKind.system;
    final revoke = await showClearHistoryConfirm(
      context,
      canRevokeForBoth: canRevokeForBoth,
    );
    if (!mounted || revoke == null) return;
    try {
      await _vm.clearHistory(revoke: revoke);
      if (mounted) _closeInfo();
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }

  Future<void> _leaveChat() async {
    final title = _vm.isChannel
        ? AppStringKeys.topicChatLeaveChannel
        : AppStringKeys.chatInfoLeaveGroup;
    final confirmed = await confirmDialog(
      context,
      title: title,
      message: AppStrings.t(AppStringKeys.channelManagementLeaveConfirm, {
        'value1': _vm.title,
      }),
      confirmText: title,
      destructive: true,
    );
    if (!confirmed || !mounted || !_vm.canLeave) return;
    try {
      await _vm.leaveChat();
      if (mounted) _closeInfo();
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }
}

class ChatInfoViewModel extends ChangeNotifier {
  ChatInfoViewModel({
    required this.chatId,
    required this.title,
    ChatDataProvider? chatData,
  }) : _chatData = chatData;

  final int chatId;
  final ChatDataProvider? _chatData;
  String title;
  TdFileRef? photo;
  ChatPeerKind kind = ChatPeerKind.unknown;
  PeerUserKind userKind = PeerUserKind.unknown;
  bool isGroup = false;
  bool isChannel = false;
  bool isSecret = false;
  bool canClearHistory = false;
  bool canReport = false;
  MembershipState membershipState = MembershipState.unknown;
  bool get canJoin =>
      isGroup &&
      !isDirectMessagesGroup &&
      kind != ChatPeerKind.basicGroup &&
      !isMember &&
      (membershipState == MembershipState.left ||
          membershipState == MembershipState.restricted ||
          membershipState == MembershipState.creator);
  bool get canLeave =>
      isGroup &&
      !isDirectMessagesGroup &&
      isMember &&
      membershipState != MembershipState.unknown;
  bool _membersVisible = false;
  int _muteRevision = 0;
  bool isBot = false;
  int botActiveUserCount = 0;
  bool isPremium = false;
  int emojiStatusId = 0;
  String emojiStatusGiftName = '';
  bool emojiStatusIsCollectible = false;
  int? backdropCenterColor;
  int? backdropEdgeColor;
  int? backdropSymbolColor;
  int backdropSymbolEmojiId = 0;
  bool isVerified = false;
  bool isScam = false;
  bool isFake = false;
  int brandEmojiId = 0;
  bool hasBotVerification = false;
  String botVerificationLabel = '';
  int profileAccentColorId = -1;
  bool canGetRevenueStatistics = false;
  bool canGetStarRevenueStatistics = false;
  bool isBotOwner = false;

  /// Owner Ads 入口资格：频道/群主（isCreator）或 Bot 主（isBotOwner）。
  bool get isOwnerAdsEligible =>
      ((isGroup || isChannel) && isCreator) || (isBot && isBotOwner);
  bool isLoading = true;
  String? loadError;
  int? peerUserId;
  int? meId;
  int? supergroupId;
  String description = '';
  String inviteLink = '';
  ChatInvite? get invite => usernames.isNotEmpty
      ? ChatInvite.public(usernames.first)
      : inviteLink.isEmpty
      ? null
      : ChatInvite.original(inviteLink);
  int linkedChatId = 0;
  int directMessagesChatId = 0;
  bool hasDirectMessages = false;
  bool isDirectMessagesGroup = false;
  bool canEnablePaidMessages = false;
  int paidMessageStarCount = 0;
  int memberCount = 0;
  int onlineMemberCount = 0;
  String groupNumber = ''; // supergroup / basic-group id, shown as 群号
  List<String> usernames = const [];
  String? get username => usernames.firstOrNull;
  bool get isPublic => usernames.isNotEmpty;
  bool isPinned = false;
  bool _serverPinned = false;
  bool isMuted = false;
  bool isArchived = false;
  int autoDeleteTime = 0;
  List<ChatMember> members = [];
  bool canInvite = false;
  bool canManageGroup = false;
  bool canStartVideoChat = false;
  bool isCreator = false;
  bool canChangeInfo = false;
  bool canViewMembers = false;
  bool canChangeAutoDelete = false;
  bool isMember = false; // confirmed member → may quit; false hides 退出
  bool _loaded = false;
  bool _disposed = false;
  int _sharedChatRevision = -1;
  String? _notice;
  StreamSubscription<Map<String, dynamic>>? _subscription;
  StreamSubscription<ChatStateChange>? _chatStateSubscription;
  StreamSubscription<TelegramEntityChange>? _entitySubscription;
  int? _ownerSlot;
  int? _ownerClient;
  bool get _isCurrentAccount =>
      !_disposed &&
      _ownerSlot == TdClient.shared.activeSlot &&
      _ownerClient == TdClient.shared.clientId(_ownerSlot!);

  Map<String, dynamic> _notificationSettings = const {};

  String? takeNotice() {
    final value = _notice;
    _notice = null;
    return value;
  }

  void load() {
    if (_loaded) return;
    _loaded = true;
    _ownerSlot = TdClient.shared.activeSlot;
    _ownerClient = TdClient.shared.clientId(_ownerSlot!);
    _subscription = TdClient.shared.subscribe().listen((update) {
      if (_isCurrentAccount && !TelegramEntityStore.isEntityUpdate(update.type))
        _handleUpdate(update);
    });
    _entitySubscription = TelegramEntityStore.shared.changes.listen((change) {
      if (!_isCurrentAccount || change.accountSlot != _ownerSlot) return;
      final update = TelegramEntityStore.shared.updateForChange(change);
      if (update != null) _handleUpdate(update);
    });
    _chatStateSubscription = ChatStateStore.shared.changes.listen((change) {
      if (change.key.chatId == chatId &&
          change.key.accountSlot == _ownerSlot &&
          _isCurrentAccount) {
        _onSharedChatChanged(change.fields);
      }
    });
    _loadAsync();
  }

  /// Chat shell fields arrive through the shared provider first.  The local
  /// TDLib subscription remains responsible only for this page's specialised
  /// metadata/actions; it no longer needs a second getChat round-trip.
  void _onSharedChatChanged(Set<String> fields) {
    final source = ChatStateStore.shared;
    final revision = source.revision(chatId);
    if (revision == _sharedChatRevision) return;
    _sharedChatRevision = revision;
    final state = source.state(chatId);
    if (state == null) return;
    _applyChatShell(state.raw, fields: fields);
    if (!isLoading) _safeNotify();
  }

  void retry() {
    if (!isUserReadRefresh) {
      runUserReadRefresh(retry);
      return;
    }
    if (isLoading) return;
    isLoading = true;
    loadError = null;
    _safeNotify();
    _loadAsync();
  }

  Future<void> _loadAsync() async {
    // 缓存优先：已经看过的聊天先用本地实体渲染外壳，网络刷新在后台补齐。
    final cachedChat = TelegramEntityStore.shared.cached(
      TelegramEntityType.chat,
      chatId,
    );
    if (cachedChat != null) {
      ChatStateStore.shared.seedChat(cachedChat);
      _applyChatShell(cachedChat);
      loadError = null;
      isLoading = false;
      _safeNotify();
    }
    Map<String, dynamic> chat;
    try {
      chat =
          await (_chatData?.ensureChat(chatId) ??
              TelegramEntityStore.shared.getChat(chatId));
    } catch (_) {
      if (!_isCurrentAccount) return;
      _loaded = false;
      isLoading = false;
      loadError = AppStringKeys.groupManagementLoadFailed;
      _safeNotify();
      return;
    }
    if (!_isCurrentAccount) return;
    loadError = null;
    ChatStateStore.shared.seedChat(chat);
    _applyChatShell(chat);
    await LocalPinStore.shared.ensureSlotLoaded();
    if (!_isCurrentAccount) return;
    isPinned =
        _serverPinned ||
        LocalPinStore.shared.isPinned(LocalPinStore.mainKey, chatId);
    // 外壳已可渲染：私聊完整资料 / 群组元数据 / 成员列表在后台渐进填充。
    isLoading = false;
    _safeNotify();
    if (peerUserId != null) await _loadPrivatePeer(peerUserId!);
    if (!_isCurrentAccount) return;
    if (isGroup) {
      final selfStatus = await _loadGroupMeta(chat);
      if (!_isCurrentAccount) return;
      await _loadSelfPermissions(chat, status: selfStatus);
      if (!_isCurrentAccount) return;
    }
    _safeNotify();
    await _loadMembers(chat);
    if (!_isCurrentAccount) return;
    _safeNotify();
  }

  /// 应用 getChat 返回的“外壳”字段（标题/头像/类型/通知等），缓存命中和
  /// 网络刷新共用，保证资料页能第一时间渲染。
  void _applyChatShell(Map<String, dynamic> chat, {Set<String>? fields}) {
    bool includes(String field) => fields == null || fields.contains(field);
    if (includes('title')) {
      final t = chat.str('title');
      if (t != null && t.isNotEmpty) title = t;
    }
    if (includes('photo')) photo = TDParse.smallPhoto(chat.obj('photo'));
    if (includes('profile_accent_color_id') || includes('accent_color_id')) {
      profileAccentColorId =
          chat.integer('profile_accent_color_id') ??
          chat.integer('accent_color_id') ??
          -1;
    }
    // 群/频道/私聊统一从 chat.emoji_status 解析礼物背景（durov 频道等）。
    if (includes('emoji_status')) {
      final emoji = TDParse.peerEmojiStatus(chat);
      emojiStatusId = emoji.customEmojiId;
      emojiStatusGiftName = emoji.giftName;
      emojiStatusIsCollectible = emoji.isCollectible;
      backdropCenterColor = emoji.backdropCenterColor;
      backdropEdgeColor = emoji.backdropEdgeColor;
      backdropSymbolColor = emoji.backdropSymbolColor;
      backdropSymbolEmojiId = emoji.symbolCustomEmojiId;
    }
    // 预解析礼物 model / 图案符号：资料页首帧即命中缓存，避免 tgs 下载
    // 前的空白窗口。
    if (includes('emoji_status')) {
      if (emojiStatusId != 0) CustomEmojiCenter.shared.request(emojiStatusId);
      if (backdropSymbolEmojiId != 0) {
        CustomEmojiCenter.shared.request(backdropSymbolEmojiId);
      }
    }
    onlineMemberCount =
        TelegramEntityStore.shared.onlineMemberCount(chatId) ??
        onlineMemberCount;
    if (includes('can_be_reported'))
      canReport = chat.boolean('can_be_reported') == true;
    if (includes('can_be_deleted_only_for_self'))
      canClearHistory = chat.boolean('can_be_deleted_only_for_self') == true;
    if (includes('type')) {
      kind = PeerDetailsParser.chatKind(chat);
      isChannel = kind == ChatPeerKind.channel;
      isGroup =
          kind == ChatPeerKind.basicGroup ||
          kind == ChatPeerKind.supergroup ||
          kind == ChatPeerKind.channel;
      isSecret = kind == ChatPeerKind.secret;
      canChangeAutoDelete = !isGroup;
      final type = chat.obj('type');
      peerUserId = switch (type?.type) {
        'chatTypePrivate' || 'chatTypeSecret' => type?.int64('user_id'),
        _ => null,
      };
      if (type?.type == 'chatTypeSupergroup') {
        supergroupId = type?.int64('supergroup_id');
        groupNumber = supergroupId?.toString() ?? '';
      } else if (type?.type == 'chatTypeBasicGroup') {
        groupNumber = type?.int64('basic_group_id')?.toString() ?? '';
      }
      if (isGroup && membershipState == MembershipState.unknown)
        isMember = true;
    }
    if (includes('notification_settings')) {
      _muteRevision++;
      _notificationSettings = Map<String, dynamic>.of(
        chat.obj('notification_settings') ?? const {},
      );
      isMuted = (_notificationSettings.integer('mute_for') ?? 0) > 0;
    }
    // TDLib `chat.message_auto_delete_time` is a plain int32 (seconds).
    if (includes('message_auto_delete_time') || includes('auto_delete_time')) {
      autoDeleteTime =
          chat.integer('message_auto_delete_time') ??
          chat.obj('message_auto_delete_time')?.integer('time') ??
          chat.integer('auto_delete_time') ??
          0;
    }
    if (includes('positions')) {
      _serverPinned = false;
      isArchived = false;
      for (final pos
          in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
        switch (pos.obj('list')?.type) {
          case 'chatListMain':
            _serverPinned = pos.boolean('is_pinned') ?? false;
          case 'chatListArchive':
            isArchived = (pos.int64('order') ?? 0) > 0;
        }
      }
      isPinned =
          _serverPinned ||
          LocalPinStore.shared.isPinned(LocalPinStore.mainKey, chatId);
    }
    // 群/频道出现在聊天列表意味着用户是成员（或待加入）：外壳阶段默认按
    // 成员渲染动作栏，避免首帧闪现「加入」错误快捷栏；真实状态由
    // getChatMember / supergroup.status 随后校正（getChatMember 失败时
    // 保持成员态，「发消息」仍可用）。
  }

  Future<void> _loadPrivatePeer(int userId) async {
    try {
      final store = TelegramEntityStore.shared;
      final results = await Future.wait([
        TdClient.shared.query({'@type': 'getMe'}),
        store.getUser(userId),
        store.getUserFullInfo(userId),
      ]);
      if (!_isCurrentAccount) return;
      final me = results[0];
      final user = results[1];
      final full = results[2];
      meId = me.int64('id');
      userKind = PeerDetailsParser.userKind(user, meId: me.int64('id'));
      isBot = userKind == PeerUserKind.bot;
      botActiveUserCount = isBot ? TDParse.botActiveUserCount(user) : 0;
      isPremium = user.boolean('is_premium') ?? false;
      final emoji = TDParse.peerEmojiStatus(user);
      emojiStatusId = emoji.customEmojiId;
      emojiStatusGiftName = emoji.giftName;
      emojiStatusIsCollectible = emoji.isCollectible;
      backdropCenterColor = emoji.backdropCenterColor;
      backdropEdgeColor = emoji.backdropEdgeColor;
      backdropSymbolColor = emoji.backdropSymbolColor;
      backdropSymbolEmojiId = emoji.symbolCustomEmojiId;
      final badges = TDParse.verificationBadges(user);
      isVerified = badges.verified;
      isScam = badges.scam;
      isFake = badges.fake;
      brandEmojiId = badges.brandEmojiId;
      if (isBot ||
          userKind == PeerUserKind.selfUser ||
          userKind == PeerUserKind.system) {
        canChangeAutoDelete = false;
      }
      usernames = TDParse.allActiveUsernames(user);
      canGetRevenueStatistics =
          full.obj('bot_info')?.boolean('can_get_revenue_statistics') ?? false;
      isBotOwner =
          isBot &&
          (botCanBeEdited(user) || botInfoHasEditLinks(full.obj('bot_info')));
      if (kDebugMode) {
        debugPrint(
          '[bot-revenue] chatId=$chatId userId=$userId isBot=$isBot '
          'isBotOwner=$isBotOwner canGetRevenueStatistics=$canGetRevenueStatistics',
        );
      }
      if (isBot && isBotOwner) {
        unawaited(MonetizationStore.shared.refreshOwner(userId, isChat: false));
      }
      description = TDParse.profileAboutText(full, isBot: isBot);
      _safeNotify();
    } catch (_) {
      // Chat settings remain usable when peer details are unavailable.
    }
  }

  /// Public @username (supergroups) → determines searchability + the 群号 line's
  /// trailing chip (@handle when public, 不允许被搜索 lock when private).
  Future<Map<String, dynamic>?> _loadGroupMeta(
    Map<String, dynamic> chat,
  ) async {
    final type = chat.obj('type');
    Map<String, dynamic>? selfStatus;
    try {
      if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid == null) return null;
        final store = TelegramEntityStore.shared;
        final results = await Future.wait([
          store.getSupergroup(sgid),
          store.getSupergroupFullInfo(sgid),
        ]);
        if (!_isCurrentAccount) return null;
        final sg = results[0];
        final full = results[1];
        usernames = TDParse.allActiveUsernames(sg);
        memberCount =
            store.memberCount(TelegramEntityType.supergroup, sgid) ??
            memberCount;
        description = full.str('description') ?? '';
        inviteLink = ChatInvite.originalUrl(full) ?? '';
        linkedChatId = full.int64('linked_chat_id') ?? 0;
        isDirectMessagesGroup = sg.boolean('is_direct_messages_group') == true;
        hasDirectMessages = sg.boolean('has_direct_messages_group') ?? false;
        paidMessageStarCount = sg.int64('paid_message_star_count') ?? 0;
        directMessagesChatId = full.int64('direct_messages_chat_id') ?? 0;
        canEnablePaidMessages =
            full.boolean('can_enable_paid_messages') ?? false;
        _membersVisible = full.boolean('can_get_members') ?? !isChannel;
        canViewMembers = _membersVisible;
        canGetRevenueStatistics =
            full.boolean('can_get_revenue_statistics') ?? false;
        canGetStarRevenueStatistics =
            full.boolean('can_get_star_revenue_statistics') ?? false;
        if (isChannel &&
            (canGetRevenueStatistics || canGetStarRevenueStatistics)) {
          unawaited(
            MonetizationStore.shared.refreshOwner(chatId, isChat: true),
          );
        }
        final badges = TDParse.verificationBadges(sg);
        isVerified = badges.verified;
        isScam = badges.scam;
        isFake = badges.fake;
        brandEmojiId = badges.brandEmojiId;
        final botVerif = TDParse.botVerificationInfo(full);
        hasBotVerification = botVerif != null;
        botVerificationLabel = botVerif?.displayLabel ?? '';
        profileAccentColorId =
            sg.integer('profile_accent_color_id') ??
            sg.integer('accent_color_id') ??
            profileAccentColorId;
        // emoji_status 属于 chat 对象（_applyChatShell 已解析），supergroup
        // 对象不带该字段，这里不再重置，避免清掉频道/群的礼物背景。
        isPremium = false;
        // supergroup.status is the current user's own membership.
        final status = sg.obj('status');
        if (status?.type?.startsWith('chatMemberStatus') == true) {
          selfStatus = status;
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final groupId = type?.int64('basic_group_id');
        if (groupId == null) return null;
        final full = await TelegramEntityStore.shared.getBasicGroupFullInfo(
          groupId,
        );
        if (!_isCurrentAccount) return null;
        description = full.str('description') ?? '';
        inviteLink = ChatInvite.originalUrl(full) ?? '';
        memberCount =
            TelegramEntityStore.shared.memberCount(
              TelegramEntityType.basicGroup,
              groupId,
            ) ??
            memberCount;
        _membersVisible = true;
        canViewMembers = true;
      }
    } catch (_) {}
    _safeNotify();
    return selfStatus;
  }

  /// 分享/讨论/推广等动作依赖的 username / inviteLink / linkedChatId 属于
  /// 后台渐进填充字段，外壳首帧时可能尚未就绪：动作被点击时按需补齐一次，
  /// 避免处理器因字段为空而静默失效。
  Future<void> ensureActionDataResolved() async {
    if (!_isCurrentAccount) return;
    if ((username?.isNotEmpty ?? false) &&
        inviteLink.isNotEmpty &&
        linkedChatId != 0) {
      return;
    }
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      if (!_isCurrentAccount) return;
      final type = chat.obj('type');
      final store = TelegramEntityStore.shared;
      if (peerUserId != null && usernames.isEmpty) {
        final user = await store.getUser(peerUserId!);
        if (!_isCurrentAccount) return;
        usernames = TDParse.allActiveUsernames(user);
      }
      if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid != null) {
          final full = await store.getSupergroupFullInfo(sgid);
          if (!_isCurrentAccount) return;
          final sg = await store.getSupergroup(sgid);
          if (!_isCurrentAccount) return;
          usernames = TDParse.allActiveUsernames(sg);
          if (!_isCurrentAccount) return;
          inviteLink = ChatInvite.originalUrl(full) ?? '';
          linkedChatId = full.int64('linked_chat_id') ?? 0;
          // supergroupFullInfo.photo 是 chatPhoto：带视频/GIF 动画与动态表情
          // 贴纸，与私聊资料页一致（chat.photo 只有静态）。
          final fullPhoto = TDParse.chatPhotoAvatarRef(full.obj('photo'));
          if (fullPhoto != null && _isCurrentAccount) {
            photo = fullPhoto;
          }
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid != null) {
          final full = await store.getBasicGroupFullInfo(gid);
          if (!_isCurrentAccount) return;
          inviteLink = ChatInvite.originalUrl(full) ?? '';
          final fullPhoto = TDParse.chatPhotoAvatarRef(full.obj('photo'));
          if (fullPhoto != null && _isCurrentAccount) {
            photo = fullPhoto;
          }
        }
      }
    } catch (_) {
      // 保持现有字段值；调用方在仍为空时给出明确提示。
    } finally {
      _safeNotify();
    }
  }

  /// Resolves the current user's membership and profile capabilities.
  Future<void> _loadSelfPermissions(
    Map<String, dynamic> chat, {
    Map<String, dynamic>? status,
  }) async {
    final permissions = chat.obj('permissions');
    final defaultInvite = permissions?.boolean('can_invite_users') ?? false;
    final defaultCanChangeInfo =
        permissions?.boolean('can_change_info') ?? false;
    if (status != null) {
      _applySelfStatus(
        status,
        defaultInvite: defaultInvite,
        defaultCanChangeInfo: defaultCanChangeInfo,
        canGetMembers: canViewMembers,
      );
      _safeNotify();
    }
    try {
      if (!_isCurrentAccount) return;
      final uid =
          meId ??
          (await TdClient.shared.queryTo({
            '@type': 'getMe',
          }, _ownerClient!)).int64('id');
      if (!_isCurrentAccount) return;
      meId = uid;
      if (uid == null) return;
      if (status != null) {
        _safeNotify();
        return;
      }
      final groupId = chat.obj('type')?.int64('basic_group_id');
      final group = groupId == null
          ? null
          : TelegramEntityStore.shared.cached(
              TelegramEntityType.basicGroupFullInfo,
              groupId,
            );
      final members =
          group?.objects('members') ?? const <Map<String, dynamic>>[];
      final ownMember = members
          .where((member) => member.obj('member_id')?.int64('user_id') == uid)
          .firstOrNull;
      final ownStatus = ownMember?.obj('status');
      final memberStatus =
          ownStatus ??
          (await TdClient.shared.query({
            '@type': 'getChatMember',
            'chat_id': chatId,
            'member_id': {'@type': 'messageSenderUser', 'user_id': uid},
          })).obj('status');
      if (!_isCurrentAccount) return;
      _applySelfStatus(
        memberStatus,
        defaultInvite: defaultInvite,
        defaultCanChangeInfo: defaultCanChangeInfo,
        canGetMembers: canViewMembers,
      );
    } catch (_) {
      if (!_isCurrentAccount || status != null) return;
      canInvite = defaultInvite;
      canManageGroup = false;
      isCreator = false;
      canChangeInfo = defaultCanChangeInfo;
      canChangeAutoDelete = !isGroup;
      // Keep membership unknown instead of turning a group member into "left".
    }
    _safeNotify();
  }

  void _applySelfStatus(
    Map<String, dynamic>? status, {
    required bool defaultInvite,
    bool defaultCanChangeInfo = false,
    bool canGetMembers = true,
  }) {
    final membership = PeerDetailsParser.membership(
      status,
      defaultCanInvite: defaultInvite,
      defaultCanChangeInfo: defaultCanChangeInfo,
      canGetMembers: canGetMembers,
    );
    final capabilities = membership.capabilities;
    // 状态未知（status 缺失/解析失败）时不覆盖外壳默认的成员态，避免
    // 群/频道资料页被错误降级为「加入」；left/banned 等已知状态仍正确
    // 更新为未加入。
    if (membership.state != MembershipState.unknown) {
      membershipState = membership.state;
      isMember = membership.isMember;
    }
    isCreator = membership.state == MembershipState.creator;
    canInvite = isMember && capabilities.canInviteUsers;
    canManageGroup = isMember && capabilities.canManageGroup;
    canStartVideoChat = isMember && canStartVideoChatForStatus(status);
    canChangeInfo = isMember && capabilities.canChangeInfo;
    canChangeAutoDelete = isGroup
        ? isMember && capabilities.canManageAutoDelete
        : !isSecret;
    canViewMembers = isMember && capabilities.canViewMembers;
  }

  Future<void> _loadMembers(Map<String, dynamic> chat) async {
    final type = chat.obj('type');
    if (isChannel && !canViewMembers) return;
    try {
      if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid == null) return;
        final full = await TelegramEntityStore.shared.getBasicGroupFullInfo(
          gid,
        );
        if (!_isCurrentAccount) return;
        final raw = full.objects('members') ?? const <Map<String, dynamic>>[];
        memberCount =
            TelegramEntityStore.shared.memberCount(
              TelegramEntityType.basicGroup,
              gid,
            ) ??
            memberCount;
        await _resolveMembers(raw);
      } else if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid == null) return;
        final result = await TdClient.shared.query({
          '@type': 'getSupergroupMembers',
          'supergroup_id': sgid,
          'filter': {'@type': 'supergroupMembersFilterRecent'},
          'offset': 0,
          'limit': 30,
        });
        if (!_isCurrentAccount) return;
        // Do not overwrite memberCount: getSupergroupMembers.total_count is
        // the enumerable Recent cap (~200 for channels), not real subscriber count.
        // Count comes from getSupergroupFullInfo / updateSupergroupFullInfo.
        final raw = result.objects('members') ?? const <Map<String, dynamic>>[];
        await _resolveMembers(raw);
      }
    } catch (_) {}
  }

  Future<void> _resolveMembers(List<Map<String, dynamic>> raw) async {
    if (!_isCurrentAccount) return;
    final result = <ChatMember>[];
    // 上限 30，防止超大基础群逐人请求拖垮整页；并发 5 路缩短耗时。
    final entries = raw.take(30).toList();
    const batch = 5;
    for (var i = 0; i < entries.length; i += batch) {
      final end = i + batch > entries.length ? entries.length : i + batch;
      final resolved = await Future.wait([
        for (final entry in entries.sublist(i, end)) _resolveMember(entry),
      ]);
      if (!_isCurrentAccount) return;
      for (final m in resolved) {
        if (m != null) result.add(m);
      }
      if (result.isNotEmpty) {
        members = List.of(result);
        _safeNotify();
      }
    }
  }

  Future<ChatMember?> _resolveMember(Map<String, dynamic> entry) async {
    if (!_isCurrentAccount) return null;
    final memberId = entry.obj('member_id');
    if (memberId?.type != 'messageSenderUser') return null;
    final uid = memberId?.int64('user_id');
    if (uid == null) return null;
    try {
      final user = await TelegramEntityStore.shared.getUser(uid);
      if (!_isCurrentAccount) return null;
      return ChatMember(
        uid,
        TDParse.userName(user),
        TDParse.smallPhoto(user.obj('profile_photo')),
      );
    } catch (_) {
      return null;
    }
  }

  void setPinned(bool value) {
    isPinned = value;
    _safeNotify();
    unawaited(_setPinned(value));
  }

  Future<void> _setPinned(bool value) async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.clientId(slot);
    if (clientId == null) return;
    bool isCurrentAccount() =>
        !_disposed &&
        TdClient.shared.activeSlot == slot &&
        TdClient.shared.clientId(slot) == clientId;
    final store = LocalPinStore.shared;
    await store.ensureSlotLoaded(slot: slot);
    if (!isCurrentAccount()) return;
    if (!value) {
      await store.setPinned(LocalPinStore.mainKey, chatId, false, slot: slot);
      if (!isCurrentAccount()) return;
      if (!_serverPinned) {
        isPinned = false;
        _safeNotify();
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
        _serverPinned = false;
        isPinned = false;
        _safeNotify();
      } catch (e) {
        if (!isCurrentAccount()) return;
        isPinned = true;
        _notice = _pinErrorNotice(e);
        _safeNotify();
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
      _serverPinned = true;
      isPinned = true;
      _safeNotify();
    } catch (e) {
      if (!isCurrentAccount()) return;
      if (isServerPinLimitError(e)) {
        await store.setPinned(LocalPinStore.mainKey, chatId, true, slot: slot);
        if (!isCurrentAccount()) return;
        isPinned = true;
        _notice = AppStringKeys.chatListLocalPinOnlyNotice;
        _safeNotify();
        return;
      }
      isPinned =
          _serverPinned ||
          store.isPinned(LocalPinStore.mainKey, chatId, slot: slot);
      _notice = _pinErrorNotice(e);
      _safeNotify();
    }
  }

  Future<Map<String, dynamic>> _ownedQuery(Map<String, dynamic> request) async {
    final client = _ownerClient;
    if (!_isCurrentAccount || client == null) throw StateError('Inactive chat');
    final response = await TdClient.shared.queryTo(request, client);
    if (!_isCurrentAccount) throw StateError('Inactive chat');
    return response;
  }

  Future<void> setMuted(bool value) async {
    if (!_isCurrentAccount || isMuted == value) return;
    final revision = ++_muteRevision;
    final previous = _notificationSettings;
    final next = TdRequestBuilders.notificationSettingsWithMute(
      previous,
      muted: value,
    );
    isMuted = value;
    _notificationSettings = next;
    _safeNotify();
    try {
      await _ownedQuery({
        '@type': 'setChatNotificationSettings',
        'chat_id': chatId,
        'notification_settings': next,
      });
    } catch (_) {
      if (!_isCurrentAccount || revision != _muteRevision) return;
      _notificationSettings = previous;
      isMuted = !value;
      _notice = AppStringKeys.topicPostContentActionFailed;
      _safeNotify();
    }
  }

  void setArchived(bool value) {
    isArchived = value;
    _safeNotify();
    TdClient.shared
        .query({
          '@type': 'addChatToList',
          'chat_id': chatId,
          'chat_list': {'@type': value ? 'chatListArchive' : 'chatListMain'},
        })
        .catchError((_) {
          isArchived = !value;
          _notice = AppStringKeys.topicPostContentActionFailed;
          _safeNotify();
          return <String, dynamic>{};
        });
  }

  Future<void> setAutoDeleteTime(int seconds) async {
    if (!canChangeAutoDelete) return;
    final previous = autoDeleteTime;
    autoDeleteTime = seconds;
    _safeNotify();
    try {
      // TDLib expects a plain int32 seconds value here — not messageAutoDeleteTime.
      await TdClient.shared.query({
        '@type': 'setChatMessageAutoDeleteTime',
        'chat_id': chatId,
        'message_auto_delete_time': seconds,
      });
    } catch (_) {
      autoDeleteTime = previous;
      _notice = AppStringKeys.topicPostContentActionFailed;
      _safeNotify();
    }
  }

  Future<void> clearHistory({bool revoke = false}) async {
    await _ownedQuery({
      '@type': 'deleteChatHistory',
      'chat_id': chatId,
      'remove_from_chat_list': false,
      'revoke': revoke,
    });
    TdClient.shared.emitLocalUpdate({
      '@type': 'navoChatHistoryCleared',
      'chat_id': chatId,
    });
  }

  Future<void> deleteSecretChat() async {
    if (!isSecret) throw StateError('Not a secret chat');
    final chat = await _ownedQuery({'@type': 'getChat', 'chat_id': chatId});
    final type = chat.obj('type');
    final id = type?.integer('secret_chat_id');
    if (chat.boolean('can_be_deleted_only_for_self') != true ||
        type?.type != 'chatTypeSecret' ||
        id == null)
      throw StateError('Missing secret chat');
    final secret = await _ownedQuery({
      '@type': 'getSecretChat',
      'secret_chat_id': id,
    });
    if (secret.obj('state')?.type != 'secretChatStateClosed') {
      await _ownedQuery({'@type': 'closeSecretChat', 'secret_chat_id': id});
    }
    await _ownedQuery({
      '@type': 'deleteChatHistory',
      'chat_id': chatId,
      'remove_from_chat_list': true,
      'revoke': false,
    });
    TdClient.shared.emitLocalUpdate({
      '@type': 'updateChatRemovedFromList',
      'chat_id': chatId,
      'chat_list': {'@type': 'chatListMain'},
    });
  }

  Future<void> leaveChat() async {
    await _ownedQuery({'@type': 'leaveChat', 'chat_id': chatId});
    _applyLiveGroupStatus({'@type': 'chatMemberStatusLeft'});
    _safeNotify();
    TdClient.shared.emitLocalUpdate({
      '@type': 'navoChatLeft',
      'chat_id': chatId,
    });
  }

  Future<void> joinChat() async {
    if (!canJoin) return;
    final client = TdClient.shared;
    if (!_isCurrentAccount || _ownerClient == null) return;
    final scope = inviteScope(_ownerSlot!, _ownerClient!, chatId);
    final joined = await InvitePreviews.shared.join(
      scope,
      (request) => client.queryTo(request, scope.clientId),
    );
    if (!_isCurrentAccount || scope.generation != client.recoveryGeneration) {
      return;
    }
    if (!joined) throw TdError({'code': 400, 'message': 'INVITE_REQUEST_SENT'});
    membershipState = MembershipState.member;
    isMember = true;
    _safeNotify();
  }

  String actionErrorNotice(Object error) {
    final message = error is TdError ? error.message : error.toString();
    final text = message.trim();
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.topicPostContentActionFailed)
        : '${AppStrings.t(AppStringKeys.topicPostContentActionFailed)}: $text';
  }

  String _pinErrorNotice(Object error) {
    final message = error is TdError ? error.message : error.toString();
    final text = message.trim();
    final normalized = text.toLowerCase().replaceAll('_', ' ');
    final hitPinned =
        normalized.contains('pin') ||
        normalized.contains('pinned') ||
        normalized.contains(AppStrings.t(AppStringKeys.chatInfoPin));
    final hitLimit =
        normalized.contains('limit') ||
        normalized.contains('too many') ||
        normalized.contains('too much') ||
        normalized.contains('many') ||
        normalized.contains('much') ||
        normalized.contains(AppStrings.t(AppStringKeys.chatInfoPinLimit));
    if (hitPinned && hitLimit) {
      return AppStrings.t(AppStringKeys.chatInfoPinLimitReachedError);
    }
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.chatInfoPinFailed)
        : AppStrings.t(AppStringKeys.chatInfoPinFailedWithReason, {
            'value1': text,
          });
  }

  void _applyLiveGroupStatus(Map<String, dynamic>? status) {
    final chat = TelegramEntityStore.shared.cached(
      TelegramEntityType.chat,
      chatId,
    );
    final permissions = chat?.obj('permissions');
    _applySelfStatus(
      status,
      defaultInvite: permissions?.boolean('can_invite_users') ?? canInvite,
      defaultCanChangeInfo:
          permissions?.boolean('can_change_info') ?? canChangeInfo,
      canGetMembers: _membersVisible || kind == ChatPeerKind.basicGroup,
    );
  }

  @visibleForTesting
  void applyEntityUpdateForTesting(Map<String, dynamic> update) =>
      _handleUpdate(update);

  void _handleUpdate(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateChatMessageAutoDeleteTime':
        if (update.int64('chat_id') != chatId) return;
        autoDeleteTime = update.integer('message_auto_delete_time') ?? 0;
      case 'updateChatEmojiStatus':
        if (update.int64('chat_id') != chatId) return;
        final status = update.obj('emoji_status');
        final emoji = status == null
            ? PeerEmojiStatus.empty
            : TDParse.peerEmojiStatus({'emoji_status': status});
        emojiStatusId = emoji.customEmojiId;
        emojiStatusGiftName = emoji.giftName;
        emojiStatusIsCollectible = emoji.isCollectible;
        backdropCenterColor = emoji.backdropCenterColor;
        backdropEdgeColor = emoji.backdropEdgeColor;
        backdropSymbolColor = emoji.backdropSymbolColor;
        backdropSymbolEmojiId = emoji.symbolCustomEmojiId;
      case 'updateChatAccentColors':
        if (update.int64('chat_id') != chatId) return;
        profileAccentColorId =
            update.integer('profile_accent_color_id') ??
            update.integer('accent_color_id') ??
            profileAccentColorId;
      case 'updateChatOnlineMemberCount':
        if (update.int64('chat_id') != chatId) return;
        onlineMemberCount = update.integer('online_member_count') ?? 0;
      case 'updateUser':
        final user = update.obj('user');
        if (user == null) return;
        final updatedId = user.int64('id');
        if (updatedId != peerUserId) {
          if (!members.any((member) => member.id == updatedId)) return;
          members = [
            for (final member in members)
              if (member.id != updatedId)
                member
              else
                ChatMember(
                  member.id,
                  TDParse.userName(user),
                  TDParse.smallPhoto(user.obj('profile_photo')),
                ),
          ];
          _safeNotify();
          return;
        }
        title = TDParse.userName(user);
        usernames = TDParse.allActiveUsernames(user);
        userKind = PeerDetailsParser.userKind(user);
        isBot = userKind == PeerUserKind.bot;
        botActiveUserCount = isBot ? TDParse.botActiveUserCount(user) : 0;
        isPremium = user.boolean('is_premium') ?? false;
        final emoji = TDParse.peerEmojiStatus(user);
        emojiStatusId = emoji.customEmojiId;
        emojiStatusGiftName = emoji.giftName;
        emojiStatusIsCollectible = emoji.isCollectible;
        backdropCenterColor = emoji.backdropCenterColor;
        backdropEdgeColor = emoji.backdropEdgeColor;
        backdropSymbolColor = emoji.backdropSymbolColor;
        backdropSymbolEmojiId = emoji.symbolCustomEmojiId;
        final badges = TDParse.verificationBadges(user);
        isVerified = badges.verified;
        isScam = badges.scam;
        isFake = badges.fake;
        brandEmojiId = badges.brandEmojiId;
      case 'updateUserFullInfo':
        if (update.int64('user_id') != peerUserId) return;
        final full = update.obj('user_full_info');
        final botInfo = full?.obj('bot_info');
        canGetRevenueStatistics =
            botInfo?.boolean('can_get_revenue_statistics') ??
            canGetRevenueStatistics;
        isBotOwner = botInfoHasEditLinks(botInfo) || isBotOwner;
        if (isBot && isBotOwner && peerUserId != null) {
          unawaited(
            MonetizationStore.shared.refreshOwner(peerUserId!, isChat: false),
          );
        }
        if (full != null) {
          description = TDParse.profileAboutText(full, isBot: isBot);
        }
      case 'updateSupergroup':
        final group = update.obj('supergroup');
        if (group?.int64('id') != supergroupId) return;
        isDirectMessagesGroup =
            group?.boolean('is_direct_messages_group') ?? isDirectMessagesGroup;
        hasDirectMessages =
            group?.boolean('has_direct_messages_group') ?? hasDirectMessages;
        usernames = TDParse.allActiveUsernames(group);
        memberCount = group?.integer('member_count') ?? memberCount;
        final badges = TDParse.verificationBadges(group);
        isVerified = badges.verified;
        isScam = badges.scam;
        isFake = badges.fake;
        brandEmojiId = badges.brandEmojiId;
        if (group?.obj('status') != null) {
          _applyLiveGroupStatus(group!.obj('status'));
        }
      case 'updateBasicGroup':
        final group = update.obj('basic_group');
        if (group?.int64('id')?.toString() != groupNumber ||
            !isGroup ||
            isChannel) {
          return;
        }
        memberCount = group?.integer('member_count') ?? memberCount;
        if (group?.obj('status') != null) {
          _applyLiveGroupStatus(group!.obj('status'));
        }
      case 'updateBasicGroupFullInfo':
        if (update.int64('basic_group_id')?.toString() != groupNumber ||
            !isGroup ||
            isChannel)
          return;
        final full = update.obj('basic_group_full_info');
        memberCount = full?.integer('member_count') ?? memberCount;
        description = full?.str('description') ?? description;
        inviteLink = ChatInvite.originalUrl(full) ?? inviteLink;
      case 'updateSupergroupFullInfo':
        if (update.int64('supergroup_id') != supergroupId) return;
        final full = update.obj('supergroup_full_info');
        description = full?.str('description') ?? description;
        memberCount = full?.integer('member_count') ?? memberCount;
        inviteLink = ChatInvite.originalUrl(full) ?? inviteLink;
        linkedChatId = full?.int64('linked_chat_id') ?? linkedChatId;
        if (full?.containsKey('can_get_members') == true) {
          _membersVisible = full!.boolean('can_get_members') == true;
          canViewMembers = _membersVisible && isMember;
        }
        final fullPhoto = TDParse.chatPhotoAvatarRef(full?.obj('photo'));
        if (fullPhoto != null) photo = fullPhoto;
        final botVerif = TDParse.botVerificationInfo(full);
        hasBotVerification = botVerif != null;
        botVerificationLabel = botVerif?.displayLabel ?? '';
      default:
        return;
    }
    _safeNotify();
  }

  void _safeNotify() {
    if (_isCurrentAccount) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _chatStateSubscription?.cancel();
    _entitySubscription?.cancel();
    super.dispose();
  }
}
