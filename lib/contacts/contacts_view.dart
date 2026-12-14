//
//  contacts_view.dart
//
//  The 联系人 tab: a custom root header (avatar → drawer, title, add icon) over a
//  search pill and indicator-text tabs. 好友 lists contacts; 群聊 / 频道 list chats;
//  机器人 lists bot users. Port of the Swift `ContactsView` / `ContactsViewModel`.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/branch_motion.dart';
import '../chat/chat_state_store.dart';
import '../chats/chat_row_view.dart';
import '../components/account_menu_avatar.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/page_layout.dart';
import '../components/photo_avatar.dart';
import '../components/search_field.dart';
import '../components/ui_components.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/theme_controller.dart';
import 'add_people_view.dart';

class ContactsView extends StatefulWidget {
  const ContactsView({super.key, this.onOpenDetail});

  final ValueChanged<Widget>? onOpenDetail;

  @override
  State<ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<ContactsView> {
  final _vm = ContactsViewModel();
  String _meName = AppStringKeys.chatMeLabel;
  TdFileRef? _mePhoto;
  int _tab = 0; // 0 好友, 1 群聊, 2 频道, 3 机器人
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _vm.addListener(() {
      if (mounted) setState(() {});
    });
    _vm.onAppear();
    _loadMe();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _vm.dispose();
    super.dispose();
  }

  void _showAddMenu() {
    _openDetail(const AddPeopleView());
  }

  void _openDetail(Widget detail) {
    if (widget.onOpenDetail != null) {
      widget.onOpenDetail!(detail);
      return;
    }
    NavoRouter.pushPage<void>(context, detail);
  }

