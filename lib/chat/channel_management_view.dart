//
//  channel_management_view.dart
//
//  Official-style channel settings (separate from group management). Covers
//  channel info, subscribers, admins, discussion group, invite links, banned
//  users, reactions, auto-delete, recent actions, leave / delete.
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';

import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../ads/owner_ad_slots_view.dart';
import '../community_passport/community_passport_views.dart';
import '../app/navo_router.dart';
import '../boost/chat_boost_view.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/photo_avatar.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../settings/edit_field_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/peer_details.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'channel_banned_users_view.dart';
import 'channel_invite_links_view.dart';
import 'channel_reactions_view.dart';
import 'chat_admins_view.dart';
import 'chat_members_view.dart';
import 'chat_statistics_view.dart';
import 'group_management_log_view.dart';
import 'sage_guard_entry.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChannelManagementView extends StatefulWidget {
  const ChannelManagementView({
    super.key,
    required this.chatId,
    required this.title,
    this.ownerAdEntry,
    this.client,
  });

  final int chatId;
  final String title;
  final OwnerAdEntry? ownerAdEntry;
  final TdClient? client;

  @override
  State<ChannelManagementView> createState() => _ChannelManagementViewState();
}

class _ChannelManagementViewState extends State<ChannelManagementView> {
  TdClient get _client => widget.client ?? TdClient.shared;

  String _title = '';
  PeerUsernames _names = const PeerUsernames();
  String _description = '';
  String _inviteLink = '';
  int? _supergroupId;
  int _linkedChatId = 0;
  String _linkedChatTitle = '';
  int _memberCount = 0;
  int _autoDeleteTime = 0;
  int _directMessagesChatId = 0;
  int? _paidMessageStarCount;
  bool _hasDirectMessages = false;
  bool _canEnablePaidMessages = false;
  bool _loading = true;
  bool _canChangeInfo = false;
  bool _canRestrictMembers = false;
  bool _canPromoteMembers = false;
  bool _canInviteUsers = false;
  bool _canChangeAutoDelete = false;
  bool _isOwner = false;
  bool _canGetMembers = true;
  bool _canGetStatistics = false;
  bool _isStaff = false;
  int? _currentUserId;
  String _reactionsMode = 'all'; // all | some | none

