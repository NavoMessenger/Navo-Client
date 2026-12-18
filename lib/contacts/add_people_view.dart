//
//  add_people_view.dart
//
//  添加 — custom "add" page reached from the 联系人 top-right +. A 找人 / 找群
//  segmented toggle drives a single search field (people: searchContacts +
//  searchPublicChat; groups: searchPublicChats), and an options grid (扫一扫 /
//  创建群聊 / 创建频道) shows when the query is empty.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../chats/chat_row_view.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/icon_grid.dart';
import '../components/modern_ui.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_flood_guard.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/theme_controller.dart';
import 'create_channel_view.dart';
import 'create_group_view.dart';

class _ChatHit {
  _ChatHit(this.id, this.title, this.photo, this.subtitle, this.square);
  final int id;
  final String title;
  final TdFileRef? photo;
  final String subtitle;
  final bool square;
}

class AddPeopleView extends StatefulWidget {
  const AddPeopleView({super.key, this.onOpenChat, this.showBackButton = true});

  /// When set (split detail), open chats in the detail pane callback.
  final void Function(int chatId, String title)? onOpenChat;

  /// Hide when opened in desktop split detail (sidebar stays visible).
  final bool showBackButton;

  @override
  State<AddPeopleView> createState() => _AddPeopleViewState();
}

