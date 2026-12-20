//
//  chat_join_requests_view.dart
//
//  Admin list of pending join requests (public groups with join_by_request, or
//  invite links that require approval). Approve / decline via TDLib
//  processChatJoinRequest.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../components/app_icons.dart';
import '../components/glass_popup_menu.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChatJoinRequestItem {
  ChatJoinRequestItem({
    required this.userId,
    required this.date,
    required this.bio,
    required this.name,
    this.photo,
    this.isDeleted = false,
  });

  final int userId;
  final int date;
  final String bio;
  final String name;
  final TdFileRef? photo;
  final bool isDeleted;
  String get key => '$userId:$date';
}

/// Keep permission, transport and rate-limit errors visible, even for deleted users.
@visibleForTesting
bool canHideDeletedJoinRequest(TdError error) =>
    (error.code == 400 || error.code == 410) &&
    const {
      'HIDE_REQUESTER_MISSING',
      'INPUT_USER_DEACTIVATED',
      'USER_DEACTIVATED',
      'USER_ID_INVALID',
      'USER NOT FOUND',
      'HAVE NO ACCESS TO THE USER',
    }.contains(error.message.trim().toUpperCase());

class ChatJoinRequestsView extends StatefulWidget {
  const ChatJoinRequestsView({
    super.key,
    required this.chatId,
    required this.title,
    this.onCountChanged,
    this.client,
  });

  final int chatId;
  final String title;
  final ValueChanged<int>? onCountChanged;
  final TdClient? client;

  @override
  State<ChatJoinRequestsView> createState() => _ChatJoinRequestsViewState();
}

class _ChatJoinRequestsViewState extends State<ChatJoinRequestsView> {
  static const _pageSize = 40;