  @override
  void initState() {
    super.initState();
    _title = widget.title;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      _title = chat.str('title') ?? _title;
      _autoDeleteTime = chat.integer('message_auto_delete_time') ?? 0;
      final type = chat.obj('type');
      await _loadSelfRights();
      await _loadReactions();

      if (type?.type == 'chatTypeSupergroup') {
        _supergroupId = type?.int64('supergroup_id');
        if (_supergroupId != null) {
          final sg = await _client.query({
            '@type': 'getSupergroup',
            'supergroup_id': _supergroupId,
          });
          _names = PeerUsernames.fromPeer(sg);
          final full = await _client.query({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': _supergroupId,
          });
          _description = full.str('description') ?? '';
          _hasDirectMessages = sg.boolean('has_direct_messages_group') ?? false;
          _inviteLink =
              full.obj('invite_link')?.str('invite_link') ??
              full.str('invite_link') ??
              '';
          _memberCount = full.integer('member_count') ?? 0;
          _canGetMembers = full.boolean('can_get_members') ?? true;
          _canGetStatistics = full.boolean('can_get_statistics') ?? false;
          _linkedChatId = full.int64('linked_chat_id') ?? 0;
          _directMessagesChatId = full.int64('direct_messages_chat_id') ?? 0;
          _canEnablePaidMessages =
              full.boolean('can_enable_paid_messages') ?? false;
          _paidMessageStarCount = _hasDirectMessages && _isOwner
              ? await _readDmPrice(_directMessagesChatId)
              : null;
          if (_linkedChatId != 0) {
            try {
              final linked = await _client.query({
                '@type': 'getChat',
                'chat_id': _linkedChatId,
              });
              _linkedChatTitle = linked.str('title') ?? '';
            } catch (_) {
              _linkedChatTitle = '';
            }
          } else {
            _linkedChatTitle = '';
          }
        }
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadSelfRights() async {
    try {
      final me = await _client.query({'@type': 'getMe'});
      final uid = me.int64('id');
      if (uid == null) return;
      _currentUserId = uid;
      final member = await _client.query({
        '@type': 'getChatMember',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': uid},
      });
      final details = PeerDetailsParser.membership(member.obj('status'));
      _isOwner = details.state == MembershipState.creator;
      _isStaff =
          details.state == MembershipState.creator ||
          details.state == MembershipState.administrator;
      _canChangeInfo = details.capabilities.canChangeInfo;
      _canRestrictMembers = details.capabilities.canRestrictMembers;
      _canPromoteMembers = details.capabilities.canPromoteMembers;
      _canInviteUsers = details.capabilities.canInviteUsers;
      _canChangeAutoDelete = details.capabilities.canManageAutoDelete;
    } catch (_) {}
  }

  Future<void> _loadReactions() async {
    try {
      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      final res = chat.obj('available_reactions');
      if (res == null) {
        _reactionsMode = 'none';
        return;
      }
      switch (res.type) {
        case 'chatAvailableReactionsAll':
          _reactionsMode = 'all';
        case 'chatAvailableReactionsSome':
          final list = res.objects('reactions') ?? const [];
          _reactionsMode = list.isNotEmpty ? 'some' : 'none';
        default:
          _reactionsMode = 'none';
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Column(
            children: [
              NavHeader(
                title: AppStrings.t(AppStringKeys.topicChatChannelSettings),
                onBack: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: NavoPageContent(
                  child: _loading
                      ? const Center(child: NavoBusyIndicator())
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.xxl,
                            14,
                            AppSpacing.xxl,
                            24,
                          ),
                          children: [
                            if (_isOwner) ...[
                              CommunityPassportPromotionCard(
                                chatId: widget.chatId,
                                title: _title,
                                username: _names.primary,
                                isChannel: true,
                              ),
                              _gap(),
                            ],
                            if (_isStaff) ...[
                              SageGuardPromotionCard(
                                chatId: widget.chatId,
                                title: _title,
                                isChannel: true,
                              ),
                              _gap(),
                            ],
                            if (widget.ownerAdEntry != null) ...[
                              _section(
                                AppStrings.t(AppStringKeys.ownerAdsTitle),
                                [
                                  _navRow(
                                    AppStrings.t(AppStringKeys.ownerAdsTitle),
                                    onTap: () => NavoRouter.pushPage<void>(
                                      context,
                                      OwnerAdSlotsView(
                                        chatId: widget.ownerAdEntry!.chatId,
                                        title: widget.title,
                                        ownerTg: widget.ownerAdEntry!.ownerTg,
                                        isChannel: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              _gap(),
                            ],
                            if (_canGetStatistics ||
                                (_isStaff && _supergroupId != null)) ...[
                              _section(
                                AppStrings.t(AppStringKeys.channelStatsTitle),
                                [
                                  if (_canGetStatistics)
                                    _navRow(
                                      AppStrings.t(
                                        AppStringKeys.channelStatsTitle,
                                      ),
                                      leading: AppIcon(
                                        HeroAppIcons.bars,
                                        size: 18,
                                        color: context.colors.textPrimary,
                                      ),
                                      onTap: _openStatistics,
                                    ),
                                  if (_isStaff && _supergroupId != null)
                                    _navRow(
                                      AppStrings.t(
                                        AppStringKeys.boostAdminTitle,
                                      ),
                                      leading: AppIcon(
                                        HeroAppIcons.flash,
                                        size: 18,
                                        color: context.colors.action,
                                      ),
                                      onTap: () => ChatBoostView.show(
                                        context,
                                        chatId: widget.chatId,
                                        title: _title,
                                      ),
                                    ),
                                ],
                              ),
                              _gap(),
                            ],
                            _section(
                              AppStrings.t(
                                AppStringKeys.channelManagementInfoSection,
                              ),
                              [
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.channelManagementChannelName,
                                  ),
                                  value: _title,
                                  onTap: _canChangeInfo ? _editTitle : null,
                                ),
                                _divider(),
                                _navRow(
                                  AppStrings.t(AppStringKeys.editProfileBio),
                                  value: _description.isEmpty
                                      ? AppStrings.t(
                                          AppStringKeys.groupManagementNotSet,
                                        )
                                      : _description,
                                  onTap: _canChangeInfo
                                      ? _editDescription
                                      : null,
                                ),
                                if (_supergroupId != null) ...[
                                  _divider(),
                                  NavigationRow(
                                    title: Text(
                                      AppStrings.t(
                                        AppStringKeys
                                            .groupManagementPublicUsername,
                                      ),
                                      style: AppTextStyle.body(
                                        context.colors.textPrimary,
                                      ),
                                    ),
                                    subtitle: Text(
                                      _names.active.isEmpty
                                          ? AppStrings.t(
                                              AppStringKeys
                                                  .groupManagementNotSet,
                                            )
                                          : _names.label,
                                      style: AppTextStyle.callout(
                                        context.colors.textSecondary,
                                      ),
                                    ),
                                    onTap: _canChangeInfo
                                        ? _editUsername
                                        : null,
                                    showChevron: _canChangeInfo,
                                  ),
                                ],
                              ],
                            ),
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys.channelManagementLinksSection,
                              ),
                              [
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.channelManagementInviteLinks,
                                  ),
                                  value: _inviteLink.isEmpty
                                      ? null
                                      : AppStrings.t(
                                          AppStringKeys.channelManagementManage,
                                        ),
                                  onTap: _openInviteLinks,
                                ),
                              ],
                            ),
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys.channelManagementPeopleSection,
                              ),
                              [
                                if (_canGetMembers)
                                  _navRow(
                                    AppStrings.t(
                                      AppStringKeys
                                          .channelManagementSubscribers,
                                    ),
                                    value: _memberCount > 0
                                        ? '$_memberCount'
                                        : null,
                                    onTap: _openSubscribers,
                                  ),
                                if (_canGetMembers) _divider(),
                                _navRow(
                                  AppStrings.t(AppStringKeys.chatAdminsTitle),
                                  value: _canPromoteMembers
                                      ? AppStrings.t(
                                          AppStringKeys.groupManagementEditable,
                                        )
                                      : AppStrings.t(
                                          AppStringKeys.groupManagementReadOnly,
                                        ),
                                  onTap: _openAdmins,
                                ),
                                if (_canRestrictMembers) ...[
                                  _divider(),
                                  _navRow(
                                    AppStrings.t(
                                      AppStringKeys
                                          .channelManagementRemovedUsers,
                                    ),
                                    onTap: _openBanned,
                                  ),
                                ],
                              ],
                            ),
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys
                                    .channelManagementDiscussionSection,
                              ),
                              [
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.chatInfoDiscussionGroup,
                                  ),
                                  value: _linkedChatId == 0
                                      ? AppStrings.t(
                                          AppStringKeys.groupManagementNotSet,
                                        )
                                      : (_linkedChatTitle.isEmpty
                                            ? '$_linkedChatId'
                                            : _linkedChatTitle),
                                  onTap: _canChangeInfo
                                      ? _manageDiscussion
                                      : null,
                                ),
                              ],
                            ),
                            _gap(),
                            if (_isOwner) ...[
                              _section(
                                AppStrings.t(
                                  AppStringKeys.channelDmSettingsTitle,
                                ),
                                [
                                  _dmSwitchRow(
                                    AppStrings.t(
                                      AppStringKeys.channelDmSettingsEnable,
                                    ),
                                    _hasDirectMessages,
                                    _setDirectMessagesEnabled,
                                  ),
                                  if (_hasDirectMessages &&
                                      (_canEnablePaidMessages ||
                                          _paidMessageStarCount != 0)) ...[
                                    _divider(),
                                    _navRow(
                                      AppStrings.t(
                                        AppStringKeys.channelDmSettingsPrice,
                                      ),
                                      value: switch (_paidMessageStarCount) {
                                        null => '—',
                                        0 => AppStrings.t(
                                          AppStringKeys
                                              .channelDmSettingsPriceHint,
                                        ),
                                        final stars => '$stars ⭐',
                                      },
                                      onTap: _editDmPrice,
                                    ),
                                  ],
                                  if (_hasDirectMessages &&
                                      _directMessagesChatId != 0) ...[
                                    _divider(),
                                    _navRow(
                                      AppStrings.t(
                                        AppStringKeys.channelDmSettingsOpen,
                                      ),
                                      onTap: _openDmConversation,
                                    ),
                                  ],
                                ],
                              ),
                              _gap(),
                            ],
                            _section(
                              AppStrings.t(
                                AppStringKeys.channelManagementMoreSection,
                              ),
                              [
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.channelManagementReactions,
                                  ),
                                  value: _reactionsLabel(),
                                  onTap: _canChangeInfo ? _editReactions : null,
                                ),
                                if (_canChangeAutoDelete) ...[
                                  _divider(),
                                  _navRow(
                                    AppStrings.t(
                                      AppStringKeys.chatInfoAutoDeleteMessages,
                                    ),
                                    value: TDParse.formatDuration(
                                      _autoDeleteTime,
                                    ),
                                    onTap: _chooseAutoDelete,
                                  ),
                                ],
                                _divider(),
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys
                                        .channelManagementRecentActions,
                                  ),
                                  onTap: () => NavoRouter.pushPage<void>(
                                    context,
                                    GroupManagementLogView(
                                      chatId: widget.chatId,
                                      title: _title,
                                      isChannel: true,
                                      pageTitle: AppStrings.t(
                                        AppStringKeys
                                            .channelManagementRecentActions,
                                      ),
                                      pageTitleKey: AppStringKeys
                                          .channelManagementRecentActions,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys.channelManagementDangerSection,
                              ),
                              [
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.topicChatLeaveChannel,
                                  ),
                                  onTap: _leaveChannel,
                                  destructive: true,
                                ),
                                if (_isOwner) ...[
                                  _divider(),
                                  _navRow(
                                    AppStrings.t(
                                      AppStringKeys
                                          .channelManagementDeleteChannel,
                                    ),
                                    onTap: _deleteChannel,
                                    destructive: true,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _reactionsLabel() => switch (_reactionsMode) {
    'all' => AppStrings.t(AppStringKeys.channelManagementReactionsAll),
    'some' => AppStrings.t(AppStringKeys.channelManagementReactionsSome),
    _ => AppStrings.t(AppStringKeys.channelManagementReactionsNone),
  };

  Widget _gap() => const SizedBox(height: 22);

  Widget _section(String title, List<Widget> children) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Text(title, style: AppTextStyle.footnote(c.textTertiary)),
        ),
        SettingsCard(children: children),
      ],
    );
  }

  Widget _divider() => const InsetDivider(leadingInset: 14);

  Widget _dmSwitchRow(String title, bool value, ValueChanged<bool>? onChanged) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: AppTextStyle.body(c.textPrimary)),
            ),
            NavoGlassSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }

  Future<void> _setDirectMessagesEnabled(bool enabled) async {
    try {
      await _client
          .query({
            '@type': 'setChatDirectMessagesGroup',
            'chat_id': widget.chatId,
            'is_enabled': enabled,
            'paid_message_star_count': enabled
                ? (_paidMessageStarCount ?? 0)
                : 0,
          })
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _hasDirectMessages = enabled;
        if (enabled) _paidMessageStarCount ??= 0;
      });
      await _refreshDmInfo();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
  }

  Future<void> _editDmPrice() async {
    final colors = context.colors;
    var maxPrice = 10000;
    try {
      final option = await _client.query({
        '@type': 'getOption',
        'name': 'paid_message_star_count_max',
      });
      maxPrice = option.integer('value') ?? maxPrice;
    } catch (_) {}
    if (!mounted) return;
    final controller = TextEditingController(
      text: _paidMessageStarCount?.toString() ?? '',
    );
    final saved = await showGlassDialog<int>(
      context: context,
      title: AppStringKeys.channelDmSettingsPrice,
      content: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        style: AppTextStyle.bodyLarge(colors.textPrimary),
        decoration: InputDecoration(
          hintText: AppStrings.t(AppStringKeys.channelDmSettingsPriceHint),
          hintStyle: AppTextStyle.callout(colors.textTertiary),
        ),
      ),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(ctx).pop(),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.confirmOk),
          emphasized: true,
          onTap: () {
            final parsed = int.tryParse(controller.text.trim());
            if (parsed == null) return;
            final clamped = parsed < 0
                ? 0
                : parsed > maxPrice
                ? maxPrice
                : parsed;
            Navigator.of(ctx).pop(clamped);
          },
        ),
      ],
    );
    controller.dispose();
    if (!mounted || saved == null) return;
    final price = saved < 0 ? 0 : saved;
    if (price > 0 && !_canEnablePaidMessages) {
      showToast(context, AppStringKeys.channelManagementLoadFailed);
      return;
    }
    try {
      await _client
          .query({
            '@type': 'setChatDirectMessagesGroup',
            'chat_id': widget.chatId,
            'is_enabled': true,
            'paid_message_star_count': price,
          })
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _hasDirectMessages = true;
        _paidMessageStarCount = price;
      });
      await _refreshDmInfo();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
  }

  Future<int?> _readDmPrice(int chatId) async {
    if (chatId == 0) return null;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final type = chat.obj('type');
      final groupId = type?.int64('supergroup_id');
      if (type?.type != 'chatTypeSupergroup' || groupId == null) return null;
      // TDLib exposes the configured price on the linked direct messages
      // group. The parent broadcast channel's paid_message_star_count is zero.
      final group = await _client.query({
        '@type': 'getSupergroup',
        'supergroup_id': groupId,
      }, refresh: true);
      return group.int64('paid_message_star_count');
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshDmInfo() async {
    final supergroupId = _supergroupId;
    if (supergroupId == null) return;
    try {
      final full = await _client.query({
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': supergroupId,
      }, refresh: true);
      if (!mounted) return;
      setState(() {
        _directMessagesChatId = full.int64('direct_messages_chat_id') ?? 0;
        _canEnablePaidMessages =
            full.boolean('can_enable_paid_messages') ?? _canEnablePaidMessages;
      });
    } catch (_) {}
  }

  void _openDmConversation() {
    if (_directMessagesChatId == 0) {
      showToast(context, AppStringKeys.channelDmNotEnabled);
      return;
    }
    NavoRouter.openChatById(
      context,
      chatId: _directMessagesChatId,
      title: _title,
    );
  }

  Widget _navRow(
    String title, {
    String? value,
    VoidCallback? onTap,
    bool destructive = false,
    Widget? leading,
  }) {
    final c = context.colors;
    final color = destructive ? context.colors.danger : c.textPrimary;
    return NavigationRow(
      onTap: onTap,
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      leading: leading,
      title: Text(title, style: AppTextStyle.body(color)),
      trailing: value == null
          ? null
          : Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.callout(c.textTertiary),
            ),
      showChevron: onTap != null,
    );
  }

  void _openStatistics() {
    NavoRouter.pushPage<void>(
      context,
      ChatStatisticsView(chatId: widget.chatId, title: _title, isChannel: true),
    );
  }

  Future<void> _editTitle() async {
    final value = await NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: AppStringKeys.channelManagementChannelName,
        initial: _title,
        maxLength: 128,
      ),
    );
    if (!mounted || value == null || value.isEmpty || value == _title) return;
    try {
      await _client.query({
        '@type': 'setChatTitle',
        'chat_id': widget.chatId,
        'title': value,
      });
      setState(() => _title = value);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.groupManagementEditFailed);
      }
    }
  }

  Future<void> _editDescription() async {
    final value = await NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: AppStringKeys.editProfileBio,
        initial: _description,
        maxLength: 255,
        multiline: true,
      ),
    );
    if (!mounted || value == null || value == _description) return;
    try {
      await _client.query({
        '@type': 'setChatDescription',
        'chat_id': widget.chatId,
        'description': value,
      });
      setState(() => _description = value);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.groupManagementEditFailed);
      }
    }
  }

  Future<void> _editUsername() async {
    if (_supergroupId == null) return;
    final value = await NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: AppStringKeys.groupManagementPublicUsername,
        initial: _names.editable,
        prefix: '@',
        maxLength: 32,
      ),
    );
    if (!mounted || value == null || value == _names.editable) return;
    try {
      await _client.query({
        '@type': 'setSupergroupUsername',
        'supergroup_id': _supergroupId,
        'username': value,
      });
      if (!mounted) return;
      setState(() => _names = _names.afterEdit(value));
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStringKeys.groupManagementUsernameUnavailableOrForbidden,
        );
      }
    }
  }

  void _openSubscribers() {
    NavoRouter.pushPage<void>(
      context,
      ChatMembersView(
        chatId: widget.chatId,
        title: _title,
        managementEnabled: true,
        canRestrictMembers: _canRestrictMembers,
        currentUserId: _currentUserId,
        isChannel: true,
      ),
    );
  }

  Future<void> _openAdmins() async {
    var transferred = false;
    await NavoRouter.pushPage<void>(
      context,
      ChatAdminsView(
        chatId: widget.chatId,
        title: _title,
        canPromoteMembers: _canPromoteMembers,
        currentUserId: _currentUserId,
        isChannel: true,
        onOwnershipTransferred: () => transferred = true,
      ),
    );
    if (mounted && transferred) await _load();
  }

  void _openBanned() {
    NavoRouter.pushPage<void>(
      context,
      ChannelBannedUsersView(chatId: widget.chatId),
    );
  }

  Future<void> _openInviteLinks() async {
    final changes = PresentationChangeTracker<Object>();
    await NavoRouter.pushPage<void>(
      context,
      ChannelInviteLinksView(
        chatId: widget.chatId,
        title: _title,
        changeTracker: changes,
      ),
    );
    PresentationChangeDiagnostics.recordClose(changed: changes.changed);
    if (mounted && changes.changed) await _load();
  }

  Future<void> _manageDiscussion() async {
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      title: AppStringKeys.chatInfoDiscussionGroup,
      actions: [
        if (_linkedChatId == 0)
          const NavoGlassAction(
            label: AppStringKeys.channelManagementLinkDiscussion,
            value: 'link',
          )
        else ...[
          const NavoGlassAction(
            label: AppStringKeys.channelManagementOpenDiscussion,
            value: 'open',
          ),
          const NavoGlassAction(
            label: AppStringKeys.channelManagementUnlinkDiscussion,
            value: 'unlink',
            destructive: true,
          ),
        ],
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'link':
        await _pickDiscussionGroup();
      case 'unlink':
        await _setDiscussionGroup(0);
      case 'open':
        if (_linkedChatId != 0) {
          final name = _linkedChatTitle.isEmpty
              ? AppStrings.t(AppStringKeys.chatInfoDiscussionGroup)
              : _linkedChatTitle;
          NavoRouter.openChatById(context, chatId: _linkedChatId, title: name);
        }
    }
  }

  Future<void> _pickDiscussionGroup() async {
    final picked = await NavoRouter.pushPage<int>(
      context,
      DiscussionGroupPickerPage(channelId: widget.chatId),
    );
    if (picked == null || !mounted) return;
    await _setDiscussionGroup(picked);
  }

  Future<void> _setDiscussionGroup(int discussionChatId) async {
    try {
      await _client.query({
        '@type': 'setChatDiscussionGroup',
        'chat_id': widget.chatId,
        'discussion_chat_id': discussionChatId,
      });
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementDiscussionFailed);
      }
    }
  }

  Future<void> _editReactions() async {
    final mode = await NavoRouter.pushPage<String>(
      context,
      ChannelReactionsView(chatId: widget.chatId),
    );
    if (!mounted || mode == null) return;
    setState(() => _reactionsMode = mode);
  }

  Future<void> _chooseAutoDelete() async {
    final options = <(String, int)>[
      (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff), 0),
      (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneDay), 86400),
      (AppStrings.t(AppStringKeys.chatInfoAutoDeleteSevenDays), 604800),
      (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneMonth), 2592000),
    ];
    final selected = await showNavoGlassActionSheet<int>(
      context: context,
      title: AppStringKeys.chatInfoAutoDeleteMessages,
      actions: [
        for (final o in options) NavoGlassAction(label: o.$1, value: o.$2),
      ],
    );
    if (!mounted || selected == null) return;
    final previous = _autoDeleteTime;
    setState(() => _autoDeleteTime = selected);
    try {
      await _client.query({
        '@type': 'setChatMessageAutoDeleteTime',
        'chat_id': widget.chatId,
        'message_auto_delete_time': selected,
      });
    } catch (_) {
      if (mounted) setState(() => _autoDeleteTime = previous);
    }
  }

  Future<void> _leaveChannel() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.topicChatLeaveChannel,
      message: AppStrings.t(AppStringKeys.channelManagementLeaveConfirm, {
        'value1': _title,
      }),
      confirmText: AppStringKeys.topicChatLeaveChannel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _client.query({'@type': 'leaveChat', 'chat_id': widget.chatId});
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicChatLeaveChannelFailed);
      }
    }
  }

  Future<void> _deleteChannel() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.channelManagementDeleteChannel,
      message: AppStrings.t(AppStringKeys.channelManagementDeleteConfirm, {
        'value1': _title,
      }),
      confirmText: AppStringKeys.channelManagementDeleteChannel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _client.query({'@type': 'deleteChat', 'chat_id': widget.chatId});
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementDeleteFailed);
      }
    }
  }
}

