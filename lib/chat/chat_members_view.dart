//
//  chat_members_view.dart
//
//  群成员 — full member list for a group/channel, reached from Chat Info. Loads
//  members via TDLib (getSupergroupMembers / getBasicGroupFullInfo), resolves
//  each user's name/photo/role, and lists them with role tags + online dots.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../tdlib/user_read_refresh.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'member_batch.dart';

class GroupMember {
  GroupMember({
    required this.id,
    required this.name,
    this.photo,
    this.role,
    this.title,
    this.status = '',
    this.isOnline = false,
    this.ordinary = false,
  });
  final int id;
  final String name;
  final TdFileRef? photo;
  final MemberRole? role;
  final String? title;
  final String status;
  final bool isOnline, ordinary;
}

class ChatMembersView extends StatefulWidget {
  const ChatMembersView({
    super.key,
    required this.chatId,
    required this.title,
    this.canRestrictMembers = false,
    this.currentUserId,
    this.isChannel = false,
    this.embedded = false,
  });
  final int chatId;
  final String title;
  final bool canRestrictMembers;
  final int? currentUserId;
  final bool isChannel;

  /// When true, skip Scaffold/NavHeader for embedding in PeerProfileShell.
  final bool embedded;

  @override
  State<ChatMembersView> createState() => _ChatMembersViewState();
}

class _ChatMembersViewState extends State<ChatMembersView> {
  static const _pageSize = 50;

  final _scrollController = ScrollController();
  List<GroupMember> _members = [];
  int _total = 0;
  int _offset = 0;
  int? _supergroupId;
  int? _basicGroupId;
  late final int _ownerChat;
  late final int _ownerSlot;
  late final int? _ownerClient;
  StreamSubscription<TelegramEntityChange>? _entities;
  bool get _currentAccount =>
      mounted &&
      widget.chatId == _ownerChat &&
      _ownerSlot == TdClient.shared.activeSlot &&
      _ownerClient == TdClient.shared.clientId(_ownerSlot);