  Future<void> _loadMe() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      if (!mounted) return;
      setState(() {
        final name = TDParse.userName(me);
        if (name.isNotEmpty) _meName = name;
        _mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final decoy = context.watch<AppLockController>().decoyMode;
    return ChatWallpaperLayer(
      child: NavoFixedChrome(
        header: Column(
          mainAxisSize: MainAxisSize.min,
          children: [_header(), _searchAndFilterControls()],
        ),
        body: ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (!decoy && (_tab == 0 || _tab == 3) && _vm.contactsLoadFailed)
              _stateCard(
                loading: false,
                emptyText: AppStringKeys.contactsLoadFailed,
                actionLabel: AppStringKeys.startupRetry,
                onAction: () => unawaited(_vm._loadContacts()),
              ),
            if (decoy)
              _stateCard(
                loading: false,
                emptyText: switch (_tab) {
                  0 || 3 => AppStringKeys.contactsNoContacts,
                  2 => AppStringKeys.contactsNoChannels,
                  _ => AppStringKeys.contactsNoGroupChats,
                },
              )
            else
              switch (_tab) {
                0 => _contactList(_vm.contacts, loading: _vm.contactsLoading),
                1 => _chatList(_vm.groups, loading: _vm.chatsLoading),
                2 => _chatList(_vm.channels, loading: _vm.chatsLoading),
                _ => _contactList(_vm.bots, loading: _vm.contactsLoading),
              },
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final top = MediaQuery.paddingOf(context).top;
    final leading = isMacDesktop && top > 0 ? desktopTrafficLightLeading : 0.0;
    return NavoPageHeader(
      height: isSplitChrome(context)
          ? AppMetric.splitPaneHeaderHeight
          : AppMetric.navHeaderHeight,
      padding: EdgeInsets.only(
        left: math.max(AppSpacing.xxl, leading),
        right: AppSpacing.xxl,
      ),
      leading: AccountMenuAvatar(title: _meName, photo: _mePhoto),
      title: Text(AppStringKeys.tabContacts.l10n(context)),
      trailing: NavoGlassIconButton(
        onPressed: _showAddMenu,
        icon: const AppIcon(HeroAppIcons.userPlus, size: AppIconSize.toolbar),
      ),
    );
  }

  Widget _searchAndFilterControls() {
    final c = context.colors;
    const labels = [
      AppStringKeys.contactsFriends,
      AppStringKeys.chatInfoGroupChat,
      AppStringKeys.tabChannels,
      AppStringKeys.chatsSearchBots,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: NavoSearchField(
        controller: _searchController,
        placeholder: AppStringKeys.topicChatSearch.l10n(context),
        autocorrect: true,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        trailing: GlassPopupMenu<int>(
          tooltip: labels[_tab].l10n(context),
          trigger: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(HeroAppIcons.filter, size: 16, color: c.textSecondary),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 72),
                  child: Text(
                    labels[_tab].l10n(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                ),
                const SizedBox(width: 4),
                AppIcon(
                  HeroAppIcons.chevronDown,
                  size: 13,
                  color: c.textTertiary,
                ),
              ],
            ),
          ),
          items: [
            for (var i = 0; i < labels.length; i++)
              glass.GlassMenuItem(
                title: labels[i].l10n(context),
                isSelected: _tab == i,
                trailing: _tab == i
                    ? AppIcon(
                        HeroAppIcons.check,
                        size: 16,
                        color: AppTheme.brand,
                      )
                    : null,
                onTap: () => setState(() => _tab = i),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
      child: SettingsCard.rows(children: children),
    );
  }

  Widget _contactList(List<Contact> contacts, {required bool loading}) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final avatarSize = theme.avatarSize;
    final rowHeight = theme.rowHeight;
    final dividerInset = contactListDividerLeadingInset(avatarSize);
    final query = _searchController.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? contacts
        : contacts
              .where(
                (contact) =>
                    contact.name.toLowerCase().contains(query) ||
                    (contact.username?.toLowerCase().contains(query) ?? false),
              )
              .toList();
    if (visible.isEmpty) {
      if (_vm.contactsLoadFailed) return const SizedBox.shrink();
      return _stateCard(
        loading: loading,
        emptyText: query.isNotEmpty
            ? AppStringKeys.chatsSearchNoResults
            : _tab == 3
            ? AppStringKeys.contactsNoBots
            : AppStringKeys.contactsNoContacts,
      );
    }
    return _card([
      for (final (index, contact) in visible.indexed) ...[
        BranchRow.positional(
          index: index,
          child: DesktopClickable.row(
            onTap: () => NavoRouter.openUserProfile(
              context,
              userId: contact.id,
              name: contact.name,
            ),
            child: SizedBox(
              height: rowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    PhotoAvatar(
                      title: contact.name,
                      photo: contact.photo,
                      size: avatarSize,
                      showOnlineDot: contact.isOnline,
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            contact.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(c.textPrimary),
                          ),
                          if (contact.statusText.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              contact.statusText.l10n(context),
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
          ),
        ),
        if (contact != visible.last) InsetDivider(leadingInset: dividerInset),
      ],
    ]);
  }

  Widget _chatList(List<ChatSummary> chats, {required bool loading}) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final circleGroups = theme.circularGroupAvatars;
    final avatarSize = theme.avatarSize;
    final rowHeight = theme.rowHeight;
    final dividerInset = contactListDividerLeadingInset(avatarSize);
    final query = _searchController.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? chats
        : chats
              .where((chat) => chat.title.toLowerCase().contains(query))
              .toList();
    if (visible.isEmpty) {
      return _stateCard(
        loading: loading,
        emptyText: query.isNotEmpty
            ? AppStringKeys.chatsSearchNoResults
            : _tab == 2
            ? AppStringKeys.contactsNoChannels
            : AppStringKeys.contactsNoGroupChats,
      );
    }
    return _card([
      for (final (index, group) in visible.indexed) ...[
        BranchRow.positional(
          index: index,
          child: DesktopClickable.row(
            onTap: () => NavoRouter.openChatById(
              context,
              chatId: group.id,
              title: group.title,
              chat: group,
            ),
            child: SizedBox(
              height: rowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    PhotoAvatar(
                      title: group.title,
                      photo: group.photo,
                      size: avatarSize,
                      square: !circleGroups,
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(
                      child: Text(
                        group.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodyLarge(c.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (group != visible.last) InsetDivider(leadingInset: dividerInset),
      ],
    ]);
  }

  Widget _stateCard({
    required bool loading,
    required String emptyText,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return _card([
      SizedBox(
        height: 180,
        child: loading
            ? const Center(
                child: SizedBox(
                  width: AppMetric.splashSpinnerSize,
                  height: AppMetric.splashSpinnerSize,
                  child: NavoBusyIndicator(size: AppMetric.splashSpinnerSize),
                ),
              )
            : EmptyState(
                title: emptyText,
                icon: HeroAppIcons.users,
                compact: true,
                actionLabel: actionLabel,
                onAction: onAction,
              ),
      ),
    ]);
  }
}

class ContactsViewModel extends ChangeNotifier {
  List<Contact> contacts = [];
  List<Contact> bots = [];
  List<ChatSummary> groups = [];
  List<ChatSummary> channels = [];
  bool contactsLoading = true;
  bool contactsLoadFailed = false;
  bool chatsLoading = true;

  bool _started = false;
  final Map<int, ChatSummary> _groupIndex = {};
  final Map<int, ChatSummary> _channelIndex = {};
  final Map<int, Contact> _botIndex = {};
  final Set<int> _resolvingBots = {};
  final Set<String> _loadingChatLists = {};
  final Set<String> _exhaustedChatLists = {};
  StreamSubscription<Map<String, dynamic>>? _subscription;
  StreamSubscription<ChatStateChange>? _chatStateSubscription;
  StreamSubscription<TelegramEntityChange>? _entitySubscription;
  final int _ownerSlot = TdClient.shared.activeSlot;
  final int? _ownerClient = TdClient.shared.clientId(
    TdClient.shared.activeSlot,
  );
  bool get _isCurrent =>
      !_disposed &&
      TdClient.shared.activeSlot == _ownerSlot &&
      TdClient.shared.clientId(_ownerSlot) == _ownerClient;
  bool _disposed = false;
  static const _pageSize = 100;
  static const _prefetchPasses = 8;

  void onAppear() {
    if (_started) return;
    _started = true;
    _subscribe();
    _loadContacts();
    _prefetchChats();
  }

  Future<void> _loadContacts() async {
    contactsLoading = true;
    contactsLoadFailed = false;
    _safeNotify();
    try {
      // getContacts reads TDLib's local contact DB; getUser is also local once
      // the user is known. Batch both so the 好友 / 机器人 tabs paint quickly.
      final result = await TdClient.shared.query({'@type': 'getContacts'});
      if (!_isCurrent) return;
      final ids = (result.int64Array('user_ids') ?? const <int>[])
          .take(300)
          .toList();
      if (ids.isEmpty) return;

      final loaded = <Contact>[];
      const batchSize = 40;
      for (var offset = 0; offset < ids.length; offset += batchSize) {
        if (!_isCurrent) return;
        final end = offset + batchSize > ids.length
            ? ids.length
            : offset + batchSize;
        final batch = ids.sublist(offset, end);
        final resolved = await Future.wait(
          batch.map((id) async {
            try {
              final user = await TelegramEntityStore.shared.getUser(id);
              return MapEntry(id, user);
            } catch (_) {
              return null;
            }
          }),
        );
        if (!_isCurrent) return;

        for (final entry in resolved) {
          if (entry == null) continue;
          final latest =
              TdClient.shared.cachedRead({
                '@type': 'getUser',
                'user_id': entry.key,
              }) ??
              entry.value;
          if (latest.boolean('is_contact') == false) continue;
          final contact = _contactFromUser(entry.key, latest);
          if (_isBotUser(latest)) {
            _botIndex[entry.key] = contact;
          } else {
            loaded.add(contact);
          }
        }
        loaded.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        contacts = [
          for (final contact in loaded)
            if (TdClient.shared.cachedRead({
                  '@type': 'getUser',
                  'user_id': contact.id,
                })
                case final Map<String, dynamic> user)
              if (user.boolean('is_contact') != false)
                _contactFromUser(contact.id, user)
              else
                contact,
        ];
        _sortBots();
        // Drop the spinner after the first batch so cached contacts appear
        // without waiting for the remaining getUser calls.
        contactsLoading = false;
        _safeNotify();
      }
    } catch (_) {
      contactsLoadFailed = true;
    } finally {
      contactsLoading = false;
      _safeNotify();
    }
  }

  Contact _contactFromUser(int id, Map<String, dynamic> user) => Contact(
    id: id,
    name: TDParse.userName(user),
    username: user.obj('usernames')?.str('editable_username'),
    statusText: _isBotUser(user)
        ? AppStringKeys.chatsSearchBots
        : TDParse.userStatus(user),
    photo: TDParse.smallPhoto(user.obj('profile_photo')),
    isOnline: TDParse.isUserOnline(user),
  );

  bool _isBotUser(Map<String, dynamic> user) =>
      user.obj('type')?.type == 'userTypeBot' ||
      user.obj('type')?.type == 'userTypeRegularBot' ||
      user.boolean('is_bot') == true;

  String _chatListKey(Map<String, dynamic> list) =>
      switch (list.type ?? list['@type']) {
        'chatListArchive' => 'archive',
        'chatListFolder' => 'folder:${list.integer('chat_folder_id') ?? 0}',
        _ => 'main',
      };

  Future<bool> _loadChatList(Map<String, dynamic> list, int limit) async {
    final key = _chatListKey(list);
    if (_loadingChatLists.contains(key) || _exhaustedChatLists.contains(key)) {
      return false;
    }
    _loadingChatLists.add(key);
    try {
      await TdClient.shared.query({
        '@type': 'loadChats',
        'chat_list': list,
        'limit': limit,
      });
      return true;
    } catch (error) {
      if (error is TdError && error.code == 404) {
        _exhaustedChatLists.add(key);
      }
      return false;
    } finally {
      _loadingChatLists.remove(key);
    }
  }

  Future<void> _hydrateChatList(Map<String, dynamic> list, int limit) async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getChats',
        'chat_list': list,
        'limit': limit,
      });
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      if (ids.isEmpty) return;
      // Parallel getChat — each hit is typically served from TDLib's local DB.
      await Future.wait(
        ids.map((id) async {
          if (!_isCurrent) return;
          try {
            final chat = await TdClient.shared.query({
              '@type': 'getChat',
              'chat_id': id,
            });
            if (!_isCurrent) return;
            await _ingestChat(chat, notify: false);
          } catch (_) {}
        }),
      );
      if (!_isCurrent) return;
      _refreshChatLists();
      _safeNotify();
    } catch (_) {}
  }

  void _prefetchChats() {
    Future<void>(() async {
      chatsLoading = true;
      _safeNotify();
      const lists = [
        {'@type': 'chatListMain'},
        {'@type': 'chatListArchive'},
      ];

      // Cache-first: paint whatever TDLib already has in memory before any
      // loadChats call that may wait on the network.
      await Future.wait([
        for (final list in lists) _hydrateChatList(list, _pageSize),
      ]);
      if (!_isCurrent) return;
      _finishChatsLoadingIfReady(allowEmpty: false);

      // Background: pull more chats from the local DB / server, then re-hydrate.
      for (final list in lists) {
        if (!_isCurrent) return;
        await _prefetchChatList(list);
        _finishChatsLoadingIfReady(allowEmpty: false);
      }
      if (!_isCurrent) return;
      _finishChatsLoadingIfReady(allowEmpty: true);
    });
  }

  Future<void> _prefetchChatList(Map<String, dynamic> list) async {
    final key = _chatListKey(list);
    var passes = 0;
    while (!_disposed &&
        !_exhaustedChatLists.contains(key) &&
        passes < _prefetchPasses) {
      passes += 1;
      final loaded = await _loadChatList(list, _pageSize);
      await _hydrateChatList(list, _pageSize);
      if (_disposed || !loaded) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void _finishChatsLoadingIfReady({required bool allowEmpty}) {
    if (!chatsLoading) return;
    if (_groupIndex.isNotEmpty || _channelIndex.isNotEmpty || allowEmpty) {
      chatsLoading = false;
      _safeNotify();
    }
  }

  void _subscribe() {
    _entitySubscription = TelegramEntityStore.shared.changes.listen((change) {
      if (!_isCurrent ||
          change.accountSlot != _ownerSlot ||
          change.type != TelegramEntityType.user)
        return;
      final user = TelegramEntityStore.shared.cached(change.type, change.id);
      if (user == null) return;
      final idx = contacts.indexWhere((c) => c.id == change.id);
      final isContact = user.boolean('is_contact') ?? idx >= 0;
      final bot = _isBotUser(user);
      if (idx < 0 && !isContact && !_botIndex.containsKey(change.id)) return;
      final contact = _contactFromUser(change.id, user);
      contacts = [
        for (final c in contacts)
          if (c.id != change.id) c,
      ];
      if (isContact && !bot) contacts.add(contact);
      if (bot && (isContact || _botIndex.containsKey(change.id))) {
        _botIndex[change.id] = contact;
      } else {
        _botIndex.remove(change.id);
      }
      contacts.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      _sortBots();
      _safeNotify();
    });
    _chatStateSubscription = ChatStateStore.shared.changes.listen((change) {
      if (_disposed || change.key.accountSlot != TdClient.shared.activeSlot) {
        return;
      }
      if (_chatById(change.key.chatId) == null) return;
      final raw = ChatStateStore.shared
          .state(change.key.chatId, accountSlot: change.key.accountSlot)
          ?.raw;
      final parsed = raw == null ? null : TDParse.chat(raw);
      final summary = _chatById(change.key.chatId);
      if (parsed == null || summary == null) return;
      TDParse.applyChatSummaryFields(summary, parsed, change.fields);
      _ingest(summary);
    });
    _subscription = TdClient.shared.subscribe().listen((update) {
      if (!_isCurrent) return;
      switch (update.type) {
        case 'updateNewChat':
          final chat = update.obj('chat');
          if (chat != null) unawaited(_ingestChat(chat));
        case 'updateChatAddedToList':
          final id = update.int64('chat_id');
          if (id != null) _ensureChatLoaded(id);
        case 'updateChatPosition':
          final id = update.int64('chat_id');
          if (id != null) _ensureChatLoaded(id);
        case 'updateChatRemovedFromList':
          final id = update.int64('chat_id');
          if (id != null) _ensureChatLoaded(id);
      }
    });
  }

  ChatSummary? _chatById(int id) => _groupIndex[id] ?? _channelIndex[id];

  void _ensureChatLoaded(int id) {
    TdClient.shared
        .query({'@type': 'getChat', 'chat_id': id})
        .then((chat) {
          if (!_disposed) unawaited(_ingestChat(chat));
        })
        .catchError((_) {});
  }

  Future<void> _ingestChat(
    Map<String, dynamic> chat, {
    bool notify = true,
  }) async {
    final summary = TDParse.chat(chat);
    if (summary == null) return;
    ChatStateStore.shared.seedChat(chat);
    final type = chat.obj('type');
    if (summary.kind == ChatKind.privateChat) {
      final userId = type?.int64('user_id');
      if (userId != null) _resolveBot(userId);
      return;
    }
    if (!await isJoinedGroupOrChannelChat(summary.id, chat: chat)) {
      _removeChat(summary.id);
      return;
    }
    _ingest(summary, notify: notify);
  }

  void _removeChat(int id) {
    var changed = false;
    changed = _groupIndex.remove(id) != null || changed;
    changed = _channelIndex.remove(id) != null || changed;
    if (!changed) return;
    _refreshChatLists();
    _safeNotify();
  }

  void _ingest(ChatSummary summary, {bool notify = true}) {
    switch (summary.kind) {
      case ChatKind.group:
        _groupIndex[summary.id] = summary;
      case ChatKind.channel:
        _channelIndex[summary.id] = summary;
      default:
        return;
    }
    _refreshChatLists();
    // First cached group/channel can dismiss the spinner without waiting for
    // background loadChats passes to finish.
    if (chatsLoading) chatsLoading = false;
    if (notify) _safeNotify();
  }

  void _refreshChatLists() {
    groups = _groupIndex.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    channels = _channelIndex.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  void _resolveBot(int userId) {
    if (!_isCurrent) return;
    if (_botIndex.containsKey(userId) || _resolvingBots.contains(userId)) {
      return;
    }
    _resolvingBots.add(userId);
    TdClient.shared
        .query({'@type': 'getUser', 'user_id': userId})
        .then((user) {
          if (!_isCurrent) return;
          _resolvingBots.remove(userId);
          if (!_isBotUser(user)) return;
          _botIndex[userId] = _contactFromUser(userId, user);
          _sortBots();
          _safeNotify();
        })
        .catchError((_) {
          if (!_isCurrent) return;
          _resolvingBots.remove(userId);
        });
  }

  void _sortBots() {
    bots = _botIndex.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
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