class _AddPeopleViewState extends State<AddPeopleView>
    with SingleTickerProviderStateMixin {
  final TdClient _client = TdClient.shared;
  late final TabController _tabs;
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  int _mode = 0; // 0 找人, 1 找群
  String _query = '';
  bool _loading = false;
  List<Contact> _people = [];
  List<_ChatHit> _groups = [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_syncMode);
  }

  void _syncMode() => _setMode(_tabs.index);

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.removeListener(_syncMode);
    _tabs.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _setMode(int m) {
    if (m == _mode) return;
    setState(() {
      _mode = m;
      _people = [];
      _groups = [];
    });
    if (_query.trim().isNotEmpty) _run(_query.trim());
  }

  void _onChanged(String q) {
    setState(() => _query = q);
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() {
        _people = [];
        _groups = [];
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _run(q.trim()));
  }

  Future<void> _run(String q) async {
    setState(() => _loading = true);
    if (_mode == 0) {
      await _searchPeople(q);
    } else {
      await _searchGroups(q);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _searchPeople(String q) async {
    final byId = <int, Contact>{};
    try {
      final res = await _client.query({
        '@type': 'searchContacts',
        'query': q,
        'limit': 30,
      });
      for (final id in res.int64Array('user_ids') ?? const <int>[]) {
        final c = await _contact(id);
        if (c != null) byId[id] = c;
      }
    } catch (_) {}
    // searchContacts only covers saved contacts; if the input is an exact public
    // username (or t.me link), resolve it so any user shows up as a candidate.
    final handle = _usernameOf(q);
    if (handle != null) {
      try {
        var cid = _client.cachedChatIdForUsername(handle);
        Map<String, dynamic> chat;
        if (cid == null) {
          chat = await _client.query({
            '@type': 'searchPublicChat',
            'username': handle,
          });
          cid = chat.int64('id');
          if (cid != null) _client.cacheChatIdForUsername(handle, cid);
        } else {
          chat = await _client.query({'@type': 'getChat', 'chat_id': cid});
        }
        final uid = chat.obj('type')?.int64('user_id');
        if (uid != null && !byId.containsKey(uid)) {
          final c = await _contact(uid);
          if (c != null) byId[uid] = c;
        }
      } catch (err) {
        if (isRateLimited(err) && mounted) {
          showToast(context, AppStringKeys.resourceOpenRateLimited);
        }
      }
    }
    if (q != _query.trim() || _mode != 0) return;
    _people = byId.values.toList();
  }

  Future<void> _searchGroups(String q) async {
    final hits = <_ChatHit>[];
    try {
      final res = await _client.query({
        '@type': 'searchPublicChats',
        'query': q,
      });
      for (final id in (res.int64Array('chat_ids') ?? const <int>[])) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final kind = TDParse.chatKind(chat);
          if (kind != ChatKind.group && kind != ChatKind.channel) continue;
          hits.add(
            _ChatHit(
              id,
              chat.str('title') ?? '—',
              TDParse.smallPhoto(chat.obj('photo')),
              kind == ChatKind.channel
                  ? AppStrings.t(AppStringKeys.tabChannels)
                  : AppStrings.t(AppStringKeys.linkHandlerGroupLabel),
              true,
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
    // searchPublicChats won't always surface an exact, lesser-known channel; if
    // the input is a valid public username/link, resolve it directly.
    final handle = _usernameOf(q);
    if (handle != null) {
      try {
        var cid = _client.cachedChatIdForUsername(handle);
        Map<String, dynamic> chat;
        if (cid == null) {
          chat = await _client.query({
            '@type': 'searchPublicChat',
            'username': handle,
          });
          cid = chat.int64('id');
          if (cid != null) _client.cacheChatIdForUsername(handle, cid);
        } else {
          chat = await _client.query({'@type': 'getChat', 'chat_id': cid});
        }
        final id = chat.int64('id');
        final kind = TDParse.chatKind(chat);
        if (id != null &&
            (kind == ChatKind.group || kind == ChatKind.channel) &&
            !hits.any((h) => h.id == id)) {
          hits.add(
            _ChatHit(
              id,
              chat.str('title') ?? '—',
              TDParse.smallPhoto(chat.obj('photo')),
              kind == ChatKind.channel
                  ? AppStrings.t(AppStringKeys.tabChannels)
                  : AppStrings.t(AppStringKeys.linkHandlerGroupLabel),
              true,
            ),
          );
        }
      } catch (err) {
        if (isRateLimited(err) && mounted) {
          showToast(context, AppStringKeys.resourceOpenRateLimited);
        }
      }
    }
    if (q != _query.trim() || _mode != 1) return;
    _groups = hits;
  }

  /// Extracts a Telegram public username from raw input — bare handle, `@handle`,
  /// or a t.me / telegram.me link — or null if it isn't a valid username shape.
  String? _usernameOf(String q) {
    var s = q.trim();
    final link = RegExp(
      r'(?:https?://)?(?:navo\.social|t\.me|telegram\.me)/(@?[A-Za-z0-9_]+)',
      caseSensitive: false,
    ).firstMatch(s);
    if (link != null) s = link.group(1)!;
    if (s.startsWith('@')) s = s.substring(1);
    return RegExp(r'^[A-Za-z0-9_]{3,32}$').hasMatch(s) ? s : null;
  }

  Future<Contact?> _contact(int id) async {
    try {
      final user = await _client.query({'@type': 'getUser', 'user_id': id});
      return Contact(
        id: id,
        name: TDParse.userName(user),
        username: user.obj('usernames')?.str('editable_username'),
        statusText: TDParse.userStatus(user),
        photo: TDParse.smallPhoto(user.obj('profile_photo')),
      );
    } catch (_) {
      return null;
    }
  }

  // MARK: - Actions

  void _openUser(Contact u) =>
      NavoRouter.openUserProfile(context, userId: u.id, name: u.name);

  void _openChat(_ChatHit h) {
    final open = widget.onOpenChat;
    if (open != null) {
      open(h.id, h.title);
      return;
    }
    NavoRouter.openChatById(context, chatId: h.id, title: h.title);
  }

  void _createGroup() =>
      NavoRouter.pushPage<void>(context, const CreateGroupView());

  void _createChannel() =>
      NavoRouter.pushPage<void>(context, const CreateChannelView());

  @override
  Widget build(BuildContext context) {
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            _searchBar(),
            Expanded(
              child: _query.trim().isEmpty ? _optionsGrid() : _results(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    final metrics = context.watch<ThemeController>();
    final top = MediaQuery.of(context).padding.top;
    final headerHeight = isSplitChrome(context)
        ? AppMetric.splitPaneHeaderHeight
        : metrics.navHeaderHeight;
    return Container(
      color: Colors.transparent,
      child: pageHeaderBar(
        child: SizedBox(
          height: headerHeight + top,
          child: Padding(
            padding: EdgeInsets.only(top: top),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.showBackButton && Navigator.of(context).canPop())
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DesktopClickable(
                      onTap: () => Navigator.of(context).maybePop(),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppInsets.navHeader.left,
                          vertical: 6,
                        ),
                        child: AppIcon(
                          HeroAppIcons.chevronLeft,
                          size: AppIconSize.nav,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ),
                _segmented(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _segmented() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: NavoGlassTabBar(
        controller: _tabs,
        isScrollable: true,
        height: 42,
        tabs: [
          NavoGlassTab(label: AppStrings.t(AppStringKeys.addPeopleFindPeople)),
          NavoGlassTab(label: AppStrings.t(AppStringKeys.addPeopleFindGroups)),
        ],
      ),
    );
  }

  Widget _searchBar() {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: glassSurface(
        semantic: GlassSemantic.control,
        borderRadius: BorderRadius.circular(AppRadius.control + 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              AppIcon(
                HeroAppIcons.magnifyingGlass,
                size: AppIconSize.md,
                color: c.textTertiary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (q) {
                    final t = q.trim();
                    if (t.isNotEmpty) {
                      _debounce?.cancel();
                      unawaited(_run(t));
                    }
                  },
                  style: AppTextStyle.body(c.textPrimary),
                  decoration: InputDecoration(
                    hintText: _mode == 0
                        ? AppStrings.t(
                            AppStringKeys.addPeopleUsernameOrPhonePlaceholder,
                          )
                        : AppStrings.t(
                            AppStringKeys.addPeopleGroupNameOrLinkPlaceholder,
                          ),
                    hintStyle: TextStyle(color: c.textTertiary),
                    border: InputBorder.none,
                    isCollapsed: true,
                  ),
                  onChanged: _onChanged,
                ),
              ),
              if (_query.trim().isNotEmpty)
                DesktopClickable(
                  onTap: () {
                    _controller.clear();
                    _onChanged('');
                  },
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AppIcon(
                      HeroAppIcons.xmark,
                      size: AppIconSize.md,
                      color: c.textTertiary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _optionsGrid() {
    final options = <(IconData, String, VoidCallback)>[
      (
        HeroAppIcons.users.data,
        AppStrings.t(AppStringKeys.chatListCreateGroup),
        _createGroup,
      ),
      (
        HeroAppIcons.towerBroadcast.data,
        AppStrings.t(AppStringKeys.chatListCreateChannel),
        _createChannel,
      ),
    ];
    return SingleChildScrollView(
      child: glassCard(
        margin: const EdgeInsets.fromLTRB(12, 14, 12, 24),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: IconGrid(
                perRow: 2,
                runSpacing: 16,
                children: [
                  for (final o in options)
                    IconGridAction(icon: o.$1, label: o.$2, onTap: o.$3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _results() {
    if (_loading && _people.isEmpty && _groups.isEmpty) {
      return _stateCard(loading: true);
    }
    final rows = _mode == 0
        ? _people.map(_personRow).toList()
        : _groups.map(_groupRow).toList();
    if (rows.isEmpty) {
      return _stateCard(
        loading: false,
        emptyText: _mode == 0
            ? AppStrings.t(AppStringKeys.addPeopleNoUsersFound)
            : AppStrings.t(AppStringKeys.addPeopleNoGroupsOrChannelsFound),
        emptyIcon: _mode == 0
            ? HeroAppIcons.users
            : HeroAppIcons.towerBroadcast,
      );
    }
    return ListView(padding: EdgeInsets.zero, children: [_card(rows)]);
  }

  Widget _card(List<Widget> rows) {
    final theme = context.watch<ThemeController>();
    final dividerInset = contactListDividerLeadingInset(theme.avatarSize);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
      child: SettingsCard(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            rows[i],
            if (i != rows.length - 1) InsetDivider(leadingInset: dividerInset),
          ],
        ],
      ),
    );
  }

  Widget _stateCard({
    required bool loading,
    String? emptyText,
    AppIconData? emptyIcon,
  }) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
          child: SettingsCard(
            children: [
              SizedBox(
                height: 180,
                child: loading
                    ? const Center(
                        child: SizedBox(
                          width: AppMetric.splashSpinnerSize,
                          height: AppMetric.splashSpinnerSize,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                      )
                    : EmptyState(
                        title: emptyText ?? '',
                        icon: emptyIcon ?? HeroAppIcons.users,
                        compact: true,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _personRow(Contact u) {
    final theme = context.watch<ThemeController>();
    return _row(
      u.name,
      (u.username ?? '').isNotEmpty ? 'navo.social/${u.username}' : u.statusText,
      PhotoAvatar(title: u.name, photo: u.photo, size: theme.avatarSize),
      () => _openUser(u),
    );
  }

  Widget _groupRow(_ChatHit h) {
    final theme = context.watch<ThemeController>();
    final circleGroups = theme.circularGroupAvatars;
    return _row(
      h.title,
      h.subtitle,
      PhotoAvatar(
        title: h.title,
        photo: h.photo,
        size: theme.avatarSize,
        square: h.square && !circleGroups,
      ),
      () => _openChat(h),
    );
  }

  Widget _row(
    String title,
    String subtitle,
    Widget avatar,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    return DesktopClickable.row(
      onTap: onTap,
      child: SizedBox(
        height: theme.rowHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            children: [
              avatar,
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodyLarge(
                        c.textPrimary,
                        weight: AppTextWeight.medium,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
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
      ),
    );
  }
}