  /// Real member/subscriber count from FullInfo (not getSupergroupMembers cap).
  int? _fullInfoMemberCount;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _ownerChat = widget.chatId;
    _ownerSlot = TdClient.shared.activeSlot;
    _ownerClient = TdClient.shared.clientId(_ownerSlot);
    _entities = TelegramEntityStore.shared.changes.listen(_entityChanged);
    if (!widget.embedded) {
      _scrollController.addListener(_onScroll);
    }
    unawaited(_load());
    unawaited(_checkManager());
  }

  @override
  void dispose() {
    if (!widget.embedded) {
      _scrollController.removeListener(_onScroll);
    }
    _entities?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _entityChanged(TelegramEntityChange change) {
    if (!_currentAccount || change.accountSlot != _ownerSlot) return;
    final store = TelegramEntityStore.shared;
    if (change.type == TelegramEntityType.user) {
      final user = store.cached(change.type, change.id);
      if (user == null ||
          user['navo_partial'] == true ||
          !_members.any((m) => m.id == change.id)) {
        return;
      }
      setState(() {
        _members = [
          for (final member in _members)
            if (member.id != change.id)
              member
            else
              GroupMember(
                id: member.id,
                name: TDParse.userName(user),
                photo: TDParse.smallPhoto(user.obj('profile_photo')),
                role: member.role,
                ordinary: member.ordinary,
                title: member.title,
                status: TDParse.userStatus(user),
                isOnline: TDParse.isUserOnline(user),
              ),
        ]..sort(_compareMembers);
      });
    }
    final groupType = _supergroupId != null
        ? TelegramEntityType.supergroup
        : TelegramEntityType.basicGroup;
    final id = _supergroupId ?? _basicGroupId;
    if (id == null ||
        change.id != id ||
        !const {
          TelegramEntityType.basicGroup,
          TelegramEntityType.basicGroupFullInfo,
          TelegramEntityType.supergroup,
          TelegramEntityType.supergroupFullInfo,
        }.contains(change.type)) {
      return;
    }
    final count = store.memberCount(groupType, id);
    if (count != null) {
      setState(() {
        _fullInfoMemberCount = count;
        _total = count;
      });
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        !_hasMore ||
        _loadingMore ||
        _loadFailed) {
      return;
    }
    if (_scrollController.position.extentAfter < 240) {
      unawaited(_loadNextPage());
    }
  }

  bool _onEmbeddedScroll(ScrollNotification notification) {
    if (!widget.embedded ||
        !_hasMore ||
        _loadingMore ||
        _loadFailed ||
        notification.metrics.extentAfter >= 240) {
      return false;
    }
    unawaited(_loadNextPage());
    return false;
  }

  Future<void> _load() async {
    if (!_currentAccount) return;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
        _members = [];
        _total = 0;
        _offset = 0;
        _supergroupId = null;
        _basicGroupId = null;
        _fullInfoMemberCount = null;
        _hasMore = false;
      });
    }
    try {
      final chat = await TelegramEntityStore.shared.getChat(widget.chatId);
      if (!_currentAccount) return;
      final type = chat.obj('type');
      List<Map<String, dynamic>> raw = [];
      if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid != null) {
          _basicGroupId = gid;
          await TelegramEntityStore.shared.getBasicGroup(gid);
          if (!_currentAccount) return;
          final full = await TelegramEntityStore.shared.getBasicGroupFullInfo(
            gid,
          );
          if (!_currentAccount) return;
          raw = full.objects('members') ?? const <Map<String, dynamic>>[];
          _total =
              TelegramEntityStore.shared.memberCount(
                TelegramEntityType.basicGroup,
                gid,
              ) ??
              raw.length;
          final resolved = await _resolve(raw);
          if (!_currentAccount) return;
          setState(() {
            _members = resolved;
            _loading = false;
          });
          return;
        }
      } else if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid != null) {
          _supergroupId = sgid;
          try {
            await TelegramEntityStore.shared.getSupergroupFullInfo(sgid);
            if (!_currentAccount) return;
            _fullInfoMemberCount = TelegramEntityStore.shared.memberCount(
              TelegramEntityType.supergroup,
              sgid,
            );
          } catch (_) {
            _fullInfoMemberCount = null;
          }
          await _loadNextPage(initial: true);
          return;
        }
      }
      if (!_currentAccount) return;
      setState(() => _loading = false);
    } catch (_) {
      if (!_currentAccount) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _loadNextPage({bool initial = false}) async {
    if (!_currentAccount || _running) return;
    final supergroupId = _supergroupId;
    if (supergroupId == null || _loadingMore || (!initial && !_hasMore)) return;
    setState(() {
      _loadingMore = true;
      _loadFailed = false;
    });
    try {
      final res = await TdClient.shared.query({
        '@type': 'getSupergroupMembers',
        'supergroup_id': supergroupId,
        'filter': {'@type': 'supergroupMembersFilterRecent'},
        'offset': _offset,
        'limit': _pageSize,
      });
      final raw = res.objects('members') ?? const <Map<String, dynamic>>[];
      final resolved = await _resolve(raw);
      if (!_currentAccount) return;
      // Enumerable Recent cap (~200 for channels) — only for pagination.
      final enumerableTotal =
          res.integer('member_count') ?? res.integer('total_count');
      final nextOffset = _offset + raw.length;
      final byId = <int, GroupMember>{
        for (final member in _members) member.id: member,
        for (final member in resolved) member.id: member,
      };
      final members = byId.values.toList()..sort(_compareMembers);
      final addedUnique = members.length > _members.length;
      final displayTotal =
          _fullInfoMemberCount ?? enumerableTotal ?? (_offset + raw.length);
      setState(() {
        _members = members;
        _total = displayTotal;
        _offset = nextOffset;
        _hasMore =
            raw.length == _pageSize &&
            (initial || addedUnique) &&
            (enumerableTotal == null ||
                enumerableTotal <= 0 ||
                nextOffset < enumerableTotal);
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!_currentAccount) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _loadFailed = true;
      });
    }
  }

  Future<List<GroupMember>> _resolve(List<Map<String, dynamic>> raw) async {
    final result = <GroupMember>[];
    for (final entry in raw) {
      final mid = entry.obj('member_id');
      if (mid?.type != 'messageSenderUser') continue;
      final uid = mid?.int64('user_id');
      if (uid == null) continue;
      final status = entry.obj('status');
      var role = _memberRole(status);
      final title = _memberTitle(entry, status);
      role ??= MemberRole.member;
      try {
        if (!_currentAccount) return result;
        final user = await TelegramEntityStore.shared.getUser(uid);
        if (!_currentAccount) return result;
        result.add(
          GroupMember(
            id: uid,
            name: TDParse.userName(user),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
            role: role,
            ordinary: ordinaryMember(status),
            title: title,
            status: TDParse.userStatus(user),
            isOnline: TDParse.isUserOnline(user),
          ),
        );
      } catch (_) {}
    }
    return result..sort(_compareMembers);
  }

  int _compareMembers(GroupMember a, GroupMember b) {
    int rank(MemberRole? r) => r == MemberRole.owner
        ? 0
        : r == MemberRole.admin
        ? 1
        : 2;
    final byRole = rank(a.role).compareTo(rank(b.role));
    return byRole != 0
        ? byRole
        : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  int? _actor;
  final _selected = <int>{};
  bool _selecting = false, _running = false, _stop = false;
  int _done = 0, _planned = 0;

  MemberBatch get _batch => MemberBatch(
    widget.chatId,
    (req) => TdClient.shared.queryTo(req, _ownerClient!, refresh: true),
    () => _currentAccount && _ownerClient != null && !_stop,
  );

  Future<void> _checkManager() async {
    int? id;
    try {
      id = await _batch.manager();
    } catch (_) {
      return;
    }
    if (_currentAccount) {
      setState(() {
        _actor = id;
        if (id == null) {
          _selecting = false;
          _selected.clear();
        }
      });
    }
  }

  bool _eligible(GroupMember m) =>
      _actor != null &&
      m.ordinary &&
      m.id != _actor &&
      m.id != widget.currentUserId;
  void _toggle(int id) => setState(() {
    if (!_selected.add(id)) _selected.remove(id);
  });
  void _selectionMode(bool enabled) => setState(() {
    _selecting = enabled;
    _selected.clear();
  });

  Future<void> _applyBatch(bool ban) async {
    final actor = _actor;
    if (actor == null || _running || !_currentAccount || _loadingMore) return;
    final targets = _members
        .where((m) => _eligible(m) && _selected.contains(m.id))
        .toList();
    if (targets.isEmpty) return;
    final action = AppStrings.t(
      ban ? AppStringKeys.chatAdminRightBanUsers : AppStringKeys.chatInfoRemove,
    );
    final question = AppStrings.t(
      ban ? AppStringKeys.membersBatchBan : AppStringKeys.membersBatchRemove,
      {'value1': targets.length},
    );
    final names = targets.map((m) => m.name).join(', ');
    final ok = await confirmDialog(
      context,
      title: action,
      message: '$question\n$names',
      confirmText: action,
      destructive: true,
    );
    if (!ok || !_currentAccount || _running || _loadingMore) return;
    setState(() {
      _running = true;
      _stop = false;
      _done = 0;
      _planned = targets.length;
    });
    var success = 0;
    try {
      await _batch.run(
        actor: actor,
        ids: targets.map((m) => m.id),
        ban: ban,
        completed: (id, ok) {
          if (!_currentAccount) return;
          setState(() {
            _done++;
            if (ok) {
              success++;
              _selected.remove(id);
              _members.removeWhere((m) => m.id == id);
              if (_offset > 0) _offset--;
              if (_total > 0) _total--;
              _fullInfoMemberCount = _total;
            }
          });
        },
      );
    } catch (_) {
      if (_currentAccount) unawaited(_checkManager());
    }
    if (!mounted || !_currentAccount) return;
    setState(() {
      _stop = false;
      _running = false;
      _selecting = _selected.isNotEmpty;
    });
    showToast(
      context,
      AppStrings.t(AppStringKeys.membersBatchResult, {
        'value1': success,
        'value2': _planned - success,
      }),
    );
    if (success > 0 && _selected.isEmpty) await _load();
  }

  Widget _tools() {
    final eligible = _members.where(_eligible).map((m) => m.id).toSet();
    final all = eligible.isNotEmpty && _selected.containsAll(eligible);
    final enabled = _selected.isNotEmpty && !_loadingMore;
    return Material(
      color: Colors.transparent,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        children: [
          if (_running) ...[
            Text('$_done / $_planned'),
            TextButton(
              onPressed: _stop ? null : () => setState(() => _stop = true),
              child: Text(AppStrings.t(AppStringKeys.peerProfileActionStop)),
            ),
          ] else if (!_selecting)
            TextButton.icon(
              onPressed: () => _selectionMode(true),
              icon: const Icon(Icons.checklist),
              label: Text(AppStrings.t(AppStringKeys.messageActionMultiSelect)),
            )
          else ...[
            IconButton(
              tooltip: AppStrings.t(AppStringKeys.botPermCancel),
              onPressed: () => _selectionMode(false),
              icon: const Icon(Icons.close),
            ),
            Text('${_selected.length}'),
            TextButton(
              onPressed: () => setState(() {
                if (all) {
                  _selected.clear();
                } else {
                  _selected.addAll(eligible);
                }
              }),
              child: Text(
                AppStrings.t(
                  all
                      ? AppStringKeys.chatFolderInviteDeselectAll
                      : AppStringKeys.membersBatchLoaded,
                ),
              ),
            ),
            TextButton(
              onPressed: enabled ? () => _applyBatch(false) : null,
              child: Text(AppStrings.t(AppStringKeys.chatInfoRemove)),
            ),
            TextButton(
              onPressed: enabled ? () => _applyBatch(true) : null,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: Text(AppStrings.t(AppStringKeys.chatAdminRightBanUsers)),
            ),
          ],
        ],
      ),
    );
  }

  bool _canRemove(GroupMember member) {
    return widget.canRestrictMembers &&
        widget.currentUserId != null &&
        member.id != widget.currentUserId &&
        member.role != MemberRole.owner;
  }

  Future<void> _confirmRemove(GroupMember m) async {
    if (!_canRemove(m)) return;
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatMembersRemoveMemberTitle),
      message: AppStrings.t(AppStringKeys.chatMembersRemoveMemberConfirmation, {
        'value1': m.name,
      }),
      confirmText: AppStrings.t(AppStringKeys.chatInfoRemove),
      destructive: true,
    );
    if (!ok || !_currentAccount || _ownerClient == null) return;
    try {
      await TdClient.shared.queryTo({
        '@type': 'setChatMemberStatus',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': m.id},
        'status': {'@type': 'chatMemberStatusLeft'},
      }, _ownerClient);
      if (!_currentAccount) return;
      setState(() {
        _members.removeWhere((x) => x.id == m.id);
        if (_total > 0) _total--;
      });
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatMembersRemoveFailedPermission),
        );
      }
    }
  }

  void _openProfile(GroupMember member) {
    NavoRouter.openUserProfile(context, userId: member.id, name: member.name);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return Column(
        children: [
          if (_actor != null) _tools(),
          Expanded(child: _buildBody()),
        ],
      );
    }
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: _total > 0
                  ? AppStrings.t(
                      widget.isChannel
                          ? AppStringKeys.channelManagementSubscribersWithCount
                          : AppStringKeys.chatMembersTitleWithCount,
                      {'value1': _total},
                    )
                  : telegramText(
                      widget.isChannel
                          ? AppStringKeys.channelManagementSubscribers
                          : AppStringKeys.chatInfoGroupMembers,
                    ),
              trailing: _actor != null && !_selecting ? _tools() : null,
              onBack: () => Navigator.of(context).pop(),
            ),
            if (_selecting) _tools(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final c = context.colors;
    if (_loading && _members.isEmpty) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_loadFailed && _members.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.groupManagementLoadFailed),
              style: AppTextStyle.body(c.textSecondary),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => runUserReadRefresh(() => unawaited(_load())),
              child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
            ),
          ],
        ),
      );
    }
    final list = ListView.builder(
      controller: widget.embedded ? null : _scrollController,
      primary: widget.embedded,
      padding: EdgeInsets.zero,
      itemCount:
          _members.length + ((_hasMore || _loadingMore || _loadFailed) ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _members.length) {
          return AutoPaginationTrigger(
            hasMore: _hasMore,
            loading: _loadingMore,
            failed: _loadFailed,
            pageKey: _offset,
            onLoadMore: _loadNextPage,
            onRetry: () => unawaited(_loadNextPage()),
          );
        }
        final m = _members[i];
        final canRemove = !_selecting && _canRemove(m);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DesktopClickable.row(
              enabled: !_selecting || (!_running && _eligible(m)),
              onTap: _selecting ? () => _toggle(m.id) : () => _openProfile(m),
              onLongPress: canRemove ? () => _confirmRemove(m) : null,
              onSecondaryTap: canRemove ? () => _confirmRemove(m) : null,
              child: _memberRow(m),
            ),
            const InsetDivider(leadingInset: 70),
          ],
        );
      },
    );
    if (widget.embedded) {
      return NotificationListener<ScrollNotification>(
        onNotification: _onEmbeddedScroll,
        child: list,
      );
    }
    return list;
  }

  Widget _memberRow(GroupMember m) {
    final c = context.colors;
    final showMemberTags = context.watch<ThemeController>().showMemberTags;
    final customTag = m.title?.trim();
    final hasCustomTag = customTag != null && customTag.isNotEmpty;
    // Official: always show a custom member tag; default role labels stay
    // behind the appearance toggle.
    final showRoleTag = m.role != null && (hasCustomTag || showMemberTags);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            if (_selecting)
              SizedBox(
                width: 36,
                child: _eligible(m)
                    ? Icon(
                        _selected.contains(m.id)
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: _selected.contains(m.id)
                            ? AppTheme.brand
                            : c.textSecondary,
                      )
                    : null,
              ),
            PhotoAvatar(
              title: m.name,
              photo: m.photo,
              size: 44,
              showOnlineDot: m.isOnline,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        m.name,
                        style: AppTextStyle.bodyLarge(c.textPrimary),
                      ),
                      if (showRoleTag)
                        RoleTag(
                          role: m.role!,
                          title: hasCustomTag ? customTag : null,
                        ),
                    ],
                  ),
                  if (m.status.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      m.status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _memberTitle(
    Map<String, dynamic> member,
    Map<String, dynamic>? status,
  ) {
    final raw =
        status?.str('custom_title') ??
        member.str('custom_title') ??
        member.str('tag') ??
        status?.str('title') ??
        member.str('title');
    final title = raw?.trim();
    return title == null || title.isEmpty ? null : title;
  }

  MemberRole? _memberRole(Map<String, dynamic>? status) {
    switch (status?.type) {
      case 'chatMemberStatusCreator':
        return MemberRole.owner;
      case 'chatMemberStatusAdministrator':
        return MemberRole.admin;
      default:
        return null;
    }
  }
}
