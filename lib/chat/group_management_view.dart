//
//  group_management_view.dart
//
//  Telegram-style group management for admins/owners. Maps to TDLib
//  capabilities (join rules, permissions, members).
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';

import '../components/navo_feedback.dart';
import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../ads/owner_ad_slots_view.dart';
import '../community_passport/community_passport_views.dart';
import '../boost/chat_boost_view.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../settings/edit_field_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'channel_invite_links_view.dart';
import 'chat_admins_view.dart';
import 'chat_join_requests_view.dart';
import 'chat_members_view.dart';
import 'chat_statistics_view.dart';
import 'group_management_log_view.dart';
import 'sage_guard_entry.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class GroupManagementView extends StatefulWidget {
  const GroupManagementView({
    super.key,
    required this.chatId,
    required this.title,
    this.ownerAdEntry,
  });

  final int chatId;
  final String title;
  final OwnerAdEntry? ownerAdEntry;

  @override
  State<GroupManagementView> createState() => _GroupManagementViewState();
}

class _GroupManagementViewState extends State<GroupManagementView> {
  final TdClient _client = TdClient.shared;

  String _title = '';
  PeerUsernames _names = const PeerUsernames();
  String _description = '';
  String _inviteLink = '';
  int? _supergroupId;
  int _boostThreshold = 0;
  bool _savingBoostThreshold = false;
  bool _broadcast = false;
  late final int _boostClientId;
  bool _isChannel = false;
  bool _joinToSend = false;
  bool _joinByRequest = false;
  bool _loading = true;
  bool _canChangeInfo = false;
  bool _canRestrictMembers = false;
  bool _canPromoteMembers = false;
  bool _canInviteUsers = false;
  bool _canGetStatistics = false;
  bool _isForumGroup = false;
  bool _isStaff = false;
  bool _isOwner = false;
  int? _currentUserId;

  Map<String, bool> _permissions = _defaultPermissions;
  Map<String, dynamic> _rawPermissions = const {};

  static const _permissionLabels = <String, String>{
    'can_send_basic_messages':
        AppStringKeys.groupManagementPermissionSendMessages,
    'can_send_photos': AppStringKeys.groupManagementPermissionSendPhotos,
    'can_send_videos': AppStringKeys.groupManagementPermissionSendVideos,
    'can_send_documents': AppStringKeys.groupManagementPermissionSendFiles,
    'can_send_voice_notes': AppStringKeys.groupManagementPermissionSendVoice,
    'can_send_video_notes':
        AppStringKeys.groupManagementPermissionSendVideoMessages,
    'can_send_audios': AppStringKeys.groupManagementPermissionSendMusic,
    'can_send_polls': AppStringKeys.groupManagementPermissionSendPolls,
    'can_send_other_messages':
        AppStringKeys.groupManagementPermissionSendStickersAndGifs,
    'can_add_link_previews':
        AppStringKeys.groupManagementPermissionLinkPreviews,
    'can_invite_users': AppStringKeys.addMembersInviteMembersTitle,
    'can_pin_messages': AppStringKeys.groupManagementPermissionPinMessages,
    'can_change_info': AppStringKeys.groupManagementPermissionEditGroupInfo,
    'can_create_topics': AppStringKeys.groupManagementPermissionCreateTopics,
  };

  static const _defaultPermissions = <String, bool>{
    'can_send_basic_messages': true,
    'can_send_photos': true,
    'can_send_videos': true,
    'can_send_documents': true,
    'can_send_voice_notes': true,
    'can_send_video_notes': true,
    'can_send_audios': true,
    'can_send_polls': true,
    'can_send_other_messages': true,
    'can_add_link_previews': true,
    'can_invite_users': true,
    'can_pin_messages': false,
    'can_change_info': false,
    'can_create_topics': true,
  };

