//
//  chat_list_view.dart
//
//  The 消息 tab: a custom reference header (avatar → profile drawer, name +
//  online, trailing "+") over a search pill and the chat list. Rows use a custom
//  left-swipe that reveals flush, full-height action blocks (置顶 / 标为未读 /
//  删除), matching the reference rather than the rounded native swipe. The "+"
//  opens a dropdown of create actions. Port of the Swift `ChatListView`.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../app/branch_motion.dart';
import '../app/navo_router.dart';
import '../app/split_layout.dart';
import '../broadcast/broadcast_view.dart';
import '../channels/dms_chat_detection.dart';
import '../channels/forum_topic_browser_view.dart';
import '../chat/message_delete_options_sheet.dart';
import '../components/account_menu_avatar.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/download_indicator_button.dart';
import '../components/glass_popup_menu.dart';
import '../components/modern_ui.dart';
import '../components/page_layout.dart';
import '../components/proxy_connection_button.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../contacts/add_people_view.dart';
import '../contacts/create_channel_view.dart';
import '../contacts/create_group_view.dart';
import '../notifications/notification_controller.dart';
import '../notifications/notification_permission_banner.dart';
import '../notifications/notification_status.dart';
import '../resource/resource_plaza_view.dart';
import '../settings/app_lock_controller.dart';
import '../settings/chat_folder_editor_view.dart';
import '../settings/proxy_config.dart';
import '../settings/proxy_view.dart';
import '../settings/settings_split_shell.dart';
import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'archived_chats_view.dart';
import 'chat_folder_tabs.dart';
import 'chat_list_context_menu.dart';
import 'chat_list_perf.dart';
import 'chat_list_ui_controller.dart';
import 'chat_list_view_model.dart';
import 'chat_row_view.dart';
import 'search_view.dart';
import 'unread_chat_cycle.dart';

class ChatListController extends ChangeNotifier {
  final Map<int, int?> _folderBySlot = {};
  final Map<(int, int?), double> _scrollByFolder = {};

  int? folderFor(int slot) => _folderBySlot[slot];
  double scrollFor(int slot, int? folderId) =>
      _scrollByFolder[(slot, folderId)] ?? 0;

  void rememberListPosition(int slot, int? folderId, double pixels) {
    _folderBySlot[slot] = folderId;
    _scrollByFolder[(slot, folderId)] = pixels;
  }

  int _scrollToFirstUnreadRequests = 0;
  int _toggleFirstUnreadRequests = 0;
  int _markAllReadRequests = 0;
  int _openSearchRequests = 0;
  int _navigateRelativeRequests = 0;
  int _navigateRelativeDelta = 0;
  int _activateSelectionRequests = 0;
  bool _toggleRequestMayHaveUnread = false;
  int get scrollToFirstUnreadRequests => _scrollToFirstUnreadRequests;
  int get toggleFirstUnreadRequests => _toggleFirstUnreadRequests;
  int get markAllReadRequests => _markAllReadRequests;
  int get openSearchRequests => _openSearchRequests;
  int get navigateRelativeRequests => _navigateRelativeRequests;
  int get navigateRelativeDelta => _navigateRelativeDelta;
  int get activateSelectionRequests => _activateSelectionRequests;
  bool get toggleRequestMayHaveUnread => _toggleRequestMayHaveUnread;

  void scrollToFirstUnread() {
    _scrollToFirstUnreadRequests++;
    notifyListeners();
  }

  void toggleFirstUnreadOrTop({required bool mayHaveUnread}) {
    _toggleRequestMayHaveUnread = mayHaveUnread;
    _toggleFirstUnreadRequests++;
    notifyListeners();
  }

  void markAllRead() {
    _markAllReadRequests++;
    notifyListeners();
  }

  void openSearch() {
    _openSearchRequests++;
    notifyListeners();
  }

  void navigateRelative(int delta) {
    if (delta == 0) return;
    _navigateRelativeDelta = delta;
    _navigateRelativeRequests++;
    notifyListeners();
  }

  void activateSelection() {
    _activateSelectionRequests++;
    notifyListeners();
  }
}

class ChatListSelection {
  const ChatListSelection({
    required this.chatId,
    required this.title,
    this.chat,
    this.seedMessage,
    this.initialMessageId,
    this.messageThreadId,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
  });

  ChatListSelection.fromChat(ChatSummary chat)
    : this(
        chatId: chat.id,
        title: chat.isSavedMessages
            ? AppStrings.t(AppStringKeys.savedMessagesTitle)
            : chat.title,
        chat: chat,
      );

  final int chatId;
  final String title;
  final ChatSummary? chat;
  final ChatMessage? seedMessage;
  final int? initialMessageId;

  /// Comments / group-reply thread root in [chatId].
  final int? messageThreadId;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;

  bool get isForum => chat?.isForum ?? false;
  bool get isThread => (messageThreadId ?? 0) != 0;
}

class ChatListView extends StatefulWidget {
  const ChatListView({
    super.key,
    this.controller,
    this.onChatSelected,
    this.onOpenDetail,
    this.selectedChatId,
  });

  final ChatListController? controller;
  final ValueChanged<ChatListSelection>? onChatSelected;

  /// When set (tablet/desktop split), secondary pages open in the detail pane
  /// instead of covering the sidebar via the root navigator.
  final ValueChanged<Widget>? onOpenDetail;
  final int? selectedChatId;

  @override
  State<ChatListView> createState() => _ChatListViewState();
}

