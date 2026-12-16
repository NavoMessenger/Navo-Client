//
//  channel_banned_users_view.dart
//
//  Channel removed / banned users list; unban via setChatMemberStatus.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/photo_avatar.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'package:navo/app/navo_router.dart';

class ChannelBannedUsersView extends StatefulWidget {
  const ChannelBannedUsersView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChannelBannedUsersView> createState() => _ChannelBannedUsersViewState();
}

class _BannedUser {
  _BannedUser({required this.id, required this.name, this.photo});

  final int id;
  final String name;
  final TdFileRef? photo;
}

class _ChannelBannedUsersViewState extends State<ChannelBannedUsersView> {
  static const _pageSize = 50;

  final _client = TdClient.shared;
  final _scrollController = ScrollController();
  int? _supergroupId;
  List<_BannedUser> _users = [];
  int _offset = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _failed = false;
  bool _loadMoreFailed = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading || _loadMoreFailed) return;
    if (_scrollController.position.pixels >
        _scrollController.position.maxScrollExtent - 200) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _failed = false;
        _offset = 0;
        _users = [];
        _loadMoreFailed = false;
      });
    } else {
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }
    try {
      _supergroupId ??= await _resolveSupergroupId();
      final sgid = _supergroupId;
      if (sgid == null) {
        throw StateError('not a channel');
      }
      final result = await _client.query({
        '@type': 'getSupergroupMembers',
        'supergroup_id': sgid,
        'filter': {'@type': 'supergroupMembersFilterBanned'},
        'offset': _offset,
        'limit': _pageSize,
      });
      final raw = result.objects('members') ?? const <Map<String, dynamic>>[];
      final batch = <_BannedUser>[];
      for (final m in raw) {
        final sender = m.obj('member_id');
        final uid = sender?.int64('user_id');
        if (uid == null) continue;
        String name = '$uid';
        TdFileRef? photo;
        try {
          final user = await _client.query({
            '@type': 'getUser',
            'user_id': uid,
          });
          name = TDParse.userName(user);
          photo = TDParse.smallPhoto(user.obj('profile_photo'));
        } catch (_) {}
        batch.add(_BannedUser(id: uid, name: name, photo: photo));
      }
      if (!mounted) return;
      setState(() {
        final known = {for (final user in _users) user.id};
        final unique = [
          for (final user in batch)
            if (known.add(user.id)) user,
        ];
        _users = reset ? batch : [..._users, ...unique];
        _offset = (reset ? 0 : _offset) + raw.length;
        _hasMore =
            raw.isNotEmpty &&
            (raw.length >= _pageSize ||
                _offset < (result.int64('total_count') ?? 0));
        _loading = false;
        _loadingMore = false;
        _failed = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _failed = _users.isEmpty;
        _loadMoreFailed = _users.isNotEmpty;
      });
    }
  }

  Future<int?> _resolveSupergroupId() async {
    final chat = await _client.query({
      '@type': 'getChat',
      'chat_id': widget.chatId,
    });
    final type = chat.obj('type');
    if (type?.type != 'chatTypeSupergroup') return null;
    return type?.int64('supergroup_id');
  }

  Future<void> _unban(_BannedUser user) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.channelManagementUnbanTitle,
      message: AppStrings.t(AppStringKeys.channelManagementUnbanConfirm, {
        'value1': user.name,
      }),
      confirmText: AppStringKeys.channelManagementUnban,
    );
    if (!ok || !mounted) return;
    try {
      await _client.query({
        '@type': 'setChatMemberStatus',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': user.id},
        'status': {'@type': 'chatMemberStatusLeft'},
      });
      if (!mounted) return;
      setState(() => _users.removeWhere((u) => u.id == user.id));
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementUnbanFailed);
      }
    }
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
              title: AppStrings.t(AppStringKeys.channelManagementRemovedUsers),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(child: _body(c)),
          ],
        ),
      ),
    );
  }

  Widget _body(AppColors c) {
    if (_loading && _users.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_failed && _users.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.groupManagementLoadFailed),
              style: TextStyle(color: c.textSecondary),
            ),
            TextButton(
              onPressed: () => _load(reset: true),
              child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
            ),
          ],
        ),
      );
    }
    if (_users.isEmpty && !_hasMore) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.channelManagementRemovedEmpty),
          style: TextStyle(color: c.textSecondary),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollController,
      itemCount:
          _users.length +
          ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= _users.length) {
          return AutoPaginationTrigger(
            hasMore: _hasMore,
            loading: _loadingMore,
            failed: _loadMoreFailed,
            pageKey: _offset,
            onLoadMore: _load,
            onRetry: () => unawaited(_load()),
          );
        }
        final u = _users[i];
        return ListTile(
          shape: DesktopRowStyle.shape,
          leading: PhotoAvatar(title: u.name, photo: u.photo, size: 44),
          title: Text(u.name),
          trailing: TextButton(
            onPressed: () => _unban(u),
            child: Text(AppStrings.t(AppStringKeys.channelManagementUnban)),
          ),
          onTap: () =>
              NavoRouter.openUserProfile(context, userId: u.id, name: u.name),
        );
      },
    );
  }
}
