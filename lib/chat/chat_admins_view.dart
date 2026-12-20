//
//  chat_admins_view.dart
//
//  Administrators list for group/channel management. Uses
//  getSupergroupMembers + supergroupMembersFilterAdministrators (or basic
//  group membership filtered to owner/admins).
//

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:navo/components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/photo_avatar.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/search_field.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'edit_admin_rights_view.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChatAdminsView extends StatefulWidget {
  const ChatAdminsView({
    super.key,
    required this.chatId,
    required this.title,
    this.canPromoteMembers = false,
    this.currentUserId,
    this.isChannel = false,
    this.isForum = false,
    this.onOwnershipTransferred,
  });

  final int chatId;
  final String title;
  final bool canPromoteMembers;
  final int? currentUserId;
  final bool isChannel;
  final bool isForum;
  final VoidCallback? onOwnershipTransferred;

  @override
  State<ChatAdminsView> createState() => _ChatAdminsViewState();
}

class _AdminEntry {
  _AdminEntry({
    required this.id,
    required this.name,
    this.photo,
    this.role = MemberRole.admin,
    this.title,
    this.statusText = '',
    this.canBeEdited = false,
    this.isOwner = false,
    this.isAnonymous = false,
    this.isRegularUser = false,
    this.rights = const {},
  });

  final int id;
  final String name;
  final TdFileRef? photo;
  final MemberRole role;
  final String? title;
  final String statusText;
  final bool canBeEdited;
  final bool isOwner;
  final bool isAnonymous;
  final bool isRegularUser;
  final Map<String, bool> rights;
}

class _ChatAdminsViewState extends State<ChatAdminsView> {
  static const _pageSize = 100;
  late final int _accountSlot;
  late final int _accountClientId;

  List<_AdminEntry> _admins = [];
  Map<String, bool> _myRights = const {};
  bool _amCreator = false;
  bool _isBasicGroup = false;
  bool _loading = true;
  bool _loadFailed = false;
  int? _supergroupId;
  int _adminOffset = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;