class DiscussionGroupPickerPage extends StatefulWidget {
  const DiscussionGroupPickerPage({super.key, required this.channelId});

  final int channelId;

  @override
  State<DiscussionGroupPickerPage> createState() =>
      _DiscussionGroupPickerPageState();
}

class _DiscussionGroupPickerPageState extends State<DiscussionGroupPickerPage> {
  final _client = TdClient.shared;
  bool _loading = true;
  List<_DiscussionCandidate> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final out = <_DiscussionCandidate>[];
    try {
      final me = await _client.query({'@type': 'getMe'});
      final uid = me.int64('id');
      final res = await _client.query({'@type': 'getSuitableDiscussionChats'});
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      for (final id in ids) {
        if (id == widget.channelId) continue;
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final type = chat.obj('type');
          if (type?.type != 'chatTypeSupergroup') continue;
          if (type?.boolean('is_channel') ?? false) continue;
          if (uid != null) {
            final member = await _client.query({
              '@type': 'getChatMember',
              'chat_id': id,
              'member_id': {'@type': 'messageSenderUser', 'user_id': uid},
            });
            final details = PeerDetailsParser.membership(member.obj('status'));
            if (!details.capabilities.canChangeInfo &&
                details.state != MembershipState.creator) {
              continue;
            }
          }
          out.add(
            _DiscussionCandidate(
              chatId: id,
              title: chat.str('title') ?? '$id',
              photo: TDParse.smallPhoto(chat.obj('photo')),
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = out;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                AppStringKeys.channelManagementLinkDiscussion,
              ),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: NavoBusyIndicator())
                    : _items.isEmpty
                    ? const EmptyState(
                        title:
                            AppStringKeys.channelManagementNoDiscussionGroups,
                        icon: HeroAppIcons.users,
                        compact: true,
                      )
                    : ListView.separated(
                        itemCount: _items.length,
                        separatorBuilder: (_, _) =>
                            const InsetDivider(leadingInset: 70),
                        itemBuilder: (context, i) {
                          final item = _items[i];
                          return ListTile(
                            shape: DesktopRowStyle.shape,
                            leading: PhotoAvatar(
                              title: item.title,
                              photo: item.photo,
                              size: 44,
                            ),
                            title: Text(item.title),
                            onTap: () => Navigator.of(context).pop(item.chatId),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscussionCandidate {
  const _DiscussionCandidate({
    required this.chatId,
    required this.title,
    this.photo,
  });
  final int chatId;
  final String title;
  final TdFileRef? photo;
}