class _ChatListViewState extends State<ChatListView> {
  final ChatListViewModel _model = ChatListViewModel();
  late ScrollController _scrollController;
  String _meName = AppStringKeys.chatMeLabel;
  TdFileRef? _mePhoto;
  int? _meId;
  StreamSubscription? _userSub;
  final ChatListUiController _ui = ChatListUiController();
  _ChatContextMenu? _contextMenu;
  int? get _contextMenuChatId => _contextMenu?.chat.id;
  final _contextMenuHostKey = GlobalKey();
  int _lastHandledScrollToFirstUnreadRequest = 0;
  int _lastHandledToggleFirstUnreadRequest = 0;
  int _lastHandledMarkAllReadRequest = 0;
  int _lastHandledOpenSearchRequest = 0;
  int _lastHandledNavigateRelativeRequest = 0;
  int _lastHandledActivateSelectionRequest = 0;
  int? _keyboardHighlightedChatId;
  int? _pendingScrollToFirstUnreadRequest;
  bool _pendingScrollShouldToggle = false;
  bool _pendingToggleMayHaveUnread = false;
  int _pendingScrollAttempts = 0;
  final _unreadCycle = UnreadChatCycle();
  double? _pendingRestoreOffset;
  DateTime _lastAutoLoadMoreAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    final slot = TdClient.shared.activeSlot;
    final folderId = widget.controller?.folderFor(slot);
    final restoredOffset = widget.controller?.scrollFor(slot, folderId) ?? 0;
    _pendingRestoreOffset = restoredOffset > 0 ? restoredOffset : null;
    _scrollController = ScrollController()..addListener(_onScroll);
    _model.onAppear(initialFolderId: folderId);
    _model.addListener(_onModel);
    widget.controller?.addListener(_onControllerRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onControllerRequest();
    });
    _loadMe();
    _ui.setProxyEnabled(ProxyConfig.usableListenable.value);
    ProxyConfig.usableListenable.addListener(_onProxyUsableChanged);
    unawaited(_loadProxyStatus());
    // Keep the header's name/status/photo live — TDLib emits updateUser for us
    // when the status or profile changes.
    _userSub = TdClient.shared.subscribe().listen((u) {
      if (u.type != 'updateUser') return;
      if (u.obj('user')?.int64('id') == _meId) _loadMe();
    });
  }

  void _openPlaza() {
    final open = widget.onOpenDetail;
    final page = ResourcePlazaView(showBackButton: open == null);
    if (open != null) {
      open(page);
      return;
    }
    unawaited(
      NavoRouter.openSingletonPage(
        context,
        page,
        singletonKey: 'resource-plaza',
      ),
    );
  }

  Future<void> _loadProxyStatus() async {
    final config = await ProxyConfig.load();
    if (mounted) _ui.setProxyEnabled(config.isUsable);
  }

  void _onProxyUsableChanged() {
    final usable = ProxyConfig.usableListenable.value;
    if (!mounted || _ui.proxyEnabled == usable) return;
    _ui.setProxyEnabled(usable);
  }

  Future<void> _openProxySettings() async {
    final open = widget.onOpenDetail;
    // Split detail pane: no back (list remains). Phone push: keep back.
    final page = ProxyView(showBackButton: open == null);
    if (open != null) {
      open(page);
      return;
    }
    await NavoRouter.openSingletonPage(
      context,
      page,
      singletonKey: 'proxy-settings',
    );
  }

  @override
  void didUpdateWidget(covariant ChatListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller?.removeListener(_onControllerRequest);
    widget.controller?.addListener(_onControllerRequest);
  }

  void _onModel() {
    if (_model.notice != null && mounted) {
      final text = _model.notice!;
      _model.clearNotice();
      showToast(context, text);
    }
    // 列表区由 build 中的 ListenableBuilder(_model) 驱动重建；这里只保留
    // 副作用（toast / pending scroll / 短列表自动续载），不再全量 setState。
    if (_pendingScrollToFirstUnreadRequest != null) {
      _tryScrollToFirstUnread();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _restoreScrollIfPossible();
      _maybeAutoLoadMore();
    });
  }

  void _restoreScrollIfPossible() {
    final target = _pendingRestoreOffset;
    if (target == null ||
        !_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent < target && !_model.isActiveListExhausted) {
      _model.loadMoreIfNeeded();
      return;
    }
    _pendingRestoreOffset = null;
    _scrollController.jumpTo(target.clamp(0.0, maxExtent));
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_pendingRestoreOffset == null) {
      widget.controller?.rememberListPosition(
        TdClient.shared.activeSlot,
        _model.selectedFilter.folderId,
        _scrollController.position.pixels,
      );
    }
    final rowHeight = context.read<ThemeController>().rowHeight;
    if (_scrollController.position.extentAfter < rowHeight * 8) {
      _model.loadMoreIfNeeded();
    }
  }

  /// Fill the viewport when the list is too short to scroll (loadMore never
  /// fires from [ScrollController] alone).
  void _maybeAutoLoadMore() {
    // 启动期每次 notify 后的 postFrame 都会进来；节流到 150ms 窗口，
    // 避免同一批合并通知触发多次 loadMoreIfNeeded。
    final now = DateTime.now();
    if (now.difference(_lastAutoLoadMoreAt) <
        const Duration(milliseconds: 150)) {
      return;
    }
    _lastAutoLoadMoreAt = now;
    if (_model.isActiveListExhausted) return;
    if (!_scrollController.hasClients) {
      _model.loadMoreIfNeeded();
      return;
    }
    final rowHeight = context.read<ThemeController>().rowHeight;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent < rowHeight || pos.extentAfter < rowHeight * 8) {
      _model.loadMoreIfNeeded();
    }
  }

  @override
  void dispose() {
    ProxyConfig.usableListenable.removeListener(_onProxyUsableChanged);
    _userSub?.cancel();
    widget.controller?.removeListener(_onControllerRequest);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _model.removeListener(_onModel);
    _model.dispose();
    _ui.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final name = TDParse.userName(me);
      if (mounted) {
        setState(() {
          if (name.isNotEmpty) _meName = name;
          _mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
          _meId = me.int64('id');
        });
      }
    } catch (_) {}
  }

  String _chatDisplayTitle(ChatSummary chat) => chat.isSavedMessages
      ? AppStrings.t(AppStringKeys.savedMessagesTitle)
      : chat.title;

  Future<void> _openChat(ChatSummary chat) async {
    if (_keyboardHighlightedChatId != null) {
      setState(() => _keyboardHighlightedChatId = null);
    }
    // 打开前先让 TDLib 拉取 getChat + 首屏历史（fire-and-forget）：push /
    // 分栏切换后的 ChatViewModel 同款查询命中已就绪缓存/队列，冷 DB 也
    // 秒开，避免“进入/切换聊天”每次都等网络。
    final onChatSelected = widget.onChatSelected;
    if (onChatSelected != null) {
      onChatSelected(ChatListSelection.fromChat(chat));
      return;
    }
    final title = _chatDisplayTitle(chat);
    if (chat.isForum) {
      if (!mounted) return;
      // 频道私信群（管理员侧）：进入普通聊天窗口，头部提供“选择会话”。
      final isDmGroup = await isAdministeredDirectMessagesGroup(chat.id);
      if (!mounted) return;
      if (isDmGroup) {
        NavoRouter.openChat(
          context,
          NavoChatTarget(
            chatId: chat.id,
            title: title,
            seedMessage: chat.lastChatMessage,
            chat: chat,
          ),
          fromChatList: true,
        );
        return;
      }
      // 对齐官方：点论坛群先进入话题列表页（TopicsFragment 语义），
      // 再从列表点话题进入该话题的线程聊天。
      unawaited(
        NavoRouter.pushPage<void>(
          context,
          ForumTopicBrowserView(chats: const [], initialChat: chat),
        ),
      );
      return;
    }
    NavoRouter.openChat(
      context,
      NavoChatTarget(
        chatId: chat.id,
        title: title,
        seedMessage: chat.lastChatMessage,
        chat: chat,
      ),
      fromChatList: true,
    );
  }

  void _showAddMenu() {
    final open = widget.onOpenDetail;
    final page = AddPeopleView(
      showBackButton: open == null,
      onOpenChat: widget.onChatSelected == null
          ? null
          : (id, title) => widget.onChatSelected!(
              ChatListSelection(chatId: id, title: title),
            ),
    );
    if (open != null) {
      open(page);
      return;
    }
    unawaited(NavoRouter.pushPage<void>(context, page));
  }

  void _createGroup() {
    final open = widget.onOpenDetail;
    final page = CreateGroupView(showBackButton: open == null);
    if (open != null) {
      open(page);
      return;
    }
    unawaited(NavoRouter.pushPage<void>(context, page));
  }

  void _createChannel() {
    final open = widget.onOpenDetail;
    final page = CreateChannelView(showBackButton: open == null);
    if (open != null) {
      open(page);
      return;
    }
    unawaited(NavoRouter.pushPage<void>(context, page));
  }

  void _selectPlusMenuItem(String label) {
    _ui.setShowPlusMenu(false);
    switch (label) {
      case AppStringKeys.chatListCreateGroup:
        _createGroup();
      case AppStringKeys.chatListCreateChannel:
        _createChannel();
      case AppStringKeys.chatListAddFriendOrGroup:
        _showAddMenu();
      case 'broadcastTitle':
        final open = widget.onOpenDetail;
        const page = BroadcastView();
        if (open != null) {
          open(page);
        } else {
          unawaited(NavoRouter.pushPage<void>(context, page));
        }
    }
  }

  void _selectFilter(ChatFilterOption filter) {
    _keyboardHighlightedChatId = null;
    final targetOffset =
        widget.controller?.scrollFor(
          TdClient.shared.activeSlot,
          filter.folderId,
        ) ??
        0;
    widget.controller?.rememberListPosition(
      TdClient.shared.activeSlot,
      filter.folderId,
      targetOffset,
    );
    _model.selectFilter(filter);
    _pendingRestoreOffset = targetOffset > 0 ? targetOffset : null;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _restoreScrollIfPossible();
      });
    }
  }

  void _onControllerRequest() {
    final markAllRequest = widget.controller?.markAllReadRequests ?? 0;
    if (markAllRequest > _lastHandledMarkAllReadRequest) {
      _lastHandledMarkAllReadRequest = markAllRequest;
      _model.markAllRead();
    }

    final request = widget.controller?.scrollToFirstUnreadRequests ?? 0;
    if (request > _lastHandledScrollToFirstUnreadRequest) {
      _beginScrollRequest(request, toggle: false, mayHaveUnread: true);
    }

    final toggleRequest = widget.controller?.toggleFirstUnreadRequests ?? 0;
    if (toggleRequest > _lastHandledToggleFirstUnreadRequest) {
      _beginScrollRequest(
        toggleRequest,
        toggle: true,
        mayHaveUnread: widget.controller?.toggleRequestMayHaveUnread ?? false,
      );
    }

    final openSearch = widget.controller?.openSearchRequests ?? 0;
    if (openSearch > _lastHandledOpenSearchRequest) {
      _lastHandledOpenSearchRequest = openSearch;
      _openSearch();
    }

    final navigate = widget.controller?.navigateRelativeRequests ?? 0;
    if (navigate > _lastHandledNavigateRelativeRequest) {
      _lastHandledNavigateRelativeRequest = navigate;
      _navigateRelative(widget.controller?.navigateRelativeDelta ?? 0);
    }

    final activate = widget.controller?.activateSelectionRequests ?? 0;
    if (activate > _lastHandledActivateSelectionRequest) {
      _lastHandledActivateSelectionRequest = activate;
      _activateKeyboardSelection();
    }
  }

  void _openSearch({SearchViewTab initialTab = SearchViewTab.chats}) {
    final open = widget.onOpenDetail;
    // Never pass onOpenChat: opening a hit must push ChatView onto the nearest
    // Navigator so SearchView stays in the stack (split pane nested nav included).
    final page = SearchView(
      showBackButton: open == null,
      initialTab: initialTab,
    );
    if (open != null) {
      open(page);
      return;
    }
    unawaited(
      NavoRouter.openSingletonPage(
        context,
        page,
        singletonKey: 'global-search-${initialTab.name}',
      ),
    );
  }

  void _openDownloads() {
    _openSearch(initialTab: SearchViewTab.downloads);
  }

  /// The setting hides the Archive destination *and* its members.  Folder
  /// lists can otherwise retain an archived chat through their own list
  /// position, so filter the final visible projection here as well.  Because
  /// this derives from the live model on every build, chats archived after the
  /// setting is enabled disappear immediately too.
  List<ChatSummary> _visibleChats(ThemeController theme) {
    return _model.chats
        .where(
          (chat) =>
              (!theme.hideArchivedChats || chat.archiveOrder <= 0) &&
              (!theme.hideDeletedAccounts || !chat.peerIsDeleted),
        )
        .toList(growable: false);
  }

  List<ChatSummary> _visibleArchivedChats(ThemeController theme) {
    if (!theme.hideDeletedAccounts) return _model.archived;
    return _model.archived
        .where((chat) => !chat.peerIsDeleted)
        .toList(growable: false);
  }

  void _navigateRelative(int delta) {
    final chats = _visibleChats(context.read<ThemeController>());
    if (chats.isEmpty || delta == 0) return;
    final selectedId = _keyboardHighlightedChatId ?? widget.selectedChatId;
    var index = selectedId == null
        ? -1
        : chats.indexWhere((c) => c.id == selectedId);
    if (index < 0) {
      index = delta > 0 ? 0 : chats.length - 1;
    } else {
      index = (index + delta).clamp(0, chats.length - 1);
    }
    final chat = chats[index];
    setState(() => _keyboardHighlightedChatId = chat.id);
    _ensureChatVisible(index);
  }

  void _activateKeyboardSelection() {
    final chats = _visibleChats(context.read<ThemeController>());
    if (chats.isEmpty) return;
    final selectedId = _keyboardHighlightedChatId ?? widget.selectedChatId;
    final chat = chats.firstWhere(
      (chat) => chat.id == selectedId,
      orElse: () => chats.first,
    );
    unawaited(_openChat(chat));
  }

  void _ensureChatVisible(int chatIndex) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final target = chatRevealOffset(
      rowTop: _chatScrollOffset(chatIndex),
      rowHeight: context.read<ThemeController>().rowHeight,
      metrics: position,
      bottomInset: MediaQuery.paddingOf(context).bottom,
    );
    if (target == null) return;
    AppMotion.scrollTo(
      context,
      _scrollController,
      target,
      duration: AppDuration.fast,
      curve: Curves.easeOut,
    );
  }

  void _beginScrollRequest(
    int request, {
    required bool toggle,
    required bool mayHaveUnread,
  }) {
    _pendingScrollToFirstUnreadRequest = request;
    _pendingScrollShouldToggle = toggle;
    _pendingToggleMayHaveUnread = mayHaveUnread;
    _pendingScrollAttempts = 0;
    _selectFilter(_model.filters.first);
    _model.loadMoreIfNeeded();
    _tryScrollToFirstUnread();
  }

  void _tryScrollToFirstUnread() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingScrollToFirstUnreadRequest == null) return;
      if (!_scrollController.hasClients ||
          !_scrollController.position.hasContentDimensions) {
        _retryScrollToFirstUnread();
        return;
      }
      final theme = context.read<ThemeController>();
      final chats = _visibleChats(theme);
      final unreadIds = chats
          .where((chat) => chat.showsRedUnreadIndicator)
          .map((chat) => chat.id);
      final targetId = _pendingScrollShouldToggle
          ? _unreadCycle.candidate(unreadIds)
          : unreadIds.firstOrNull;
      final target = targetId == null
          ? 0.0
          : _chatScrollOffset(chats.indexWhere((chat) => chat.id == targetId));
      if (targetId == null &&
          !_model.isActiveListExhausted &&
          (!_pendingScrollShouldToggle ||
              _pendingToggleMayHaveUnread ||
              _unreadCycle.hasVisited)) {
        _model.loadMoreIfNeeded();
        _retryScrollToFirstUnread();
        return;
      }

      if (_pendingScrollShouldToggle) {
        _lastHandledToggleFirstUnreadRequest =
            _pendingScrollToFirstUnreadRequest!;
        if (targetId == null) {
          _unreadCycle.reset();
        } else {
          _unreadCycle.didLocate(targetId);
        }
      } else {
        _lastHandledScrollToFirstUnreadRequest =
            _pendingScrollToFirstUnreadRequest!;
      }
      _pendingScrollToFirstUnreadRequest = null;
      _pendingScrollShouldToggle = false;
      _pendingToggleMayHaveUnread = false;
      _pendingScrollAttempts = 0;
      _animateListTo(target);
    });
  }

  void _retryScrollToFirstUnread() {
    _pendingScrollAttempts++;
    if (_pendingScrollAttempts > 160) {
      final request = _pendingScrollToFirstUnreadRequest;
      final wasToggle = _pendingScrollShouldToggle;
      _pendingScrollToFirstUnreadRequest = null;
      _pendingScrollShouldToggle = false;
      _pendingToggleMayHaveUnread = false;
      _pendingScrollAttempts = 0;
      if (wasToggle && request != null) {
        _lastHandledToggleFirstUnreadRequest = request;
        _unreadCycle.reset();
        _animateListTo(0);
      }
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 35), () {
      if (mounted) _tryScrollToFirstUnread();
    });
  }

  double _chatScrollOffset(int chatIndex) {
    final theme = context.read<ThemeController>();
    final hasArchive =
        _model.isAllFilter &&
        !theme.hideArchivedChats &&
        _visibleArchivedChats(theme).isNotEmpty;
    final prefix = hasArchive
        ? GroupAssistantRow.height(theme) +
              (theme.archiveCollapsed ? 0 : AppMetric.divider)
        : 0.0;
    return prefix + chatIndex * (theme.rowHeight + AppMetric.divider);
  }

  void _animateListTo(double target) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final clamped = target.clamp(0.0, position.maxScrollExtent).toDouble();
    final distance = (position.pixels - clamped).abs();
    if (distance < 1) return;
    final duration = Duration(
      milliseconds: (220 + distance * 0.22).clamp(260, 520).round(),
    );
    AppMotion.scrollTo(context, _scrollController, clamped, duration: duration);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ui,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    ChatListPerf.recordListBuild();
    final theme = context.watch<ThemeController>();
    final split = usesSplitLayout(context);
    final useSideTabs = chatFolderAxis(context, theme) == Axis.vertical;
    return glass.GlassPage(
      enableBackgroundSampling: false,
      child: Stack(
        key: _contextMenuHostKey,
        children: [
          ChatWallpaperLayer(
            child: glass.GlassBackdropGroup(
              child: NavoFixedChrome(
                header: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (split) _header() else _mobileTopChrome(),
                    SafeArea(
                      top: false,
                      bottom: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const NotificationAccountBanner(),
                          if (!isDesktopPlatform)
                            ValueListenableBuilder<bool>(
                              valueListenable: NotificationController
                                  .shared
                                  .showPermissionBanner,
                              builder: (context, show, _) => show
                                  ? const NotificationPermissionBanner()
                                  : const SizedBox.shrink(),
                            ),
                          if (split && !useSideTabs) _folderTabs(),
                        ],
                      ),
                    ),
                  ],
                ),
                body: SafeArea(
                  top: false,
                  bottom: false,
                  child: ListenableBuilder(
                    listenable: _model.structuralGeneration,
                    builder: (context, _) {
                      return ChangeNotifierProvider<ChatListViewModel>.value(
                        value: _model,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (useSideTabs) _folderTabs(axis: Axis.vertical),
                            Expanded(
                              key: const ValueKey('chat-folder-list'),
                              child: _chatList(),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          if (_ui.showPlusMenu) _plusMenuOverlay(),
          if (_contextMenu != null) _chatContextMenuOverlay(),
        ],
      ),
    );
  }

  late final Widget _horizontalFolderTabs = _buildFolderTabs(Axis.horizontal);
  late final Widget _verticalFolderTabs = _buildFolderTabs(Axis.vertical);

  Widget _folderTabs({
    Axis axis = Axis.horizontal,
    bool integratedTopChrome = false,
  }) => integratedTopChrome
      ? _buildFolderTabs(axis, integratedTopChrome: true)
      : axis == Axis.horizontal
      ? _horizontalFolderTabs
      : _verticalFolderTabs;

  Widget _buildFolderTabs(Axis axis, {bool integratedTopChrome = false}) {
    // 文件夹未读角标随模型 notify 更新（小范围重建，不影响列表体）。
    return ListenableBuilder(
      listenable: _model.folderPresentationGeneration,
      builder: (context, _) => ChatFolderTabs(
        filters: _model.filters,
        selected: _model.selectedFilter,
        onSelect: _selectFilter,
        onEditFolders: _openFolderManager,
        onLongPressFolder: _onFolderLongPress,
        axis: axis,
        integratedTopChrome: integratedTopChrome,
      ),
    );
  }

  Widget _mobileTopChrome() {
    // Match the Moments root: show the wallpaper directly behind the header.
    return RepaintBoundary(
      child: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(integratedTopChrome: true),
            _folderTabs(integratedTopChrome: true),
          ],
        ),
      ),
    );
  }

  void _openFolderManager() {
    NavoRouter.pushPage<void>(context, SettingsShell.chatFolders());
  }

  Future<void> _onFolderLongPress(ChatFilterOption filter) async {
    if (filter.isAll) {
      final action = await showAdaptiveSheet<String>(
        context: context,
        builder: (ctx) {
          final c = ctx.colors;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: AppIcon(
                    HeroAppIcons.checkDouble,
                    color: c.textPrimary,
                  ),
                  title: Text(
                    AppStrings.t(AppStringKeys.chatListMarkAllRead),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'markAllRead'),
                ),
                ListTile(
                  leading: AppIcon(HeroAppIcons.gear, color: c.textPrimary),
                  title: Text(
                    AppStrings.t(AppStringKeys.chatFoldersManageTitle),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'manage'),
                ),
              ],
            ),
          );
        },
      );
      if (!mounted || action == null) return;
      if (action == 'markAllRead') {
        _model.markAllRead();
        return;
      }
      if (action == 'manage') {
        _openFolderManager();
      }
      return;
    }

    final id = filter.folderId;
    if (id == null) {
      _openFolderManager();
      return;
    }
    final action = await showAdaptiveSheet<String>(
      context: context,
      builder: (ctx) {
        final c = ctx.colors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: AppIcon(
                  HeroAppIcons.checkDouble,
                  color: c.textPrimary,
                ),
                title: Text(
                  AppStrings.t(AppStringKeys.chatListMarkAllRead),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(ctx, 'markFolderRead'),
              ),
              ListTile(
                title: Text(
                  AppStrings.t(AppStringKeys.chatFoldersEditTitle),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
              ListTile(
                title: Text(
                  AppStrings.t(AppStringKeys.chatFoldersManageTitle),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(ctx, 'manage'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'markFolderRead') {
      unawaited(_model.markReadInFilter(filter));
      return;
    }
    if (action == 'manage') {
      _openFolderManager();
      return;
    }
    await NavoRouter.pushPage<void>(
      context,
      ChatFolderEditorView(folderId: id),
    );
  }

  // MARK: - Header

  /// Official DialogsActivity: ActionBar title becomes Waiting/Connecting/
  /// Updating / Connecting to proxy…; tap opens proxy only for connecting*.
  Widget _connectionAwareTitle(AppColors c) {
    return ListenableBuilder(
      listenable: ConnectionStatus.shared,
      builder: (context, _) {
        final status = ConnectionStatus.shared;
        final overlay = status.titleOverlay;
        final title = overlay ?? AppStringKeys.tabMessages.l10n(context);
        final text = Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: overlay == null
              ? AppTextStyle.pageTitle(context)
              : AppTextStyle.title(c.textPrimary),
        );
        if (overlay != null && status.overlayOpensProxy) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openProxySettings,
            child: text,
          );
        }
        return text;
      },
    );
  }

  Widget _header() => _buildHeader();

  Widget _buildHeader({bool integratedTopChrome = false}) {
    final c = context.colors;
    final top = MediaQuery.of(context).padding.top;
    // Only indent for traffic lights when this header itself is under them
    // (full-width mac layout). Split panes already clear the titlebar above.
    final desktop = isSplitChrome(context);
    final leading = (isMacDesktop && top > 0)
        ? desktopTrafficLightLeading
        : 0.0;
    final baseHeaderHeight = desktop
        ? AppMetric.splitPaneHeaderHeight
        : defaultTargetPlatform == TargetPlatform.android
        ? 48.0
        : AppMetric.navHeaderHeight;
    final headerHeight =
        !desktop && defaultTargetPlatform == TargetPlatform.android
        ? math.max(
            baseHeaderHeight,
            MediaQuery.textScalerOf(context).scale(AppTextSize.title) + 16,
          )
        : baseHeaderHeight;
    return NavoPageToolbar(
      height: headerHeight,
      padding: EdgeInsets.zero,
      child: SizedBox(
        height: headerHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 320px 和 380px 是桌面侧栏的两个默认最小宽度。这里压缩
            // 命中区域而非隐藏资源广场、搜索、代理和新建四个入口。
            final compactActions = constraints.maxWidth <= 380;
            final actionExtent = compactActions ? 40.0 : AppMetric.hitTarget;
            final hPad = compactActions ? AppSpacing.xs : AppSpacing.xxl;
            final actions = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: AppStrings.t(AppStringKeys.resourcePlazaTitle),
                  child: Semantics(
                    button: true,
                    label: AppStrings.t(AppStringKeys.resourcePlazaTitle),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _openPlaza,
                      child: SizedBox(
                        width: actionExtent,
                        height: actionExtent,
                        child: Center(
                          child: AppIcon(
                            HeroAppIcons.objectGroup,
                            size: 20,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                DownloadIndicatorButton(
                  onTap: _openDownloads,
                  compact: compactActions,
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openSearch,
                  child: SizedBox(
                    width: actionExtent,
                    height: actionExtent,
                    child: AppIcon(
                      HeroAppIcons.magnifyingGlass,
                      size: AppIconSize.toolbar,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                ProxyConnectionButton(
                  onTap: _openProxySettings,
                  proxyEnabled: _ui.proxyEnabled,
                  compact: compactActions,
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _ui.setShowPlusMenu(true);
                  }),
                  child: SizedBox(
                    width: actionExtent,
                    height: actionExtent,
                    child: AppIcon(
                      HeroAppIcons.plus,
                      size: AppIconSize.add,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            );
            return Padding(
              padding: EdgeInsets.fromLTRB(math.max(hPad, leading), 0, hPad, 0),
              child: Row(
                children: [
                  AccountMenuAvatar(title: _meName, photo: _mePhoto),
                  SizedBox(
                    width: compactActions ? AppSpacing.sm : AppSpacing.md,
                  ),
                  Expanded(child: _connectionAwareTitle(c)),
                  if (integratedTopChrome)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: surfaceFill(context, alpha: 0.24),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: actions,
                      ),
                    )
                  else
                    actions,
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // MARK: - List

  Widget _chatList() {
    return LayoutBuilder(
      builder: (context, geo) {
        final theme = context.watch<ThemeController>();
        final rowH = theme.rowHeight;
        final listPadding = EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom,
        );
        final visibleRows = math.max(1, (geo.maxHeight / rowH).ceil());
        final decoyMode = context.watch<AppLockController>().decoyMode;
        final chats = decoyMode ? const <ChatSummary>[] : _visibleChats(theme);
        final topArchive =
            !decoyMode &&
            !theme.hideArchivedChats &&
            _model.isAllFilter &&
            _visibleArchivedChats(theme).isNotEmpty;
        if (!topArchive &&
            !decoyMode &&
            chats.isEmpty &&
            _model.isInitialLoading) {
          return ListView.builder(
            padding: listPadding,
            itemCount: visibleRows,
            itemBuilder: (context, i) => const ChatRowSkeleton(),
          );
        }
        if (!topArchive && chats.isEmpty) {
          return ListView(
            padding: listPadding,
            children: [
              SizedBox(
                height: math.max(180, geo.maxHeight),
                child: _emptyChatList(),
              ),
            ],
          );
        }
        final itemCount = chats.length + (topArchive ? 1 : 0);
        // 稳定行 key：排序/插入变化时 ListView 按 chat.id 复用行 State
        // （已展开侧滑、hover 等不串行），而不是按 index 错位重建。
        final rowIndexByChatId = <int, int>{};
        for (var i = 0; i < chats.length; i++) {
          rowIndexByChatId[chats[i].id] = i + (topArchive ? 1 : 0);
        }
        final list = ListView.builder(
          controller: _scrollController,
          padding: listPadding,
          itemCount: itemCount,
          findChildIndexCallback: (key) {
            final k = key;
            if (k is ValueKey<int>) return rowIndexByChatId[k.value];
            return null;
          },
          itemBuilder: (context, index) =>
              _chatListItem(index: index, chats: chats, topArchive: topArchive),
        );
        return Scrollbar(
          controller: _scrollController,
          thumbVisibility: isDesktopPlatform,
          child: list,
        );
      },
    );
  }

  Widget _chatListItem({
    required int index,
    required List<ChatSummary> chats,
    required bool topArchive,
  }) {
    final inset = chatListDividerLeadingInset(
      context.watch<ThemeController>().avatarSize,
    );
    final divider = InsetDivider(leadingInset: inset);

    var chatIndex = index;
    if (topArchive) {
      if (chatIndex == 0) {
        return RepaintBoundary(
          key: const ValueKey('chat-list-assistant'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _assistantRow(),
              if (chats.isNotEmpty &&
                  !context.read<ThemeController>().archiveCollapsed)
                divider,
            ],
          ),
        );
      }
      chatIndex -= 1;
    }
    final isLast = chatIndex == chats.length - 1;
    // RepaintBoundary 把单行隔离成独立绘制层：行内容未变化时不触发整表重绘。
    return MotionCue(
      key: ValueKey<int>(chats[chatIndex].id),
      kind: MotionKind.move,
      event: index,
      enabled:
          _scrollController.hasClients &&
          !_scrollController.position.isScrollingNotifier.value &&
          _ui.openSwipeChat == null,
      distance: context.read<ThemeController>().rowHeight + AppMetric.divider,
      child: RepaintBoundary(
        child: BranchRow(
          index: index,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [_swipeRow(chats[chatIndex]), if (!isLast) divider],
          ),
        ),
      ),
    );
  }

  Widget _swipeRow(ChatSummary chat, {bool archived = false}) {
    final actions = _actionsForChat(chat, archived: archived);
    return ChatSwipeRow(
      rowId: chat.id,
      openRowId: _ui.openSwipeChat,
      onOpenChanged: _ui.setOpenSwipeChat,
      onTap: () => _openChat(chat),
      onSecondaryTapDown: (details) => _showChatContextMenu(
        chat,
        details.globalPosition,
        archived: archived,
      ),
      onLongPress: (details) => _showChatContextMenu(
        chat,
        details.globalPosition,
        archived: archived,
      ),
      actions: actions,
      child: ChatRowView(
        chat: chat,
        selected:
            (_keyboardHighlightedChatId ?? widget.selectedChatId) == chat.id,
        menuSelected: _contextMenuChatId == chat.id,
        archived: archived,
        listPinned: _model.isPinnedInCurrentList(chat, archived: archived),
        onClearUnread: () => _model.markRead(chat),
        onJoinSponsored: chat.isMtprotoProxySponsored
            ? () => unawaited(_model.joinSponsoredChat(chat))
            : null,
      ),
    );
  }

  List<SwipeActionItem> _actionsForChat(
    ChatSummary chat, {
    bool archived = false,
  }) {
    if (chat.isMtprotoProxySponsored) {
      return [
        SwipeActionItem(
          title: AppStringKeys.chatListProxySponsorJoin,
          color: context.colors.action,
          onTap: () => unawaited(_model.joinSponsoredChat(chat)),
        ),
        SwipeActionItem(
          title: AppStringKeys.chatListMarkUnread,
          color: context.colors.warning,
          onTap: () => _model.markUnread(chat),
        ),
      ];
    }
    final hasUnread =
        chat.unreadCount > 0 ||
        chat.isMarkedUnread ||
        chat.unreadMentionCount > 0 ||
        chat.unreadReactionCount > 0;
    return [
      SwipeActionItem(
        title: _model.isPinnedInCurrentList(chat, archived: archived)
            ? AppStringKeys.chatListUnpin
            : AppStringKeys.chatInfoPin,
        color: context.colors.action,
        onTap: () => _model.togglePin(chat, archived: archived),
      ),
      SwipeActionItem(
        title: hasUnread
            ? AppStringKeys.chatListMarkRead
            : AppStringKeys.chatListMarkUnread,
        color: context.colors.warning,
        onTap: () =>
            hasUnread ? _model.markRead(chat) : _model.markUnread(chat),
      ),
      if (!chat.isSavedMessages)
        SwipeActionItem(
          title: AppStringKeys.chatDelete,
          color: context.colors.danger,
          onTap: () => _confirmDeleteChat(chat),
        ),
    ];
  }

  List<ChatContextMenuEntry> _contextMenuEntriesForChat(
    ChatSummary chat, {
    bool archived = false,
  }) {
    if (chat.isMtprotoProxySponsored) {
      return [
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListProxySponsorJoin,
          icon: HeroAppIcons.plus,
          onTap: () => unawaited(_model.joinSponsoredChat(chat)),
        ),
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListMarkUnread,
          icon: HeroAppIcons.message,
          onTap: () => _model.markUnread(chat),
        ),
      ];
    }

    final hasUnread =
        chat.unreadCount > 0 ||
        chat.isMarkedUnread ||
        chat.unreadMentionCount > 0 ||
        chat.unreadReactionCount > 0;
    final folders = _model.filters.where((f) => f.folderId != null).toList();
    return [
      ChatContextMenuEntry.action(
        title: _model.isPinnedInCurrentList(chat, archived: archived)
            ? AppStringKeys.chatListUnpin
            : AppStringKeys.chatInfoPin,
        icon: HeroAppIcons.thumbtack,
        onTap: () => _model.togglePin(chat, archived: archived),
      ),
      if (chat.isMuted)
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatUnmute,
          icon: HeroAppIcons.bell,
          onTap: () => unawaited(_model.setMutedFor(chat, 0)),
        )
      else
        const ChatContextMenuEntry.action(
          id: 'mute',
          title: AppStringKeys.chatListMute,
          icon: HeroAppIcons.bellSlash,
          hasSubmenu: true,
        ),
      ChatContextMenuEntry.action(
        title: hasUnread
            ? AppStringKeys.chatListMarkRead
            : AppStringKeys.chatListMarkUnread,
        icon: HeroAppIcons.message,
        onTap: () =>
            hasUnread ? _model.markRead(chat) : _model.markUnread(chat),
      ),
      const ChatContextMenuEntry.divider(),
      if (!chat.isSavedMessages)
        ChatContextMenuEntry.action(
          title: archived
              ? AppStringKeys.chatListUnarchive
              : AppStringKeys.chatListArchive,
          icon: HeroAppIcons.inbox,
          onTap: () => unawaited(_model.setArchived(chat, !archived)),
        ),
      if (folders.isNotEmpty)
        const ChatContextMenuEntry.action(
          id: 'folder',
          title: AppStringKeys.chatListAddToFolder,
          icon: HeroAppIcons.folder,
          hasSubmenu: true,
        ),
      if (!chat.isSavedMessages) ...[
        const ChatContextMenuEntry.divider(),
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatInfoClearHistory,
          icon: HeroAppIcons.circleXmark,
          onTap: () => unawaited(_confirmClearHistory(chat)),
        ),
        ChatContextMenuEntry.action(
          title: switch (chat.kind) {
            ChatKind.group => AppStringKeys.chatInfoLeaveGroup,
            ChatKind.channel => AppStringKeys.topicChatLeaveChannel,
            _ => AppStringKeys.chatListDeleteChat,
          },
          icon: HeroAppIcons.trash,
          destructive: true,
          onTap: () => _confirmDeleteChat(chat),
        ),
      ],
    ];
  }

  List<ChatContextMenuEntry> _submenuFor(
    ChatSummary chat,
    ChatContextMenuEntry entry,
  ) {
    if (entry.id == 'mute') {
      return [
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListMuteFor1Hour,
          icon: HeroAppIcons.clock,
          onTap: () => unawaited(_model.setMutedFor(chat, 3600)),
        ),
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListMuteFor8Hours,
          icon: HeroAppIcons.clock,
          onTap: () => unawaited(_model.setMutedFor(chat, 8 * 3600)),
        ),
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListMuteFor2Days,
          icon: HeroAppIcons.clock,
          onTap: () => unawaited(_model.setMutedFor(chat, 2 * 24 * 3600)),
        ),
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatListMuteForever,
          icon: HeroAppIcons.bellSlash,
          onTap: () => unawaited(_model.setMutedFor(chat, 2147483647)),
        ),
      ];
    }
    if (entry.id == 'folder') {
      return [
        for (final folder in _model.filters)
          if (folder.folderId != null)
            ChatContextMenuEntry.action(
              title: folder.title,
              icon: HeroAppIcons.folder,
              selected: _model.isChatInFolder(chat.id, folder.folderId!),
              onTap: () {
                final id = folder.folderId!;
                final include = !_model.isChatInFolder(chat.id, id);
                unawaited(_model.setChatInFolder(chat, id, include: include));
              },
            ),
      ];
    }
    return const [];
  }

  void _showChatContextMenu(
    ChatSummary chat,
    Offset globalPosition, {
    bool archived = false,
  }) {
    setState(() {
      _ui.setOpenSwipeChat(null);
      _ui.setShowPlusMenu(false);
      _contextMenu = _ChatContextMenu(
        chat: chat,
        position: globalPosition,
        archived: archived,
        entries: _contextMenuEntriesForChat(chat, archived: archived),
      );
    });
  }

  Widget _chatContextMenuOverlay() {
    final menu = _contextMenu!;
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hostBox =
              _contextMenuHostKey.currentContext?.findRenderObject()
                  as RenderBox?;
          final localPosition = hostBox != null && hostBox.attached
              ? hostBox.globalToLocal(menu.position)
              : menu.position;
          return ChatListContextMenuOverlay(
            position: localPosition,
            entries: menu.entries,
            onDismiss: () => setState(() => _contextMenu = null),
            submenuBuilder: (entry) => _submenuFor(menu.chat, entry),
          );
        },
      ),
    );
  }

  Future<void> _confirmClearHistory(ChatSummary chat) async {
    final revoke = await showClearHistoryConfirm(
      context,
      canRevokeForBoth: canRevokeChatHistoryForBoth(chat),
    );
    if (!mounted || revoke == null) return;
    try {
      await _model.clearHistory(chat, revoke: revoke);
    } catch (error) {
      if (!mounted) return;
      final message = error is TdError ? error.message : error.toString();
      showToast(
        context,
        message.trim().isEmpty ? AppStringKeys.chatInfoClearHistory : message,
      );
    }
  }

  Future<void> _confirmDeleteChat(ChatSummary chat) async {
    final isGroup = chat.kind == ChatKind.group;
    final isChannel = chat.kind == ChatKind.channel;
    final isSecret = chat.kind == ChatKind.secret;
    final title = _chatDisplayTitle(chat);
    final confirmed = await confirmDialog(
      context,
      title: isSecret
          ? AppStringKeys.secretChatDelete
          : isChannel
          ? AppStringKeys.topicChatLeaveChannel
          : isGroup
          ? AppStringKeys.chatInfoLeaveGroup
          : AppStringKeys.chatListDeleteChatQuestion,
      message: isSecret
          ? AppStrings.t(AppStringKeys.secretChatDeleteConfirm)
          : isChannel || isGroup
          ? AppStrings.t(
              AppStringKeys.chatListLeaveAndDeleteGroupConfirmation,
              {'value1': title},
            )
          : AppStrings.t(AppStringKeys.chatInfoClearHistoryDescription),
      confirmText: isSecret
          ? AppStringKeys.secretChatDelete
          : isChannel
          ? AppStringKeys.topicChatLeaveChannel
          : isGroup
          ? AppStringKeys.chatInfoLeaveGroup
          : AppStringKeys.chatListDeleteChat,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    try {
      if (isGroup || isChannel) {
        await _model.leaveAndDeleteChat(chat);
      } else {
        await _model.deleteChat(chat);
      }
    } catch (error) {
      if (!mounted) return;
      final message = error is TdError ? error.message : error.toString();
      showToast(
        context,
        message.trim().isEmpty ? AppStringKeys.chatDelete : message,
      );
    }
  }

  Widget _assistantRow() => Selector<ChatListViewModel, int>(
    selector: (_, model) => model.archiveRevision,
    builder: (context, _, _) => _archiveEntry(context),
  );

  Widget _archiveEntry(BuildContext context) {
    final archived = _visibleArchivedChats(context.read<ThemeController>());
    return ArchiveListEntry(
      archived: archived,
      openRowId: _ui.openSwipeChat,
      onOpenChanged: _ui.setOpenSwipeChat,
      onClearUnread: () {
        for (final chat in archived) {
          _model.markRead(chat);
        }
      },
      onTap: () => unawaited(
        NavoRouter.pushPage<void>(
          context,
          ArchivedChatsView(
            chats: archived,
            model: _model,
            onOpenChat: _openChat,
          ),
        ),
      ),
    );
  }

  // MARK: - "+" dropdown

  Widget _plusMenuOverlay() {
    final top = MediaQuery.of(context).padding.top + 48;
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _ui.setShowPlusMenu(false),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.12)),
            ),
          ),
          Positioned(
            top: top,
            right: 10,
            child: PlusMenu(onSelect: _selectPlusMenuItem),
          ),
        ],
      ),
    );
  }

  Widget _emptyChatList() {
    return const EmptyState(
      title: AppStringKeys.chatListNoChats,
      icon: HeroAppIcons.message,
      compact: true,
    );
  }
}