  late final _td = widget.client ?? TdClient.shared;
  late final _slot = _td.activeSlot;
  late final _client = _td.requestClientId;
  bool get _active => mounted && _td.isClientActiveForSlot(_slot, _client);
  String get _dismissedKey => 'navo.joinRequests.dismissed.account.$_slot';
  String _dismissalId(String key) => '${widget.chatId}:$key';
  final _hiddenSeen = <String>{};
  Set<String> _dismissed = {};
  Map<String, dynamic>? _offset;
  int get _visibleTotal => (_total - _hiddenSeen.length).clamp(0, _total);
  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) =>
      _td.queryTo(request, _client);

  final _scrollController = ScrollController();
  List<ChatJoinRequestItem> _items = [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _busy = false;
  bool _loadMoreFailed = false;

  @override
  void initState() {
    super.initState();
    final _ = (_slot, _client);
    _scrollController.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        !_hasMore ||
        _loadingMore ||
        _busy ||
        _loadMoreFailed) {
      return;
    }
    if (_scrollController.position.extentAfter < 240) {
      unawaited(_load(reset: false));
    }
  }

  Future<void> _load({required bool reset}) async {
    if (!_active || _busy) return;
    if (reset) {
      if (mounted) {
        setState(() {
          _loading = true;
          _items = [];
          _offset = null;
          _hiddenSeen.clear();
          _total = 0;
          _hasMore = false;
          _loadMoreFailed = false;
        });
      }
    } else {
      if (_loadingMore) return;
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }

    try {
      if (reset) {
        final prefs = await SharedPreferences.getInstance();
        if (!_active) return;
        _dismissed = (prefs.getStringList(_dismissedKey) ?? []).toSet();
      }
      final request = <String, dynamic>{
        '@type': 'getChatJoinRequests',
        'chat_id': widget.chatId,
        'invite_link': '',
        'query': '',
        'limit': _pageSize,
      };
      final previousOffset = _offset;
      if (!reset && previousOffset != null) {
        request['offset_request'] = previousOffset;
      }
      final result = await _query(request);
      if (!_active) return;
      final raw = result.objects('requests') ?? const <Map<String, dynamic>>[];
      final next = <ChatJoinRequestItem>[];
      for (final row in raw) {
        final userId = row.int64('user_id');
        if (userId == null) continue;
        final date = row.integer('date') ?? 0;
        final key = '$userId:$date';
        if (_dismissed.contains(_dismissalId(key))) {
          _hiddenSeen.add(key);
          continue;
        }
        final resolved = await _resolveUser(userId);
        if (!_active) return;
        next.add(
          ChatJoinRequestItem(
            userId: userId,
            date: date,
            bio: row.str('bio')?.trim() ?? '',
            name: resolved.$1,
            photo: resolved.$2,
            isDeleted: resolved.$3,
          ),
        );
      }
      if (!_active) return;
      setState(() {
        final known = {for (final item in _items) item.key};
        final unique = [
          for (final item in next)
            if (known.add(item.key)) item,
        ];
        _total =
            result.integer('total_count') ??
            (reset ? next.length : _items.length + unique.length);
        _items = reset ? next : [..._items, ...unique];
        _offset = raw.lastOrNull;
        _hasMore =
            raw.length >= _pageSize &&
            (_offset?['user_id'] != previousOffset?['user_id'] ||
                _offset?['date'] != previousOffset?['date']);
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!_active) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!reset) _loadMoreFailed = true;
      });
      showToast(context, AppStringKeys.chatJoinRequestsLoadFailed);
    }
  }

  Future<(String, TdFileRef?, bool)> _resolveUser(int userId) async {
    try {
      final user = await _query({'@type': 'getUser', 'user_id': userId});
      if (TDParse.isDeletedUser(user)) {
        return (AppStrings.t(AppStringKeys.deletedAccountName), null, true);
      }
      final name = TDParse.userName(user);
      return (
        name.isEmpty
            ? AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)
            : name,
        TDParse.smallPhoto(user.obj('profile_photo')),
        false,
      );
    } catch (_) {
      return (
        AppStrings.t(AppStringKeys.chatSearchMessageResultLabel),
        null,
        false,
      );
    }
  }

  Future<void> _process(
    ChatJoinRequestItem item, {
    required bool approve,
  }) async {
    if (!_active || _busy || _loadingMore || (approve && item.isDeleted)) {
      return;
    }
    setState(() => _busy = true);
    try {
      var hiddenLocally = false;
      try {
        await _query({
          '@type': 'processChatJoinRequest',
          'chat_id': widget.chatId,
          'user_id': item.userId,
          'approve': approve,
        });
      } on TdError catch (error) {
        if (!item.isDeleted || approve || !canHideDeletedJoinRequest(error)) {
          rethrow;
        }
        if (!_active) return;
        final prefs = await SharedPreferences.getInstance();
        if (!_active) return;
        final keys = {
          ...?prefs.getStringList(_dismissedKey),
          _dismissalId(item.key),
        };
        if (!await prefs.setStringList(_dismissedKey, keys.toList())) {
          throw StateError('Could not save dismissed join request');
        }
        if (!_active) return;
        _dismissed = keys;
        hiddenLocally = true;
      }
      if (!_active) return;
      setState(() {
        _items.removeWhere((e) => e.userId == item.userId);
        if (hiddenLocally) {
          _hiddenSeen.add(item.key);
        } else if (_total > 0) {
          _total -= 1;
        }
      });
      if (!hiddenLocally) widget.onCountChanged?.call(_total);
      showToast(
        context,
        hiddenLocally
            ? 'chatJoinRequestDeletedHidden'
            : approve
            ? AppStringKeys.chatJoinRequestApproved
            : AppStringKeys.chatJoinRequestDeclined,
      );
    } catch (_) {
      if (_active)
        showToast(context, AppStringKeys.chatJoinRequestActionFailed);
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _processAll({required bool approve}) async {
    if (!_active || _busy || _loadingMore || _items.isEmpty) return;
    setState(() => _busy = true);
    try {
      await _query({
        '@type': 'processChatJoinRequests',
        'chat_id': widget.chatId,
        'invite_link': '',
        'approve': approve,
      });
      if (!_active) return;
      setState(() {
        _items = [];
        _hiddenSeen.clear();
        _offset = null;
        _total = 0;
        _hasMore = false;
        _busy = false;
      });
      widget.onCountChanged?.call(_total);
      showToast(
        context,
        approve
            ? AppStringKeys.chatJoinRequestsApprovedAll
            : AppStringKeys.chatJoinRequestsDeclinedAll,
      );
    } catch (_) {
      if (!_active) return;
      setState(() => _busy = false);
      showToast(context, AppStringKeys.chatJoinRequestActionFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.of(context).pop(_total);
      },
      child: Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Column(
            children: [
              NavHeader(
                title: _visibleTotal > 0
                    ? AppStrings.t(
                        AppStringKeys.chatJoinRequestsTitleWithCount,
                        {'value1': _visibleTotal},
                      )
                    : AppStringKeys.chatJoinRequestsTitle,
                onBack: () => Navigator.of(context).pop(_total),
                trailing: _items.isEmpty
                    ? null
                    : GlassPopupMenu<String>(
                        trigger: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: AppIcon(
                            HeroAppIcons.ellipsis,
                            size: 20,
                            color: c.textPrimary,
                          ),
                        ),
                        items: [
                          glass.GlassMenuItem(
                            title: AppStringKeys.chatJoinRequestsApproveAll
                                .l10n(context),
                            onTap: () => unawaited(_processAll(approve: true)),
                          ),
                          glass.GlassMenuItem(
                            title: AppStringKeys.chatJoinRequestsDeclineAll
                                .l10n(context),
                            isDestructive: true,
                            onTap: () => unawaited(_processAll(approve: false)),
                          ),
                        ],
                      ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CupertinoActivityIndicator())
                    : _items.isEmpty &&
                          !_hasMore &&
                          !_loadingMore &&
                          !_loadMoreFailed
                    ? Center(
                        child: Text(
                          AppStringKeys.chatJoinRequestsEmpty.l10n(context),
                          style: AppTextStyle.body(c.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount:
                            _items.length +
                            ((_hasMore || _loadingMore || _loadMoreFailed)
                                ? 1
                                : 0),
                        itemBuilder: (context, index) {
                          if (index >= _items.length) {
                            return AutoPaginationTrigger(
                              hasMore: _hasMore && !_busy,
                              loading: _loadingMore,
                              failed: _loadMoreFailed,
                              pageKey:
                                  '${_offset?['user_id']}:${_offset?['date']}',
                              onLoadMore: () => _load(reset: false),
                              onRetry: () => unawaited(_load(reset: false)),
                            );
                          }
                          return _row(_items[index]);
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(ChatJoinRequestItem item) {
    final c = context.colors;
    final subtitle = [
      if (item.bio.isNotEmpty) item.bio,
      if (item.date > 0) DateText.quoteLabel(item.date),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: glassCard(
        enableBlur: false,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: NavoActionRow(
            children: [
              GestureDetector(
                onTap: item.isDeleted
                    ? null
                    : () => NavoRouter.openUserProfile(
                        context,
                        userId: item.userId,
                        name: item.name,
                      ),
                child: PhotoAvatar(
                  title: item.name,
                  photo: item.photo,
                  size: 44,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              NavoGlassIconButton(
                tooltip:
                    (item.isDeleted
                            ? 'chatJoinRequestRemoveDeleted'
                            : AppStringKeys.chatJoinRequestDecline)
                        .l10n(context),
                onPressed: _busy || _loadingMore
                    ? null
                    : () => unawaited(_process(item, approve: false)),
                icon: AppIcon(
                  HeroAppIcons.xmark,
                  size: 18,
                  color: c.textSecondary,
                ),
              ),
              if (!item.isDeleted)
                NavoGlassIconButton(
                  tooltip: AppStringKeys.chatJoinRequestApprove.l10n(context),
                  onPressed: _busy || _loadingMore
                      ? null
                      : () => unawaited(_process(item, approve: true)),
                  icon: AppIcon(
                    HeroAppIcons.check,
                    size: 18,
                    color: context.colors.action,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
