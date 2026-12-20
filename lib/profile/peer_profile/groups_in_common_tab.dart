//
//  groups_in_common_tab.dart
//
//  Embedded "Groups in common" list for user profiles (getGroupsInCommon).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../../app/navo_router.dart';
import '../../components/app_icons.dart';
import '../../components/modern_ui.dart';
import '../../components/navo_feedback.dart';
import '../../components/photo_avatar.dart';
import '../../components/auto_pagination_trigger.dart';
import '../../components/desktop.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';

class GroupsInCommonTab extends StatefulWidget {
  const GroupsInCommonTab({super.key, required this.userId});

  final int userId;

  @override
  State<GroupsInCommonTab> createState() => _GroupsInCommonTabState();
}

class _GroupsInCommonTabState extends State<GroupsInCommonTab> {
  static const _pageSize = 40;

  final _scroll = ScrollController();
  final List<_CommonChat> _chats = [];
  bool _loading = true;
  bool _loadingMore = false;
  int _cursor = 0;
  bool _hasMore = true;
  String? _error;
  bool _loadMoreFailed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients ||
        !_hasMore ||
        _loadingMore ||
        _loading ||
        _loadMoreFailed) {
      return;
    }
    if (_scroll.position.extentAfter < 240) {
      unawaited(_load(reset: false));
    }
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _chats.clear();
        _cursor = 0;
        _hasMore = true;
        _loadMoreFailed = false;
      });
    } else {
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }
    try {
      final result = await TdClient.shared.query({
        '@type': 'getGroupsInCommon',
        'user_id': widget.userId,
        'offset_chat_id': _cursor,
        'limit': _pageSize,
      });
      final rawIds = result['chat_ids'];
      final ids = <int>[];
      if (rawIds is List) {
        for (final value in rawIds) {
          if (value is int) {
            ids.add(value);
          } else if (value is num) {
            ids.add(value.toInt());
          }
        }
      }
      final resolved = <_CommonChat>[];
      for (final id in ids) {
        try {
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': id,
          });
          resolved.add(
            _CommonChat(
              id: id,
              title: chat.str('title') ?? '',
              photo: TDParse.smallPhoto(chat.obj('photo')),
            ),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        final known = {for (final chat in _chats) chat.id};
        final unique = [
          for (final chat in resolved)
            if (known.add(chat.id)) chat,
        ];
        if (reset) {
          _chats
            ..clear()
            ..addAll(resolved);
        } else {
          _chats.addAll(unique);
        }
        _hasMore = ids.isNotEmpty && ids.last != _cursor;
        if (ids.isNotEmpty) _cursor = ids.last;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) {
          _error = AppStringKeys.groupManagementLoadFailed;
        } else {
          _loadMoreFailed = true;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_error != null) {
      return Center(
        child: TextButton(
          onPressed: () => unawaited(_load(reset: true)),
          child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
        ),
      );
    }
    if (_chats.isEmpty && !_hasMore) {
      return const EmptyState(
        title: AppStringKeys.peerProfileGroupsInCommonEmpty,
        icon: HeroAppIcons.users,
        compact: true,
      );
    }
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount:
          _chats.length +
          ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
      separatorBuilder: (_, _) => Divider(
        height: AppMetric.divider,
        thickness: AppMetric.divider,
        indent: 72,
        color: c.divider,
      ),
      itemBuilder: (context, index) {
        if (index >= _chats.length) {
          return AutoPaginationTrigger(
            hasMore: _hasMore,
            loading: _loadingMore,
            failed: _loadMoreFailed,
            pageKey: _cursor,
            onLoadMore: () => _load(reset: false),
            onRetry: () => unawaited(_load(reset: false)),
          );
        }
        final chat = _chats[index];
        return ListTile(
          shape: DesktopRowStyle.shape,
          leading: PhotoAvatar(title: chat.title, photo: chat.photo, size: 44),
          title: Text(
            chat.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.bodyLarge(
              c.textPrimary,
              weight: AppTextWeight.medium,
            ),
          ),
          onTap: () {
            NavoRouter.openChatById(
              context,
              chatId: chat.id,
              title: chat.title,
            );
          },
        );
      },
    );
  }
}

class _CommonChat {
  const _CommonChat({required this.id, required this.title, this.photo});
  final int id;
  final String title;
  final TdFileRef? photo;
}
