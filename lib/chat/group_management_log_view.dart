//
//  group_management_log_view.dart
//
//  Official-style Recent Actions (getChatEventLog): centered system messages,
//  channel title + "All actions" subtitle, bottom filter sheet.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';

import '../components/page_layout.dart';
import '../components/search_field.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/auto_pagination_trigger.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../components/navo_glass_components.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'package:navo/app/navo_router.dart';

class GroupManagementLogView extends StatefulWidget {
  const GroupManagementLogView({
    super.key,
    required this.chatId,
    required this.title,
    this.pageTitleKey = AppStringKeys.groupManagementLogTitle,
    this.pageTitle,
    this.isChannel = false,
  });

  final int chatId;
  final String title;
  final String pageTitleKey;
  final String? pageTitle;
  final bool isChannel;

  @override
  State<GroupManagementLogView> createState() => _GroupManagementLogViewState();
}

class _LogFilters {
  bool memberJoins = true;
  bool memberLeaves = true;
  bool memberInvites = true;
  bool memberPromotions = true;
  bool memberRestrictions = true;
  bool infoChanges = true;
  bool settingChanges = true;
  bool inviteLinkChanges = true;
  bool messageEdits = true;
  bool messageDeletions = true;
  bool messagePins = true;
  bool videoChatChanges = true;
  bool forumChanges = true;

  int get membersSelected =>
      (memberJoins ? 1 : 0) +
      (memberLeaves ? 1 : 0) +
      (memberInvites ? 1 : 0) +
      (memberPromotions ? 1 : 0) +
      (memberRestrictions ? 1 : 0);

  int get settingsSelected =>
      (infoChanges ? 1 : 0) +
      (settingChanges ? 1 : 0) +
      (inviteLinkChanges ? 1 : 0) +
      (videoChatChanges ? 1 : 0) +
      (forumChanges ? 1 : 0);

  int get messagesSelected =>
      (messageEdits ? 1 : 0) +
      (messageDeletions ? 1 : 0) +
      (messagePins ? 1 : 0);

  bool get allSelected =>
      membersSelected == 5 && settingsSelected == 5 && messagesSelected == 3;

  Map<String, dynamic> toTd() => {
    '@type': 'chatEventLogFilters',
    'message_edits': messageEdits,
    'message_deletions': messageDeletions,
    'message_pins': messagePins,
    'member_joins': memberJoins,
    'member_leaves': memberLeaves,
    'member_invites': memberInvites,
    'member_promotions': memberPromotions,
    'member_restrictions': memberRestrictions,
    'member_tag_changes': true,
    'info_changes': infoChanges,
    'setting_changes': settingChanges,
    'invite_link_changes': inviteLinkChanges,
    'video_chat_changes': videoChatChanges,
    'forum_changes': forumChanges,
    'subscription_extensions': true,
  };

  void setMembers(bool v) {
    memberJoins = memberLeaves = memberInvites = memberPromotions =
        memberRestrictions = v;
  }

  void setSettings(bool v) {
    infoChanges = settingChanges = inviteLinkChanges = videoChatChanges =
        forumChanges = v;
  }

  void setMessages(bool v) {
    messageEdits = messageDeletions = messagePins = v;
  }
}

class _GroupManagementLogViewState extends State<GroupManagementLogView> {
  final TdClient _client = TdClient.shared;
  final Map<int, String> _userNames = {};
  final Map<int, String> _chatTitles = {};
  final TextEditingController _search = TextEditingController();
  final _filters = _LogFilters();