  @override
  void initState() {
    super.initState();
    _boostClientId = _client.requestClientId;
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
      final type = chat.obj('type');
      _isChannel = type?.boolean('is_channel') ?? false;
      _rawPermissions = Map<String, dynamic>.of(
        chat.obj('permissions') ?? const {},
      );
      _permissions = _readPermissions(_rawPermissions);
      await _loadSelfRights();

      if (type?.type == 'chatTypeSupergroup') {
        _supergroupId = type?.int64('supergroup_id');
        if (_supergroupId != null) {
          final sg = await _client.query({
            '@type': 'getSupergroup',
            'supergroup_id': _supergroupId,
          });
          _broadcast = sg.boolean('is_broadcast_group') ?? false;
          _names = PeerUsernames.fromPeer(sg);
          _isForumGroup = sg.boolean('is_forum') ?? false;
          _joinToSend = sg.boolean('join_to_send_messages') ?? false;
          _joinByRequest = sg.boolean('join_by_request') ?? false;
          final full = await _client.query({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': _supergroupId,
          });
          _boostThreshold = full.integer('unrestrict_boost_count') ?? 0;
          _description = full.str('description') ?? '';
          _inviteLink =
              full.obj('invite_link')?.str('invite_link') ??
              full.str('invite_link') ??
              '';
          _canGetStatistics = full.boolean('can_get_statistics') ?? false;
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final groupId = type?.int64('basic_group_id');
        if (groupId != null) {
          final full = await _client.query({
            '@type': 'getBasicGroupFullInfo',
            'basic_group_id': groupId,
          });
          _description = full.str('description') ?? '';
          _inviteLink =
              full.obj('invite_link')?.str('invite_link') ??
              full.str('invite_link') ??
              '';
        }
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.groupManagementLoadFailed);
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
      final status = member.obj('status');
      _isStaff =
          status?.type == 'chatMemberStatusCreator' ||
          status?.type == 'chatMemberStatusAdministrator';
      _isOwner = status?.type == 'chatMemberStatusCreator';
      switch (status?.type) {
        case 'chatMemberStatusCreator':
          _canChangeInfo = true;
          _canRestrictMembers = true;
          _canPromoteMembers = true;
          _canInviteUsers = true;
        case 'chatMemberStatusAdministrator':
          final rights = status?.obj('rights');
          _canChangeInfo = rights?.boolean('can_change_info') ?? false;
          _canRestrictMembers =
              rights?.boolean('can_restrict_members') ?? false;
          _canPromoteMembers = rights?.boolean('can_promote_members') ?? false;
          _canInviteUsers = rights?.boolean('can_invite_users') ?? false;
      }
    } catch (_) {}
  }

  Map<String, bool> _readPermissions(Map<String, dynamic>? raw) {
    final values = Map<String, bool>.of(_defaultPermissions);
    if (raw == null) return values;
    for (final key in values.keys) {
      final legacyKey = switch (key) {
        'can_add_link_previews' => 'can_add_web_page_previews',
        'can_create_topics' => 'can_manage_topics',
        _ => null,
      };
      values[key] =
          raw.boolean(key) ??
          (legacyKey == null ? null : raw.boolean(legacyKey)) ??
          values[key] ??
          false;
    }
    return values;
  }