  @override
  void initState() {
    super.initState();
    _accountSlot = TdClient.shared.activeSlot;
    _accountClientId = TdClient.shared.requestClientId;
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
        _hasMore = false;
        _loadMoreFailed = false;
      });
    }
    try {
      await _loadMyRights();
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      final type = chat.obj('type');
      _isBasicGroup = type?.type == 'chatTypeBasicGroup';
      List<_AdminEntry> admins = [];
      if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid != null) {
          final full = await TdClient.shared.query({
            '@type': 'getBasicGroupFullInfo',
            'basic_group_id': gid,
          }, refresh: true);
          final raw = full.objects('members') ?? const <Map<String, dynamic>>[];
          admins = await _resolveAdmins(raw);
        }
      } else if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid != null) {
          _supergroupId = sgid;
          final res = await TdClient.shared.query({
            '@type': 'getSupergroupMembers',
            'supergroup_id': sgid,
            'filter': {'@type': 'supergroupMembersFilterAdministrators'},
            'offset': 0,
            'limit': _pageSize,
          });
          final raw = res.objects('members') ?? const <Map<String, dynamic>>[];
          admins = await _resolveAdmins(raw);
          _adminOffset = raw.length;
          _hasMore =
              raw.isNotEmpty &&
              (raw.length == _pageSize ||
                  _adminOffset < (res.int64('total_count') ?? 0));
        }
      }
      if (!mounted) return;
      setState(() {
        _admins = admins;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _loadMore() async {
    final sgid = _supergroupId;
    if (sgid == null || !_hasMore || _loadingMore) return;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final res = await TdClient.shared.query({
        '@type': 'getSupergroupMembers',
        'supergroup_id': sgid,
        'filter': {'@type': 'supergroupMembersFilterAdministrators'},
        'offset': _adminOffset,
        'limit': _pageSize,
      });
      final raw = res.objects('members') ?? const <Map<String, dynamic>>[];
      final page = await _resolveAdmins(raw);
      if (!mounted) return;
      setState(() {
        final known = {for (final admin in _admins) admin.id};
        _admins = [
          ..._admins,
          for (final admin in page)
            if (known.add(admin.id)) admin,
        ];
        _adminOffset += raw.length;
        _hasMore =
            raw.isNotEmpty &&
            (raw.length == _pageSize ||
                _adminOffset < (res.int64('total_count') ?? 0));
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  Future<void> _loadMyRights() async {
    _amCreator = false;
    _myRights = const {};
    final meId = widget.currentUserId;
    if (meId == null || meId == 0) return;
    try {
      final member = await TdClient.shared.query({
        '@type': 'getChatMember',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': meId},
      });
      final status = member.obj('status');
      _amCreator = status?.type == 'chatMemberStatusCreator';
      if (_amCreator) {
        _myRights = {for (final key in AdminRightsKeys.all) key: true};
      } else if (status?.type == 'chatMemberStatusAdministrator') {
        _myRights = AdminRightsKeys.fromJson(status?.obj('rights'));
      } else {
        _myRights = const {};
      }
    } catch (_) {}
  }

  Future<List<_AdminEntry>> _resolveAdmins(
    List<Map<String, dynamic>> raw,
  ) async {
    final result = <_AdminEntry>[];
    for (final entry in raw) {
      final mid = entry.obj('member_id');
      if (mid?.type != 'messageSenderUser') continue;
      final uid = mid?.int64('user_id');
      if (uid == null) continue;
      final status = entry.obj('status');
      final type = status?.type;
      if (type != 'chatMemberStatusCreator' &&
          type != 'chatMemberStatusAdministrator') {
        continue;
      }
      final isOwner = type == 'chatMemberStatusCreator';
      final isSelf = uid == widget.currentUserId;
      // Owner can edit themselves; other owners are not editable.
      final canBeEdited = isOwner
          ? isSelf
          : (status?.boolean('can_be_edited') ?? false);
      final title = (entry.str('tag') ?? status?.str('custom_title') ?? '')
          .trim();
      final isAnonymous = isOwner
          ? status?.boolean('is_anonymous') ?? false
          : status?.obj('rights')?.boolean('is_anonymous') ?? false;
      try {
        final user = await TdClient.shared.query({
          '@type': 'getUser',
          'user_id': uid,
        });
        final rights = isOwner
            ? {for (final key in AdminRightsKeys.all) key: true}
            : AdminRightsKeys.fromJson(status?.obj('rights'));
        if (isOwner) {
          rights['is_anonymous'] = isAnonymous;
        }
        result.add(
          _AdminEntry(
            id: uid,
            name: TDParse.userName(user),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
            role: isOwner ? MemberRole.owner : MemberRole.admin,
            title: title.isEmpty ? null : title,
            statusText: TDParse.userStatus(user),
            canBeEdited: canBeEdited,
            isOwner: isOwner,
            isAnonymous: isAnonymous,
            isRegularUser: user.obj('type')?.type == 'userTypeRegular',
            rights: rights,
          ),
        );
      } catch (_) {}
    }
    result.sort((a, b) {
      final byRole = (a.isOwner ? 0 : 1).compareTo(b.isOwner ? 0 : 1);
      if (byRole != 0) return byRole;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return result;
  }

  Future<void> _openEdit(_AdminEntry admin) async {
    final isSelf = admin.id == widget.currentUserId;
    // Other people's owner row is locked; owner may edit themselves.
    if (admin.isOwner && !isSelf) return;
    final editable = admin.isOwner
        ? isSelf
        : widget.canPromoteMembers && (admin.canBeEdited || isSelf);
    final changed = await NavoRouter.pushPage<bool>(
      context,
      EditAdminRightsView(
        chatId: widget.chatId,
        userId: admin.id,
        userName: admin.name,
        photo: admin.photo,
        statusText: admin.statusText,
        isChannel: widget.isChannel,
        isForum: widget.isForum,
        isBasicGroup: _isBasicGroup,
        isNewAdmin: false,
        isOwnerTarget: admin.isOwner,
        readOnly: !editable,
        initialCustomTitle: admin.title ?? '',
        initialRights: admin.rights,
        myRights: _myRights,
        amCreator: _amCreator,
        transferAccount:
            _amCreator &&
                editable &&
                !isSelf &&
                !admin.isOwner &&
                admin.isRegularUser
            ? (_accountSlot, _accountClientId)
            : null,
        onOwnershipTransferred: widget.onOwnershipTransferred,
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<void> _addAdmin() async {
    if (!widget.canPromoteMembers) return;
    final picked = await NavoRouter.pushPage<_PickedMember>(
      context,
      _AddAdminPickerPage(
        chatId: widget.chatId,
        excludeIds: {
          for (final a in _admins) a.id,
          if (widget.currentUserId != null) widget.currentUserId!,
        },
      ),
    );
    if (picked == null || !mounted) return;
    final changed = await NavoRouter.pushPage<bool>(
      context,
      EditAdminRightsView(
        chatId: widget.chatId,
        userId: picked.id,
        userName: picked.name,
        photo: picked.photo,
        isChannel: widget.isChannel,
        isForum: widget.isForum,
        isBasicGroup: _isBasicGroup,
        isNewAdmin: true,
        readOnly: false,
        initialCustomTitle: '',
        initialRights: {
          for (final key in AdminRightsKeys.defaultOnPromote) key: true,
        },
        myRights: _myRights,
        amCreator: _amCreator,
      ),
    );
    if (changed == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: _admins.isNotEmpty
                  ? AppStrings.t(AppStringKeys.chatAdminsTitleWithCount, {
                      'value1': _admins.length,
                    })
                  : AppStrings.t(AppStringKeys.chatAdminsTitle),
              onBack: () => Navigator.of(context).pop(),
              trailing: widget.canPromoteMembers
                  ? NavoGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.chatAdminsAdd),
                      onPressed: _addAdmin,
                      icon: Icon(NavoGlyph.plus, color: context.colors.action),
                    )
                  : null,
            ),
            Expanded(child: _body(c)),
          ],
        ),
      ),
    );
  }

  Widget _body(AppColors c) {
    if (_loading && _admins.isEmpty) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_loadFailed && _admins.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.groupManagementLoadFailed),
              style: TextStyle(color: c.textSecondary),
            ),
            TextButton(
              onPressed: _load,
              child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      itemCount:
          _admins.length +
          (widget.canPromoteMembers ? 1 : 0) +
          ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
      itemBuilder: (context, i) {
        if (widget.canPromoteMembers && i == 0) {
          return Column(
            children: [
              ListTile(
                shape: DesktopRowStyle.shape,
                leading: CircleAvatar(
                  backgroundColor: AppTheme.brand.withValues(alpha: 0.15),
                  child: Icon(NavoGlyph.plus, color: context.colors.action),
                ),
                title: Text(
                  AppStrings.t(AppStringKeys.chatAdminsAdd),
                  style: AppTextStyle.body(
                    context.colors.action,
                    weight: AppTextWeight.medium,
                  ),
                ),
                onTap: _addAdmin,
              ),
              const InsetDivider(leadingInset: 70),
            ],
          );
        }
        final adminIndex = widget.canPromoteMembers ? i - 1 : i;
        if (adminIndex >= _admins.length) {
          return AutoPaginationTrigger(
            hasMore: _hasMore,
            loading: _loadingMore,
            failed: _loadMoreFailed,
            pageKey: _adminOffset,
            onLoadMore: _loadMore,
            onRetry: () => unawaited(_loadMore()),
          );
        }
        final admin = _admins[adminIndex];
        return Column(
          children: [
            ListTile(
              shape: DesktopRowStyle.shape,
              leading: PhotoAvatar(
                title: admin.name,
                photo: admin.photo,
                size: 44,
              ),
              title: Text(
                admin.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                // Prefer custom tag when set; otherwise role label.
                admin.title?.isNotEmpty == true
                    ? admin.title!
                    : (admin.isOwner
                          ? AppStrings.t(AppStringKeys.commonUiGroupOwner)
                          : AppStrings.t(
                              AppStringKeys.groupManagementLogAdmin,
                            )),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: (admin.isOwner && admin.id != widget.currentUserId)
                  ? null
                  : Icon(NavoGlyph.next(context), color: c.textTertiary),
              onTap: (admin.isOwner && admin.id != widget.currentUserId)
                  ? null
                  : () => _openEdit(admin),
            ),
            const InsetDivider(leadingInset: 70),
          ],
        );
      },
    );
  }
}

class _PickedMember {
  const _PickedMember({required this.id, required this.name, this.photo});
  final int id;
  final String name;
  final TdFileRef? photo;
}

class _AddAdminPickerPage extends StatefulWidget {
  const _AddAdminPickerPage({required this.chatId, required this.excludeIds});

  final int chatId;
  final Set<int> excludeIds;

  @override
  State<_AddAdminPickerPage> createState() => _AddAdminPickerPageState();
}

class _AddAdminPickerPageState extends State<_AddAdminPickerPage> {
  final _controller = TextEditingController();
  List<_PickedMember> _results = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    setState(() => _loading = true);
    try {
      final res = await TdClient.shared.query({
        '@type': 'searchChatMembers',
        'chat_id': widget.chatId,
        'query': query.trim(),
        'limit': 50,
        'filter': {'@type': 'chatMembersFilterMembers'},
      });
      final raw = res.objects('members') ?? const <Map<String, dynamic>>[];
      final out = <_PickedMember>[];
      for (final entry in raw) {
        final mid = entry.obj('member_id');
        if (mid?.type != 'messageSenderUser') continue;
        final uid = mid?.int64('user_id');
        if (uid == null || widget.excludeIds.contains(uid)) continue;
        final status = entry.obj('status')?.type;
        if (status == 'chatMemberStatusCreator' ||
            status == 'chatMemberStatusAdministrator') {
          continue;
        }
        try {
          final user = await TdClient.shared.query({
            '@type': 'getUser',
            'user_id': uid,
          });
          out.add(
            _PickedMember(
              id: uid,
              name: TDParse.userName(user),
              photo: TDParse.smallPhoto(user.obj('profile_photo')),
            ),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _results = out;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, AppStrings.t(AppStringKeys.groupManagementLoadFailed));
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
              title: AppStrings.t(AppStringKeys.chatAdminsAdd),
              onBack: () => Navigator.of(context).pop(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: NavoSearchField(
                controller: _controller,
                placeholder: AppStrings.t(AppStringKeys.chatAdminsSearchHint),
                onChanged: _search,
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: NavoBusyIndicator())
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, i) {
                        final m = _results[i];
                        return ListTile(
                          shape: DesktopRowStyle.shape,
                          leading: PhotoAvatar(
                            title: m.name,
                            photo: m.photo,
                            size: 40,
                          ),
                          title: Text(m.name),
                          onTap: () => Navigator.of(context).pop(m),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