  bool _loading = true;
  bool _failed = false;
  bool _searchOpen = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _loadMoreFailed = false;
  String _query = '';
  List<Map<String, dynamic>> _events = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = true}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    setState(() {
      if (reset) {
        _loading = true;
        _failed = false;
        _events = [];
        _hasMore = true;
      } else {
        _loadingMore = true;
        _loadMoreFailed = false;
      }
    });
    final fromId = !reset && _events.isNotEmpty
        ? (_events.last.int64('id') ?? _events.last.integer('id') ?? 0)
        : 0;
    try {
      final res = await _client.query({
        '@type': 'getChatEventLog',
        'chat_id': widget.chatId,
        'query': _query,
        'from_event_id': fromId,
        'limit': 100,
        'filters': _filters.toTd(),
        'user_ids': <int>[],
      });
      final events = res.objects('events') ?? const <Map<String, dynamic>>[];
      for (final event in events) {
        final userId = _actorUserId(event);
        if (userId != null) await _resolveUser(userId);
        await _prefetchActionTargets(event.obj('action'));
      }
      if (!mounted) return;
      setState(() {
        final known = {for (final event in _events) event.int64('id')};
        _events = reset
            ? events
            : [
                ..._events,
                for (final event in events)
                  if (known.add(event.int64('id'))) event,
              ];
        _hasMore =
            events.isNotEmpty &&
            (_events.last.int64('id') ?? 0) != 0 &&
            _events.last.int64('id') != fromId;
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          if (reset) {
            _failed = true;
          } else {
            _loadMoreFailed = true;
          }
        });
      }
    }
  }

  int? _actorUserId(Map<String, dynamic> event) {
    final memberId = event.obj('member_id');
    if (memberId?.str('@type') == 'messageSenderUser') {
      return memberId?.int64('user_id');
    }
    // Legacy / unexpected shapes.
    return event.int64('user_id');
  }

  Future<void> _resolveUser(int userId) async {
    if (_userNames.containsKey(userId)) return;
    try {
      final user = await _client.query({'@type': 'getUser', 'user_id': userId});
      _userNames[userId] = _userName(user);
    } catch (_) {
      _userNames[userId] = AppStrings.t(AppStringKeys.chatUserFallbackName, {
        'value1': userId,
      });
    }
  }

  Future<void> _resolveChat(int chatId) async {
    if (chatId == 0 || _chatTitles.containsKey(chatId)) return;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      _chatTitles[chatId] = chat.str('title') ?? '$chatId';
    } catch (_) {
      _chatTitles[chatId] = '$chatId';
    }
  }

  Future<void> _prefetchActionTargets(Map<String, dynamic>? action) async {
    if (action == null) return;
    switch (action.str('@type')) {
      case 'chatEventLinkedChatChanged':
        await _resolveChat(action.int64('old_linked_chat_id') ?? 0);
        await _resolveChat(action.int64('new_linked_chat_id') ?? 0);
      case 'chatEventMemberInvited':
      case 'chatEventMemberPromoted':
        final uid = action.int64('user_id');
        if (uid != null) await _resolveUser(uid);
      case 'chatEventMemberRestricted':
        final member = action.obj('member_id');
        final uid = member?.str('@type') == 'messageSenderUser'
            ? member?.int64('user_id')
            : null;
        if (uid != null) await _resolveUser(uid);
    }
  }

  String _userName(Map<String, dynamic> user) {
    final first = user.str('first_name') ?? '';
    final last = user.str('last_name') ?? '';
    final full = [first, last].where((s) => s.isNotEmpty).join(' ');
    if (full.isNotEmpty) return full;
    return user.str('username') ?? AppStrings.t(AppStringKeys.topicChatUsers);
  }

  String get _subtitle {
    if (!_filters.allSelected || _query.isNotEmpty) {
      return AppStrings.t(AppStringKeys.recentActionsFiltered);
    }
    return AppStrings.t(AppStringKeys.recentActionsAllActions);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(c),
            if (_searchOpen) _searchBar(c),
            Expanded(child: _body(c)),
            _bottomBar(c),
          ],
        ),
      ),
    );
  }

  Widget _header(AppColors c) {
    return NavoPageHeader(
      height: AppMetric.navHeaderHeight,
      leading: NavoGlassIconButton(
        onPressed: () => Navigator.of(context).pop(),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        icon: const AppIcon(HeroAppIcons.chevronLeft, size: 20),
      ),
      title: Text(widget.title),
      subtitle: Text(_subtitle),
      trailing: NavoGlassIconButton(
        onPressed: () => setState(() {
          _searchOpen = !_searchOpen;
          if (!_searchOpen) {
            _search.clear();
            if (_query.isNotEmpty) {
              _query = '';
              _load();
            }
          }
        }),
        tooltip: AppStrings.t(AppStringKeys.recentActionsSearchHint),
        icon: const Icon(CupertinoIcons.search, size: 20),
      ),
    );
  }

  Widget _searchBar(AppColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: NavoSearchField(
        controller: _search,
        placeholder: AppStrings.t(AppStringKeys.recentActionsSearchHint),
        onSubmitted: (value) {
          _query = value.trim();
          _load();
        },
        onClear: () {
          _search.clear();
          if (_query.isNotEmpty) {
            _query = '';
            _load();
          }
        },
      ),
    );
  }

  Widget _body(AppColors c) {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_failed) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.groupManagementLogNoPermission),
          style: AppTextStyle.callout(c.textSecondary),
        ),
      );
    }
    if (_events.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.groupManagementLogEmpty),
          style: AppTextStyle.callout(c.textSecondary),
        ),
      );
    }
    return RefreshIndicator.adaptive(
      onRefresh: () => _load(),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        itemCount:
            _events.length +
            ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
        itemBuilder: (context, i) => i < _events.length
            ? _eventLine(_events[i], c)
            : AutoPaginationTrigger(
                hasMore: _hasMore,
                loading: _loadingMore,
                failed: _loadMoreFailed,
                pageKey: _events.isEmpty ? 0 : (_events.last.int64('id') ?? 0),
                onLoadMore: () => _load(reset: false),
                onRetry: () => unawaited(_load(reset: false)),
              ),
      ),
    );
  }

  Widget _bottomBar(AppColors c) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottom),
      child: Row(
        children: [
          const Spacer(),
          glass.GlassMorphTrigger(
            builder: (context, anchor) => NavoGlassButton(
              onPressed: () => _openFilters(anchor),
              child: Text(
                AppStrings.t(AppStringKeys.recentActionsSettings),
                style: AppTextStyle.body(
                  c.textPrimary,
                  weight: AppTextWeight.medium,
                ),
              ),
            ),
          ),
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              showGlassDialog<void>(
                context: context,
                title: AppStringKeys.groupManagementLogTitle,
                message: AppStringKeys.recentActionsHelpBody,
                actions: (ctx) => [
                  glassDialogAction(
                    label: AppStrings.t(AppStringKeys.countryPickerCancel),
                    onTap: () => Navigator.of(ctx).pop(),
                  ),
                ],
              );
            },
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: surfaceFill(context),
                shape: BoxShape.circle,
                border: Border.all(color: surfaceBorder(context)),
              ),
              child: Text(
                '?',
                style: AppTextStyle.bodyLarge(
                  c.textSecondary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _eventLine(Map<String, dynamic> event, AppColors c) {
    final userId = _actorUserId(event);
    final name = userId == null
        ? AppStrings.t(AppStringKeys.groupManagementLogAdmin)
        : (_userNames[userId] ??
              AppStrings.t(AppStringKeys.groupManagementLogAdmin));
    final action = event.obj('action');
    final detail = _actionDetail(action);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: GestureDetector(
                onTap: userId == null
                    ? null
                    : () {
                        NavoRouter.openUserProfile(
                          context,
                          userId: userId,
                          name: name,
                        );
                      },
                child: Text(
                  name,
                  style: AppTextStyle.body(
                    c.linkBlue,
                    weight: AppTextWeight.medium,
                  ),
                ),
              ),
            ),
            TextSpan(
              text: ' $detail',
              style: AppTextStyle.body(c.textSecondary).copyWith(height: 1.35),
            ),
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  String _actionDetail(Map<String, dynamic>? action) {
    final isChannel = widget.isChannel;
    switch (action?.str('@type')) {
      case 'chatEventMessageEdited':
        return AppStrings.t(AppStringKeys.recentActionsEditedMessage);
      case 'chatEventMessageDeleted':
        return AppStrings.t(AppStringKeys.recentActionsDeletedMessage);
      case 'chatEventMessagePinned':
        return AppStrings.t(AppStringKeys.recentActionsPinnedMessage);
      case 'chatEventMessageUnpinned':
        return AppStrings.t(AppStringKeys.recentActionsUnpinnedMessage);
      case 'chatEventMemberJoined':
      case 'chatEventMemberJoinedByInviteLink':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.recentActionsJoinedChannel
              : AppStringKeys.groupManagementLogJoinedGroup,
        );
      case 'chatEventMemberJoinedByRequest':
        return AppStrings.t(
          AppStringKeys.groupManagementLogApprovedJoinRequest,
        );
      case 'chatEventMemberLeft':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.recentActionsLeftChannel
              : AppStringKeys.groupManagementLogLeftGroup,
        );
      case 'chatEventMemberInvited':
        final invited = action?.int64('user_id');
        final invitedName = invited == null ? null : _userNames[invited];
        if (invitedName != null) {
          return AppStrings.t(AppStringKeys.recentActionsInvitedUser, {
            'value1': invitedName,
          });
        }
        return AppStrings.t(AppStringKeys.groupManagementLogInvitedMember);
      case 'chatEventMemberPromoted':
        return AppStrings.t(AppStringKeys.groupManagementLogChangedAdmin);
      case 'chatEventMemberRestricted':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedMemberPermissions,
        );
      case 'chatEventTitleChanged':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.recentActionsChangedChannelName
              : AppStringKeys.groupManagementLogChangedGroupName,
        );
      case 'chatEventPhotoChanged':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.recentActionsChangedChannelPhoto
              : AppStringKeys.groupManagementLogChangedGroupPhoto,
        );
      case 'chatEventDescriptionChanged':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.recentActionsChangedChannelDescription
              : AppStringKeys.groupManagementLogChangedGroupDescription,
        );
      case 'chatEventUsernameChanged':
      case 'chatEventActiveUsernamesChanged':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedPublicUsername,
        );
      case 'chatEventPermissionsChanged':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedPostingPermissions,
        );
      case 'chatEventSlowModeDelayChanged':
        return AppStrings.t(AppStringKeys.groupManagementLogChangedSlowMode);
      case 'chatEventLinkedChatChanged':
        final newId = action?.int64('new_linked_chat_id') ?? 0;
        final oldId = action?.int64('old_linked_chat_id') ?? 0;
        if (newId != 0) {
          final title = _chatTitles[newId] ?? '$newId';
          return AppStrings.t(AppStringKeys.recentActionsSetDiscussionGroup, {
            'value1': title,
          });
        }
        if (oldId != 0) {
          return AppStrings.t(
            AppStringKeys.recentActionsRemovedDiscussionGroup,
          );
        }
        return AppStrings.t(AppStringKeys.groupManagementLogChangedLinkedChat);
      case 'chatEventAvailableReactionsChanged':
        return _reactionsDetail(action?.obj('new_available_reactions'));
      case 'chatEventInviteLinkEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedInviteLink);
      case 'chatEventInviteLinkRevoked':
        return AppStrings.t(AppStringKeys.groupManagementLogRevokedInviteLink);
      case 'chatEventInviteLinkDeleted':
        return AppStrings.t(AppStringKeys.groupManagementLogDeletedInviteLink);
      case 'chatEventVideoChatCreated':
        return AppStrings.t(AppStringKeys.groupManagementLogStartedVideoChat);
      case 'chatEventVideoChatEnded':
        return AppStrings.t(AppStringKeys.groupManagementLogEndedVideoChat);
      case 'chatEventForumTopicCreated':
        return AppStrings.t(AppStringKeys.groupManagementLogCreatedTopic);
      case 'chatEventForumTopicEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedTopic);
      case 'chatEventForumTopicDeleted':
        return AppStrings.t(AppStringKeys.groupManagementLogDeletedTopic);
      default:
        return AppStrings.t(AppStringKeys.groupManagementLogGenericAdminAction);
    }
  }

  String _reactionsDetail(Map<String, dynamic>? available) {
    switch (available?.str('@type')) {
      case 'chatAvailableReactionsAll':
        return AppStrings.t(AppStringKeys.recentActionsEnabledAllReactions);
      case 'chatAvailableReactionsSome':
        final emojis = <String>[];
        for (final r
            in available?.objects('reactions') ??
                const <Map<String, dynamic>>[]) {
          final type = r.str('@type') == 'reactionTypeEmoji'
              ? r
              : r.obj('type');
          if (type?.str('@type') != 'reactionTypeEmoji') continue;
          final emoji = type?.str('emoji');
          if (emoji != null && emoji.isNotEmpty) emojis.add(emoji);
        }
        if (emojis.isEmpty) {
          return AppStrings.t(AppStringKeys.recentActionsDisabledReactions);
        }
        return AppStrings.t(AppStringKeys.recentActionsUpdatedReactions, {
          'value1': emojis.join(' '),
        });
      default:
        return AppStrings.t(AppStringKeys.recentActionsDisabledReactions);
    }
  }

  Future<void> _openFilters([glass.GlassMorphAnchor? anchor]) async {
    final draft = _LogFilters()
      ..memberJoins = _filters.memberJoins
      ..memberLeaves = _filters.memberLeaves
      ..memberInvites = _filters.memberInvites
      ..memberPromotions = _filters.memberPromotions
      ..memberRestrictions = _filters.memberRestrictions
      ..infoChanges = _filters.infoChanges
      ..settingChanges = _filters.settingChanges
      ..inviteLinkChanges = _filters.inviteLinkChanges
      ..messageEdits = _filters.messageEdits
      ..messageDeletions = _filters.messageDeletions
      ..messagePins = _filters.messagePins
      ..videoChatChanges = _filters.videoChatChanges
      ..forumChanges = _filters.forumChanges;

    final applied = await showGlassSheet<bool>(
      context: context,
      morphFrom: anchor,
      isDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            Widget row({
              required String title,
              required bool selected,
              required VoidCallback onTap,
              String? trailing,
              bool expandable = false,
            }) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setModal(onTap),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selected
                            ? CupertinoIcons.check_mark_circled_solid
                            : CupertinoIcons.circle,
                        size: 22,
                        color: selected
                            ? context.colors.action
                            : CupertinoColors.systemGrey3,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          style: AppTextStyle.bodyLarge(ctx.colors.textPrimary),
                        ),
                      ),
                      if (trailing != null)
                        Text(
                          trailing,
                          style: AppTextStyle.body(CupertinoColors.systemGrey),
                        ),
                      if (expandable) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          CupertinoIcons.chevron_down,
                          size: 14,
                          color: CupertinoColors.systemGrey,
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }

            return Center(
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: 360,
                  margin: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemBackground.resolveFrom(ctx),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                        child: Row(
                          children: [
                            CupertinoButton(
                              padding: const EdgeInsets.all(8),
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Icon(
                                CupertinoIcons.xmark_circle_fill,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.groupManagementLogTitle,
                                ),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: AppTextSize.title,
                                  fontWeight: AppTextWeight.semibold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 44),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            AppStrings.t(
                              AppStringKeys.recentActionsEventsSection,
                            ),
                            style: AppTextStyle.footnote(
                              CupertinoColors.secondaryLabel.resolveFrom(ctx),
                            ),
                          ),
                        ),
                      ),
                      row(
                        title: AppStrings.t(
                          AppStringKeys.recentActionsFilterMembers,
                        ),
                        selected: draft.membersSelected > 0,
                        trailing: '${draft.membersSelected}/5',
                        expandable: true,
                        onTap: () =>
                            draft.setMembers(draft.membersSelected < 5),
                      ),
                      row(
                        title: AppStrings.t(
                          widget.isChannel
                              ? AppStringKeys.recentActionsFilterChannelSettings
                              : AppStringKeys.recentActionsFilterGroupSettings,
                        ),
                        selected: draft.settingsSelected > 0,
                        trailing: '${draft.settingsSelected}/5',
                        expandable: true,
                        onTap: () =>
                            draft.setSettings(draft.settingsSelected < 5),
                      ),
                      row(
                        title: AppStrings.t(
                          AppStringKeys.recentActionsFilterMessages,
                        ),
                        selected: draft.messagesSelected > 0,
                        trailing: '${draft.messagesSelected}/3',
                        expandable: true,
                        onTap: () =>
                            draft.setMessages(draft.messagesSelected < 3),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            AppStrings.t(AppStringKeys.chatAdminsTitle),
                            style: AppTextStyle.footnote(
                              CupertinoColors.secondaryLabel.resolveFrom(ctx),
                            ),
                          ),
                        ),
                      ),
                      row(
                        title: AppStrings.t(
                          AppStringKeys.recentActionsShowAllAdmins,
                        ),
                        selected: true,
                        onTap: () {},
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: SizedBox(
                          width: double.infinity,
                          child: CupertinoButton.filled(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: Text(
                              AppStrings.t(AppStringKeys.recentActionsDone),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (applied != true || !mounted) return;
    _filters
      ..memberJoins = draft.memberJoins
      ..memberLeaves = draft.memberLeaves
      ..memberInvites = draft.memberInvites
      ..memberPromotions = draft.memberPromotions
      ..memberRestrictions = draft.memberRestrictions
      ..infoChanges = draft.infoChanges
      ..settingChanges = draft.settingChanges
      ..inviteLinkChanges = draft.inviteLinkChanges
      ..messageEdits = draft.messageEdits
      ..messageDeletions = draft.messageDeletions
      ..messagePins = draft.messagePins
      ..videoChatChanges = draft.videoChatChanges
      ..forumChanges = draft.forumChanges;
    await _load();
  }
}