  /// 是否开启话题模式（群级论坛开关，非个人视图切换）。
  Future<void> _toggleForumMode(bool value) async {
    final supergroupId = _supergroupId;
    if (supergroupId == null) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.forumTopicTopicsMode,
      message: value
          ? AppStringKeys.forumTopicEnableTopicsConfirm
          : AppStringKeys.forumTopicDisableTopicsConfirm,
      confirmText: value
          ? AppStringKeys.forumTopicEnableTopics
          : AppStringKeys.forumTopicDisableTopics,
      destructive: !value,
    );
    if (ok != true) return;
    try {
      await _client
          .query({
            '@type': 'toggleSupergroupIsForum',
            'supergroup_id': supergroupId,
            'is_forum': value,
            'has_forum_tabs': value,
          })
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _isForumGroup = value);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.forumTopicModeSwitchFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStringKeys.chatInfoManageGroup,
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
                              isChannel: false,
                            ),
                            _gap(),
                          ],
                          if (_isStaff) ...[
                            SageGuardPromotionCard(
                              chatId: widget.chatId,
                              title: _title,
                              isChannel: false,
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
                                    AppStrings.t(AppStringKeys.boostAdminTitle),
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
                          if (_isForumGroup || _canChangeInfo) ...[
                            _section(
                              AppStrings.t(AppStringKeys.forumTopicTopicsMode),
                              [
                                SettingsSwitchRow(
                                  title: AppStrings.t(
                                    AppStringKeys.forumTopicTopicsMode,
                                  ),
                                  value: _isForumGroup,
                                  onChanged: _toggleForumMode,
                                ),
                              ],
                            ),
                            _gap(),
                          ],
                          _section(
                            AppStrings.t(
                              AppStringKeys.groupManagementBasicSection,
                            ),
                            [
                              _navRow(
                                AppStrings.t(
                                  AppStringKeys.groupManagementGroupName,
                                ),
                                value: _title,
                                onTap: _editTitle,
                              ),
                              _divider(),
                              _navRow(
                                AppStrings.t(AppStringKeys.editProfileBio),
                                value: _description.isEmpty
                                    ? AppStrings.t(
                                        AppStringKeys.groupManagementNotSet,
                                      )
                                    : _description,
                                onTap: _canChangeInfo ? _editDescription : null,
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
                                            AppStringKeys.groupManagementNotSet,
                                          )
                                        : _names.label,
                                    style: AppTextStyle.callout(
                                      context.colors.textSecondary,
                                    ),
                                  ),
                                  onTap: _canChangeInfo ? _editUsername : null,
                                  showChevron: _canChangeInfo,
                                ),
                              ],
                            ],
                          ),
                          if (_canInviteUsers) ...[
                            _gap(),
                            // 对齐频道：完整邀请链接管理（主链接/额外链接/二维码）。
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
                          ],
                          if (_supergroupId != null) ...[
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys.groupManagementJoinSection,
                              ),
                              [
                                _switchRow(
                                  AppStrings.t(
                                    AppStringKeys
                                        .groupManagementJoinBeforePosting,
                                  ),
                                  _joinToSend,
                                  _canRestrictMembers,
                                  _setJoinToSend,
                                ),
                                _divider(),
                                Builder(
                                  builder: (context) {
                                    final canToggle =
                                        _canRestrictMembers &&
                                        (_names.active.isNotEmpty ||
                                            _joinByRequest);
                                    final row = _switchRow(
                                      AppStrings.t(
                                        AppStringKeys
                                            .groupManagementAdminApprovalRequired,
                                      ),
                                      _joinByRequest,
                                      canToggle,
                                      _setJoinByRequest,
                                    );
                                    if (canToggle || !_canRestrictMembers) {
                                      return row;
                                    }
                                    // Private group: explain why the switch is locked.
                                    return GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => showToast(
                                        context,
                                        AppStringKeys
                                            .groupManagementAdminApprovalPublicOnly,
                                      ),
                                      child: row,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                          _gap(),
                          _section(
                            AppStrings.t(
                              AppStringKeys.groupManagementMembersSection,
                            ),
                            [
                              _navRow(
                                AppStrings.t(
                                  AppStringKeys.groupManagementMembers,
                                ),
                                onTap: _openMembers,
                              ),
                              if (_canInviteUsers) ...[
                                _divider(),
                                _navRow(
                                  AppStrings.t(
                                    AppStringKeys.chatJoinRequestsTitle,
                                  ),
                                  onTap: _openJoinRequests,
                                ),
                              ],
                              _divider(),
                              _navRow(
                                AppStrings.t(
                                  AppStringKeys.groupManagementLogAdmin,
                                ),
                                value: _canPromoteMembers
                                    ? AppStrings.t(
                                        AppStringKeys.groupManagementEditable,
                                      )
                                    : AppStrings.t(
                                        AppStringKeys.groupManagementReadOnly,
                                      ),
                                onTap: _openAdmins,
                              ),
                              _divider(),
                              _navRow(
                                AppStrings.t(
                                  AppStringKeys.groupManagementLogTitle,
                                ),
                                onTap: () => NavoRouter.pushPage<void>(
                                  context,
                                  GroupManagementLogView(
                                    chatId: widget.chatId,
                                    title: _title,
                                    pageTitle: AppStrings.t(
                                      AppStringKeys.groupManagementLogTitle,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (!_isChannel) ...[
                            _gap(),
                            _section(
                              AppStrings.t(
                                AppStringKeys.groupManagementPostingPermissions,
                              ),
                              [
                                if (_canRestrictMembers &&
                                    !_broadcast &&
                                    _supergroupId != null) ...[
                                  ListTile(
                                    title: Text(
                                      AppStrings.t(AppStringKeys.boostToUnlock),
                                    ),
                                    trailing: DropdownButton<int>(
                                      value: _boostThreshold.clamp(0, 8),
                                      items: [
                                        for (var i = 0; i <= 8; i++)
                                          DropdownMenuItem(
                                            value: i,
                                            child: Text(
                                              i == 0
                                                  ? AppStrings.t(
                                                      AppStringKeys
                                                          .chatInfoAutoDeleteOff,
                                                    )
                                                  : '⚡ $i',
                                            ),
                                          ),
                                      ],
                                      onChanged: _savingBoostThreshold
                                          ? null
                                          : _changeBoostThreshold,
                                    ),
                                  ),
                                  _divider(),
                                ],
                                for (final entry
                                    in _permissionLabels.entries) ...[
                                  if (entry.key != _permissionLabels.keys.first)
                                    _divider(),
                                  _switchRow(
                                    entry.value.l10n(context),
                                    _permissions[entry.key] ?? false,
                                    _canRestrictMembers,
                                    (value) => _setPermission(entry.key, value),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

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

  Widget _navRow(
    String title, {
    String? value,
    VoidCallback? onTap,
    Widget? leading,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      leading: leading,
      title: Text(title, style: AppTextStyle.body(c.textPrimary)),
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
      ChatStatisticsView(
        chatId: widget.chatId,
        title: _title,
        isChannel: _isChannel,
      ),
    );
  }

  Widget _switchRow(
    String title,
    bool value,
    bool enabled,
    ValueChanged<bool> onChanged,
  ) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.body(
                  enabled ? c.textPrimary : c.textTertiary,
                ),
              ),
            ),
            NavoGlassSwitch(
              value: value,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTitle() async {
    if (!_canChangeInfo) {
      showToast(context, AppStringKeys.groupManagementNoEditInfoPermission);
      return;
    }
    final value = await NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: AppStringKeys.groupManagementGroupName,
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
    if (!_canChangeInfo) {
      showToast(context, AppStringKeys.groupManagementNoEditInfoPermission);
      return;
    }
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

  Future<void> _setJoinToSend(bool value) async {
    final id = _supergroupId;
    if (id == null) return;
    setState(() => _joinToSend = value);
    try {
      await _client.query({
        '@type': 'toggleSupergroupJoinToSendMessages',
        'supergroup_id': id,
        'join_to_send_messages': value,
      });
    } catch (_) {
      if (mounted) {
        setState(() => _joinToSend = !value);
        showToast(context, AppStringKeys.groupManagementSetFailed);
      }
    }
  }

  Future<void> _setJoinByRequest(bool value) async {
    final id = _supergroupId;
    if (id == null) return;
    // Server rejects with CHAT_PUBLIC_REQUIRED for private groups.
    if (value && _names.active.isEmpty) {
      showToast(context, AppStringKeys.groupManagementAdminApprovalPublicOnly);
      return;
    }
    setState(() => _joinByRequest = value);
    try {
      // TDLib requires guard_bot_user_id + apply_to_invite_links.
      await _client.query({
        '@type': 'toggleSupergroupJoinByRequest',
        'supergroup_id': id,
        'join_by_request': value,
        'guard_bot_user_id': 0,
        'apply_to_invite_links': true,
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _joinByRequest = !value);
      final message = error is TdError ? error.message : '$error';
      debugPrint('[GroupManagement] join_by_request failed: $message');
      final lower = message.toLowerCase();
      final isPublicRequired =
          message.contains('CHAT_PUBLIC_REQUIRED') ||
          lower.contains('public group') ||
          lower.contains('public_required');
      final isUserNotFound = message.contains('User not found');
      showToast(
        context,
        isPublicRequired
            ? AppStringKeys.groupManagementAdminApprovalPublicOnly
            : (isUserNotFound
                  // Pre-patch TDLib: guard_bot_user_id=0 looked up as a user.
                  ? AppStringKeys.groupManagementSetFailed
                  : (message.trim().isEmpty
                        ? AppStringKeys.groupManagementSetFailed
                        : message)),
      );
    }
  }

  Future<void> _changeBoostThreshold(int? next) async {
    final id = _supergroupId;
    final clientId = _boostClientId;
    bool active() =>
        mounted && _client.isClientActiveForSlot(_client.activeSlot, clientId);
    if (next == null ||
        next < 0 ||
        next > 8 ||
        next == _boostThreshold ||
        _savingBoostThreshold ||
        !_canRestrictMembers ||
        _broadcast ||
        _isChannel ||
        id == null ||
        !active())
      return;
    setState(() => _savingBoostThreshold = true);
    try {
      await _client.queryTo({
        '@type': 'setSupergroupUnrestrictBoostCount',
        'supergroup_id': id,
        'unrestrict_boost_count': next,
      }, clientId);
      if (!active()) return;
      final full = await _client.queryTo(
        {'@type': 'getSupergroupFullInfo', 'supergroup_id': id},
        clientId,
        refresh: true,
      );
      if (!active()) return;
      _boostThreshold = full.integer('unrestrict_boost_count') ?? 0;
      if (_boostThreshold != next) throw StateError('Setting changed');
    } catch (_) {
      if (mounted && active())
        showToast(context, AppStringKeys.groupManagementPermissionSetFailed);
    } finally {
      if (mounted) setState(() => _savingBoostThreshold = false);
    }
  }

  Future<void> _setPermission(String key, bool value) async {
    final next = Map<String, bool>.of(_permissions)..[key] = value;
    final payload = TdRequestBuilders.chatPermissionsWithValue(
      _rawPermissions,
      key: key,
      value: value,
    );
    setState(() => _permissions = next);
    try {
      await _client.query({
        '@type': 'setChatPermissions',
        'chat_id': widget.chatId,
        'permissions': payload,
      });
      _rawPermissions = payload;
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _permissions = Map<String, bool>.of(_permissions)..[key] = !value,
        );
        showToast(context, AppStringKeys.groupManagementPermissionSetFailed);
      }
    }
  }

  void _openMembers() {
    NavoRouter.pushPage<void>(
      context,
      ChatMembersView(
        chatId: widget.chatId,
        title: _title,
        managementEnabled: true,
        canRestrictMembers: _canRestrictMembers,
        currentUserId: _currentUserId,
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
        isChannel: _isChannel,
        isForum: _isForumGroup,
        onOwnershipTransferred: () => transferred = true,
      ),
    );
    if (mounted && transferred) await _load();
  }

  void _openJoinRequests() {
    NavoRouter.pushPage<void>(
      context,
      ChatJoinRequestsView(chatId: widget.chatId, title: _title),
    );
  }

  Future<void> _openInviteLinks() async {
    final changes = PresentationChangeTracker<Object>();
    await NavoRouter.pushPage<void>(
      context,
      ChannelInviteLinksView(
        chatId: widget.chatId,
        title: _title,
        isGroup: true,
        changeTracker: changes,
      ),
    );
    PresentationChangeDiagnostics.recordClose(changed: changes.changed);
    if (mounted && changes.changed) await _load();
  }
}