/// Reference-style "+" dropdown of create actions.
class PlusMenu extends StatelessWidget {
  const PlusMenu({super.key, required this.onSelect});
  final ValueChanged<String> onSelect;

  static const _items = [
    (HeroAppIcons.users, AppStringKeys.chatListCreateGroup),
    (HeroAppIcons.towerBroadcast, AppStringKeys.chatListCreateChannel),
    (HeroAppIcons.userPlus, AppStringKeys.chatListAddFriendOrGroup),
    (HeroAppIcons.paperPlane, 'broadcastTitle'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: Colors.transparent,
      child: glassSurface(
        semantic: GlassSemantic.overlay,
        blur: GlassBlur.thick,
        showShadow: true,
        width: AppMetric.menuWidth,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in _items)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(item.$2),
                child: SizedBox(
                  height: AppMetric.menuRowHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxl,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: AppMetric.menuIconSlot,
                          child: Icon(
                            item.$1.data,
                            size: AppIconSize.lg + 1,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xl),
                        Expanded(
                          child: Text(
                            item.$2.l10n(context),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(c.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// MARK: - custom swipe row

class ArchiveListEntry extends StatelessWidget {
  const ArchiveListEntry({
    super.key,
    required this.archived,
    required this.openRowId,
    required this.onOpenChanged,
    required this.onTap,
    required this.onClearUnread,
  });
  final List<ChatSummary> archived;
  final int? openRowId;
  final ValueChanged<int?> onOpenChanged;
  final VoidCallback onTap;
  final VoidCallback onClearUnread;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final collapsed = theme.archiveCollapsed;
    final action = collapsed
        ? AppStringKeys.archiveExpand
        : AppStringKeys.archiveCollapse;
    void toggle() {
      onOpenChanged(null);
      theme.archiveCollapsed = !collapsed;
    }

    Future<void> menu(Offset point) async {
      onOpenChanged(null);
      final overlay =
          Overlay.of(context, rootOverlay: true).context.findRenderObject()
              as RenderBox;
      final result = await showGlassPopupMenu<bool>(
        context: context,
        position: RelativeRect.fromRect(
          overlay.globalToLocal(point) & Size.zero,
          Offset.zero & overlay.size,
        ),
        menuWidth: GroupAssistantRow.touchLayout ? 208 : 168,
        items: [
          NavoMenuItem<bool>(
            value: true,
            title: AppStrings.t(action),
            icon: AppIcon(
              collapsed ? HeroAppIcons.expand : HeroAppIcons.collapse,
              size: 18,
            ),
          ),
        ],
      );
      if (context.mounted && result == true) toggle();
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ChatSwipeRow(
        rowId: 0, // TDLib chat ids are nonzero.
        openRowId: openRowId,
        onOpenChanged: onOpenChanged,
        onTap: onTap,
        onSecondaryTapDown: (details) => menu(details.globalPosition),
        onLongPress: (details) => menu(details.globalPosition),
        actions: [
          SwipeActionItem(
            title: action,
            color: context.colors.action,
            onTap: toggle,
          ),
        ],
        child: GroupAssistantRow(
          archived: archived,
          onClearUnread: onClearUnread,
        ),
      ),
    );
  }
}

class SwipeActionItem {
  SwipeActionItem({
    required this.title,
    required this.color,
    required this.onTap,
  });
  final String title;
  final Color color;
  final VoidCallback onTap;
}

/// Wraps a chat row so a left-swipe reveals flush, full-height action blocks.
/// Only one row stays open at a time, coordinated through [openRowId].
class ChatSwipeRow extends StatefulWidget {
  const ChatSwipeRow({
    super.key,
    required this.rowId,
    required this.openRowId,
    required this.onOpenChanged,
    required this.actions,
    required this.onTap,
    required this.child,
    this.onSecondaryTapDown,
    this.onLongPress,
  });

  final int rowId;
  final int? openRowId;
  final ValueChanged<int?> onOpenChanged;
  final List<SwipeActionItem> actions;
  final VoidCallback onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final GestureLongPressStartCallback? onLongPress;
  final Widget child;

  @override
  State<ChatSwipeRow> createState() => _ChatSwipeRowState();
}

class _ChatSwipeRowState extends State<ChatSwipeRow>
    with SingleTickerProviderStateMixin {
  static const double _buttonWidth = 80;
  // Created eagerly in initState so the Ticker is bound while the context is
  // active — a lazy `late` initializer would run on first access in dispose()
  // (for never-swiped rows) and crash on a deactivated-ancestor TickerMode lookup.
  late final AnimationController _controller;
  double get _offset => _controller.value;
  double? _target;
  bool _longPressHighlighted = false;
  bool _dragging = false;

  double get _totalWidth {
    final n = widget.actions.length;
    if (n <= 0) return 0;
    return n * _buttonWidth + (n - 1) * AppMetric.divider;
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.openRowId == widget.rowId ? -_totalWidth : 0,
    );
  }

  @override
  void didUpdateWidget(ChatSwipeRow old) {
    super.didUpdateWidget(old);
    if (widget.actions.isEmpty || old.rowId != widget.rowId) {
      _dragging = false;
      _controller.value = widget.openRowId == widget.rowId ? -_totalWidth : 0;
      return;
    }
    if (_dragging) return;
    if (widget.openRowId != widget.rowId) {
      if (_offset != 0 || _controller.isAnimating) _animateTo(0);
    } else if (old.actions.length != widget.actions.length) {
      _animateTo(-_totalWidth);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    // Unrelated chat updates must not restart a running close animation.
    if (_controller.isAnimating && _target == target) return;
    _target = target;
    if (_offset == target || AppMotion.reduced(context)) {
      _controller.value = target;
      return;
    }
    _controller.animateTo(
      target,
      duration: AppDuration.pageTransition,
      curve: AppMotion.enter,
    );
  }

  void _cancelDrag() {
    if (!_dragging) return;
    _dragging = false;
    _animateTo(widget.openRowId == widget.rowId ? -_totalWidth : 0);
  }

  double _rubberBandOffset(double value) {
    if (value >= -_totalWidth && value <= 0) return value;
    if (value < -_totalWidth) {
      final extra = -value - _totalWidth;
      return -_totalWidth - extra * 0.28;
    }
    return value * 0.28;
  }

  void _close() {
    _animateTo(0);
    if (widget.openRowId == widget.rowId) widget.onOpenChanged(null);
  }

  Widget _actionRail(BuildContext context) => Positioned.fill(
    child: Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: SizedBox(
          width: _totalWidth,
          child: glassSurface(
            semantic: GlassSemantic.control,
            // Swipe rail moves with the finger — live blur ghosts.
            enableBlur: false,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Row(
              children: [
                for (var index = 0; index < widget.actions.length; index++) ...[
                  if (index > 0)
                    VerticalDivider(
                      width: AppMetric.divider,
                      thickness: AppMetric.divider,
                      color: surfaceBorder(context),
                    ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      widget.actions[index].onTap();
                      if (!mounted) return;
                      _controller.value = 0;
                      if (widget.openRowId == widget.rowId) {
                        widget.onOpenChanged(null);
                      }
                    },
                    child: SizedBox(
                      width: _buttonWidth,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(
                            width: _buttonWidth,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: widget.actions[index].color
                                        .withValues(alpha: 0.8),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  widget.actions[index].title.l10n(context),
                                  textAlign: TextAlign.center,
                                  style: AppTextStyle.caption(
                                    context.colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Mount the rail only while exposed. Reuse both subtrees across drag frames.
    final rail = Builder(builder: _actionRail);
    return ClipRect(
      child: AnimatedBuilder(
        animation: _controller,
        child: Listener(
          onPointerCancel: (event) {
            if (event.kind == PointerDeviceKind.touch) _cancelDrag();
          },
          child: GestureDetector(
            supportedDevices: const {PointerDeviceKind.touch},
            onHorizontalDragCancel: _cancelDrag,
            onHorizontalDragStart: widget.actions.isEmpty
                ? null
                : (_) {
                    _dragging = true;
                    _controller.stop();
                  },
            onHorizontalDragUpdate: widget.actions.isEmpty
                ? null
                : (d) {
                    if (_dragging) {
                      _controller.value = _rubberBandOffset(
                        _offset + d.delta.dx,
                      );
                    }
                  },
            onHorizontalDragEnd: widget.actions.isEmpty
                ? null
                : (d) {
                    if (!_dragging) return;
                    _dragging = false;
                    final vx = d.primaryVelocity ?? 0;
                    if (vx < -520 ||
                        (vx <= 360 && _offset < -_totalWidth * 0.38)) {
                      _animateTo(-_totalWidth);
                      widget.onOpenChanged(widget.rowId);
                    } else {
                      _animateTo(0);
                      if (widget.openRowId == widget.rowId) {
                        widget.onOpenChanged(null);
                      }
                    }
                  },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _offset != 0 ? _close() : widget.onTap(),
              onSecondaryTapDown: widget.onSecondaryTapDown,
              onLongPressStart: (details) {
                setState(() => _longPressHighlighted = true);
                widget.onLongPress?.call(details);
              },
              onLongPressEnd: (_) =>
                  setState(() => _longPressHighlighted = false),
              onLongPressCancel: () =>
                  setState(() => _longPressHighlighted = false),
              child: Stack(
                children: [
                  widget.child,
                  if (_longPressHighlighted)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        builder: (context, child) {
          final showActions = _offset.abs() > .5;
          return Stack(
            children: [
              if (showActions) rail,
              Transform.translate(
                offset: Offset(_offset, 0),
                child: ColoredBox(
                  color: showActions
                      ? context.colors.background
                      : Colors.transparent,
                  child: child!,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ChatContextMenu {
  const _ChatContextMenu({
    required this.chat,
    required this.position,
    required this.entries,
    this.archived = false,
  });

  final ChatSummary chat;
  final Offset position;
  final List<ChatContextMenuEntry> entries;
  final bool archived;
}

/// Keep the highlighted conversation visible without re-anchoring the list.
double? chatRevealOffset({
  required double rowTop,
  required double rowHeight,
  required ScrollMetrics metrics,
  required double bottomInset,
}) {
  final available = math.max(
    rowHeight,
    metrics.viewportDimension - bottomInset,
  );
  final bottomOffset = rowTop - (available - rowHeight);
  final target = metrics.pixels
      .clamp(bottomOffset, rowTop)
      .clamp(metrics.minScrollExtent, metrics.maxScrollExtent);
  return (metrics.pixels - target).abs() < .01 ? null : target;
}
