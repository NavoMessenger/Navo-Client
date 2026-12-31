import 'package:Kelivo/navo/ai_device_check.dart';
import '../ai/telegram/sources.dart';
import '../ai/telegram/reply_editor.dart';
import '../ai/telegram/settings.dart';
import '../ai/telegram/rules.dart';
import '../ai/telegram/preferences.dart';
import '../chat_tools/tools_ui.dart' as ct;
import 'poll_composer_view.dart';
import '../miniapp/telegram_invoice_checkout.dart';
import '../boost/chat_boost_view.dart';
import '../app/transition_idle_work.dart';
//
//  chat_view.dart
//
//  The conversation screen. A gray canvas hosting a scrolling transcript of
//  bubbles, time separators and system banners, with a flat header and a pinned
//  input bar. Backed by ChatViewModel. Port of the Swift `ChatView`.
//

import '../components/modern_ui.dart';
import '../components/navo_drag_feedback.dart';
import 'dart:async';

import 'bot_description_card.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/measure_size.dart';
import 'package:navo/components/scroll_edge_frost.dart';
import 'package:navo/components/scroll_under_chrome.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ads/ad_config.dart';
import '../ads/bot_chat_banner.dart';
import '../ads/channel_native_ad_card.dart';
import '../ads/channel_native_ad_loader.dart';
import '../ads/interstitial_lifecycle.dart';
import '../ads/owner_ad_api.dart';
import '../ads/owner_ad_card.dart';
import '../ads/owner_ad_carousel.dart';
import '../ads/owner_ad_controller.dart';
import '../ads/owner_ad_creative.dart';
import '../ai/briefing/briefing_sheet.dart';
import '../ai/drafts/drafts_sheet.dart';
import '../ai/memory/memory_card.dart';
import '../ai/memory/memory_store.dart';
import '../ai/semantic/semantic_search.dart';
import '../ai/smart_reply/smart_reply_controller.dart';
import '../app/navo_router.dart';
import '../notifications/notification_open_intent.dart';
import '../notifications/notification_viewport.dart';
import '../app/independent_window_coordinator.dart';
import '../app/performance_watchdog.dart';
import '../app/video_player_host.dart';
import '../app/visual_activity.dart';
import '../app/video_split_controller.dart';
import '../bots/bot_edit_view.dart';
import '../call/call_manager.dart';
import '../call/call_entry_actions.dart';
import '../call/group/group_call_manager.dart';
import '../call/group/group_call_ui.dart';
import '../components/glass_popup_menu.dart';
import '../contacts/contact_edit_view.dart';
import '../contacts/create_group_view.dart';
import '../channels/forum_topic_browser_view.dart';
import '../channels/forum_topic_actions.dart';
import '../channels/forum_topic_controller.dart';
import '../channels/forum_topic_edit_sheet.dart';
import '../components/navo_control_style.dart';
import '../components/app_icons.dart';
import '../components/button_label_text.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/drawer_controller.dart' as dc;
import '../components/entity_name_line.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/viewport_visibility.dart';
import '../l10n/telegram_language_controller.dart';
import '../miniapp/mini_app_launcher.dart';
import '../games/game_page.dart';
import '../profile/profile_detail_view.dart';
import '../read_later/read_later_store.dart';
import '../platform/permission_settings_guide.dart';
import '../platform/export_local_file.dart';
import '../settings/app_lock_controller.dart';
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../settings/repeat_controller.dart';
import '../settings/translation_api.dart';
import '../settings/translation_controller.dart';
import '../settings/translation_settings_view.dart';
import '../summary/summary_controller.dart';
import '../summary/summary_sheet.dart';
import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/conversation_appearance.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'available_reactions.dart';
import 'auto_translate_chat_store.dart';
import 'chat_account_info_card.dart';
import 'chat_action_bar_strip.dart';
import 'chat_auto_delete_settings.dart';
import 'chat_folder_membership_view.dart';
import 'chat_gif_playback_coordinator.dart';
import 'chat_history_export.dart';
import 'chat_history_export_sheet.dart';
import 'conversation_appearance_picker.dart';
import 'chat_header_history_actions.dart';
import 'channel_management_view.dart';
import 'group_management_view.dart';
import 'chat_back_swipe_policy.dart';
import 'chat_info_view.dart';
import 'chat_input_bar.dart';
import 'chat_join_requests_view.dart';
import 'chat_message_navigation_scope.dart';
import 'chat_picker_view.dart';
import 'inline_emoji_playback_coordinator.dart';
import 'chat_scroll_overlays.dart';
import 'chat_search_view.dart';
import 'chat_selection_controller.dart';
import 'chat_view_ui_controller.dart';
import 'chat_view_model.dart';
import 'force_reply_dismissals.dart';
import 'chat_workspace.dart';
import 'channel_direct_messages.dart';
import 'composer_local_media.dart';
import 'desktop_chat_paste.dart';
import 'custom_emoji.dart';
import 'document_file_row.dart';
import 'emoji_store.dart';
import 'full_image_viewer.dart';
import 'inline_query_store.dart';
import 'link_handler.dart';
import 'login_url_handler.dart';
import 'media_album_layout.dart';
import 'media_save.dart';
import 'message_action_menu.dart';
import 'message_text_selection_sheet.dart';
import 'message_bubble.dart';
import 'message_bubble_chrome.dart';
import 'message_presentation.dart';
import 'message_metadata_updates.dart';
import 'message_report.dart';
import 'message_report_sheet.dart';
import 'service_message_row.dart';
import 'message_sender_header.dart';
import 'message_body_layout.dart';
import 'message_content_sections.dart';
import 'message_delete_options_sheet.dart';
import 'message_forward_header.dart';
import 'message_reaction_chip.dart';
import 'music_player_controller.dart';
import 'pinned_messages_view.dart';
import 'reply_quote_updates.dart';
import 'reply_quote_visibility.dart';
import 'stars_reaction_sheet.dart';
import 'sticker_set_detail_view.dart';
import 'sticker_item.dart';
import 'sticker_viewer.dart';
import 'swipe_reply.dart';
import 'telegram_link_parser.dart';
import 'topic_rail.dart';
import 'transcript_extent_cache.dart';
import 'conversation_bottom_mode_host.dart';
import 'conversation_session_controller.dart';
import 'anchored_transcript_viewport.dart';
import '../auth/account_store.dart';
import 'chat_initial_surface.dart';
import 'chat_open_trace.dart';
import 'video_player_view.dart';
import '../plus/plus_ad_prompt.dart';
import 'package:navo/components/navo_glass_components.dart';

part 'chat_header_menu.dart';

class _ChatAppearanceUpdate extends InheritedWidget {
  const _ChatAppearanceUpdate({required this.revision, required super.child});

  final int revision;

  @override
  bool updateShouldNotify(_ChatAppearanceUpdate oldWidget) =>
      revision != oldWidget.revision;
}

class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.chatId,
    required this.title,
    this.initialMessageId,
    this.messageThreadId,
    this.seedMessage,
    this.initialChat,
    this.showBackButton = true,
    this.headerHeight = AppMetric.splitPaneHeaderHeight,
    this.headerColor,
    this.showHeaderDivider = true,
    this.headerBottom,
    this.headerBottomHeight = 44,
    this.onOpenTopicMode,
    this.onBack,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
    this.modelFactory,
  });
  final int chatId;
  final String title;
  final int? initialMessageId;

  /// When set, this chat is shown as a comments/replies thread only.
  final int? messageThreadId;
  final ChatMessage? seedMessage;
  final ChatSummary? initialChat;
  final bool showBackButton;
  final double headerHeight;
  final Color? headerColor;
  final bool showHeaderDivider;
  final Widget? headerBottom;
  final double headerBottomHeight;
  final ValueChanged<int?>? onOpenTopicMode;
  final VoidCallback? onBack;

  /// DMs topic threads keep the sender name passed in [title] instead of
  /// replacing it with the direct-messages group title.
  final bool keepProvidedTitle;

  /// Marks this view as a channel direct messages topic thread, so history /
  /// sending use the monoforum APIs immediately (before supergroup flags load).
  final bool directMessagesTopic;

  /// Keeps a forum group in topic-browsing mode while no individual topic is
  /// selected.  This is distinct from [messageThreadId], which identifies a
  /// concrete topic conversation.
  /// Null means forum chats choose the official default (topic mode), while
  /// false is reserved for an explicit return to the flat messages view.
  final bool? forumTopicsMode;

  /// Preserves the sender/topic rail orientation when a topic opens a fresh
  /// ChatView route. Null keeps the platform default.
  final bool? topicRailVertical;

  /// Injectable session data owner for full-page integration tests.
  final ChatViewModel Function()? modelFactory;

  @override
  State<ChatView> createState() => _ChatScopeHostState();
}

class _ChatScopeHostState extends State<ChatView> {
  @override
  Widget build(BuildContext context) {
    final owner = context.select<AccountStore, (int, int)>(
      (accounts) => (
        accounts.activeSummary?.userId ?? 0,
        TdClient.shared.requestClientId,
      ),
    );
    final protected = context.select<AppLockController, bool>(
      (lock) => lock.locked || lock.decoyMode,
    );
    return ChatWorkspace(
      protected: protected,
      key: ValueKey((owner, widget.chatId, widget.messageThreadId)),
      child: MotionCue(
        initial: isDesktopPlatform && !widget.showBackButton,
        kind: MotionKind.pane,
        child: _ScopedChatView(widget, ValueKey((owner, widget.chatId))),
      ),
    );
  }
}

class _ScopedChatView extends ChatView {
  _ScopedChatView(ChatView configuration, Key key)
    : super(
        key: key,
        chatId: configuration.chatId,
        title: configuration.title,
        initialMessageId: configuration.initialMessageId,
        messageThreadId: configuration.messageThreadId,
        seedMessage: configuration.seedMessage,
        initialChat: configuration.initialChat,
        showBackButton: configuration.showBackButton,
        headerHeight: configuration.headerHeight,
        headerColor: configuration.headerColor,
        showHeaderDivider: configuration.showHeaderDivider,
        headerBottom: configuration.headerBottom,
        headerBottomHeight: configuration.headerBottomHeight,
        onOpenTopicMode: configuration.onOpenTopicMode,
        onBack: configuration.onBack,
        keepProvidedTitle: configuration.keepProvidedTitle,
        directMessagesTopic: configuration.directMessagesTopic,
        forumTopicsMode: configuration.forumTopicsMode,
        topicRailVertical: configuration.topicRailVertical,
        modelFactory: configuration.modelFactory,
      );
  @override
  State<ChatView> createState() => _ChatViewState();
}

/// 转录区专用的通知合并构建器：在 [coalesce] 返回 true 的窗口（首屏加载
/// 阶段）内，同一帧的多次 notify 合并为一次帧内重建（框架本身
/// 也会合并同帧 setState，这里显式保证跨帧突发也只每帧一次）；窗口结束
/// 后立即重建，不影响实时消息渲染。
class TranscriptCoalescedBuilder extends StatefulWidget {
  const TranscriptCoalescedBuilder({
    super.key,
    required this.listenable,
    required this.coalesce,
    required this.builder,
  });

  final Listenable listenable;
  final bool Function() coalesce;
  final WidgetBuilder builder;

  @override
  State<TranscriptCoalescedBuilder> createState() =>
      _TranscriptCoalescedBuilderState();
}

class _TranscriptCoalescedBuilderState
    extends State<TranscriptCoalescedBuilder> {
  int? _frame;

  void _cancelPending() {
    if (_frame != null) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(_frame!);
      _frame = null;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_onNotify);
  }

  @override
  void didUpdateWidget(covariant TranscriptCoalescedBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    // This widget is already rebuilding with the newest data.
    _cancelPending();
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onNotify);
      widget.listenable.addListener(_onNotify);
    }
  }

  @override
  void dispose() {
    _cancelPending();
    widget.listenable.removeListener(_onNotify);
    super.dispose();
  }

  void _onNotify() {
    if (!widget.coalesce()) {
      _cancelPending();
      if (mounted) setState(() {});
      return;
    }
    // Unlike addPostFrameCallback this also schedules a frame while idle.
    _frame ??= WidgetsBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _TranscriptEntry {
  _TranscriptEntry(
    this.messages, {
    required this.showDate,
    required this.showUnread,
    required int Function(int messageId) rowIdentity,
    bool albumRow = false,
  }) : isNativeAd = false,
       isAccountInfo = false,
       adSlot = -1,
       key = ValueKey(
         albumRow
             ? 'album-${messages.first.mediaAlbumId}'
             : 'message-${rowIdentity(messages.first.id)}',
       );

  _TranscriptEntry.nativeAd(this.adSlot)
    : messages = const [],
      showDate = false,
      showUnread = false,
      isNativeAd = true,
      isAccountInfo = false,
      key = ValueKey('native-ad-$adSlot');

  _TranscriptEntry.accountInfo()
    : messages = const [],
      showDate = false,
      showUnread = false,
      isNativeAd = false,
      isAccountInfo = true,
      adSlot = -1,
      key = const ValueKey('account-info');

  final List<ChatMessage> messages;
  final bool showDate;
  final bool showUnread;
  final bool isNativeAd;
  final bool isAccountInfo;
  final int adSlot;
  final Key key;

  ChatMessage get first => messages.first;
  bool get isImageGroup => !isNativeAd && !isAccountInfo && messages.length > 1;
}

class _ChatViewState extends State<ChatView>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  AnimationController? _themeBubbleMotion;
  bool _themeBubbleMotionEnabled = false;

  bool _headerMenuBusy = false;
  bool _exportingChatHistory = false;
  bool _changingChatHistory = false;

  late final int _accountSlot;
  final ChatViewUiController _ui = ChatViewUiController();
  final DesktopChatPasteController _desktopPaste = DesktopChatPasteController();
  final ChatGifPlaybackCoordinator _gifPlayback = ChatGifPlaybackCoordinator();
  final InlineEmojiPlaybackCoordinator _inlineEmojiPlayback =
      InlineEmojiPlaybackCoordinator();
  final Object _scrollPerformanceOwner = Object();
  Timer? _scrollDeferredWorkTimer;
  bool _scrollActivityActive = false;
  bool _appActive = true;
  List<ChatMessage>? _messageIndexSource;
  Map<int, int> _messageIndexById = const {};
  Map<int, ChatMessage> _messageById = const {};
  // [dispose] tears down the UI controller before calling super.dispose().
  // An in-flight initial scroll may complete in that tiny interval, when
  // [mounted] is still true but the controller can no longer notify.
  late final bool _openAtLatest;
  int? _initialMessageId;
  late final ChatViewModel _vm;
  late final NotificationViewport _notificationViewport;
  // Topic/message mode is chrome state, not a route identity.  Keeping it in
  // this State lets the transcript scope change without replacing the window.
  bool? _forumTopicsModeOverride;
  bool _autoOpenedForumTopic = false;
  late final AnchoredTranscriptScrollController _scroll;
  final _actionMenuHostKey = GlobalKey();

  /// Measured row heights → prefix-sum jumps (official index + offset).
  final TranscriptExtentCache _extentCache = TranscriptExtentCache();
  final ConversationSessionController _session =
      ConversationSessionController();
  final _anchoredViewportKey = GlobalKey<AnchoredTranscriptViewportState>();
  final Map<ConversationScope, (ConversationAnchor, int)> _topicViewports = {};
  (ConversationAnchor, int)? _pendingTopicViewport;
  int _threadSwitchGeneration = 0;
  ConversationScope get _viewportScope => ConversationScope(
    accountId: (context.read<AccountStore>().activeSummary?.userId ?? 0)
        .toString(),
    clientId: TdClient.shared.requestClientId,
    chatId: widget.chatId,
    kind: !_vm.isThreadMode
        ? ConversationKind.chat
        : _vm.isDirectMessagesTopic
        ? ConversationKind.direct
        : _vm.isForum
        ? ConversationKind.forum
        : ConversationKind.comments,
    topicId: _vm.messageThreadId ?? 0,
  );

  /// 本聊天专属的频道原生广告加载器：避免两个聊天共享同一 NativeAd
  /// 导致 AdWidget “already in the Widget tree” 崩溃。
  late final ChannelNativeAdLoader _channelAds = ChannelNativeAdLoader(
    widget.chatId,
  );

  /// 本聊天专属的 owner 自定义广告缓存/轮播。
  late final OwnerAdController _ownerAds = OwnerAdController(widget.chatId);
  BuildContext? _ownerAdModalContext;
  final Set<int> _dismissedOwnerFeedSlots = <int>{};
  bool get _ownerBannerDismissed => _ui.ownerBannerDismissed;
  set _ownerBannerDismissed(bool value) => _ui.setOwnerBannerDismissed(value);

  /// Brief flash after a successful jump (official highlightMessageId).
  int? get _highlightMessageId => _ui.highlightMessageId;
  set _highlightMessageId(int? value) => _ui.setHighlightMessageId(value);
  Timer? _highlightClearTimer;

  /// Most recent explicit target for the brief highlight decoration.
  int? _lastJumpTargetId;

  /// After tapping the pin bar, skip scroll→pin sync until the user scrolls.
  bool _suppressPinScrollSync = false;

  ChatMessage? _actionTarget;
  Rect? _actionRect; // global bounds of the long-pressed bubble
  MessageActionSource _actionSource = MessageActionSource.normal;
  String? _actionSelectedText;
  MessageActionPermissions? _actionPermissions;
  int _actionRequest = 0;
  MessageReportDraft? _reportSelectionDraft;
  bool _reportSubmitting = false;

  bool get _reactionExpanded => _ui.reactionExpanded;
  set _reactionExpanded(bool value) => _ui.setReactionExpanded(value);
  String get _reactionTab => _ui.reactionTab;
  set _reactionTab(String value) => _ui.setReactionTab(value);
  List<String> _quickReactionEmojis = List<String>.from(_defaultQuickReactions);
  List<String> _allReactionEmojis = List<String>.from(_defaultAllReactions);
  bool _allowCustomEmojiReactions = true;
  bool _paidReactionAvailable = false;

  /// 初始定位完成后才揭示消息内容（避免“本地页顶部闪现 → 瞬跳到目标”
  /// 的打开跳跃）；定位期间骨架屏继续覆盖。
  bool get _initialRevealed => _session.hasReadableContent;
  Timer? _skeletonDelayTimer;

  /// Only show a skeleton after a short grace period. Cached chats normally
  /// reveal directly, while genuinely slow history/positioning still gets a
  /// stable placeholder.
  bool get _skeletonVisible => _ui.skeletonVisible;
  set _skeletonVisible(bool value) => _ui.setSkeletonVisible(value);

  /// 首帧后立即挂载聊天 chrome；视觉效果保持用户选择的完整配置。

  /// 首帧转录布局完成标记。它用于定位和揭示顺序，不再等待路由动画完成。

  // kDebugMode-only 打开性能埋点。
  int _openTranscriptBumps = 0;
  int _openSlowFrames = 0;
  bool _transcriptBuildLogged = false;
  int? _firstBuildMicros;

  /// After unread open, user dragged the transcript — stop auto re-anchoring
  /// to「以下为新消息」(short-fill / open reposition / Phase-B).
  bool get _showJumpDown => _ui.showJumpDown;
  set _showJumpDown(bool value) => _ui.setShowJumpDown(value);

  /// 上次渲染的“剩余未读”徽标数：滚动跨过未读区消息时变化，触发重建。

  /// 剩余未读计算的记忆化指纹（像素桶 + 窗口长度 + 分隔线快照），
  /// 避免滚动/加载历史时逐帧 O(n) 重算导致卡顿。
  int _unreadBadgeMemoCount = 0;
  bool get _bannerDismissed => _ui.bannerDismissed;
  bool get _briefingBannerDismissed => _ui.briefingBannerDismissed;
  set _briefingBannerDismissed(bool value) =>
      _ui.setBriefingBannerDismissed(value);
  bool _smartReplyPromptScheduled = false;
  bool _postRevealWorkScheduled = false;
  Timer? _bannerTimer; // auto-hides the banner a few seconds after it appears
  Timer? _visibleReadTimer;
  Timer? _channelViewsReportTimer; // 频道可见区间上报防抖
  Timer? _autoTranslateScrollSettleTimer; // 自动翻译滚动停止防抖
  Timer? _messageWindowTrimTimer;
  bool _scrollDeferredWorkScheduled = false;

  /// 距顶部多远开始预取/提交更久历史：≥1.8 个视口高（下限 2000px），
  /// 快速上滑时网络往返与测量也能在到顶前完成。
  double get _olderLoadTriggerPx => math.max(
    2000,
    (_scroll.hasClients ? _scroll.position.viewportDimension : 0) * 1.8,
  );

  /// 距底部多远开始加载更新消息：≥1.6 个视口高（下限 1200px），
  /// 从历史位置向下滑时提前取回，到最新处不再停顿。
  double get _newerLoadTriggerPx => math.max(
    1200,
    (_scroll.hasClients ? _scroll.position.viewportDimension : 0) * 1.6,
  );
  int? _lastNewestMessageId;
  int _liveNewMessageCount = 0;

  late bool _dmTopicsVertical;
  bool _requestedForumRail = false;
  bool _topicLayoutEnabled = false;
  final ValueNotifier<int> _topicLayoutRevision = ValueNotifier<int>(0);

  /// 初始定位尚未完全落定（打开聊天后 ~0.5s 内的多轮 settle）。
  /// 期间禁止滚动触发加载/自动翻译，避免消息合并/气泡高度变化
  /// 打断定位补偿，造成“打开聊天乱跳”。
  bool get _openPositioning => _session.phase == ConversationPhase.positioning;

  /// 多选/文本选择共享状态：变更只通知依赖它的子树（header/动作条/行勾选），
  /// 不再整页 setState 重建转录。
  final ChatSelectionController _selection = ChatSelectionController();
  double _backSwipeDx = 0;
  double _backSwipeDy = 0;
  bool _backSwipePopping = false;
  bool get _draggingDesktopFiles => _ui.draggingDesktopFiles;
  set _draggingDesktopFiles(bool value) => _ui.setDraggingDesktopFiles(value);
  bool get _userDetachedFromBottom => !_session.followingLatest;
  VelocityTracker? _backSwipeVelocity;
  dc.TabBarVisibility? _tabBarVisibility;

  double _messageMediaMaxWidth([double? chatWidth]) {
    final width = chatWidth ?? MediaQuery.sizeOf(context).width;
    return chatMediaMaxWidth(width);
  }

  double _lastKeyboardInset = 0;

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final inset = View.of(context).viewInsets.bottom;
    if (inset == _lastKeyboardInset) return;
    _lastKeyboardInset = inset;
    PerformanceWatchdog.shared.markComposerInteraction(
      ComposerInteraction.keyboard,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appActive = isVisualForegroundLifecycle(
      WidgetsBinding.instance.lifecycleState,
    );
    _accountSlot = TdClient.shared.activeSlot;
    _forumTopicsModeOverride = widget.forumTopicsMode;
    _dmTopicsVertical = context.read<ThemeController>().topicRailVertical(
      _accountSlot,
      widget.chatId,
      fallback: widget.topicRailVertical ?? !isDesktopPlatform,
    );
    // A normal chat open must follow the current unread policy. Restoring an
    // old in-process viewport here made chats with no/very few unread messages
    // appear in the middle of history. Explicit links remain exact targets.
    _initialMessageId = widget.initialMessageId;
    _openAtLatest = context.read<ThemeController>().openChatsAtLatest;
    // Pin near the bottom until history arrives so we never flash the top of
    // an old local window. Precise unread / latest positioning runs after load.
    _scroll = AnchoredTranscriptScrollController();
    _vm =
        widget.modelFactory?.call() ??
        ChatViewModel(
          forceReplyDismissals: ForceReplyDismissals(
            context.read<AccountStore>().prefs,
          ),
          accountId: context
              .read<AccountStore>()
              .activeSummary
              ?.userId
              .toString(),
          chatId: widget.chatId,
          title: widget.title,
          markReadOnOpen: _openAtLatest,
          translationController: context.read<TranslationController>(),
          autoTranslateStore: context.read<AutoTranslateChatStore>(),
          initialMessageId: _initialMessageId,
          messageThreadId: widget.messageThreadId,
          seedMessage: widget.seedMessage,
          initialChat: widget.initialChat,
          keepProvidedTitle: widget.keepProvidedTitle,
          directMessagesTopic: widget.directMessagesTopic,
        );
    _vm.channelExposureIsCurrent = () =>
        mounted &&
        _canReadViewport &&
        _initialRevealed &&
        !_inOpenPhase &&
        _session.exposure != null &&
        _session.owns(_session.exposure!.version);
    _vm.channelExposureIds = () =>
        _session.exposure?.messageIds.toList() ?? const [];
    _notificationViewport = NotificationViewport(
      slot: TdClient.shared.activeSlot,
      chatId: widget.chatId,
      threadId: () => _vm.messageThreadId,
      visible: () =>
          _canReadViewport &&
          !AppLockController.shared.locked &&
          !AppLockController.shared.decoyMode,
      ready: () => _initialRevealed && !_inOpenPhase,
      seesMessage: (id) =>
          (_scrollLayoutReady && _isAtLoadedBottom()) ||
          (_session.exposure?.messageIds.contains(id) == true &&
              _session.owns(_session.exposure!.version)),
      cancel: () {
        if (mounted && _openPositioning) _session.userScrollStarted();
      },
      locate: (messageId) async {
        final landed = await _locateMessage(messageId);
        if (landed) return NotificationOpenResult.landedExactly;
        if (!mounted) return NotificationOpenResult.cancelled;
        if (_vm.isTargetUnavailable(messageId)) {
          return NotificationOpenResult.permanentlyUnavailable;
        }
        return _session.failure == ConversationFailure.unavailable
            ? NotificationOpenResult.permanentlyUnavailable
            : NotificationOpenResult.transientFailure;
      },
    );
    NotificationViewports.register(_notificationViewport);
    _session.dataSource = ConversationSessionDataSource(
      rowForMessage: (id) => _rowIdForMessage(_resolveLoadedMessageId(id)),
      loadMessage: (id, current) async {
        final loaded = await _vm.loadAroundMessage(id, canCommit: current);
        if (!current()) return ConversationLoadResult.cancelled;
        return loaded
            ? ConversationLoadResult.ready
            : _vm.isTargetUnavailable(id)
            ? ConversationLoadResult.unavailable
            : _vm.windowFailure;
      },
      loadLatest: (current) async {
        final loaded = await _vm.loadLatestHistory(canCommit: current);
        if (!current()) return ConversationLoadResult.cancelled;
        return loaded ? ConversationLoadResult.ready : _vm.windowFailure;
      },
      needsLatestWindow: () => _vm.hasNewerHistory || _vm.anchoredHistory,
      latestCommitted: () {
        _vm.clearAnchoredHistory(notify: false);
        _vm.clearUnreadDivider();
      },
    );
    _session.changeScope(_viewportScope);
    _session.addListener(_onSessionChanged);
    _syncJoinPreview();
    _vm.addListener(_onModel);
    _vm.outgoingThemeMotion.addListener(_animateOutgoingTheme);
    _ownerAds.addListener(_onOwnerAdsChanged);
    if (kDebugMode) {
      _vm.transcriptListenable.addListener(_onTranscriptBumpDebug);
      SchedulerBinding.instance.addTimingsCallback(_onFrameTimingsDebug);
    }
    _lastJumpTargetId = _initialMessageId;
    // Decoy PIN unlock: never load real history through any entry path.
    if (!AppLockController.shared.decoyMode) {
      _vm.onAppear();
    }
    // Header actions and composer do not depend on history. Make them part of
    // the first frame instead of mounting them through a follow-up rebuild.
    // Cached chats usually resolve in a few frames. Only mount the skeleton
    // when loading is perceptible, avoiding a flash and an animation ticker on
    // the common path.
    _skeletonDelayTimer = Timer(const Duration(milliseconds: 240), () {
      if (mounted && !_initialRevealed) _skeletonVisible = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retainTabBarSuppression();
      if (mounted &&
          _vm.isDirectMessagesGroup &&
          _vm.isAdministeredDirectMessagesGroup) {
        unawaited(_vm.loadDirectMessagesTopics());
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topicRailVertical != widget.topicRailVertical) {
      _dmTopicsVertical = context.read<ThemeController>().topicRailVertical(
        _accountSlot,
        widget.chatId,
        fallback: widget.topicRailVertical ?? !isDesktopPlatform,
      );
    }
    final threadChanged = oldWidget.messageThreadId != widget.messageThreadId;
    final targetChanged = oldWidget.initialMessageId != widget.initialMessageId;
    if (!threadChanged && !targetChanged) return;
    final thread = widget.messageThreadId;
    final target = widget.initialMessageId;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          widget.messageThreadId != thread ||
          widget.initialMessageId != target)
        return;
      if (threadChanged) await _switchThreadInPlace(thread);
      if (mounted && target != null && widget.initialMessageId == target) {
        unawaited(_locateMessage(target));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _retainTabBarSuppression() {
    if (!mounted) return;
    dc.TabBarVisibility? tabBarVisibility;
    try {
      tabBarVisibility = context.read<dc.TabBarVisibility>();
    } on ProviderNotFoundException {
      tabBarVisibility = null;
    }
    if (identical(_tabBarVisibility, tabBarVisibility)) return;
    _tabBarVisibility?.releaseChatSuppression();
    _tabBarVisibility = tabBarVisibility;
    _tabBarVisibility?.retainChatSuppression();
  }

  void _followOutgoingSend() {
    _vm.clearExpectOutgoingFollow();
    unawaited(_returnToLatest(outgoing: true));
  }

  bool get _inOpenPhase => !_session.hasReadableContent || _openPositioning;
  bool get _shouldAnchorUnread => !_openAtLatest && _vm.shouldAnchorUnread;

  void _onScroll() {
    if (!mounted || !_scroll.hasClients || !_initialRevealed) return;
    final pos = _scroll.position;
    _scheduleDeferredScrollWork();
    _scheduleVisibleReadUpdate();
    if (pos.extentBefore < _olderLoadTriggerPx) _scheduleOlderLoad();
    if (pos.extentAfter < _newerLoadTriggerPx && _vm.canLoadNewer)
      unawaited(_loadNewerFromScroll());
    _syncPinnedBarFromScroll();
    final show = !_isNearBottom(80) || _vm.hasNewerHistory;
    if (_showJumpDown != show) _showJumpDown = show;
  }

  void _scheduleDeferredScrollWork() {
    if (_scrollDeferredWorkScheduled) return;
    _scrollDeferredWorkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollDeferredWorkScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      if (!_scrollActivityActive) _scheduleChannelViewsReport();
      _syncAutoTranslateViewport();
      _autoTranslateScrollSettleTimer?.cancel();
      _autoTranslateScrollSettleTimer = Timer(
        const Duration(milliseconds: 150),
        () {
          if (!mounted || _scrollActivityActive) return;
          _syncAutoTranslateViewport();
          _vm.setAutoTranslateScrolling(false);
        },
      );
      _messageWindowTrimTimer?.cancel();
      if (_isNearBottom(80)) {
        _messageWindowTrimTimer = Timer(const Duration(milliseconds: 500), () {
          if (!mounted || !_isNearBottom(80)) return;
          if (_vm.trimLatestMessageWindow()) _vm.notifyTranscript();
        });
      }
    });
  }

  void _onTranscriptScrollActivity(bool active) {
    if (_scrollActivityActive == active) return;
    _scrollActivityActive = active;
    PerformanceWatchdog.shared.setChatScrolling(
      _scrollPerformanceOwner,
      active: active,
    );
    _scrollDeferredWorkTimer?.cancel();
    if (active) {
      // Scrolling only defers background work. Visible media keeps playing;
      // viewport visibility releases media when it actually leaves the screen.
      _vm.setAutoTranslateScrolling(true);
      _vm.setHistoryHydrationPaused(true);
      return;
    }
    _schedulePostScrollMaintenance();
  }

  void _schedulePostScrollMaintenance() {
    _scrollDeferredWorkTimer?.cancel();
    _scrollDeferredWorkTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted || !_appActive || _scrollActivityActive) return;
      _syncAutoTranslateViewport();
      _vm.setAutoTranslateScrolling(false);
      _vm.setHistoryHydrationPaused(false);
      _scheduleChannelViewsReport();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = isVisualForegroundLifecycle(state);
    if (state == AppLifecycleState.resumed && _vm.groupBoost.enabled) {
      unawaited(_vm.refreshGroupBoost());
    }
    // Shared clocks and decoder governors own lifecycle pausing. Preserve the
    // current visible grants so unlock resumes the same mounted resources.
    if (!_appActive) {
      _scrollDeferredWorkTimer?.cancel();
      _scrollActivityActive = false;
      PerformanceWatchdog.shared.setChatScrolling(
        _scrollPerformanceOwner,
        active: false,
      );
    } else if (!_scrollActivityActive) {
      _vm.retryVisibleReceipts();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scheduleVisibleReadUpdate();
        _scheduleChannelViewsReport();
      });
      _schedulePostScrollMaintenance();
    }
  }

  void _syncPinnedBarFromScroll() {
    if (_session.command == null) _suppressPinScrollSync = false;
    if (_suppressPinScrollSync || !_initialRevealed) return;
    final visible = _session.exposure?.messageIds;
    if (visible == null || visible.isEmpty || _vm.pinnedMessages.isEmpty)
      return;
    final top = visible.reduce(math.min);
    ChatMessage? closest;
    for (final pin in _vm.pinnedMessages) {
      if (pin.id <= top && (closest == null || pin.id > closest.id))
        closest = pin;
    }
    closest ??= _vm.pinnedMessages.reduce((a, b) => a.id < b.id ? a : b);
    if (closest.id != _vm.pinnedMessage?.id)
      _vm.selectPinnedMessage(closest.id);
  }

  bool get _scrollLayoutReady =>
      _scroll.hasClients && _scroll.position.hasContentDimensions;

  bool _isNearBottom([double threshold = 160]) {
    if (!_scrollLayoutReady) return true;
    final pos = _scroll.position;
    return pos.maxScrollExtent - pos.pixels <= threshold;
  }

  bool _isAtLoadedBottom([double threshold = 24]) {
    return !_vm.anchoredHistory &&
        !_vm.hasNewerHistory &&
        _isNearBottom(threshold);
  }

  // Edge prefetch and first-window top-up share the model's paging gate.
  void _scheduleOlderLoad() {
    if (!_vm.canLoadOlder || _openPositioning) return;
    unawaited(_vm.loadOlder());
  }

  Future<void> _loadNewerFromScroll() async {
    if (!_vm.canLoadNewer || _openPositioning) return;
    await _vm.loadNewer();
  }

  Future<void> _returnToLatest({bool outgoing = false}) async {
    final landed = await _session.requestLatest(outgoing: outgoing);
    if (landed) _liveNewMessageCount = 0;
  }

  bool get _canReadViewport =>
      mounted &&
      TickerMode.of(context) &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  void _scheduleVisibleReadUpdate({bool includeRegularMessages = true}) {
    if (!_canReadViewport || !_initialRevealed || _inOpenPhase) return;
    if (!_vm.initialLoaded) return;
    final visibleMessageIds = _session.exposure?.messageIds.toSet();
    final visibleMessages = visibleMessageIds == null
        ? const <ChatMessage>[]
        : [
            for (final id in visibleMessageIds)
              if (_indexedMessage(id) case final message?) message,
          ];
    final hasVisibleUnreadIncoming =
        includeRegularMessages &&
        visibleMessageIds != null &&
        visibleMessageIds.isNotEmpty &&
        visibleMessages.any(
          (message) =>
              !message.isOutgoing && message.id > _vm.activeLastReadInboxId,
        );
    // Mentions / reactions can remain after unreadCount hits 0 (e.g. reaction
    // on an already-read outgoing message). A newly appended incoming message
    // can also become visible before TDLib publishes its unread-count update,
    // so the read cursor must participate in this gate instead of relying only
    // on the aggregate counters.
    final hasVisibleCandidates = visibleMessages.any(
      (message) =>
          message.containsUnreadMention || message.unreadReactionCount > 0,
    );
    if (_vm.activeUnreadCount <= 0 &&
        _vm.unreadMentionCount <= 0 &&
        _vm.unreadReactionCount <= 0 &&
        !hasVisibleUnreadIncoming &&
        !hasVisibleCandidates) {
      return;
    }
    // Coalesce follow-up reads without postponing an already queued read.
    // Repeated transcript layouts must not keep unread badges alive forever.
    if (_visibleReadTimer?.isActive ?? false) return;
    _visibleReadTimer = Timer(const Duration(milliseconds: 80), () {
      _visibleReadTimer = null;
      if (!mounted) return;
      _markVisibleMessagesRead(includeRegularMessages: includeRegularMessages);
    });
  }

  void _markVisibleMessagesRead({bool includeRegularMessages = true}) {
    if (!_initialRevealed || !_canReadViewport || _inOpenPhase) return;
    if (!_vm.initialLoaded || !_scroll.hasClients || _vm.messages.isEmpty) {
      return;
    }
    final exposure = _session.exposure;
    if (exposure == null || !_session.owns(exposure.version)) return;
    unawaited(
      _vm
          .markExposedMessagesRead(
            exposure.messageIds,
            includeRegularMessages: includeRegularMessages,
          )
          .then((ok) {
            if (ok && mounted) _scheduleVisibleReadUpdate();
          }),
    );
    if (_isAtLoadedBottom() && _vm.activeUnreadCount == 0) {
      _liveNewMessageCount = 0;
    }
  }

  /// 频道滚动防抖：300ms 后按当前可见区间上报，触发 TDLib 拉取真实浏览数。
  void _scheduleChannelViewsReport() {
    if (!_vm.isChannel || !_vm.initialLoaded) return;
    _channelViewsReportTimer?.cancel();
    _channelViewsReportTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _reportVisibleChannelViews();
    });
  }

  /// 计算当前可见消息区间并交给 ViewModel 上报。
  void _reportVisibleChannelViews() {
    if (!_canReadViewport ||
        !_initialRevealed ||
        _openPositioning ||
        !_vm.isChannel ||
        !_vm.initialLoaded)
      return;
    if (!_scroll.hasClients || _vm.messages.isEmpty) return;
    final topIndex = _visibleMessageIndex(topEdge: true);
    final bottomIndex = _visibleMessageIndex(topEdge: false);
    _vm.updateChannelVisibleRange(topIndex, bottomIndex);
    _vm.reportChannelMessageViews(topIndex, bottomIndex);
  }

  /// 把当前可见消息区间同步给自动翻译队列；最近 150ms 内有滚动视为
  /// “滚动中”，暂停自动翻译，停止后由 settle timer / 重建后回调恢复。
  void _syncAutoTranslateViewport() {
    if (!_vm.initialLoaded || !_scrollLayoutReady || _vm.messages.isEmpty) {
      return;
    }
    final visible = _session.exposure?.messageIds;
    if (visible == null || visible.isEmpty) return;
    final topId = visible.reduce(math.min);
    final bottomId = visible.reduce(math.max);
    _vm.setAutoTranslateViewport(
      math.min(topId, bottomId),
      math.max(topId, bottomId),
    );
    final scrolling = _openPositioning || _scrollActivityActive;
    _vm.setHistoryHydrationPaused(scrolling);
    _vm.setAutoTranslateScrolling(scrolling);
    _vm.updateVisibleMessageRange(
      math.min(topId, bottomId),
      math.max(topId, bottomId),
    );
  }

  /// Coalesce initial data notifications into a single session command.
  bool _openingQueued = false;

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.hasReadableContent) {
      _skeletonDelayTimer?.cancel();
      _schedulePostRevealWork();
      _scheduleVisibleReadUpdate();
    }
  }

  String? _lastReceiptExposure;
  void _onExposure(ViewportExposure exposure) {
    if (!_initialRevealed || !_canReadViewport) return;
    final ids = exposure.messageIds.toList()..sort();
    final signature = '${exposure.version}:${ids.join(',')}';
    if (_lastReceiptExposure != signature) {
      _lastReceiptExposure = signature;
      _vm.retryVisibleReceipts();
      // The viewport has just confirmed these rows were actually displayed.
      // Commit now so a quick back navigation cannot cancel the first read.
      _markVisibleMessagesRead();
    }
    _scheduleVisibleReadUpdate();
    _onScroll();
  }

  void _syncJoinPreview() {
    final visible = _vm.shouldShowJoinPreview;
    if (_ui.showingJoinPreview && _vm.isMember && _vm.messages.isEmpty) {
      // The initial history request may have been denied before membership.
      // An approval update can arrive independently of the button request.
      final scope = _session.scope;
      scheduleMicrotask(() async {
        bool current() =>
            mounted &&
            scope == _session.scope &&
            scope?.clientId == TdClient.shared.requestClientId &&
            _vm.isMember &&
            _vm.messages.isEmpty;
        if (!current()) return;
        final loaded = await _vm.loadLatestHistory(canCommit: current);
        if (loaded &&
            mounted &&
            scope == _session.scope &&
            _session.failure != null) {
          _session.retry();
          unawaited(_openConversation());
        }
      });
    }
    _ui.updateJoinPreview(
      visible: visible,
      joining: _vm.joining,
      requested: _vm.joinRequested,
      approval: visible && _vm.joinByRequest,
    );
  }

  void _onModel() {
    if (!mounted) return;
    _syncJoinPreview();
    final topicLayoutEnabled = _canSelectTopic;
    if (_topicLayoutEnabled != topicLayoutEnabled) {
      _topicLayoutEnabled = topicLayoutEnabled;
      _topicLayoutRevision.value++;
    }
    if (_initialMessageId == null &&
        !_autoOpenedForumTopic &&
        (_forumTopicsModeOverride ?? _vm.isForum) &&
        _vm.isForum &&
        !_vm.isThreadMode &&
        _vm.forumTopics.isNotEmpty) {
      _autoOpenedForumTopic = true;
      final topic = _defaultForumTopicOption(_vm.forumTopics);
      if (topic != null) {
        unawaited(_switchThreadInPlace(topic.id));
        return;
      }
    }
    // A reconnect starts a new read, and live updates can supply the first
    // messages after a failed read. Neither should leave a stale error over
    // usable content. A different message cannot satisfy an explicit jump.
    final target = _initialMessageId;
    if (_session.phase == ConversationPhase.failed &&
        _session.failure == ConversationFailure.network &&
        _session.failedCommand == null &&
        (!_vm.initialLoaded ||
            (_vm.messages.isNotEmpty &&
                (target == null ||
                    _vm.initialTargetFellBackToLatest ||
                    _rowIdForMessage(_resolveLoadedMessageId(target)) !=
                        null)))) {
      _session.retry();
    }
    if (_vm.initialLoaded &&
        _session.phase == ConversationPhase.waitingData &&
        _session.command == null &&
        !_openingQueued) {
      _openingQueued = true;
      final version = _session.version;
      scheduleMicrotask(() {
        _openingQueued = false;
        if (!mounted || !_session.owns(version) || !_vm.initialLoaded) return;
        unawaited(_openConversation());
      });
    }
    if (_vm.expectOutgoingFollow && _initialRevealed) _followOutgoingSend();
    final newest = _vm.messages.isEmpty ? null : _vm.messages.last;
    if (_initialRevealed &&
        _userDetachedFromBottom &&
        newest != null &&
        _lastNewestMessageId != null &&
        newest.id > _lastNewestMessageId! &&
        !newest.isOutgoing)
      _liveNewMessageCount++;
    _lastNewestMessageId = newest?.id;
    // Read counters and attention flags can arrive through chrome-only updates.
    // Recheck the confirmed viewport even when the transcript stays stationary.
    _scheduleVisibleReadUpdate();
  }

  int _firstUnreadIndex() {
    final afterId =
        _vm.unreadDividerAfterMessageId ?? _vm.activeLastReadInboxId;
    return _vm.messages.indexWhere((m) => !m.isOutgoing && m.id > afterId);
  }

  /// Resolve the stable transcript row that contains a normalized message ID.
  Object? _rowIdForMessage(int id) {
    final entries = _transcriptEntries(
      context.read<ThemeController>().groupImageMessages,
    );
    for (final entry in entries) {
      if (entry.messages.any((m) => m.id == id)) return entry.key;
    }
    return null;
  }

  Future<void> _openConversation() async {
    if (_vm.messages.isEmpty &&
        (_vm.initialMetadataError ||
            _vm.threadHistoryError ||
            _vm.initialHistoryError)) {
      _session.fail(_session.version, ConversationFailure.network);
      return;
    }
    final restored = _pendingTopicViewport;
    if (restored != null && _initialMessageId == null) {
      _pendingTopicViewport = null;
      final request = _session.requestMessage(
        restored.$2,
        restoreOffset: restored.$1.offset,
      );
      final version = _session.version;
      if (await request || !mounted || !_session.owns(version)) return;
      // The stored row may have been deleted while another topic was open.
      // A restoration miss must not block the freshly loaded topic window.
      if (_vm.messages.isEmpty &&
          _session.failure != ConversationFailure.unavailable) {
        return;
      }
    }
    if (_initialMessageId != null && !_vm.initialTargetFellBackToLatest) {
      await _locateMessage(_initialMessageId!);
      return;
    }
    if (_shouldAnchorUnread && _vm.messages.isNotEmpty) {
      final index = _firstUnreadIndex();
      if (index >= 0) {
        await _session.dispatch(
          ConversationIntent.unread,
          rowId: _rowIdForMessage(_vm.messages[index].id),
          messageId: _vm.messages[index].id,
        );
        return;
      }
      // Unread counters can race a deleted, filtered, or already-read message.
      // Missing that optional divider is not a failed chat open; fall back to
      // the latest window just like Telegram instead of asking the user to
      // refresh an otherwise healthy conversation.
      _vm.clearUnreadDivider();
      await _session.requestLatest();
      return;
    }
    await _session.dispatch(ConversationIntent.latest);
  }

  void _schedulePostRevealWork() {
    if (_postRevealWorkScheduled || !mounted) return;
    _postRevealWorkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_initialRevealed) return;
      _vm.openTrace.stage('readable');
      TransitionIdleWork.shared.enqueue(
        _vm.onInitialContentRevealed,
        isCurrent: () => mounted && _initialRevealed,
      );
      TransitionIdleWork.shared.enqueue(() {
        if (AdConfig.ownerAdsEnabled) unawaited(_ownerAds.ensureLoaded());
      }, isCurrent: () => mounted && _initialRevealed);
      TransitionIdleWork.shared.enqueue(
        () => unawaited(_maybePromptSmartReply()),
        isCurrent: () => mounted && _initialRevealed,
      );
    });
  }

  bool _canStartBackSwipe(PointerDeviceKind pointerKind) =>
      canStartChatBackSwipe(
        isDesktop: isDesktopPlatform,
        pointerKind: pointerKind,
        showBackButton: widget.showBackButton,
        messageSelectionActive: _isSelecting,
        textSelectionActive:
            _selection.textSelectingMessageId != null ||
            _selection.textSelection.isNotEmpty,
        actionMenuVisible: _actionTarget != null,
      );

  void _onBackSwipePointerDown(PointerDownEvent event) {
    if (!_canStartBackSwipe(event.kind)) return;
    _backSwipeDx = 0;
    _backSwipeDy = 0;
    _backSwipeVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onBackSwipePointerMove(PointerMoveEvent event) {
    final tracker = _backSwipeVelocity;
    if (tracker == null || !_canStartBackSwipe(event.kind)) return;
    _backSwipeDx += event.delta.dx;
    _backSwipeDy += event.delta.dy;
    tracker.addPosition(event.timeStamp, event.position);
  }

  void _onBackSwipePointerEnd(PointerEvent event) {
    final tracker = _backSwipeVelocity;
    if (tracker == null) return;
    final velocity = tracker.getVelocity().pixelsPerSecond.dx;
    final horizontal = _backSwipeDx.abs() > _backSwipeDy.abs() * 1.65;
    final shouldPop =
        _canStartBackSwipe(event.kind) &&
        horizontal &&
        _backSwipeDx > 72 &&
        (velocity > 520 || _backSwipeDx > 118);
    _resetBackSwipe();
    if (shouldPop) unawaited(_popFromBackSwipe());
  }

  void _resetBackSwipe() {
    _backSwipeVelocity = null;
    _backSwipeDx = 0;
    _backSwipeDy = 0;
  }

  Future<void> _popFromBackSwipe() async {
    if (_backSwipePopping || !mounted) return;
    _backSwipePopping = true;
    try {
      final onBack = widget.onBack;
      if (onBack != null) {
        onBack();
      } else {
        NavoRouter.backFromChat(context);
      }
    } finally {
      _backSwipePopping = false;
    }
  }

  bool get _isSelecting => _selection.isSelecting;

  void _enterSelection(ChatMessage message) {
    setState(() {
      _actionTarget = null;
      _actionRect = null;
      _actionSource = MessageActionSource.normal;
      _actionSelectedText = null;
      _reactionExpanded = false;
      _reportSelectionDraft = null;
    });
    _selection.enter(message.id);
  }

  void _exitSelection() {
    _reportSelectionDraft = null;
    _selection.exit();
    // 退出选择需要重建一次转录：行勾选/长按菜单/置顶栏等按 _isSelecting
    // 分支渲染；之后的选择变更都只走控制器窄监听。
  }

  void _toggleSelection(Iterable<ChatMessage> messages) {
    final ids = messages
        .where((m) => _reportSelectionDraft != null || !m.isService)
        .map((m) => m.id)
        .toList();
    if (ids.isEmpty) return;
    if (_reportSelectionDraft != null &&
        ids.every(_selection.isSelected) &&
        _selection.count == ids.length) {
      return;
    }
    _selection.toggleAll(ids);
  }

  List<int> _orderedSelectedIds() => _vm.messages
      .where((m) => _selection.isSelected(m.id))
      .map((m) => m.id)
      .toList();

  Future<void> _continueMessageReport(MessageReportDraft initial) async {
    if (_reportSubmitting) return;
    _reportSubmitting = true;
    var draft = initial;
    try {
      while (mounted) {
        final step = await _vm.submitMessageReport(draft);
        if (!mounted) return;
        switch (step) {
          case MessageReportComplete():
            _reportSelectionDraft = null;
            showToast(context, AppStringKeys.chatReportSent);
            return;
          case MessageReportOptionsRequired(:final title, :final options):
            if (options.isEmpty) {
              throw StateError('Telegram returned no report options');
            }
            final optionId = await showMessageReportOptionSheet(
              context,
              title: title,
              options: options,
            );
            if (!mounted || optionId == null) return;
            draft = draft.copyWith(optionId: optionId, text: '');
          case MessageReportTextRequired(:final optionId, :final isOptional):
            final text = await showMessageReportTextSheet(
              context,
              isOptional: isOptional,
            );
            if (!mounted || text == null) return;
            draft = draft.copyWith(optionId: optionId, text: text);
          case MessageReportMessagesRequired():
            _enterReportSelection(draft);
            return;
        }
      }
    } catch (error) {
      if (!mounted) return;
      _reportSelectionDraft = null;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatReportFailed, {'value1': error}),
      );
    } finally {
      _reportSubmitting = false;
    }
  }

  void _enterReportSelection(MessageReportDraft draft) {
    final anchor = draft.messageIds.firstOrNull;
    if (anchor == null) {
      throw StateError('Telegram requested messages without a report target');
    }
    setState(() {
      _actionTarget = null;
      _actionRect = null;
      _actionSource = MessageActionSource.normal;
      _actionSelectedText = null;
      _reactionExpanded = false;
      _reportSelectionDraft = draft;
    });
    _selection.enter(anchor);
  }

  Future<void> _submitReportSelection() async {
    final draft = _reportSelectionDraft;
    final ids = _orderedSelectedIds();
    if (draft == null || ids.isEmpty) return;
    _reportSelectionDraft = null;
    _selection.exit();
    await _continueMessageReport(draft.copyWith(messageIds: ids));
  }

  int _visibleMessageIndex({required bool topEdge}) {
    final visible = _session.exposure?.messageIds ?? const <int>[];
    if (visible.isEmpty || _vm.messages.isEmpty) return 0;
    final id = topEdge ? visible.first : visible.last;
    return _indexForMessage(id) ?? 0;
  }

  void _ensureMessageIndex() {
    final messages = _vm.messages;
    if (identical(messages, _messageIndexSource)) return;
    _messageIndexSource = messages;
    _messageIndexById = {
      for (var index = 0; index < messages.length; index++)
        messages[index].id: index,
    };
    _messageById = {for (final message in messages) message.id: message};
  }

  int? _indexForMessage(int id) {
    _ensureMessageIndex();
    return _messageIndexById[id];
  }

  ChatMessage? _indexedMessage(int id) {
    _ensureMessageIndex();
    return _messageById[id];
  }

  void _selectToVisibleEdge() {
    final anchorId = _selection.anchorId;
    if (anchorId == null || _vm.messages.isEmpty) return;
    final anchorIndex = _indexForMessage(anchorId);
    if (anchorIndex == null) return;
    final edgeIndex = _visibleMessageIndex(topEdge: _selection.scrollingUp);
    final start = math.min(anchorIndex, edgeIndex);
    final end = math.max(anchorIndex, edgeIndex);
    final ids = <int>[];
    for (final message in _vm.messages.getRange(start, end + 1)) {
      if (!message.isService) ids.add(message.id);
    }
    _selection.addIds(ids);
  }

  Future<void> _forwardSelected() async {
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    if (await _forwardToChats(ids) && mounted) _exitSelection();
  }

  Future<bool> _forwardToChats(List<int> ids) async {
    if (!_vm.canForwardFromChat) return false;
    final selected = ids.toSet();
    final hasCaption = _vm.allMessagesForJump.any(
      (m) => selected.contains(m.id) && (m.mediaCaption?.isNotEmpty ?? false),
    );
    final result = await NavoRouter.pushPage<String>(
      context,
      ChatPickerView(
        title: AppStringKeys.chatForwardToTitle,
        forwardFrom: _vm.chatId,
        forwardIds: ids,
        hasCaption: hasCaption,
      ),
    );
    if (result == null || !mounted) return false;
    showToast(
      context,
      AppStrings.t(AppStringKeys.chatForwardedToName, {'value1': result}),
    );
    return true;
  }

  Future<void> _saveSelected() async {
    if (!_vm.canForwardFromChat || _vm.isSavedMessages) return;
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    try {
      await _vm.saveToFavoritesMany(ids);
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatMessagesSavedCount, {
          'value1': ids.length,
        }),
      );
      _exitSelection();
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': e}),
      );
    }
  }

  Future<void> _copySelection() async {
    final td = TdClient.shared;
    final client = td.clientId(_accountSlot);
    final ids = _orderedSelectedIds();
    if (client == null || ids.isEmpty || _vm.hasProtectedContent) return;
    bool current() =>
        mounted &&
        td.isClientActiveForSlot(_accountSlot, client) &&
        !_vm.hasProtectedContent &&
        listEquals(ids, _orderedSelectedIds());
    try {
      final text = <String>[];
      for (var start = 0; start < ids.length; start += 8) {
        if (!current()) return;
        final chunk = ids.skip(start).take(8);
        final allowed = await Future.wait(
          chunk.map((id) async {
            final result = await td.queryTo({
              '@type': 'getMessageProperties',
              'chat_id': _vm.chatId,
              'message_id': id,
            }, client);
            return result.boolean('can_be_copied') == true;
          }),
        );
        if (!current()) return;
        if (allowed.contains(false)) throw StateError('Copy unavailable');
        for (final id in chunk) {
          final item = _vm.messageById(id);
          if (item == null) return;
          final value = item.supportsCaptionEdit ? item.captionText : item.text;
          if (value.trim().isNotEmpty) text.add(value);
        }
      }
      if (text.isEmpty || !current()) throw StateError('No text');
      await Clipboard.setData(ClipboardData(text: text.join('\n\n')));
      if (!current()) return;
      _exitSelection();
      showToast(context, AppStringKeys.topicPostContentCopied);
    } catch (_) {
      if (current())
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    final byId = {for (final m in _vm.messages) m.id: m};
    final selected = [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
    if (selected.isEmpty) return;

    final result = await _confirmSelectedDelete(selected, ids.length);
    if (!mounted || result == null) return;
    await _runDeleteAction(() async {
      _vm.deleteMessages(ids, revoke: _revokeForDelete(result));
    });
    if (!mounted) return;
    _exitSelection();
  }

  @override
  void dispose() {
    // Mark this first: initial-positioning and end-of-frame callbacks are
    // intentionally fire-and-forget and can finish while this method tears
    // down the controller below.
    if (kDebugMode) {
      _vm.transcriptListenable.removeListener(_onTranscriptBumpDebug);
      SchedulerBinding.instance.removeTimingsCallback(_onFrameTimingsDebug);
    }
    WidgetsBinding.instance.removeObserver(this);
    PerformanceWatchdog.shared.setChatScrolling(
      _scrollPerformanceOwner,
      active: false,
    );
    final disposeChannelAds = _vm.isChannel && AdConfig.adsEnabled;
    _tabBarVisibility?.releaseChatSuppression();
    _bannerTimer?.cancel();
    _skeletonDelayTimer?.cancel();
    _visibleReadTimer?.cancel();
    _channelViewsReportTimer?.cancel();
    _autoTranslateScrollSettleTimer?.cancel();
    _scrollDeferredWorkTimer?.cancel();
    _messageWindowTrimTimer?.cancel();
    _highlightClearTimer?.cancel();
    NotificationViewports.unregister(_notificationViewport);
    _session.dispose();
    _extentCache.dispose();
    _vm.removeListener(_onModel);
    _vm.outgoingThemeMotion.removeListener(_animateOutgoingTheme);
    _themeBubbleMotion?.dispose();
    _topicLayoutRevision.dispose();
    _gifPlayback.dispose();
    _inlineEmojiPlayback.dispose();
    _selection.dispose();
    // Mirror before async flush so a racing reopen can read the session cache.
    _vm.mirrorDraftForLeave();
    unawaited(_vm.prepareDisappear());
    _vm.dispose();
    _scroll.dispose();
    if (disposeChannelAds) {
      _channelAds.disposeAds();
    }
    if (kDebugMode)
      debugPrint(
        '[chat-open] transcriptNotifies=$_openTranscriptBumps slowFrames=$_openSlowFrames',
      );
    _ownerAds.removeListener(_onOwnerAdsChanged);
    _ownerAds.dispose();
    _ui.dispose();
    super.dispose();
  }

  void _onTranscriptBumpDebug() {
    if (!kDebugMode) return;
    _openTranscriptBumps++;
  }

  void _onFrameTimingsDebug(List<FrameTiming> timings) {
    if (!kDebugMode) return;
    final first = _firstBuildMicros;
    if (first == null) return;
    final now = DateTime.now().microsecondsSinceEpoch;
    if (now - first > 1000000) return; // 仅统计打开后 1s 内的慢帧。
    for (final timing in timings) {
      if (timing.buildDuration > const Duration(milliseconds: 16) ||
          timing.rasterDuration > const Duration(milliseconds: 16)) {
        _openSlowFrames++;
      }
    }
  }

  Widget _unreadDivider() {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Row(
        children: [
          Expanded(child: Divider(color: c.divider, height: 1)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              AppStringKeys.chatNewMessagesDivider.l10n(context),
              style: AppTextStyle.caption(c.textSecondary),
            ),
          ),
          Expanded(child: Divider(color: c.divider, height: 1)),
        ],
      ),
    );
  }

  /// Repeat is available from message actions in eligible private/group chats.
  bool _canRepeatMessage(ChatMessage message, bool repeatEnabled) {
    if (!repeatEnabled || !_vm.canSendMessageContent(message)) return false;
    if (_vm.peerIsBot || _vm.hasProtectedContent) return false;
    if (!_vm.isGroup && _vm.peerUserId == null) return false;
    return true;
  }

  Future<void> _onRepeatMessage(ChatMessage message) async {
    final ok = await _vm.repeatMessage(message);
    if (!ok && mounted) {
      showToast(context, AppStringKeys.repeatMessageFailed);
    }
  }

  void _playVideo(ChatMessage message, {bool muted = false}) {
    final v = message.playbackVideo;
    if (v == null) return;
    final session = _videoSession(message, video: v);
    if (isDesktopPlatform &&
        IndependentWindowCoordinator.instance.isDesktopBackend) {
      unawaited(VideoPlayerHost.instance.showFullscreen(session));
      return;
    }
    if (VideoSplitController.instance.isOpen) {
      VideoSplitController.instance.play(session);
      return;
    }
    if (VideoPiPController.instance.isOpen) {
      // 会话残留但悬浮窗条目丢失时（历史 bug 状态）自动重建，避免
      // “点了没画面、后续视频打不开”。
      VideoPlayerHost.instance.showPictureInPicture(session);
      return;
    }
    unawaited(
      _showPlusMedia(
        builder: (routeContext) => VideoPlayerView(
          video: v,
          thumb: message.playbackThumbnail,
          width: message.playbackWidth,
          height: message.playbackHeight,
          sourceChatId: widget.chatId,
          messageId: message.id,
          initialMuted: muted || message.isAnimation,
          looping: message.isAnimation,
          videoDuration: Duration(seconds: message.playbackDuration ?? 0),
          messageContext: VideoMessageContext(
            message: message,
            chatTitle: widget.title,
          ),
          onSwitchMode: (mode) => VideoPlayerHost.instance
              .switchModeFromFullscreen(routeContext, session, mode),
        ),
      ),
    );
  }

  VideoSplitSession _videoSession(ChatMessage message, {TdFileRef? video}) {
    final resolved = video ?? message.playbackVideo;
    return VideoSplitSession(
      chatId: widget.chatId,
      title: widget.title,
      video: resolved!,
      thumb: message.playbackThumbnail,
      width: message.playbackWidth,
      height: message.playbackHeight,
      messageId: message.id,
      videoDuration: Duration(seconds: message.playbackDuration ?? 0),
      messageContext: VideoMessageContext(
        message: message,
        chatTitle: widget.title,
      ),
    );
  }

  void _openImage(ChatMessage message) => _openMediaImage(message);

  void _openMediaImage(
    ChatMessage message, {
    TdFileRef? selectedImage,
    Rect? source,
  }) {
    final candidates = [..._vm.messages];
    if (!candidates.any(
      (m) => m.chatId == message.chatId && m.id == message.id,
    )) {
      candidates.insert(0, message);
    }
    final sequence = MediaViewerSequence.fromMessages(
      candidates,
      selected: message,
      selectedImage: selectedImage,
    );
    if (sequence.isEmpty) return;
    unawaited(
      _showPlusMedia(
        source: source,
        builder: (_) => FullImageViewer(
          items: sequence.items,
          videos: sequence.videos,
          animations: sequence.animations,
          messages: sequence.messages,
          startIndex: sequence.startIndex,
          enableAds: true,
        ),
      ),
    );
  }

  PlusMediaSession _createPlusPromptSession() {
    final vm = _vm;
    final scopeVersion = vm.composerScopeVersion;
    return PlusMediaSession(
      chatContext: context,
      sourceValid: () =>
          mounted &&
          identical(vm, _vm) &&
          vm.composerScopeVersion == scopeVersion,
    );
  }

  Future<void> _promptPlusFromClosedAd({
    required AdSource source,
    required AdPlacementKind kind,
    Object? displayId,
  }) async {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS) ||
        !mounted) {
      return;
    }
    final session = _createPlusPromptSession();
    try {
      await session.directAdDismissed(
        source: source,
        kind: kind,
        displayId: displayId,
      );
    } finally {
      session.dispose();
    }
  }

  void _dismissOwnerBanner() {
    if (!mounted || _ownerBannerDismissed) return;
    setState(() => _ownerBannerDismissed = true);
    unawaited(
      _promptPlusFromClosedAd(
        source: AdSource.owner,
        kind: AdPlacementKind.ownerBanner,
      ),
    );
  }

  void _dismissOwnerFeed(int slot) {
    if (!mounted || !_dismissedOwnerFeedSlots.add(slot)) return;
    setState(() {});
    unawaited(
      _promptPlusFromClosedAd(
        source: AdSource.owner,
        kind: AdPlacementKind.ownerFeed,
      ),
    );
  }

  Future<void> _showPlusMedia({
    required WidgetBuilder builder,
    Rect? source,
  }) async {
    // Preserve DesktopAuxMediaLaunchable discovery and independent windows.
    if (isDesktopPlatform) {
      await showAdaptiveMediaRoute<void>(
        context: context,
        maxWidthFraction: 0.86,
        maxHeightFraction: 0.9,
        builder: builder,
      );
      return;
    }
    final session = _createPlusPromptSession();
    try {
      await showAdaptiveMediaRoute<void>(
        context: context,
        maxWidthFraction: 0.86,
        maxHeightFraction: 0.9,
        source: source,
        builder: (routeContext) =>
            PlusMediaScope(session: session, child: builder(routeContext)),
      );
      await session.returnedToChat();
    } finally {
      session.dispose();
    }
  }

  bool _sendPreviewSticker(StickerItem sticker) {
    if (!mounted ||
        TdClient.shared.activeSlot != _accountSlot ||
        !_vm.canSendOtherMessages ||
        sticker.customEmojiId != 0) {
      return false;
    }
    _vm.sendSticker(sticker);
    return true;
  }

  void _openSticker(ChatMessage message) {
    if (message.isAnimatedEmoji) return;
    final setId = message.stickerSetId;
    if (setId != null && setId != 0) {
      unawaited(
        openStickerSetDetail(
          context,
          setId,
          onSendSticker: _sendPreviewSticker,
        ),
      );
      return;
    }
    unawaited(
      showAdaptiveMediaRoute<void>(
        context: context,
        maxWidth: 520,
        maxHeightFraction: 0.8,
        builder: (_) => StickerViewer(message: message),
      ),
    );
  }

  Future<void> _openCustomEmojiPack(int customEmojiId) async {
    final setId = await CustomEmojiCenter.shared.resolveSetId(customEmojiId);
    if (!mounted || setId == null) return;
    await openStickerSetDetail(
      context,
      setId,
      onSendSticker: _sendPreviewSticker,
    );
  }

  Future<void> _openMessageComments(ChatMessage message) async {
    try {
      try {
        final properties = await TdClient.shared.query({
          '@type': 'getMessageProperties',
          'chat_id': widget.chatId,
          'message_id': message.id,
        });
        if (properties.boolean('can_get_message_thread') == false) {
          if (!mounted) return;
          showToast(context, AppStringKeys.messageRepliesUnavailable);
          return;
        }
      } catch (_) {}

      final thread = await TdClient.shared.query({
        '@type': 'getMessageThread',
        'chat_id': widget.chatId,
        'message_id': message.id,
      });
      final discussionChatId = thread.int64('chat_id');
      final threadId = thread.int64('message_thread_id');
      if (discussionChatId == null || threadId == null || threadId == 0) {
        if (!mounted) return;
        showToast(context, AppStringKeys.messageRepliesUnavailable);
        return;
      }

      var title = _vm.peerTitle;
      try {
        final chat = await TdClient.shared.query({
          '@type': 'getChat',
          'chat_id': discussionChatId,
        });
        final name = chat.str('title');
        if (name != null && name.isNotEmpty) title = name;
      } catch (_) {}

      if (!mounted) return;
      // Official: open discussion / replies as a full thread chat (not a sheet).
      NavoRouter.openChatById(
        context,
        chatId: discussionChatId,
        title: title,
        messageId: threadId,
        threadId: threadId,
      );
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.messageRepliesUnavailable);
    }
  }

  final Set<int> _openingGames = <int>{};

  Future<void> _pressMessageButton(
    ChatMessage message,
    MessageButton button,
  ) async {
    if (button.isWebApp) {
      final url = button.url;
      if (url == null || url.isEmpty) {
        showToast(context, AppStringKeys.chatButtonUnsupported);
        return;
      }
      if (TelegramLinkParser.isTelegramLink(url)) {
        await openLink(context, url, onSendSticker: _sendPreviewSticker);
        return;
      }
      // Private bot chats: peer is the bot. Groups: message sender is usually
      // the bot that owns the Web App button.
      final botUserId = _vm.peerIsBot
          ? (_vm.peerUserId ?? message.senderId)
          : (message.senderId ?? _vm.peerUserId);
      if (botUserId == null || botUserId <= 0) {
        showToast(context, AppStringKeys.miniAppOpenFailed);
        return;
      }
      await openMiniAppFromButton(
        context,
        chatId: _vm.chatId,
        botUserId: botUserId,
        url: url,
        title: button.text,
      );
      return;
    }
    final url = button.url;
    if (button.type == 'inlineKeyboardButtonTypeLoginUrl') {
      if (url == null || url.isEmpty) {
        showToast(context, AppStringKeys.chatButtonUnsupported);
        return;
      }
      await openLoginUrlButton(
        context,
        chatId: _vm.chatId,
        messageId: message.id,
        buttonId: button.loginUrlId,
        fallbackUrl: url,
        buttonText: button.text,
      );
      return;
    }
    if (url != null && url.isNotEmpty) {
      await openLink(context, url, onSendSticker: _sendPreviewSticker);
      return;
    }
    final userId = button.userId;
    if (userId != null && userId > 0) {
      await openLink(context, 'tg://user?id=$userId');
      return;
    }
    final copyText = button.copyText;
    if (copyText != null && copyText.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: copyText));
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentCopied);
      }
      return;
    }
    if (button.type == 'inlineKeyboardButtonTypeCallbackGame') {
      if (!_openingGames.add(message.id)) return;
      final client = TdClient.shared;
      final clientId = client.requestClientId;
      final generation = client.recoveryGeneration;
      bool current() =>
          mounted &&
          client.recoveryGeneration == generation &&
          client.isClientActiveForSlot(_accountSlot, clientId);
      try {
        final answer = await _vm.answerCallbackButton(
          message.id,
          button,
          gameShortName: message.game?.shortName,
        );
        if (!current()) return;
        final url = answer.str('url') ?? '';
        if (!isGameUrl(url)) {
          final text = answer.str('text');
          showToast(
            context,
            text?.isNotEmpty == true ? text! : AppStringKeys.gameOpenFailed,
          );
          return;
        }
        await NavoRouter.pushPage<void>(
          context,
          GamePage(
            url: url,
            title: message.game?.title ?? button.text,
            chatId: _vm.chatId,
            messageId: message.id,
            clientId: clientId,
            isCurrent: current,
          ),
        );
      } catch (_) {
        if (current()) showToast(context, AppStringKeys.gameOpenFailed);
      } finally {
        _openingGames.remove(message.id);
      }
      return;
    }
    if (button.isBuy) {
      final clientId = _vm.keyboardClientId;
      if (clientId == null ||
          !TdClient.shared.isClientActiveForSlot(_accountSlot, clientId)) {
        return;
      }
      await openMessageInvoice(
        context,
        message.chatId ?? _vm.chatId,
        message.id,
        clientId: clientId,
      );
      return;
    }
    if (button.isCallback) {
      try {
        final answer = await _vm.answerCallbackButton(message.id, button);
        if (!mounted) return;
        final answerUrl = answer.str('url');
        if (answerUrl != null && answerUrl.isNotEmpty) {
          await openLink(context, answerUrl);
          return;
        }
        final text = answer.str('text');
        if (text != null && text.isNotEmpty) {
          showToast(context, text);
        }
      } catch (e) {
        if (!mounted) return;
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
      return;
    }
    if (button.isReplyKeyboard && button.type == 'keyboardButtonTypeText') {
      _vm.sendKeyboardButtonText(button.text);
      return;
    }
    if (button.isSwitchInline || button.switchInlineQuery != null) {
      await _handleSwitchInline(message, button);
      return;
    }
    showToast(context, AppStringKeys.chatButtonUnsupported);
  }

  Future<String?> _resolveSwitchInlineBotUsername(ChatMessage message) async {
    final candidates = <int>[
      if (message.viaBotUserId != null && message.viaBotUserId! > 0)
        message.viaBotUserId!,
      if (message.senderId != null && message.senderId! > 0) message.senderId!,
      if (_vm.peerIsBot && _vm.peerUserId != null && _vm.peerUserId! > 0)
        _vm.peerUserId!,
    ];
    for (final userId in candidates) {
      try {
        final bot = await InlineQueryStore.shared.resolveBotById(userId);
        if (bot != null) return bot.username;
        final user = await TdClient.shared.query({
          '@type': 'getUser',
          'user_id': userId,
        });
        if (user.obj('type')?.type != 'userTypeBot') continue;
        final username = TDParse.primaryUsername(user);
        if (username.isNotEmpty) return username;
      } catch (_) {}
    }
    return null;
  }

  Future<void> _handleSwitchInline(
    ChatMessage message,
    MessageButton button,
  ) async {
    final query = button.switchInlineQuery ?? '';
    final username = await _resolveSwitchInlineBotUsername(message);
    if (!mounted) return;
    if (username == null || username.isEmpty) {
      showToast(context, AppStringKeys.chatInlineSwitchButtonUnsupported);
      return;
    }

    final stayHere =
        !button.isSwitchInlineChosenChats && button.switchInlineInCurrentChat;
    if (stayHere) {
      _vm.startInlineQuery(botUsername: username, query: query);
      return;
    }

    final picked = await NavoRouter.pushPage<Object?>(
      context,
      ChatPickerView(
        title: AppStringKeys.chatPickerChooseChat,
        chatFilter: (chat) {
          if (button.isSwitchInlineChosenChats) {
            switch (chat.kind) {
              case ChatKind.privateChat:
                return button.switchInlineAllowUsers && !chat.peerIsBot;
              case ChatKind.bot:
                return button.switchInlineAllowBots;
              case ChatKind.group:
                return button.switchInlineAllowGroups;
              case ChatKind.channel:
                return button.switchInlineAllowChannels;
              case ChatKind.secret:
                return button.switchInlineAllowUsers;
              case ChatKind.unknown:
                return true;
            }
          }
          return chat.id != _vm.chatId;
        },
      ),
    );
    if (!mounted || picked == null) return;
    final ChatSummary? chat = switch (picked) {
      ChatPickerResult(:final chat) => chat,
      ChatSummary c => c,
      _ => null,
    };
    if (chat == null) return;
    try {
      await ChatViewModel.writeInlineDraftToChat(
        chatId: chat.id,
        botUsername: username,
        query: query,
      );
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.topicPostContentActionFailed);
      return;
    }
    if (!mounted) return;
    NavoRouter.openChatById(context, chatId: chat.id, title: chat.title);
  }

  Future<void> _perform(MessageAction action, ChatMessage message) async {
    final selectedText = _actionSelectedText;
    final actionBounds = _actionTarget?.id == message.id ? _actionRect : null;
    setState(() {
      _actionTarget = null;
      _actionSource = MessageActionSource.normal;
      _actionSelectedText = null;
    });
    final textSelectionTarget = action == MessageAction.selectText
        ? _textSelectionTargetFor(message)
        : null;
    if (action != MessageAction.selectText) {
      _selection.setTextSelecting(null);
    }
    switch (action) {
      case MessageAction.retrySend:
        if (message.sendRequiredStars > 0) {
          final approved = await confirmDialog(
            context,
            title: AppStringKeys.composerSendPaidMessageQuestion,
            message: AppStrings.t(AppStringKeys.composerPaidMessageCost, {
              'value1': message.sendRequiredStars,
            }),
            confirmText: AppStringKeys.composerSend,
          );
          if (!mounted || !approved) return;
        }
        if (message.sendNeedsDropReply) {
          final approved = await confirmDialog(
            context,
            title: 'mediaTaskRetry',
            message: 'mediaRetryDropsReply',
          );
          if (!mounted || !approved) return;
        }
        try {
          await _vm.retrySendingMessage(
            message,
            approvedStars: message.sendRequiredStars,
            allowDropReply: message.sendNeedsDropReply,
          );
        } catch (_) {
          if (mounted) showToast(context, 'mediaRetryLater');
        }
      case MessageAction.copy:
        final text = (selectedText != null && selectedText.trim().isNotEmpty)
            ? selectedText
            : message.supportsCaptionEdit
            ? message.captionText
            : message.text;
        unawaited(Clipboard.setData(ClipboardData(text: text)));
      case MessageAction.selectText:
        final target = textSelectionTarget;
        if (target != null && target.text.trim().isNotEmpty) {
          unawaited(showMessageTextSelectionSheet(context, target));
        }
        break;
      case MessageAction.readTime:
        final id = _vm.chatId;
        final clientId = _vm.mediaSendClientId;
        try {
          final value = await TdClient.shared.queryTo({
            '@type': 'getMessageReadDate',
            'chat_id': id,
            'message_id': message.id,
          }, clientId);
          if (!mounted || _vm.chatId != id || clientId != _vm.mediaSendClientId)
            return;
          final date = DateTime.fromMillisecondsSinceEpoch(
            (value.integer('read_date') ?? 0) * 1000,
          );
          final labels = MaterialLocalizations.of(context);
          final label = switch (value.type) {
            'messageReadDateRead' =>
              '${labels.formatMediumDate(date)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}',
            'messageReadDateUnread' => AppStringKeys.privateReadNotYet,
            'messageReadDateTooOld' => AppStringKeys.privateReadOld,
            'messageReadDateMyPrivacyRestricted' =>
              AppStringKeys.privateReadOwnHidden,
            _ => AppStringKeys.privateReadHidden,
          };
          showToast(context, label);
        } catch (_) {
          if (mounted)
            showToast(context, AppStringKeys.topicPostContentActionFailed);
        }
      case MessageAction.copyLink:
        await _copyMessageLink(message);
      case MessageAction.edit:
        _vm.beginEditingMediaMember(message);
      case MessageAction.translate:
        unawaited(_translateMessage(message));
      case MessageAction.aiDraft:
        unawaited(_aiDraftReply(message));
      case MessageAction.reply:
        _vm.setReply(message);
      case MessageAction.repeat:
        await _onRepeatMessage(message);
      case MessageAction.replies:
        await _openMessageComments(message);
      case MessageAction.forward:
        unawaited(_forwardMessage(message));
      case MessageAction.report:
        await _continueMessageReport(
          MessageReportDraft(messageIds: [message.id]),
        );
      case MessageAction.block:
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.chatBlockUserTitle,
          message: AppStringKeys.chatBlockUserMessage,
          confirmText: AppStringKeys.chatBlockUserConfirm,
          destructive: true,
        );
        if (!mounted || !confirmed) return;
        try {
          await _vm.blockAndReportSender(message);
          if (!mounted) return;
          showToast(context, AppStringKeys.chatBlockUserDone);
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatBlockUserFailed, {'value1': e}),
          );
        }
      case MessageAction.playMuted:
        _playVideo(message, muted: true);
      case MessageAction.addToPlaylist:
        final added = MusicPlayerController.shared.addToPlaylist(message);
        showToast(
          context,
          added
              ? AppStringKeys.musicPlayerAddedToPlaylist
              : AppStringKeys.musicPlayerAlreadyInPlaylist,
        );
      case MessageAction.multiSelect:
        _enterSelection(message);
      case MessageAction.pinTodo:
        await _pinMessage(message);
      case MessageAction.unpinTodo:
        try {
          await _vm.unpinTodo(message);
          if (!mounted) return;
          showToastOverlay(
            Overlay.of(context),
            telegramText(AppStringKeys.chatTodoUnsetSuccess),
          );
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatTodoUnsetFailed, {'value1': e}),
          );
        }
      case MessageAction.organize:
      case MessageAction.remember:
        await _organize([message], remember: action == MessageAction.remember);
      case MessageAction.readLater:
        final added = await ReadLaterStore.shared.add(
          ReadLaterItem.fromMessage(
            message: message,
            chatId: _vm.chatId,
            chatTitle: widget.title,
          ),
        );
        if (!mounted) return;
        showToast(
          context,
          added
              ? AppStringKeys.readLaterAdded
              : AppStringKeys.readLaterAlreadyAdded,
        );
      case MessageAction.save:
        try {
          await _vm.saveToFavoritesMany(_albumForwardIds(message));
          if (!mounted) return;
          showToast(context, AppStringKeys.chatSavedToSavedMessages);
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': e}),
          );
        }
      case MessageAction.saveToDevice:
        unawaited(_saveMessageMediaToDevice(message));
      case MessageAction.saveSticker:
        final id = message.stickerFileId ?? message.animatedSticker?.id;
        if (id != null) {
          _vm.saveFavoriteSticker(id);
          showToast(context, AppStringKeys.chatStickerAddSuccess);
        }
      case MessageAction.viewStickerSet:
        final sid = message.stickerSetId;
        if (sid != null && sid != 0) {
          unawaited(
            openStickerSetDetail(
              context,
              sid,
              onSendSticker: _sendPreviewSticker,
            ),
          );
        }
      case MessageAction.delete:
        await _performDeleteAction(message, actionBounds);
    }
  }

  void _beginTextSelection(ChatMessage message) {
    if (!mounted || _isSelecting) return;
    final target = _textSelectionTargetFor(message) ?? message;
    final hadActionOverlay =
        _actionTarget != null ||
        _actionRect != null ||
        _actionSelectedText != null ||
        _actionSource != MessageActionSource.normal;
    if (hadActionOverlay) {
      setState(() {
        _actionTarget = null;
        _actionRect = null;
        _actionSelectedText = null;
        _actionSource = MessageActionSource.normal;
      });
    }
    _selection.setTextSelecting(target.id);
  }

  Future<void> _pinMessage(ChatMessage message) async {
    var onlyForSelf = false;
    var disableNotification = true;
    if (_vm.isGroup) {
      // 官方：群/频道置顶可选择是否通知成员。
      final choice = await showAdaptiveSheet<String>(
        context: context,
        builder: (ctx) {
          final c = ctx.colors;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    AppStrings.t(AppStringKeys.chatPinMessageTitle),
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.chatPinNotifyAll),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'notify'),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.chatPinSilently),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'silent'),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.countryPickerCancel),
                    style: AppTextStyle.body(c.textSecondary),
                  ),
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
          );
        },
      );
      if (!mounted || choice == null) return;
      disableNotification = choice == 'silent';
    } else if (!_vm.isSavedMessages) {
      final choice = await showAdaptiveSheet<String>(
        context: context,
        builder: (ctx) {
          final c = ctx.colors;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    AppStrings.t(AppStringKeys.chatPinMessageTitle),
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.chatPinForMe),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'me'),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.chatPinForBoth, {
                      'value1': _vm.peerTitle,
                    }),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  onTap: () => Navigator.pop(ctx, 'both'),
                ),
                ListTile(
                  title: Text(
                    AppStrings.t(AppStringKeys.countryPickerCancel),
                    style: AppTextStyle.body(c.textSecondary),
                  ),
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
          );
        },
      );
      if (!mounted || choice == null) return;
      onlyForSelf = choice == 'me';
    }
    try {
      await _vm.pinTodo(
        message,
        onlyForSelf: onlyForSelf,
        disableNotification: disableNotification,
      );
      if (!mounted) return;
      showToastOverlay(
        Overlay.of(context),
        telegramText(AppStringKeys.chatTodoSetSuccess),
      );
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatTodoSetFailed, {'value1': e}),
      );
    }
  }

  Future<void> _saveMessageMediaToDevice(ChatMessage message) async {
    final video =
        message.video ??
        (message.document?.looksLikeVideo == true
            ? message.document?.file
            : null);
    final document = message.document?.file;
    final audio = message.music?.file;
    final voice = message.voice?.file;
    final image = message.image;
    final ref = video ?? document ?? audio ?? voice ?? image;
    if (ref == null || ref.id == 0) return;
    final kind = video != null
        ? (message.isAnimation
              ? DownloadMediaKind.animation
              : DownloadMediaKind.video)
        : document != null
        ? DownloadMediaKind.document
        : audio != null
        ? DownloadMediaKind.audio
        : voice != null
        ? DownloadMediaKind.voice
        : DownloadMediaKind.photo;
    final fileName =
        message.document?.fileName ??
        (message.music?.title.trim().isNotEmpty == true
            ? message.music!.title.trim()
            : kind == DownloadMediaKind.voice
            ? 'voice-${message.id}.ogg'
            : kind == DownloadMediaKind.animation
            ? 'animation-${message.id}.mp4'
            : kind == DownloadMediaKind.video
            ? 'video-${message.id}.mp4'
            : 'image-${message.id}.jpg');
    final mimeType =
        message.document?.mimeType ??
        (kind == DownloadMediaKind.voice
            ? 'audio/ogg'
            : kind == DownloadMediaKind.audio
            ? 'audio/mpeg'
            : kind == DownloadMediaKind.animation ||
                  kind == DownloadMediaKind.video
            ? 'video/mp4'
            : 'image/jpeg');
    if ((kind == DownloadMediaKind.photo || kind == DownloadMediaKind.video) &&
        await PermissionSettingsGuide.explainPriorDenial(
          context,
          DevicePermission.photos,
        )) {
      return;
    }
    final key = DownloadKey(_accountSlot, ref.id);
    if (mounted &&
        !ref.localIsCompleted &&
        DownloadCoordinator.shared
                .recordFor(ref.id, accountSlot: _accountSlot)
                ?.transferState !=
            DownloadTransferState.completed) {
      showToast(context, AppStringKeys.downloadManagerAdded);
    }
    final record = await DownloadCoordinator.shared.prepareExport(
      fileId: ref.id,
      kind: kind,
      accountSlot: _accountSlot,
      chatId: message.chatId ?? _vm.chatId,
      messageId: message.id,
      fileName: message.document?.fileName,
      mimeType: mimeType,
      total: message.document?.size ?? 0,
    );
    if (!mounted || record.cachedPath == null) return;
    if (!await DownloadCoordinator.shared.beginExport(key)) return;
    String? err;
    String? exportedPath;
    String? exportedFileName;
    if (kind == DownloadMediaKind.photo) {
      err = await saveImageToDevice(
        ref,
        suggestedName: record.fileName,
        onGallerySaved: (location, name) {
          exportedPath = location;
          exportedFileName = name;
        },
        accountSlot: _accountSlot,
        onSaved: (path) => exportedPath = path,
      );
      if (err == null && (Platform.isIOS || Platform.isAndroid)) {
        exportedPath ??= 'photos://recents';
      }
    } else if (kind == DownloadMediaKind.video) {
      err = await saveVideoToDevice(
        ref,
        suggestedName: record.fileName,
        onGallerySaved: (location, name) {
          exportedPath = location;
          exportedFileName = name;
        },
        accountSlot: _accountSlot,
        onSaved: (path) => exportedPath = path,
      );
      if (err == null && (Platform.isIOS || Platform.isAndroid)) {
        exportedPath ??= 'photos://recents';
      }
    } else if (kind == DownloadMediaKind.animation &&
        (Platform.isIOS || Platform.isAndroid) &&
        (mimeType.startsWith('video/') || mimeType.startsWith('image/'))) {
      err = await saveDownloadedMediaToGallery(
        record.cachedPath!,
        video: mimeType.startsWith('video/'),
        onSaved: (location, name) {
          exportedPath = location;
          exportedFileName = name;
        },
        fileName: record.fileName ?? fileName,
        mimeType: mimeType,
      );
      if (err == null) exportedPath ??= 'photos://recents';
    } else {
      final result = await exportLocalFile(
        context,
        path: record.cachedPath!,
        fileName: record.fileName ?? fileName,
        mimeType: mimeType,
      );
      if (result.status == ExportLocalFileStatus.cancelled) {
        await DownloadCoordinator.shared.markExportCancelled(key);
        return;
      }
      if (result.status != ExportLocalFileStatus.exported) {
        err = result.message ?? result.status.name;
      } else {
        exportedPath = result.location;
        exportedFileName = result.fileName;
      }
    }
    if (!mounted) return;
    if (err == null) {
      await DownloadCoordinator.shared.markExportCompleted(
        key,
        exportedPath: exportedPath,
        exportedFileName: exportedFileName,
      );
      showToast(context, AppStringKeys.chatImageSaved);
      return;
    }
    if (err == 'cancelled') {
      await DownloadCoordinator.shared.markExportCancelled(key);
      return;
    }
    await DownloadCoordinator.shared.markExportFailed(key, err);
    showToast(
      context,
      AppStrings.t(AppStringKeys.chatImageSaveFailed, {'value1': err}),
    );
  }

  Future<void> _performDeleteAction(ChatMessage message, Rect? bounds) async {
    if (_vm.isGroup &&
        !_vm.isChannel &&
        !message.isOutgoing &&
        _vm.canDeleteMessagesBySender &&
        _vm.peerSupergroupId != null) {
      final selections = await _confirmMessageDeleteSelections(message);
      if (!mounted || selections == null) return;
      await _runDeleteAction(() => _applyDeleteSelections(message, selections));
      return;
    }
    final ids = _vm.idsForDelete(message);
    final result = await _confirmMessageDelete(
      message,
      messageCount: ids.length,
    );
    if (!mounted || result == null) return;
    await _runDeleteAction(() async {
      _vm.deleteMessages(ids, revoke: _revokeForDelete(result));
      if (ids.length == 1 && bounds != null && mounted && _canReadViewport) {
        final box = _actionMenuHostKey.currentContext?.findRenderObject();
        if (box is RenderBox && box.attached && box.hasSize) {
          // Desktop context menus report a pointer position, touch reports a bubble.
          final area = bounds.isEmpty
              ? Rect.fromCenter(center: bounds.center, width: 72, height: 30)
              : bounds;
          final local = area
              .shift(-box.localToGlobal(Offset.zero))
              .intersect(Offset.zero & box.size);
          if (local.isFinite &&
              !local.isEmpty &&
              MotionLevel.of(context).spatial) {
            setState(() => _dismissal = local);
          }
        }
      }
    });
  }

  Rect? _dismissal;
  ({String emoji, Offset start, Offset end, int chat})? _reactionFlight;

  Future<void> _runDeleteAction(Future<void> Function() action) async {
    try {
      await action();
      if (!mounted) return;
      showToast(context, AppStringKeys.chatDeleteActionsDone);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatDeleteActionsFailed, {
          'value1': e is TdError ? e.message : e,
        }),
      );
    }
  }

  /// Single-message delete confirmation per chat type.
  Future<bool?> _confirmMessageDelete(
    ChatMessage message, {
    int messageCount = 1,
  }) {
    final canRevoke = _vm.isChannel
        ? false
        : _vm.isGroup
        ? (message.isOutgoing || _vm.canDeleteMessagesBySender)
        : !_vm.isSavedMessages;
    return showMessageDeleteConfirm(
      context,
      messageCount: messageCount,
      checkboxLabel: _deleteCheckboxLabel(canRevoke: canRevoke),
    );
  }

  /// Multi-select delete confirmation per chat type.
  Future<bool?> _confirmSelectedDelete(List<ChatMessage> selected, int count) {
    final canRevoke = _vm.isChannel
        ? false
        : _vm.isGroup
        ? (_vm.canDeleteMessagesBySender || selected.any((m) => m.isOutgoing))
        : !_vm.isSavedMessages;
    return showMessageDeleteConfirm(
      context,
      messageCount: count,
      checkboxLabel: _deleteCheckboxLabel(canRevoke: canRevoke),
    );
  }

  String? _deleteCheckboxLabel({required bool canRevoke}) {
    if (!canRevoke) return null;
    if (_vm.isGroup) {
      return AppStrings.t(AppStringKeys.chatDeleteOptionDeleteForEveryone);
    }
    if (!_vm.isSavedMessages && _vm.peerUserId != null) {
      return AppStrings.t(AppStringKeys.chatDeleteOptionDeleteForBoth);
    }
    return null;
  }

  /// Official semantics: saved messages never revoke (unsave only), channel
  /// deletion is always for everyone, otherwise follow the checkbox.
  bool _revokeForDelete(bool checkbox) {
    if (_vm.isSavedMessages) return false;
    if (_vm.isChannel) return true;
    return checkbox;
  }

  /// Supergroup admin: combinable additional actions; primary delete revokes.
  Future<MessageDeleteSelections?> _confirmMessageDeleteSelections(
    ChatMessage message,
  ) async {
    final senderDeleted = await _vm.isMessageSenderDeleted(message);
    if (!mounted) return null;
    return showMessageDeleteAdminSheet(
      context,
      messageCount: 1,
      senderName: _deleteSenderName(message),
      showReportSpam: true,
      canDeleteAllFromSender: true,
      canBanSender: _vm.canRestrictMembers && !senderDeleted,
      canShowCommunityBan: _vm.canRestrictMembers && !senderDeleted,
    );
  }

  Future<void> _applyDeleteSelections(
    ChatMessage message,
    MessageDeleteSelections selections, {
    List<int>? selectedIds,
  }) async {
    final ids = selectedIds ?? [message.id];
    if (selections.reportSpam) {
      await _vm.reportMessage(message);
    }
    _vm.deleteMessages(ids);
    if (selections.deleteAllMessages) {
      await _vm.deleteMessagesFromSender(message);
    }
    if (selections.deleteAllReactions) {
      try {
        await _vm.deleteReactionsFromSender(message);
      } catch (e) {
        if (!mounted) rethrow;
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatDeleteActionsFailed, {
            'value1': e is TdError ? e.message : e,
          }),
        );
      }
    }
    if (selections.banUser) {
      await _vm.banSender(
        message,
        reportToCommunity: selections.bannedByCommunity,
      );
    }
  }

  String _deleteSenderName(ChatMessage message) {
    final name = (message.senderName ?? message.senderTitle ?? '').trim();
    if (name.isNotEmpty) return name;
    return AppStrings.t(AppStringKeys.topicChatUsers);
  }

  Future<void> _copyMessageLink(ChatMessage message) async {
    if (!mounted) return;
    try {
      final result = await TdClient.shared.query({
        '@type': 'getMessageLink',
        'chat_id': _vm.chatId,
        'message_id': message.id,
        'for_album': false,
        'in_message_thread': _vm.isThreadMode,
      });
      final link = (result.str('link') ?? '').trim();
      if (link.isEmpty) {
        if (!mounted) return;
        showToast(context, AppStringKeys.messageActionCopyLinkFailed);
        return;
      }
      await Clipboard.setData(ClipboardData(text: link));
      if (!mounted) return;
      showToast(context, AppStringKeys.topicPostContentCopied);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.messageActionCopyLinkFailed);
    }
  }

  void _toggleMessageReaction(ChatMessage message, MessageReaction reaction) {
    if (reaction.isPaid) {
      _openStarsReaction(
        message,
        alreadyChosen: reaction.chosen,
        totalStars: reaction.count,
      );
    } else {
      _vm.toggleReaction(message, reaction);
    }
  }

  Future<void> _showReactionUsers(
    ChatMessage message,
    MessageReaction reaction,
  ) async {
    if (!mounted || message.reactions.isEmpty) return;
    await showGlassSheet<void>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      isDismissible: true,
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: _ReactionUsersSheet(
          viewModel: _vm,
          message: message,
          initialReaction: reaction,
          hosted: true,
        ),
      ),
    );
  }

  Future<bool> _translateMessage(
    ChatMessage message, {
    bool showErrors = true,
  }) async {
    final translation = context.read<TranslationController>();
    if (!translation.enabled) return true;
    final sourceText = _translationSourceText(message);
    if (sourceText.trim().isEmpty) return true;
    final targetLanguage = _translationTargetLanguage(translation);
    if (kDebugMode) {
      debugPrint(
        '[translation] manual start chat=${_vm.chatId} '
        'message=${message.id} provider=${translation.provider.storageValue} '
        'target=$targetLanguage textLen=${sourceText.length}',
      );
    }
    try {
      if (translation.provider == TranslationProvider.iosSystem ||
          translation.provider == TranslationProvider.androidMlKit) {
        await _vm.translateMessageExternally(
          message.id,
          targetLanguage,
          () => NativeTranslationApi.translate(
            text: sourceText,
            sourceLanguageCode: 'autodetect',
            targetLanguageCode: targetLanguage,
          ),
          showLoading: defaultTargetPlatform != TargetPlatform.iOS,
        );
      } else if (translation.provider == TranslationProvider.tdlib) {
        await _vm.translateMessage(message.id, targetLanguage);
      } else {
        await _vm.translateMessageExternally(
          message.id,
          targetLanguage,
          () => ThirdPartyTranslationApi.translate(
            provider: translation.provider,
            text: sourceText,
            sourceLanguageCode: 'autodetect',
            targetLanguageCode: targetLanguage,
            lingvaEndpoint: translation.lingvaEndpoint,
            libreTranslateEndpoint: translation.libreTranslateEndpoint,
            libreTranslateApiKey: translation.libreTranslateApiKey,
          ),
        );
      }
      if (kDebugMode) {
        debugPrint(
          '[translation] manual done chat=${_vm.chatId} message=${message.id}',
        );
      }
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[translation] manual failed chat=${_vm.chatId} '
          'message=${message.id} target=$targetLanguage: $e',
        );
      }
      if (!mounted) return false;
      if (showErrors) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatTranslateFailed, {'value1': e}),
        );
      }
      return false;
    }
  }

  String _translationSourceText(ChatMessage message) {
    final parts = [
      message.text,
      message.linkPreview?.title ?? '',
      message.linkPreview?.description ?? '',
    ].where((p) => p.trim().isNotEmpty);
    return parts
        .join('\n')
        .replaceAll('\uFFFC', '')
        .replaceAll(
          RegExp(
            r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u200B-\u200F\uFEFF]',
          ),
          '',
        )
        .trim();
  }

  String _translationTargetLanguage(TranslationController translation) {
    if (translation.targetLanguageCode != 'auto') {
      return translation.targetLanguageCode;
    }
    final locale = Localizations.localeOf(context);
    final country = locale.countryCode?.toUpperCase();
    if (locale.languageCode == 'zh') {
      return switch (country) {
        'TW' || 'HK' || 'MO' => 'zh-Hant',
        _ => 'zh-Hans',
      };
    }
    return locale.languageCode;
  }

  bool _outgoingAsChatSender(ChatMessage m) {
    final sid = m.senderId;
    return m.isOutgoing && sid != null && sid < 0;
  }

  void _openSenderProfile(ChatMessage m) {
    // Posted as a channel / chat identity — open that chat's info.
    if (_outgoingAsChatSender(m)) {
      final chatId = m.senderId!;
      unawaited(
        NavoRouter.openChatInfo<void>(
          context,
          chatId: chatId,
          title: m.senderName ?? _vm.peerTitle,
        ),
      );
      return;
    }
    final uid = m.isOutgoing
        ? _vm.meId
        : (_vm.isGroup ? m.senderId : _vm.peerUserId);
    if (uid == null || uid <= 0) {
      return; // channels post as the chat, not a user
    }
    unawaited(
      NavoRouter.openUserProfile(
        context,
        userId: uid,
        name: m.isOutgoing ? _vm.meName : (m.senderName ?? _vm.peerTitle),
      ),
    );
  }

  Future<void> _openForwardOrigin(ChatMessage m) async {
    final userId = m.forwardFromUserId;
    if (userId != null && userId > 0) {
      await NavoRouter.openUserProfile(
        context,
        userId: userId,
        name: m.forwardOrigin ?? '',
      );
      return;
    }
    final chatId = m.forwardFromChatId;
    if (chatId == null) return;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      if (!mounted) return;
      final title = chat.str('title') ?? m.forwardOrigin ?? '';
      NavoRouter.openChatById(
        context,
        chatId: chatId,
        title: title,
        messageId: m.forwardFromMessageId,
      );
    } catch (_) {}
  }

  Future<void> _startCall(bool isVideo) async {
    final uid = _vm.peerUserId;
    if (uid == null ||
        !(isVideo ? _vm.canOfferPrivateVideoCall : _vm.canOfferPrivateCall)) {
      showToast(context, AppStringKeys.chatContactCallsOnly);
      return;
    }
    await startDirectCallFromUi(
      context,
      context.read<CallManager>(),
      uid,
      video: isVideo,
    );
  }

  Future<void> _forwardMessage(ChatMessage message) async {
    await _forwardToChats(_albumForwardIds(message));
  }

  /// 转发/收藏相册时收集整组成员 id；非相册消息退化为单条。
  List<int> _albumForwardIds(ChatMessage message) {
    if (message.mediaAlbumId == 0 || !message.isAlbumMedia) {
      return [message.id];
    }
    final albumId = message.mediaAlbumId;
    final ids = <int>{};
    for (final m in _vm.messages) {
      if (m.mediaAlbumId == albumId) ids.add(m.id);
    }
    // 相册可能跨分页边界：窗口外成员从完整缓冲补全，避免只转出部分。
    for (final m in _vm.allMessagesForJump) {
      if (m.mediaAlbumId == albumId) ids.add(m.id);
    }
    if (ids.isEmpty) return [message.id];
    return ids.toList()..sort();
  }

  Widget _decoyEmptyChat(AppColors c) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: widget.title,
              automaticallyImplyBack:
                  widget.onBack != null || widget.showBackButton,
              onBack:
                  widget.onBack ??
                  (widget.showBackButton
                      ? () => NavoRouter.backFromChat(context)
                      : null),
            ),
            Expanded(
              child: Center(
                child: Text(
                  AppStringKeys.appLockDecoyChatEmpty.l10n(context),
                  style: AppTextStyle.body(c.textSecondary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _animateOutgoingTheme() {
    if (!_themeBubbleMotionEnabled ||
        !_canReadViewport ||
        AppMotion.reduced(context))
      return;
    _themeBubbleMotion?.forward(from: 0);
  }

  bool _receiptViewportWasVisible = false;
  bool _attentionJumpPending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = _canReadViewport;
    if (visible && !_receiptViewportWasVisible) {
      _vm.retryVisibleReceipts();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scheduleVisibleReadUpdate();
        _scheduleChannelViewsReport();
      });
    }
    _receiptViewportWasVisible = visible;
  }

  @override
  Widget build(BuildContext context) {
    final content = ListenableBuilder(
      listenable: _ui,
      builder: (context, _) {
        context.dependOnInheritedWidgetOfExactType<_ChatAppearanceUpdate>();
        final child = _build(context);
        return ServiceMessageScope(
          repository: _vm.serviceMessages,
          selfId: _vm.meId,
          isChannel: _vm.isChannel,
          child: MessageMetadataScope(
            updates: _vm.messageMetadataUpdates,
            child: InlineEmojiPlaybackScope(
              coordinator: _inlineEmojiPlayback,
              child: child,
            ),
          ),
        );
      },
    );
    final page = ListenableBuilder(
      listenable: _vm.appearanceListenable,
      child: content,
      builder: (context, child) {
        final base = Theme.of(context);
        final account = _vm.chatTranslationAccountId;
        final useThemeColors = context.select<ThemeController, bool>(
          (theme) =>
              account == null ||
              theme.conversationUsesThemeColors(account, widget.chatId),
        );
        final settings =
            useThemeColors && !context.watch<AppLockController>().decoyMode
            ? _vm.appearance.themeSettings(_vm.emojiChatThemes, base.brightness)
            : null;
        _themeBubbleMotionEnabled =
            settings?.boolean('animate_outgoing_message_fill') == true &&
            MotionLevel.of(context).spatial;
        final motion = _themeBubbleMotionEnabled
            ? (_themeBubbleMotion ??= AnimationController(
                vsync: this,
                duration: const Duration(milliseconds: 460),
              ))
            : null;
        return Theme(
          data: withConversationTheme(base, settings, motion: motion),
          child: _ChatAppearanceUpdate(
            revision: _vm.appearanceListenable.value,
            child: child!,
          ),
        );
      },
    );
    if (isDesktopPlatform) {
      return DesktopChatPasteShortcuts(
        controller: _desktopPaste,
        canPaste: () =>
            _canUseDesktopChatInput &&
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
        onFind: _findInChat,
        child: page,
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || ChatWorkspace.dismiss(context)) return;
        final onBack = widget.onBack;
        if (onBack != null) {
          onBack();
        } else {
          NavoRouter.backFromChat(context);
        }
      },
      child: page,
    );
  }

  Widget _build(BuildContext context) {
    if (kDebugMode) {
      _firstBuildMicros ??= DateTime.now().microsecondsSinceEpoch;
    }
    final c = context.colors;
    if (context.watch<AppLockController>().decoyMode) {
      return _decoyEmptyChat(c);
    }
    // Only a confirmed private peer uses the invitation preview. Public
    // chats retain history/loading/error states and the bottom join action.
    if (_vm.shouldShowJoinPreview) {
      return ChatMessageNavigationScope(
        chatId: widget.chatId,
        currentThreadId: () => _vm.messageThreadId,
        scrollToMessage: _scrollToMessage,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: ChatWallpaperLayer(
            conversationWallpaper: _conversationWallpaper(context),
            serverWallpaper: _vm.appearance.effectiveBackground(
              _vm.emojiChatThemes,
              Theme.of(context).brightness,
            ),
            darkThemeDimming:
                _vm.appearance.background?.integer('dark_theme_dimming') ?? 0,
            child: _joinScreenBody(),
          ),
        ),
      );
    }
    final chatPage = ChatMessageNavigationScope(
      chatId: widget.chatId,
      currentThreadId: () => _vm.messageThreadId,
      scrollToMessage: _scrollToMessage,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: true,
        body: Shortcuts(
          shortcuts: <ShortcutActivator, Intent>{
            const SingleActivator(LogicalKeyboardKey.escape):
                const ClearReplyIntent(),
            const SingleActivator(LogicalKeyboardKey.pageUp):
                const ScrollTranscriptIntent(ScrollTranscriptKind.pageUp),
            const SingleActivator(LogicalKeyboardKey.pageDown):
                const ScrollTranscriptIntent(ScrollTranscriptKind.pageDown),
            const SingleActivator(LogicalKeyboardKey.home):
                const ScrollTranscriptIntent(ScrollTranscriptKind.home),
            const SingleActivator(LogicalKeyboardKey.end):
                const ScrollTranscriptIntent(ScrollTranscriptKind.end),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              ClearReplyIntent: _ClearReplyAction(
                hasReply: () => _vm.composerReplyTo != null,
                clear: () => _vm.setReply(null),
              ),
              ScrollTranscriptIntent:
                  TextInputGuardedAction<ScrollTranscriptIntent>(
                    onInvoke: (intent) {
                      _scrollTranscript(intent.kind);
                      return null;
                    },
                  ),
            },
            child: DropTarget(
              enable: _canAcceptDesktopDrops,
              onDragEntered: (_) {
                if (!_canAcceptDesktopDrops) return;
                _draggingDesktopFiles = true;
              },
              onDragExited: (_) {
                if (!mounted || !_draggingDesktopFiles) return;
                _draggingDesktopFiles = false;
              },
              onDragDone: (detail) {
                if (!_canAcceptDesktopDrops) return;
                _draggingDesktopFiles = false;
                unawaited(_handleDesktopFileDrop(detail));
              },
              child: ChatWallpaperLayer(
                conversationWallpaper: _conversationWallpaper(context),
                serverWallpaper: _vm.appearance.effectiveBackground(
                  _vm.emojiChatThemes,
                  Theme.of(context).brightness,
                ),
                darkThemeDimming:
                    _vm.appearance.background?.integer('dark_theme_dimming') ??
                    0,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onBackSwipePointerDown,
                  onPointerMove: _onBackSwipePointerMove,
                  onPointerUp: _onBackSwipePointerEnd,
                  onPointerCancel: (_) => _resetBackSwipe(),
                  child: Stack(
                    key: _actionMenuHostKey,
                    children: [
                      Positioned.fill(
                        child: ListenableBuilder(
                          listenable: _topicLayoutRevision,
                          builder: (context, _) => _dmConversationArea(),
                        ),
                      ),
                      if (_actionTarget != null && !_isSelecting)
                        _actionMenuOverlay(),
                      if (_reactionFlight case final flight?
                          when flight.chat == _vm.chatId)
                        Positioned.fill(
                          key: ObjectKey(flight.start),
                          child: IgnorePointer(
                            child: ExcludeSemantics(
                              child: ReactionFlight(
                                start: flight.start,
                                end: flight.end,
                                emoji: flight.emoji,
                                onEnd: () {
                                  if (mounted && _reactionFlight == flight) {
                                    setState(() => _reactionFlight = null);
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      if (_dismissal case final bounds?)
                        Positioned.fromRect(
                          rect: bounds,
                          child: IgnorePointer(
                            child: DismissalTrace(
                              key: ObjectKey(bounds),
                              onEnd: () {
                                if (mounted && identical(bounds, _dismissal))
                                  setState(() => _dismissal = null);
                              },
                            ),
                          ),
                        ),
                      if (_vm.isTelegramTosRestricted) _restrictedChatOverlay(),
                      ListenableBuilder(
                        listenable: _ui.dragRevision,
                        builder: (context, _) => _desktopDropOverlay(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return glass.GlassPage(
      enableBackgroundSampling: false,
      child: glass.GlassBackdropGroup(child: RepaintBoundary(child: chatPage)),
    );
  }

  void _scrollTranscript(ScrollTranscriptKind kind) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _session.userScrollStarted();
    switch (kind) {
      case ScrollTranscriptKind.pageUp:
        _anchoredViewportKey.currentState?.scrollBy(
          -position.viewportDimension * 0.85,
          animated: true,
        );
      case ScrollTranscriptKind.pageDown:
        _anchoredViewportKey.currentState?.scrollBy(
          position.viewportDimension * 0.85,
          animated: true,
        );
      case ScrollTranscriptKind.home:
        _anchoredViewportKey.currentState?.scrollBy(
          position.minScrollExtent - position.pixels,
          animated: true,
        );
      case ScrollTranscriptKind.end:
        unawaited(_returnToLatest());
    }
  }

  bool get _canUseDesktopChatInput =>
      mounted &&
      isDesktopPlatform &&
      TickerMode.of(context) &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode &&
      _vm.canSendAnyMessages &&
      !_vm.requiresDirectMessagesTopicSelection &&
      !_isForumTopicOverview &&
      !_vm.shouldShowJoinPreview &&
      !_isSelecting &&
      !_vm.isTelegramTosRestricted;

  bool get _canAcceptDesktopDrops =>
      _canUseDesktopChatInput &&
      isVisualForegroundLifecycle(WidgetsBinding.instance.lifecycleState);

  Future<void> _handleDesktopFileDrop(DropDoneDetails detail) async {
    if (!_canAcceptDesktopDrops) return;
    final paths = detail.files
        .map((f) => f.path)
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) return;
    // 编辑媒体消息时，拖入的文件用于替换媒体而不是发新消息（官方行为）。
    final editing = _vm.editingMessage;
    if (editing != null && editing.hasEditableMedia) {
      _vm.setEditingReplacement(
        kind: classifyLocalMedia(paths.first),
        path: paths.first,
      );
      return;
    }
    await sendLocalMediaPaths(context: context, vm: _vm, paths: paths);
  }

  Widget _desktopDropOverlay() {
    return Positioned.fill(
      child: NavoDropFeedback(
        active: _draggingDesktopFiles && _canAcceptDesktopDrops,
        label: AppStringKeys.composerDropToSend.l10n(context),
      ),
    );
  }

  Widget _restrictedChatOverlay() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mask = isDark
        ? Colors.black.withValues(alpha: 0.56)
        : Colors.black.withValues(alpha: 0.18);
    return Positioned.fill(
      child: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: ColoredBox(color: mask, child: const SizedBox.expand()),
          ),
          Center(child: _restrictedChatCard()),
        ],
      ),
    );
  }

  Widget _restrictedChatCard() {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.dark.card : AppColors.light.card;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 36),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppRadius.control),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.16),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStringKeys.chatRestrictedTitle.l10n(context),
              textAlign: TextAlign.center,
              style: AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              AppStringKeys.chatRestrictedTelegramTosMessage.l10n(context),
              textAlign: TextAlign.center,
              style: AppTextStyle.callout(
                c.textSecondary,
              ).copyWith(height: 1.35),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: _restrictedActionButton(
                    label: AppStringKeys.chatInfoLeaveGroup.l10n(context),
                    color: context.colors.danger,
                    onTap: _leaveRestrictedChat,
                  ),
                ),
                Container(width: 0.5, height: 24, color: c.divider),
                Expanded(
                  child: _restrictedActionButton(
                    label: AppStringKeys.chatRestrictedAcknowledge.l10n(
                      context,
                    ),
                    color: context.colors.action,
                    onTap: _acknowledgeRestrictedChat,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _restrictedActionButton({
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.body(color, weight: AppTextWeight.medium),
          ),
        ),
      ),
    );
  }

  void _acknowledgeRestrictedChat() {
    final onBack = widget.onBack;
    if (onBack != null) {
      onBack();
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  void _leaveAfterBlockingPeer() {
    final onBack = widget.onBack;
    if (onBack != null) {
      onBack();
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _leaveRestrictedChat() async {
    try {
      await _vm.leaveChat();
      if (!mounted) return;
      final onBack = widget.onBack;
      if (onBack != null) {
        onBack();
      } else {
        final navigator = Navigator.of(context);
        if (navigator.canPop()) navigator.pop();
      }
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatRestrictedLeaveFailed, {
          'value1': error,
        }),
      );
    }
  }

  BorderRadius _transcriptEdgeRadius() {
    final paneRadius = ScrollEdgeClipScope.radiusOf(context);
    if (paneRadius == BorderRadius.zero) return paneRadius;
    final hasRail = _canSelectTopic;
    final hasSideRail = hasRail && _dmTopicsVertical;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final aboveKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return BorderRadius.only(
      topLeft: hasRail ? Radius.zero : paneRadius.topLeft,
      topRight: hasRail ? Radius.zero : paneRadius.topRight,
      bottomLeft: aboveKeyboard || (hasSideRail && isLtr)
          ? Radius.zero
          : paneRadius.bottomLeft,
      bottomRight: aboveKeyboard || (hasSideRail && !isLtr)
          ? Radius.zero
          : paneRadius.bottomRight,
    );
  }

  Widget _transcriptLayer(EdgeInsets insets) {
    // A failed background jump/prefetch must not cover an already readable
    // transcript. Only a failure that prevents the first readable viewport is
    // blocking enough to own the centered status surface.
    // Only the completed opening transaction owns this surface. A failed
    // unread probe may still be recovering through a local/latest page.
    final failed = _session.phase == ConversationPhase.failed;
    final failureStatus = failed
        ? TextButton.icon(
            onPressed: () async {
              final failedCommand = _session.failedCommand;
              _session.retry();
              if (failedCommand?.intent == ConversationIntent.message &&
                  failedCommand?.messageId != null) {
                unawaited(_locateMessage(failedCommand!.messageId!));
                return;
              }
              final version = _session.version;
              if (_vm.initialMetadataError || _vm.initialHistoryError) {
                _postRevealWorkScheduled = false;
                _vm.retryInitialMetadata();
                return;
              }
              if (_vm.threadHistoryError) await _vm.retryThreadHistory();
              if (mounted && _session.owns(version)) {
                unawaited(_openConversation());
              }
            },
            icon: const Icon(NavoGlyph.arrowsRotate),
            label: Text(
              AppStrings.t(
                _vm.initialMetadataError && _vm.initialMetadataConnectionError
                    ? AppStringKeys.chatInitialConnectionRetry
                    : _vm.initialMetadataError ||
                          _vm.initialHistoryError ||
                          _vm.threadHistoryError ||
                          _session.failure == ConversationFailure.network
                    ? AppStringKeys.chatInitialRequestRetry
                    : AppStringKeys.chatInitialPositionRetry,
              ),
            ),
          )
        : null;
    return Stack(
      // Status-only non-positioned children can shrink to zero width. The
      // transcript is Positioned.fill and cannot determine this Stack's size.
      fit: StackFit.expand,
      children: [
        // 揭示前转录内容不绘制（仍参与布局/锚定）：骨架层保持透明露出
        // 壁纸，内容不会透过骨架形成“阴影”；揭示时淡入切换。
        Positioned.fill(
          child: ChatInitialSurface(
            revealed: _initialRevealed,
            status: failureStatus,
            child: _transcript(insets),
          ),
        ),
        // 首屏加载/定位期间用占位气泡骨架盖住消息区：内容到达但初始定位
        // 未完成时也继续覆盖，避免“本地页顶部闪现 → 瞬跳目标”的打开
        // 跳跃；定位落地（_initialRevealed）后才揭示，空聊天/加载失败
        // 也会在 initialLoaded 后正常隐藏。
        ListenableBuilder(
          listenable: Listenable.merge([_vm, _vm.transcriptListenable]),
          builder: (context, _) {
            if (failed ||
                _initialRevealed ||
                (_vm.initialLoaded && _vm.messages.isEmpty) ||
                !_skeletonVisible) {
              return const SizedBox.shrink();
            }
            return Positioned.fill(
              child: IgnorePointer(child: _ChatLoadingSkeleton()),
            );
          },
        ),
        Positioned.fill(
          child: ListenableBuilder(
            listenable: Listenable.merge([_vm, _vm.transcriptListenable]),
            builder: (context, _) => _vm.showBotDescription
                ? BotDescriptionCard(description: _vm.botDescription!)
                : const SizedBox.shrink(),
          ),
        ),
        Positioned.fill(
          child: ScrollEdgeFrost(
            insets: insets,
            blurBackdrop: true,
            borderRadius: _transcriptEdgeRadius(),
          ),
        ),
        if (_isSelecting)
          Padding(padding: insets, child: _selectToHereButton()),
        ListenableBuilder(
          listenable: Listenable.merge([_vm, _ui.jumpRevision]),
          builder: (context, _) {
            if (!_showScrollShortcuts) return const SizedBox.shrink();
            return Positioned(
              right: 16,
              bottom: insets.bottom + 8,
              child: _scrollShortcutButtons(),
            );
          },
        ),
        ListenableBuilder(
          listenable: _vm,
          builder: (context, _) {
            if (!_vm.hasDirectMessages ||
                !_vm.isDirectMessagesGroup ||
                !_vm.isChatStaff) {
              return const SizedBox.shrink();
            }
            return Positioned(
              left: 16,
              bottom: insets.bottom + 8,
              child: _channelDmButton(),
            );
          },
        ),
      ],
    );
  }

  Widget _transcriptTopBars() {
    final showPinned =
        !_isSelecting && _vm.pinnedMessage != null && !_vm.pinnedDismissed;
    final showJoinRequests =
        !_isSelecting &&
        _vm.canManageJoinRequests &&
        _vm.pendingJoinRequestCount > 0;
    final showOwnerBanner =
        AdConfig.ownerAdsEnabled &&
        !_vm.isSecretChat &&
        !_vm.isSavedMessages &&
        (_vm.peerIsBot || _vm.isGroup || _vm.isChannel) &&
        _ownerAds.hasEnabledFor(OwnerAdSlot.banner) &&
        !_ownerBannerDismissed;
    if (!showPinned && !showJoinRequests && !showOwnerBanner) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showJoinRequests) _joinRequestsBar(),
          if (showJoinRequests && (showPinned || showOwnerBanner))
            const SizedBox(height: 8),
          // 同时有 owner banner 与置顶消息时：同一行左右分栏。
          if (showPinned && showOwnerBanner)
            Row(
              children: [
                Expanded(
                  child: OwnerAdBannerCarousel(
                    controller: _ownerAds,
                    onDismissed: _dismissOwnerBanner,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: _pinnedBar(_vm.pinnedMessage!)),
              ],
            )
          else ...[
            if (showPinned) _pinnedBar(_vm.pinnedMessage!),
            if (showOwnerBanner)
              OwnerAdBannerCarousel(
                controller: _ownerAds,
                onDismissed: _dismissOwnerBanner,
              ),
          ],
        ],
      ),
    );
  }

  /// 官方风格：频道开启私信后，左下角悬浮 💬 直达频道主私信。
  Widget _channelDmButton() {
    return Tooltip(
      message: AppStrings.t(AppStringKeys.channelDmButtonTooltip),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openChannelDm,
        child: glassSurface(
          semantic: GlassSemantic.control,
          width: 44,
          height: 44,
          showShadow: true,
          borderRadius: BorderRadius.circular(AppRadius.sheet),
          child: AppIcon(
            HeroAppIcons.message,
            size: 22,
            color: context.colors.action,
          ),
        ),
      ),
    );
  }

  Future<void> _openChannelDm() async {
    await openChannelDirectMessages(
      context,
      chatId: widget.chatId,
      title: _vm.peerTitle,
    );
  }

  bool get _showScrollShortcuts =>
      _vm.unreadMentionCount > 0 ||
      _vm.unreadReactionCount > 0 ||
      _shouldShowJumpToBottom ||
      _ownerInterstitialAvailable;

  bool get _ownerInterstitialAvailable =>
      AdConfig.ownerAdsEnabled &&
      !_vm.isSecretChat &&
      !_vm.isSavedMessages &&
      _ownerAds.hasEnabledFor(OwnerAdSlot.interstitial);

  Widget _scrollShortcutButtons() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_ownerInterstitialAvailable) ...[
          OwnerAdBreathingLight(onTap: _playOwnerInterstitial),
          const SizedBox(height: 10),
        ],
        if (_vm.unreadMentionCount > 0) ...[
          ChatJumpToMentionButton(
            badgeCount: _vm.unreadMentionCount,
            onTap: _jumpToNextMention,
          ),
          const SizedBox(height: 10),
        ],
        if (_vm.unreadReactionCount > 0) ...[
          ChatJumpToMentionButton(
            reaction: true,
            badgeCount: _vm.unreadReactionCount,
            onTap: _jumpToNextReaction,
          ),
          const SizedBox(height: 10),
        ],
        if (_shouldShowJumpToBottom) _jumpToBottomButton(),
      ],
    );
  }

  void _playOwnerInterstitial() {
    final creative = _ownerAds.nextFor(OwnerAdSlot.interstitial);
    if (creative == null) return;
    final displayId = Object();
    unawaited(() async {
      OwnerAdInterstitialAction? result;
      try {
        result = await showGlassModalPanel<OwnerAdInterstitialAction>(
          context: context,
          maxWidth: 480,
          builder: (modalContext) {
            _ownerAdModalContext = modalContext;
            return OwnerAdInterstitialDialog(creative: creative);
          },
        );
      } catch (_) {
        return;
      } finally {
        _ownerAdModalContext = null;
      }
      if (!mounted || result == OwnerAdInterstitialAction.clicked) return;
      await _promptPlusFromClosedAd(
        source: AdSource.owner,
        kind: AdPlacementKind.ownerInterstitial,
        displayId: displayId,
      );
    }());
  }

  void _jumpToNextMention() => _jumpToAttention(reactions: false);

  void _jumpToNextReaction() => _jumpToAttention(reactions: true);

  void _jumpToAttention({required bool reactions}) {
    if (_attentionJumpPending || !_canReadViewport) return;
    _attentionJumpPending = true;
    final scope = _session.scope;
    unawaited(() async {
      try {
        final id = await (reactions
            ? _vm.jumpToNextUnreadReaction()
            : _vm.jumpToNextUnreadMention());
        if (!mounted || scope != _session.scope) return;
        if (id == null) {
          showToast(context, AppStringKeys.chatJumpToMessageFailed);
          return;
        }
        final ok = await _locateMessage(id);
        if (!mounted || scope != _session.scope || !_canReadViewport) return;
        if (ok) {
          // Exposure may already have sent this receipt during landing.
          if (reactions) {
            await _vm.completeUnreadReactionJump(id);
          } else {
            await _vm.completeUnreadMentionJump(id);
          }
          return;
        }
        showToast(context, AppStringKeys.chatJumpToMessageFailed);
      } catch (_) {
        if (mounted && scope == _session.scope)
          showToast(context, AppStringKeys.chatJumpToMessageFailed);
      } finally {
        _attentionJumpPending = false;
      }
    }());
  }

  bool get _shouldShowNewMessagesBanner {
    if (_remainingUnreadBelowViewport() <= 0) return false;
    if (_isAtLoadedBottom()) return false;
    // 未读分隔线快照或权威 unreadCount 未耗尽前保持显示（官方式未读
    // 语义：未读随阅读保留/递减）；仅实时新消息计数时遵循 _bannerDismissed。
    if (_bannerDismissed &&
        _liveNewMessageCount <= 0 &&
        _vm.activeUnreadCount <= 0 &&
        _vm.unreadDividerAfterMessageId == null) {
      return false;
    }
    return true;
  }

  bool get _shouldShowJumpToBottom {
    if (_isAtLoadedBottom()) return false;
    return _showJumpDown || _shouldShowNewMessagesBanner;
  }

  /// 未读打开时右下角徽标的“剩余未读”：以打开时的分隔线快照为基数，
  /// 减去已经滚过（视口底部之上）的未读区消息，随滚动逐渐归零；未加载
  /// 的未读尾部仍计入快照（它们确实还在视口下方）。无分隔线快照时
  /// 回落 TDLib unreadCount + 实时新消息数。
  ///
  /// 视口底部用 extent-cache 像素索引而非比例索引：加载更久历史时窗口
  /// 顶部增长、锚点补偿保持同一消息在同一像素，像素索引稳定，不会让
  /// 计数来回跳；并按（像素桶/24px、窗口长度、分隔线快照）记忆化，
  /// 避免滚动与历史加载过程中逐帧全量重算造成卡顿/卡死。
  int _remainingUnreadBelowViewport() {
    final afterId = _vm.unreadDividerAfterMessageId;
    final snapshot = _vm.unreadDividerCount;
    if (afterId == null || snapshot <= 0) {
      return _vm.hasNewerHistory
          ? _vm.activeUnreadCount
          : math.max(_vm.activeUnreadCount, _liveNewMessageCount);
    }
    if (!_scrollLayoutReady || _vm.messages.isEmpty) return snapshot;
    final visibleIds = _session.exposure?.messageIds;
    if (visibleIds == null || visibleIds.isEmpty) return snapshot;
    final bottomId = visibleIds.reduce(math.max);
    var remaining = snapshot;
    for (final m in _vm.messages) {
      if (m.isOutgoing) continue;
      if (m.id > afterId && m.id <= bottomId) remaining--;
    }
    _unreadBadgeMemoCount = math.max(0, remaining);
    return _unreadBadgeMemoCount + _liveNewMessageCount;
  }

  /// Floating button near the composer to return to the newest
  /// message; badge shows unread / live new-message count below the viewport.
  Widget _jumpToBottomButton() {
    // 未读打开（分隔线快照存在）时徽标显示“剩余未读”，随滚动递减，
    // 避免角标永远停在打开时的数字或随打开即已读消失。
    final count = _remainingUnreadBelowViewport();
    return ChatJumpToBottomButton(onTap: _returnToLatest, badgeCount: count);
  }

  // MARK: - Composer area (input bar / join bar / disabled bar)

  Widget _conversationHeader() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ListenableBuilder(
        listenable: Listenable.merge([_vm.chromeListenable, _selection]),
        builder: (context, _) => _isSelecting
            ? MotionCue(
                initial: true,
                kind: MotionKind.expand,
                child: _selectionHeader(),
              )
            : _header(),
      ),
      if (_vm.isGroup || _vm.isChannel)
        ChatGroupCallBanner(
          key: ValueKey(widget.chatId),
          chatId: widget.chatId,
        ),
      ListenableBuilder(
        listenable: _vm.chromeListenable,
        builder: (context, _) =>
            ChatActionBarStrip(vm: _vm, onLeave: _leaveAfterBlockingPeer),
      ),
      ListenableBuilder(
        listenable: _vm.chromeListenable,
        builder: (context, _) => _aiAssistStrips(),
      ),
    ],
  );

  Widget _dmConversationArea() {
    final header = _conversationHeader();
    final hasTopicRail = _canSelectTopic;
    final conversation = ScrollUnderChrome(
      bodyBuilder: (context, insets) => TranscriptCoalescedBuilder(
        listenable: Listenable.merge([_vm.transcriptListenable, _session]),
        coalesce: () => !_vm.initialLoaded,
        builder: (context) {
          _vm.openTrace.builds++;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncAutoTranslateViewport();
          });
          final transcript = _transcriptLayer(insets);
          return RepaintBoundary(
            child: kReleaseMode
                ? transcript
                : ChatOpenProbe(trace: _vm.openTrace, child: transcript),
          );
        },
      ),
      header: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!hasTopicRail) header,
          ListenableBuilder(
            listenable: Listenable.merge([_vm, _selection]),
            builder: (context, _) => _transcriptTopBars(),
          ),
        ],
      ),
      footer: _conversationBottomBar(),
    );
    if (!hasTopicRail) return conversation;
    final rail = ListenableBuilder(
      listenable: Listenable.merge([
        _vm,
        if (_vm.isForum) ForumTopicController.shared,
      ]),
      builder: (context, _) => _dmTopicRail(),
    );
    // Keep the rail in its own repaint boundary.  Thread changes replace only
    // the transcript and composer state; the selector itself never leaves the
    // route or participates in a route transition.
    final railHost = Hero(
      tag: 'topic-rail:${widget.chatId}',
      flightShuttleBuilder: (context, animation, direction, from, to) =>
          // Keep the source rail stable even if a surrounding navigator is
          // animating for an unrelated action.
          from.widget,
      child: RepaintBoundary(child: rail),
    );
    return Column(
      children: [
        header,
        Expanded(
          child: TopicRailLayout(
            vertical: _dmTopicsVertical,
            rail: railHost,
            conversation: conversation,
          ),
        ),
      ],
    );
  }

  Widget _conversationBottomBar() => ListenableBuilder(
    listenable: Listenable.merge([
      _vm.composerListenable,
      _selection,
      _selection.textModeListenable,
    ]),
    builder: (context, _) {
      final children = [
        _composerArea(),
        _selectionActionBar(),
        _textSelectionBar(),
      ];
      // Keep the composer mounted and reserve one stable bottom-chrome
      // extent. Replacing it with a shorter selection bar used to
      // resize the transcript while the drag handles were active,
      // which looked like the selected message jumping vertically.
      return ListenableBuilder(
        listenable: _selection.textSelectionListenable,
        builder: (context, _) {
          final mode = _isSelecting
              ? 1
              : _selection.textSelectingMessageId != null &&
                    _selection.textSelection.trim().isNotEmpty
              ? 2
              : 0;
          // [children] is captured outside this narrow listener. Dragging
          // a selection updates only the active bar/index and does not
          // rebuild the hidden composer on every changed character.
          return ConversationBottomModeHost(index: mode, children: children);
        },
      );
    },
  );

  void _toggleTopicLayout() {
    setState(() => _dmTopicsVertical = !_dmTopicsVertical);
    unawaited(
      context.read<ThemeController>().saveTopicRailVertical(
        _accountSlot,
        widget.chatId,
        _dmTopicsVertical,
      ),
    );
  }

  ForumTopicItem _railTopic(ForumTopicOption option) => ForumTopicItem(
    id: option.id,
    name: option.name,
    iconCustomEmojiId: option.iconCustomEmojiId,
    iconColor: option.iconColor,
    isClosed: option.isClosed,
    isGeneral: option.isGeneral,
    isHidden: option.isHidden,
    isPinned: option.isPinned,
    creatorId: option.creatorId,
    unreadCount: option.unreadCount,
  );

  Widget _dmTopicRail() {
    final isForum = _vm.isForum;
    final controller = ForumTopicController.shared;
    final id = widget.chatId;
    final requesting = isForum && !_requestedForumRail;
    if (requesting) {
      _requestedForumRail = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_canSelectTopic ||
            TdClient.shared.activeSlot != _accountSlot) {
          return;
        }
        unawaited(controller.load(id));
        unawaited(controller.ensurePermissions(id));
      });
    }
    final useCache = controller.hasPage(id) && !controller.hasSearch(id);
    final topics = !isForum
        ? const <ForumTopicItem>[]
        : useCache
        ? controller.topicsOf(id).where((t) => !t.isHidden).toList()
        : [
            for (final t in _vm.forumTopics)
              if (!t.isHidden) _railTopic(t),
          ];
    final senders = _vm.dmTopics.toList(growable: false);
    final count = isForum ? topics.length : senders.length;
    final more = isForum && useCache && controller.canLoadMore(id);
    final create =
        isForum &&
        (controller.canCreateTopics(id) || controller.canManageTopics(id));
    final retry =
        count == 0 &&
        _vm.topicListFailed &&
        (isForum
            ? !requesting &&
                  !useCache &&
                  !controller.isLoading(id) &&
                  !_vm.forumTopicsLoading
            : !_vm.dmTopicsLoading);
    return TopicRail(
      vertical: _dmTopicsVertical,
      onToggle: _toggleTopicLayout,
      itemCount: 1 + count + (more || retry ? 1 : 0) + (create ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return _dmTopicItem(
            title: AppStrings.t(AppStringKeys.topicChatAllTopics),
            icon: AppIcon(
              HeroAppIcons.solidMessage,
              color: context.colors.action,
              size: 23,
            ),
            selected: !_vm.isThreadMode,
            onTap: _openTopicOverview,
          );
        }
        if (index <= count) {
          if (!isForum) {
            final sender = senders[index - 1];
            final name = sender.senderName.isEmpty
                ? AppStrings.t(AppStringKeys.topicChatTopicTitle)
                : sender.senderName;
            return _dmTopicItem(
              title: name,
              icon: PhotoAvatar(
                title: name,
                photo: sender.senderPhoto,
                size: 27,
              ),
              selected:
                  _vm.isDirectMessagesTopic && _vm.messageThreadId == sender.id,
              unread: sender.unreadCount,
              marked: sender.isMarkedAsUnread,
              onTap: () => _openTopicMode(sender.id),
              onMenu: (_) => unawaited(_showDmTopicActions(sender)),
            );
          }
          final topic = topics[index - 1];
          return _dmTopicItem(
            title: topic.name,
            icon: _topicIcon(
              topic.iconCustomEmojiId,
              topic.iconColor,
              topic.isGeneral,
              context.colors,
            ),
            selected: _vm.isThreadMode && _vm.messageThreadId == topic.id,
            unread: topic.unreadCount,
            marked: controller.isLocallyUnread(id, topic.id),
            onTap: () => _switchTopic(topic.id),
            onMenu: (anchor) =>
                unawaited(_showForumTopicActions(topic.id, anchor: anchor)),
          );
        }
        if (index == count + 1 && (more || retry)) {
          return _dmTopicItem(
            title: AppStrings.t(
              !more || controller.loadMoreFailed(id)
                  ? AppStringKeys.startupRetry
                  : AppStringKeys.giftWallLoadMore,
            ),
            icon: AppIcon(
              HeroAppIcons.arrowsRotate,
              size: 19,
              color: context.colors.action,
            ),
            selected: false,
            onTap: () {
              if (!isForum) {
                unawaited(_vm.loadDirectMessagesTopics());
              } else if (more) {
                unawaited(controller.loadMore(id));
              } else {
                unawaited(controller.load(id, refresh: true));
              }
            },
          );
        }
        return _dmTopicItem(
          title: AppStrings.t(AppStringKeys.forumTopicCreateTitle),
          icon: AppIcon(
            HeroAppIcons.plus,
            size: 20,
            color: context.colors.action,
          ),
          selected: false,
          onTap: () => unawaited(_createTopicFromTabs()),
        );
      },
    );
  }

  Widget _dmTopicItem({
    required String title,
    required Widget icon,
    required bool selected,
    int unread = 0,
    bool marked = false,
    required VoidCallback onTap,
    ValueChanged<Rect?>? onMenu,
  }) {
    final c = context.colors;
    final indicator = unread > 0
        ? Badge(label: Text(unread > 999 ? '999+' : '$unread'))
        : marked
        ? const Badge()
        : null;
    return Semantics(
      selected: selected,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onMenu == null ? null : () => onMenu(null),
          onSecondaryTapDown: onMenu == null
              ? null
              : (details) => onMenu(details.globalPosition & Size.zero),
          child: Container(
            constraints: _dmTopicsVertical
                ? const BoxConstraints(minHeight: 56)
                : const BoxConstraints(minWidth: 62),
            margin: const EdgeInsets.all(2),
            padding: EdgeInsets.symmetric(
              horizontal: _dmTopicsVertical ? 2 : 8,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: selected ? c.action.withValues(alpha: .13) : null,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: _dmTopicsVertical
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: 28,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            icon,
                            if (indicator != null)
                              PositionedDirectional(
                                end: 0,
                                top: 0,
                                child: indicator,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.tiny(
                          selected ? c.action : c.textPrimary,
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      icon,
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.callout(
                            selected ? c.action : c.textPrimary,
                          ),
                        ),
                      ),
                      if (indicator != null) ...[
                        const SizedBox(width: 5),
                        indicator,
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _composerArea() {
    final composer = _buildComposer();
    final ownerButtons = _showOwnerBottomButtons
        ? _ownerBottomButtonsBar()
        : const SizedBox.shrink();
    if (!_vm.canSendAnyMessages) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [ownerButtons, composer],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Builder(builder: _smartReplySuggestionStrip),
        ownerButtons,
        composer,
      ],
    );
  }

  /// Owner 底部按钮广告条：群/Bot/频道统一对所有查看者展示，
  /// 不依赖发送权限（底部按钮为纯链接）。
  bool get _showOwnerBottomButtons =>
      AdConfig.ownerAdsEnabled &&
      !_vm.isSecretChat &&
      !_vm.isSavedMessages &&
      _ownerAds.hasEnabledFor(OwnerAdSlot.bottom);

  Widget _ownerBottomButtonsBar() {
    final buttons = <OwnerAdCreative>[];
    for (var i = 0; i < ownerAdMaxBottomButtons; i++) {
      final creative = _ownerAds.forSlot(OwnerAdSlot.bottom, i);
      if (creative == null) break;
      buttons.add(creative);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetric.floatingChromeInset,
      ),
      child: OwnerAdBottomBar(buttons: buttons, onTap: _onOwnerBottomButton),
    );
  }

  void _onOwnerBottomButton(OwnerAdCreative b) {
    if (b.actionType == 'send_text') {
      if (!_vm.canSendBasicMessages) return;
      final text = b.text.trim().isNotEmpty ? b.text : b.title;
      if (text.isEmpty) return;
      _vm.sendFormatted(text, []);
    } else if (b.ctaUrl.trim().isNotEmpty) {
      unawaited(openLink(context, b.ctaUrl));
    }
  }

  Widget _buildComposer() {
    if (_vm.requiresDirectMessagesTopicSelection || _isForumTopicOverview) {
      return _topicSelectionComposer(
        _isForumTopicOverview
            ? AppStringKeys.forumTopicSelectHint.l10n(context)
            : AppStringKeys.channelDmSelectUserHint.l10n(context),
      );
    }
    // Keep the composer available while editing a caption/text even if the
    // channel mute bar would otherwise replace it.
    if (_vm.editingMessage != null) {
      return ChatInputBar(
        key: ValueKey((_vm, _vm.messageThreadId)),
        vm: _vm,
        onStartCall: _startCall,
        desktopPasteController: _desktopPaste,
        systemKeyboardVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
      );
    }
    if (_vm.showBotStart) return _botStartBar();
    if (_vm.canSendAnyMessages) {
      return ChatInputBar(
        key: ValueKey((_vm, _vm.messageThreadId)),
        vm: _vm,
        onStartCall: _startCall,
        desktopPasteController: _desktopPaste,
        systemKeyboardVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
      );
    }
    // Discussion threads / channel DMs allow messaging without joining.
    if (!_vm.isMember &&
        _vm.canJoin &&
        !_vm.isThreadMode &&
        !_vm.isDirectMessagesGroup) {
      return _joinBar();
    }
    // Subscribed to a channel you can't post in → mute/unmute (like official).
    if (_vm.isChannel && _vm.isMember && !_vm.isDirectMessagesGroup) {
      return _channelMuteBar();
    }
    if (_vm.canBoostToSend) {
      final vm = _vm;
      return SafeArea(
        top: false,
        child: glassFloatingBar(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: TextButton.icon(
            icon: const Icon(Icons.bolt_rounded),
            label: Text(
              AppStrings.t(AppStringKeys.boostToSend),
              textAlign: TextAlign.center,
            ),
            onPressed: () async {
              if (!vm.canBoostToSend) return;
              await ChatBoostView.show(
                context,
                chatId: vm.chatId,
                title: vm.peerTitle,
                unlockCount: vm.groupBoost.required,
              );
              if (mounted && identical(vm, _vm)) await vm.refreshGroupBoost();
            },
          ),
        ),
      );
    }
    return _disabledComposer(_vm.sendDisabledReason);
  }

  Widget _topicSelectionComposer(String hint) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: glassFloatingBar(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _showTopicSelector,
          child: Row(
            children: [
              AppIcon(HeroAppIcons.comments, size: 22, color: c.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(c.textSecondary),
                ),
              ),
              AppIcon(
                HeroAppIcons.next(context),
                size: 18,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _smartReplySuggestionStrip(BuildContext stripContext) {
    if (!_vm.canSendBasicMessages) return const SizedBox.shrink();
    final SmartReplyController smart;
    try {
      smart = stripContext.watch<SmartReplyController>();
    } on ProviderNotFoundException {
      return const SizedBox.shrink();
    }
    if (!smart.enabled ||
        smart.behaviorFor(widget.chatId) != SmartReplyBehavior.suggest ||
        !(stripContext.watch<SummaryController?>()?.isConfigured ?? false)) {
      return const SizedBox.shrink();
    }
    final suggestions = smart.suggestionsFor(widget.chatId);
    final suggestion = suggestions
        .where(
          (s) =>
              (s.topic ?? 0) == (_vm.messageThreadId ?? 0) ||
              (!_vm.isThreadMode &&
                  _vm.messages.any((m) => m.id == s.replyToMessageId)),
        )
        .lastOrNull;
    if (suggestion == null) {
      final issue = smart.issueFor(widget.chatId);
      if (suggestions.isNotEmpty) aiStep(AiStep.hiddenTopic);
      if (issue == null) return const SizedBox.shrink();
      final waiting = issue == 'checking' || issue == 'generating';
      if (!waiting &&
          (widget.chatId >= 0 ||
              const {
                'excluded',
                'busy',
                'cooldown',
                'fixed_cooldown',
              }.contains(issue)))
        return const SizedBox.shrink();
      final notice = smartReplyNotice(smart, widget.chatId);
      if (notice == null) return const SizedBox.shrink();
      if (widget.chatId < 0) aiStep(AiStep.statusVisible);
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: glassSurface(
          semantic: GlassSemantic.notice,
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              if (waiting)
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              else
                Icon(
                  Icons.info_outline,
                  size: 17,
                  color: context.colors.textSecondary,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    notice,
                    style: AppTextStyle.footnote(context.colors.textSecondary),
                  ),
                ),
              ),
              if (replyNeedsModel(issue))
                TextButton(
                  onPressed: () =>
                      reconnectReplyModel(stripContext, widget.chatId),
                  child: Text(tgText('选择模型', 'Choose model')),
                )
              else if (!waiting)
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => smart.dismissIssue(widget.chatId),
                  icon: const Icon(Icons.close, size: 17),
                ),
            ],
          ),
        ),
      );
    }
    if (widget.chatId < 0) aiStep(AiStep.displayed);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: glassSurface(
        semantic: GlassSemantic.notice,
        showShadow: true,
        borderRadius: BorderRadius.circular(AppRadius.control),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AppIcon(
              HeroAppIcons.wandMagicSparkles,
              size: 18,
              color: context.colors.action,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.smartReplySuggestionLabel),
                    style: AppTextStyle.tiny(
                      context.colors.action,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    suggestion.replyText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.callout(
                      c.textPrimary,
                    ).copyWith(height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () async {
                final target = _vm.messageById(suggestion.replyToMessageId);
                if (smart.integrated &&
                    (target == null ||
                        !await smart.suggestionCurrent(suggestion, target))) {
                  if (!mounted) return;
                  smart.dismissSuggestion(suggestion);
                  showToast(context, unavailableSource);
                  return;
                }
                if (!mounted ||
                    !smart.suggestionsFor(widget.chatId).contains(suggestion))
                  return;
                if (await _placeAiDraft(suggestion.replyText, target) &&
                    mounted &&
                    smart.suggestionsFor(widget.chatId).contains(suggestion)) {
                  smart.dismissSuggestion(suggestion);
                }
              },
              child: Text(AppStrings.t(AppStringKeys.draftsUse)),
            ),
            DesktopClickable(
              onTap: () => smart.dismissSuggestion(suggestion),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: AppIcon(
                  HeroAppIcons.xmark,
                  size: 18,
                  color: c.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _botStartBar() {
    // 玻璃浮层紧贴内容：安全区放到玻璃外面，内部 padding 收紧。
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: glassFloatingBar(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: SizedBox(
          width: double.infinity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              final owner = _vm;
              final sent = await owner.sendBotStart();
              if (!sent &&
                  mounted &&
                  identical(owner, _vm) &&
                  owner.showBotStart) {
                showToast(context, AppStringKeys.topicPostContentActionFailed);
              }
            },
            child: Container(
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.colors.action,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                AppStringKeys.startButton.l10n(context),
                style: AppTextStyle.bodyLarge(
                  context.colors.onAction,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _channelMuteBar() {
    final muted = _vm.isMuted;
    // 玻璃浮层紧贴内容：安全区放到玻璃外面，内部 padding 收紧。
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: glassFloatingBar(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: SizedBox(
          width: double.infinity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _vm.toggleMute(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon(
                  HeroAppIcons.solidBell,
                  size: 18,
                  color: context.colors.action,
                ),
                const SizedBox(width: 8),
                Text(
                  (muted ? AppStringKeys.chatUnmute : AppStringKeys.callMute)
                      .l10n(context),
                  style: AppTextStyle.bodyLarge(context.colors.action),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _joinFromPreview() async {
    final notice = await _vm.joinChat();
    if (mounted && notice != null) showToast(context, notice);
  }

  String get _joinActionLabel {
    if (_vm.joining) return AppStringKeys.resourceCatalogLoading;
    if (_vm.joinRequested) return AppStringKeys.chatJoinRequestSent;
    if (_vm.joinByRequest) return AppStringKeys.chatRequestToJoin;
    return _vm.isChannel
        ? AppStringKeys.chatJoinChannel
        : AppStringKeys.chatJoinGroup;
  }

  /// Bottom bar with a 加入 / 申请加入 button for a joinable chat you can preview.
  Widget _joinBar() {
    final c = context.colors;
    final requested = _vm.joinRequested;
    final label = _joinActionLabel;
    // 玻璃浮层紧贴内容：安全区放到玻璃外面，内部 padding 收紧。
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: glassFloatingBar(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: SizedBox(
          width: double.infinity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: requested || _vm.joining ? null : _joinFromPreview,
            child: Container(
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: requested ? c.searchFill : c.action,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                telegramText(label),
                style: AppTextStyle.bodyLarge(
                  requested ? c.textSecondary : context.colors.onAction,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Static bar shown when sending is blocked (muted / channel / removed).
  Widget _disabledComposer(String reason) {
    final c = context.colors;
    final canUnblock = _vm.isPeerBlockedByMe && !_vm.isPeerDeleted;
    // 玻璃浮层紧贴内容：安全区放到玻璃外面，内部 padding 收紧。
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: glassFloatingBar(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                (reason.isEmpty ? AppStringKeys.chatCannotSendMessages : reason)
                    .l10n(context),
                textAlign: TextAlign.center,
                style: AppTextStyle.callout(c.textSecondary),
              ),
              if (canUnblock) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () => unawaited(_vm.unblockPeer()),
                  child: Text(
                    AppStringKeys.chatUnblockUser.l10n(context),
                    style: AppTextStyle.body(
                      context.colors.action,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// custom join screen for a joinable chat with no previewable content.
  Widget _joinScreenBody() {
    final c = context.colors;
    final requested = _vm.joinRequested;
    final label = requested
        ? AppStringKeys.chatJoinRequestPending
        : _joinActionLabel;
    return Column(
      children: [
        _header(),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhotoAvatar(
                    title: _vm.peerTitle,
                    photo: _vm.peerPhoto,
                    size: 88,
                    square:
                        _vm.isGroup &&
                        !context.watch<ThemeController>().circularGroupAvatars,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _vm.peerTitle,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.display(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ).copyWith(fontSize: AppTextSize.sectionTitle),
                  ),
                  if (_vm.memberCount > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t(AppStringKeys.chatMemberCount, {
                        'value1': _vm.memberCount,
                      }),
                      style: AppTextStyle.callout(c.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 28),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: requested || _vm.joining ? null : _joinFromPreview,
                    child: Container(
                      height: 46,
                      constraints: const BoxConstraints(minWidth: 200),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      decoration: BoxDecoration(
                        color: requested ? c.searchFill : c.action,
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      child: Text(
                        telegramText(label),
                        style: AppTextStyle.bodyLarge(
                          requested ? c.textSecondary : context.colors.onAction,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _header() {
    final subtitle = _vm.subtitle;
    final actionActive = _vm.hasActiveChatAction;
    final top = MediaQuery.paddingOf(context).top;
    final scaler = MediaQuery.textScalerOf(context);
    final capsuleHeight = math.max(
      NavoControlMetrics.visual,
      (scaler.scale(AppTextSize.bodyLarge) * 1.1).ceilToDouble() +
          (scaler.scale(AppTextSize.caption) * 1.15).ceilToDouble() +
          4,
    );
    final targetHeight = math.max(NavoControlMetrics.target, capsuleHeight);
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: math.max(widget.headerHeight, targetHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 400;
                  final gap = compact ? 5.0 : 8.0;
                  final showExtras =
                      constraints.maxWidth >= (_vm.isForum ? 305 : 255);
                  return Row(
                    children: [
                      if (widget.showBackButton) ...[
                        _headerGlassButton(
                          icon: HeroAppIcons.back(context),
                          onTap:
                              widget.onBack ??
                              () => NavoRouter.backFromChat(context),
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                        ),
                        // 返回按钮与头像昵称胶囊之间保持明确间距。
                        SizedBox(width: gap),
                      ] else
                        const SizedBox(width: 4),
                      _headerPeerCapsule(
                        subtitle,
                        actionActive,
                        height: capsuleHeight,
                        targetHeight: targetHeight,
                      ),
                      if (showExtras && _vm.isForum) ...[
                        SizedBox(width: gap),
                        _headerGlassButton(
                          icon: _forumHeaderIcon,
                          onTap: _toggleForumHeaderMode,
                          tooltip: AppStrings.t(_forumHeaderLabel),
                        ),
                      ],
                      SizedBox(width: gap),
                      NavoGlassControlGroup(
                        height: NavoControlMetrics.target,
                        surfaceHeight: NavoControlMetrics.visual,
                        padding: EdgeInsets.zero,
                        children: [
                          _headerGlassButton(
                            icon: HeroAppIcons.magnifyingGlass,
                            onTap: _openChatSearch,
                            tooltip: AppStrings.t(
                              AppStringKeys.chatSearchHistoryTitle,
                            ),
                          ),
                          if (showExtras &&
                              !_vm.isSecretChat &&
                              !_vm.hasProtectedContent)
                            _headerGlassButton(
                              icon: HeroAppIcons.wandMagicSparkles,
                              onTap: () => unawaited(_onSummaryButtonTap()),
                              onLongPress: () =>
                                  unawaited(_onBriefingButtonTap()),
                              tooltip: AppStrings.t(
                                AppStringKeys.summarySheetTitle,
                              ),
                            ),
                          Builder(
                            builder: (anchor) => _headerGlassButton(
                              icon: HeroAppIcons.ellipsis,
                              onTap: () => unawaited(
                                _openHeaderMenu(
                                  anchor,
                                  includeHeaderExtras: !showExtras,
                                ),
                              ),
                              tooltip: AppStrings.t(AppStringKeys.chatMenuMore),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (!_ownerAds.hasEnabledFor(OwnerAdSlot.banner) &&
              shouldShowBotChatBanner(
                isBot: _vm.peerIsBot,
                botActiveUserCount: _vm.peerBotActiveUserCount,
                isSecretChat: _vm.isSecretChat,
                isSavedMessages: _vm.isSavedMessages,
                hasPinnedMessages: _vm.pinnedMessages.isNotEmpty,
              ))
            BotChatTopBanner(
              chatId: widget.chatId,
              onDismissed: () => unawaited(
                _promptPlusFromClosedAd(
                  source: AdSource.admob,
                  kind: AdPlacementKind.botBanner,
                ),
              ),
            ),
          if (widget.headerBottom != null)
            SizedBox(
              height: widget.headerBottomHeight,
              child: widget.headerBottom,
            ),
        ],
      ),
    );
  }

  Widget _headerGlassButton({
    required AppIconData icon,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    String? tooltip,
    double size = 36,
  }) {
    return glassIconButton(
      icon: icon,
      onTap: onTap,
      onLongPress: onLongPress,
      tooltip: tooltip,
      size: size,
    );
  }

  Widget _headerTitleBlock(String subtitle, bool actionActive) {
    final c = context.colors;
    final title = EntityNameLine(
      name: _vm.headerTitle,
      nameStyle: AppTextStyle.bodyLarge(
        c.textPrimary,
        weight: AppTextWeight.medium,
      ).copyWith(height: 1.1),
      isPremium: _vm.peerIsPremium && !_vm.isPeerDeleted,
      emojiStatusId: _vm.peerEmojiStatusId,
      isVerified: _vm.peerIsVerified,
      isScam: _vm.peerIsScam,
      isFake: _vm.peerIsFake,
      brandEmojiId: _vm.peerBrandEmojiId,
      showEmojiStatus: context
          .watch<ThemeController>()
          .showChatPremiumEmojiStatus,
      badgeSize: 16,
      emojiStatusSize: 18,
      animateEmojiStatus: true,
      emojiStatusIsGift: _vm.peerEmojiStatusIsCollectible,
      trailing: _canSelectTopic
          ? Padding(
              padding: const EdgeInsets.only(left: 6),
              child: AppIcon(
                HeroAppIcons.chevronDown,
                size: 14,
                color: c.textSecondary,
              ),
            )
          : null,
    );
    // Official ChatAvatarContainer: connection state replaces subtitle only.
    final content = ListenableBuilder(
      listenable: ConnectionStatus.shared,
      builder: (context, _) {
        final overlay = ConnectionStatus.shared.titleOverlay;
        final line = overlay ?? subtitle;
        return Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            if (line.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (overlay == null && actionActive && _vm.hasTypingAction)
                    const TypingCue()
                  else if (overlay == null && !actionActive && _vm.peerOnline)
                    MotionCue(
                      initial: true,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 4),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.colors.success,
                            shape: BoxShape.circle,
                          ),
                          child: const SizedBox.square(dimension: 6),
                        ),
                      ),
                    ),
                  Flexible(
                    child: Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption(
                        overlay != null
                            ? c.textSecondary
                            : (actionActive
                                  ? context.colors.action
                                  : c.textSecondary),
                      ).copyWith(height: 1.15),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
    // Never scale the complete title block to fit a long peer name. Doing so
    // makes short names and the connection subtitle visibly tiny on phones.
    // EntityNameLine owns the truncation; keep the title at the user's chat
    // font size and give it the finite width of the header capsule.
    return SizedBox(width: double.infinity, child: content);
  }

  /// 头像 + 昵称 + 状态作为一个玻璃胶囊元素：整块点击进入资料/聊天信息，
  /// 长按（论坛线程）呼出话题操作。
  Widget _headerPeerCapsule(
    String subtitle,
    bool actionActive, {
    required double height,
    required double targetHeight,
  }) {
    final square =
        _vm.isGroup && !context.watch<ThemeController>().circularGroupAvatars;
    return Expanded(
      child: SizedBox(
        height: targetHeight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _canSelectTopic ? _showTopicSelector : _openHeaderDetails,
          onLongPress: _forumThreadTopicId() == null
              ? null
              : () => unawaited(_showForumTopicActions(_forumThreadTopicId()!)),
          child: Center(
            child: glassSurface(
              height: height,
              semantic: GlassSemantic.control,
              borderRadius: BorderRadius.circular(height / 2),
              padding: const EdgeInsets.fromLTRB(5, 2, 10, 2),
              child: Row(
                children: [
                  PeerAvatarFlight(
                    chatId:
                        widget.messageThreadId == null && widget.showBackButton
                        ? widget.chatId
                        : null,
                    child: PhotoAvatar(
                      title: _vm.peerTitle,
                      photo: _vm.peerPhoto,
                      size: 30,
                      square: square,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _headerTitleBlock(subtitle, actionActive)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 频道私信群（管理员侧）在头部提供“选择会话”入口；论坛群的话题切换
  /// 统一走顶部话题标签条，不再弹选择 sheet。
  bool get _canSelectTopic =>
      (_vm.isDirectMessagesGroup && _vm.isAdministeredDirectMessagesGroup) ||
      (_vm.isForum && _forumTopicsEnabled);

  bool get _forumTopicsEnabled => _forumTopicsModeOverride ?? _vm.isForum;

  bool get _isForumTopicOverview =>
      _vm.isForum && _forumTopicsEnabled && !_vm.isThreadMode;

  void _openHeaderDetails() {
    final userId = _vm.peerUserId;
    if (!_vm.isGroup &&
        !_vm.isSecretChat &&
        !_vm.isSavedMessages &&
        userId != null &&
        userId > 0) {
      final panel = ChatWorkspace.show(
        context,
        ChatPanel.profile,
        (close) => ProfileDetailView(
          userId: userId,
          name: _vm.peerTitle,
          folderChatId: widget.chatId,
          onInspectorClose: close,
        ),
      );
      if (panel != null) return;
      unawaited(
        NavoRouter.openUserProfile(
          context,
          userId: userId,
          name: _vm.peerTitle,
          folderChatId: widget.chatId,
        ),
      );
      return;
    }
    unawaited(_openChatInfo());
  }

  Future<void> _openChatInfo() async {
    final messageId =
        await (ChatWorkspace.show(
              context,
              ChatPanel.info,
              (close) => ChatInfoView(
                searchTopic: _vm.messageTopic,
                chatId: widget.chatId,
                title: _vm.peerTitle,
                onInspectorClose: close,
              ),
            ) ??
            (_vm.isThreadMode
                ? NavoRouter.pushPage<int>(
                    context,
                    ChatInfoView(
                      chatId: widget.chatId,
                      title: _vm.peerTitle,
                      searchTopic: _vm.messageTopic,
                    ),
                  )
                : NavoRouter.openChatInfo<int>(
                    context,
                    chatId: widget.chatId,
                    title: _vm.peerTitle,
                  )));
    if (!mounted || messageId == null || messageId == 0) return;
    await _scrollToMessage(messageId);
  }

  final _searchKey = GlobalKey<ChatSearchViewState>();

  bool _findInChat() {
    if (!mounted ||
        !TickerMode.of(context) ||
        ModalRoute.of(context)?.isCurrent == false ||
        AppLockController.shared.locked ||
        AppLockController.shared.decoyMode ||
        _actionTarget != null ||
        _vm.isTelegramTosRestricted) {
      return false;
    }
    final open = _searchKey.currentState;
    if (open != null) {
      open.focusQuery();
    } else {
      unawaited(_openChatSearch());
    }
    return true;
  }

  Future<void> _organize(
    List<ChatMessage> messages, {
    bool remember = false,
  }) async {
    final owner = _vm,
        scope = owner.composerScopeVersion,
        thread = owner.messageThreadId;
    bool active() =>
        mounted &&
        identical(owner, _vm) &&
        scope == owner.composerScopeVersion &&
        thread == owner.messageThreadId &&
        !owner.isSecretChat &&
        !owner.hasProtectedContent;
    if (!active()) return;
    await ct.organize(
      context,
      messages,
      owner.chatId,
      widget.title,
      thread,
      current: active,
      remember: remember,
      jump: _scrollToMessage,
      poll: !owner.canSendPolls
          ? null
          : (question, options, valid) async {
              final draft = await NavoRouter.pushPage<(String, List<String>)>(
                context,
                PollComposerView(question: question, choices: options),
                pageKey: 'composer-poll',
              );
              if (draft == null || !active()) return false;
              if (!await valid() || !active() || !owner.canSendPolls) {
                if (mounted) showToast(context, 'toolLost');
                return false;
              }
              try {
                await owner.sendPoll(draft.$1, draft.$2);
                if (active() && _isSelecting) _exitSelection();
                return true;
              } catch (_) {
                if (mounted) showToast(context, 'toolFailed');
                return false;
              }
            },
    );
  }

  Future<void> _openChatSearch() async {
    final version = _vm.composerScopeVersion;
    final previous = _session.exposure?.messageIds.firstOrNull;
    bool mapJump = false;
    final messageId =
        await (ChatWorkspace.show(
              context,
              ChatPanel.search,
              (close) => ChatSearchView(
                key: _searchKey,
                chatId: widget.chatId,
                title: _vm.peerTitle,
                secret: _vm.isSecretChat,
                loaded: _vm.hasProtectedContent ? const [] : _vm.messages,
                onMapJump: () => mapJump = true,
                topic: _vm.messageTopic,
                onInspectorClose: close,
              ),
            ) ??
            NavoRouter.pushPage<int>(
              context,
              ChatSearchView(
                chatId: widget.chatId,
                title: _vm.peerTitle,
                secret: _vm.isSecretChat,
                loaded: _vm.hasProtectedContent ? const [] : _vm.messages,
                onMapJump: () => mapJump = true,
                topic: _vm.messageTopic,
              ),
            ));
    if (!mounted || messageId == null || messageId == 0) return;
    if (version != _vm.composerScopeVersion) return;
    final landed = await _locateMessage(messageId);
    if (landed &&
        mounted &&
        mapJump &&
        previous != null &&
        previous != messageId &&
        version == _vm.composerScopeVersion) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(ct.tr('Map')),
          action: SnackBarAction(
            label: ct.tr('Back'),
            onPressed: () {
              if (mounted && version == _vm.composerScopeVersion)
                _scrollToMessage(previous);
            },
          ),
        ),
      );
    }
  }

  ChatSummary _topicChatSummary() => ChatSummary(
    id: widget.chatId,
    title: _vm.peerTitle,
    lastMessage: '',
    lastMessageId: 0,
    date: 0,
    unreadCount: _vm.activeUnreadCount,
    order: 0,
    isMuted: _vm.isMuted,
    kind: _vm.isChannel ? ChatKind.channel : ChatKind.group,
    photo: _vm.peerPhoto,
    isForum: true,
  );

  Future<void> _maybePromptSmartReply() async {
    if (_smartReplyPromptScheduled) return;
    if (_vm.isGroup ||
        _vm.peerIsBot ||
        _vm.isSecretChat ||
        _vm.isSavedMessages) {
      return;
    }
    // Wait until peer user id is known so bot/self checks are meaningful.
    if (_vm.peerUserId == null) return;

    SmartReplyController smart;
    try {
      smart = context.read<SmartReplyController>();
    } on ProviderNotFoundException {
      return;
    }
    if (smart.integrated ||
        !smart.enabled ||
        smart.hasPreference(widget.chatId))
      return;

    _smartReplyPromptScheduled = true;
    final eligible = await smart.isEligiblePrivateChat(widget.chatId);
    if (!mounted) return;
    if (!eligible || !smart.enabled || smart.hasPreference(widget.chatId)) {
      return;
    }

    // Defer so the chat chrome finishes its first paint.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;
    if (!smart.enabled || smart.hasPreference(widget.chatId)) return;

    final turnOff = await confirmDialog(
      context,
      title: AppStringKeys.smartReplyPromptTitle,
      message: AppStringKeys.smartReplyPromptMessage,
      confirmText: AppStringKeys.smartReplyPromptDisable,
      cancelText: AppStringKeys.smartReplyPromptEnable,
      destructive: true,
    );
    if (!mounted) return;
    // Confirm = disable this chat; cancel / dismiss = keep default ON.
    smart.setChatEnabled(widget.chatId, !turnOff);
  }

  Future<void> _onSummaryButtonTap() async {
    if (_vm.isSecretChat || _vm.hasProtectedContent) {
      showToast(context, unavailableSource);
      return;
    }
    await showChatSummarySheet(
      context,
      topic: _vm.messageThreadId,
      chatId: widget.chatId,
      chatTitle: widget.title,
    );
  }

  Future<void> _onBriefingButtonTap() async {
    if (_vm.isSecretChat || _vm.hasProtectedContent) {
      showToast(context, unavailableSource);
      return;
    }
    final window = _vm.briefingWindow;
    await showChatBriefingSheet(
      context,
      topic: _vm.messageThreadId,
      chatId: widget.chatId,
      chatTitle: widget.title,
      unreadCount: window.count,
      lastReadInboxId: window.after,
      throughMessageId: window.through,
    );
  }

  Widget _aiAssistStrips() {
    final summaryOn = context.watch<SummaryController>().enabled;
    final children = <Widget>[];
    if (summaryOn &&
        !_briefingBannerDismissed &&
        _vm.activeUnreadCount >= BriefingBanner.minUnreadToShow &&
        !_isSelecting) {
      children.add(
        BriefingBanner(
          unreadCount: _vm.activeUnreadCount,
          onOpen: () => unawaited(_onBriefingButtonTap()),
          onDismiss: () => _briefingBannerDismissed = true,
        ),
      );
    }
    children.add(
      ChatMemoryCard(
        chatId: widget.chatId,
        chatTitle: widget.title,
        topic: _vm.messageThreadId,
      ),
    );
    // Index toggle row when memory exists or user wants semantic index.
    final semantic = context.watch<SemanticSearchController>();
    if (semantic.isIndexed(widget.chatId) ||
        context.watch<ChatMemoryStore>().hasNotes(widget.chatId)) {
      // lightweight — index chip lives in memory edit flow; skip extra chrome
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: children);
  }

  Future<bool> _placeAiDraft(String text, ChatMessage? target) async {
    final vm = _vm;
    final scopeVersion = vm.composerScopeVersion;
    final clientId = TdClient.shared.requestClientId;
    final previousDraft = vm.draft;
    final editing = vm.editingMessage;
    if (!vm.canSendBasicMessages) return false;
    if (previousDraft.trim().isNotEmpty || editing != null) {
      final replace = await confirmDialog(
        context,
        title: 'aiReplaceDraftTitle',
        message: 'aiReplaceDraftMessage',
      );
      if (!replace ||
          !mounted ||
          !identical(vm, _vm) ||
          vm.composerScopeVersion != scopeVersion ||
          TdClient.shared.requestClientId != clientId ||
          vm.draft != previousDraft ||
          vm.editingMessage != editing ||
          !vm.canSendBasicMessages) {
        return false;
      }
    }
    vm.applyAiDraft(text, replyTo: target);
    return true;
  }

  Future<void> _aiDraftReply(ChatMessage message) async {
    if (!context.read<SummaryController>().enabled &&
        !context.read<SummaryController>().integrated)
      return;
    final vm = _vm;
    final scopeVersion = vm.composerScopeVersion;
    final s = context.read<SummaryController>();
    final evidence = Evidence.live(
      widget.chatId,
      vm.messageThreadId,
      widget.title,
      message,
    );
    bool valid() =>
        mounted &&
        identical(vm, _vm) &&
        vm.composerScopeVersion == scopeVersion;
    if (s.integrated) {
      if (!await prepareOwnWriting(
            context,
            s,
            valid,
            task: TelegramTask.draft,
          ) ||
          !valid())
        return;
      final generation = s.generation;
      final revision = s.telegram.revision;
      var issue = SourceIssue.changed;
      final available =
          await verifiedSources(
            [evidence],
            TelegramTask.draft,
            valid,
            onIssue: (value) => issue = value,
          ) !=
          null;
      if (!valid() ||
          generation != s.generation ||
          revision != s.telegram.revision)
        return;
      if (!available) {
        final draft = await editOwnReply(
          context,
          s,
          reason: sourceIssueText(issue),
        );
        if (draft != null &&
            valid() &&
            generation == s.generation &&
            revision == s.telegram.revision)
          await _placeAiDraft(draft, message);
        return;
      }
    }
    final draft = await showAiDraftsSheet(
      context,
      evidence: evidence,
      message: message,
      chatTitle: '',
      contextLines: const [],
    );
    if (!mounted ||
        draft == null ||
        draft.trim().isEmpty ||
        !identical(vm, _vm) ||
        vm.composerScopeVersion != scopeVersion)
      return;
    if (s.integrated &&
        await verifiedSources([evidence], TelegramTask.draft, valid) == null) {
      if (valid()) showToast(context, unavailableSource);
      return;
    }
    if (valid()) await _placeAiDraft(draft, message);
  }

  Future<void> _openTopicMode([int? threadId]) async {
    if (!mounted) return;
    final onOpenTopicMode = widget.onOpenTopicMode;
    // A callback is still supported for legacy split hosts when opening the
    // topic browser itself, but selecting an item must stay in this shell.
    if (threadId == null && onOpenTopicMode != null) {
      onOpenTopicMode(threadId);
      return;
    }
    if (threadId != null) {
      await _switchThreadInPlace(threadId);
      return;
    }
    // 话题列表（官方入口）。
    unawaited(
      NavoRouter.pushPage<void>(
        context,
        ForumTopicBrowserView(
          chats: const [],
          initialChat: _topicChatSummary(),
        ),
      ),
    );
  }

  /// Return from a sender/topic to the aggregate view without replacing the
  /// route.  The model clears the old reply target before loading the shared
  /// transcript scope, so the composer remains stable.
  void _openTopicOverview() {
    if (!_canSelectTopic) return;
    _autoOpenedForumTopic = true;
    if (!_vm.isThreadMode) return;
    unawaited(_switchThreadInPlace(null));
  }

  /// Resets only the transcript positioning state before the model loads the
  /// new scope.  The route, header, rail and composer widgets remain mounted;
  /// this prevents a topic switch from flashing a second chat window while
  /// still landing at the new thread's latest message.
  Future<void> _switchThreadInPlace(int? threadId) async {
    if (_vm.messageThreadId == threadId) return;
    final generation = ++_threadSwitchGeneration;
    final scope = _viewportScope;
    final rows = _session.exposure?.rows;
    if (rows != null && rows.isNotEmpty) {
      final entries = _transcriptEntries(
        context.read<ThemeController>().groupImageMessages,
      );
      final anchorEntry = entries
          .where((e) => e.key == rows.first.rowId && e.messages.isNotEmpty)
          .firstOrNull;
      if (anchorEntry != null)
        _topicViewports[scope] = (rows.first, anchorEntry.messages.first.id);
    }
    final next = ConversationScope(
      accountId: scope.accountId,
      clientId: scope.clientId,
      chatId: scope.chatId,
      kind: threadId == null
          ? ConversationKind.chat
          : (_vm.isDirectMessagesTopic
                ? ConversationKind.direct
                : (_vm.isForum
                      ? ConversationKind.forum
                      : ConversationKind.comments)),
      topicId: threadId ?? 0,
    );
    _pendingTopicViewport = _topicViewports[next];
    _session.changeScope(next);
    _openingQueued = false;
    _postRevealWorkScheduled = false;
    _initialMessageId = null;
    _reportSelectionDraft = null;
    _selection.exit();
    _selection.setTextSelecting(null);
    _lastJumpTargetId = null;
    _lastNewestMessageId = null;
    await _vm.switchMessageThread(threadId);
    if (!mounted || generation != _threadSwitchGeneration) return;
    _onModel();
  }

  /// 话题标签切换只替换当前模型的历史范围，保留同一个聊天窗口。
  void _switchTopic(int threadId) {
    if (threadId == _vm.messageThreadId) return;
    unawaited(_switchThreadInPlace(threadId));
  }

  ForumTopicOption? _defaultForumTopicOption(List<ForumTopicOption> topics) {
    ForumTopicOption? first;
    for (final topic in topics) {
      if (topic.isHidden) continue;
      if (topic.isGeneral) return topic;
      first ??= topic;
    }
    return first;
  }

  /// 消息模式 → 话题模式：切换后直接进入默认话题，输入框即可发言。
  Future<void> _switchToTopicsMode() async {
    final controller = ForumTopicController.shared;
    final ok = await controller.setViewAsTopics(widget.chatId, true);
    if (!mounted) return;
    if (!ok) {
      showToast(context, AppStringKeys.forumTopicModeSwitchFailed);
      return;
    }
    await controller.load(widget.chatId, refresh: true);
    if (!mounted) return;
    _forumTopicsModeOverride = true;
    _autoOpenedForumTopic = false;
    setState(() {});
    _onModel();
  }

  /// 话题模式 → 消息模式：平铺显示所有消息。
  Future<void> _switchToMessagesMode() async {
    final ok = await ForumTopicController.shared.setViewAsTopics(
      widget.chatId,
      false,
    );
    if (!mounted) return;
    if (!ok) {
      showToast(context, AppStringKeys.forumTopicModeSwitchFailed);
      return;
    }
    _forumTopicsModeOverride = false;
    _autoOpenedForumTopic = true;
    unawaited(_switchThreadInPlace(null));
    if (mounted) setState(() {});
  }

  /// 聊天窗口内的“新建话题”：创建成功后直接切到新话题发言。
  Future<void> _createTopicFromTabs() async {
    int? createdId;
    final created = await showForumTopicEditSheet(
      context,
      chatId: widget.chatId,
      onCreated: (id) => createdId = id,
    );
    if (!mounted || !created || TdClient.shared.activeSlot != _accountSlot) {
      return;
    }
    if (createdId case final id?) _switchTopic(id);
  }

  Future<void> _showTopicSelector() async {
    if (!_canSelectTopic) return;
    final isDm =
        _vm.isDirectMessagesGroup && _vm.isAdministeredDirectMessagesGroup;
    if (isDm) {
      if (_vm.dmTopics.isEmpty && !_vm.dmTopicsLoading) {
        await _vm.loadDirectMessagesTopics();
      }
      // updateDirectMessagesChatTopic 可能在 load 的 Ok 之后才到达：
      // 短等一轮再判定，避免首次打开误报“暂无话题”。
      if (_vm.dmTopics.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return;
      }
    } else {
      if (_vm.forumTopics.isEmpty && !_vm.forumTopicsLoading) {
        await _vm.loadForumTopics();
      }
    }
    if (!mounted) return;
    final senders = _vm.dmTopics.toList();
    final forums = _vm.forumTopics.where((t) => !t.isHidden).toList();
    final topics = isDm ? senders : forums;
    if (topics.isEmpty && !_vm.isThreadMode) {
      showToast(
        context,
        _vm.dmTopicsLoading || _vm.forumTopicsLoading
            ? AppStringKeys.chatLoadingTopics
            : AppStringKeys.chatNoTopics,
      );
      return;
    }
    final c = context.colors;
    await showGlassSheet<void>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (sheetContext) => SafeArea(
        child: ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          itemCount: topics.length + 1,
          separatorBuilder: (_, _) =>
              Divider(height: 1, indent: 56, color: c.divider),
          itemBuilder: (_, index) {
            final all = index == 0;
            final dmTopic = isDm && !all ? senders[index - 1] : null;
            final forumTopic = !isDm && !all ? forums[index - 1] : null;
            return ListTile(
              leading: dmTopic != null
                  ? PhotoAvatar(
                      title: dmTopic.senderName.isEmpty
                          ? '?'
                          : dmTopic.senderName,
                      photo: dmTopic.senderPhoto,
                      size: 36,
                    )
                  : _forumTopicIcon(forumTopic, all, c),
              title: Text(
                dmTopic != null
                    ? (dmTopic.senderName.isEmpty
                          ? AppStrings.t(AppStringKeys.topicChatTopicTitle)
                          : dmTopic.senderName)
                    : (all
                              ? AppStringKeys.topicChatAllTopics
                              : forumTopic!.name)
                          .l10n(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.bodyLarge(c.textPrimary),
              ),
              selected: all
                  ? !_vm.isThreadMode
                  : _vm.messageThreadId == (dmTopic?.id ?? forumTopic?.id),
              trailing:
                  (dmTopic?.unreadCount ?? forumTopic?.unreadCount ?? 0) > 0
                  ? UnreadBadge(
                      count: dmTopic?.unreadCount ?? forumTopic!.unreadCount,
                    )
                  : null,
              onLongPress: dmTopic == null
                  ? (forumTopic != null && !all
                        ? () {
                            Navigator.of(sheetContext).pop();
                            unawaited(_showForumTopicActions(forumTopic.id));
                          }
                        : null)
                  : () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_showDmTopicActions(dmTopic));
                    },
              onTap: () {
                Navigator.of(sheetContext).pop();
                if (dmTopic != null) {
                  _openTopicMode(dmTopic.id);
                } else if (forumTopic != null) {
                  _switchTopic(forumTopic.id);
                } else {
                  _openTopicOverview();
                }
              },
            );
          },
        ),
      ),
    );
  }

  int? _forumThreadTopicId() {
    if (!_vm.isForum || !_vm.isThreadMode) return null;
    return _vm.messageThreadId;
  }

  /// 论坛话题的会话级操作（与话题列表行菜单同一套）。
  Future<void> _showForumTopicActions(int topicId, {Rect? anchor}) async {
    final chatId = widget.chatId;
    final controller = ForumTopicController.shared;
    var item = controller.topicOf(chatId, topicId);
    if (item == null) {
      ForumTopicOption? option;
      for (final t in _vm.forumTopics) {
        if (t.id == topicId) {
          option = t;
          break;
        }
      }
      if (option == null) return;
      item = _railTopic(option);
    }
    await controller.ensurePermissions(chatId);
    if (!mounted) return;
    await showForumTopicMenu(
      context,
      anchor: anchor,
      chatId: chatId,
      topic: item,
      canManage: controller.canManageTopic(chatId, item),
      canEditOwn: controller.isTopicCreator(chatId, item),
      onDeleted: () {
        if (mounted && _vm.messageThreadId == topicId) _openTopicOverview();
      },
    );
  }

  /// 频道私信会话的会话级操作：标为未读/取消、允许/禁止免付费、删除会话。
  Future<void> _showDmTopicActions(DmTopicOption topic) async {
    final action = await showGlassSheet<String>(
      context: context,
      builder: (sheetCtx) {
        final c = sheetCtx.colors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Text(
                  topic.senderName.isEmpty
                      ? AppStrings.t(AppStringKeys.topicChatTopicTitle)
                      : topic.senderName,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodyLarge(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
              _dmTopicActionTile(
                sheetCtx,
                topic.isMarkedAsUnread == true
                    ? AppStringKeys.channelDmTopicUnreadClear
                    : AppStringKeys.channelDmTopicUnread,
                HeroAppIcons.inbox,
                'unread',
              ),
              _dmTopicActionTile(
                sheetCtx,
                topic.canSendUnpaidMessages
                    ? AppStringKeys.channelDmTopicDisallowUnpaid
                    : AppStringKeys.channelDmTopicAllowUnpaid,
                HeroAppIcons.star,
                'unpaid',
              ),
              _dmTopicActionTile(
                sheetCtx,
                AppStringKeys.channelDmTopicDelete,
                HeroAppIcons.trash,
                'delete',
                destructive: true,
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'unread':
        await _setDmTopicMarkedUnread(topic);
      case 'unpaid':
        await _toggleDmTopicUnpaid(topic);
      case 'delete':
        await _deleteDmTopic(topic);
    }
  }

  Widget _dmTopicActionTile(
    BuildContext ctx,
    String labelKey,
    AppIconData icon,
    String value, {
    bool destructive = false,
  }) {
    final c = ctx.colors;
    final color = destructive ? c.danger : c.textPrimary;
    return ListTile(
      leading: AppIcon(icon, size: 22, color: color),
      title: Text(AppStrings.t(labelKey), style: AppTextStyle.bodyLarge(color)),
      onTap: () => Navigator.of(ctx).pop(value),
    );
  }

  Future<void> _setDmTopicMarkedUnread(DmTopicOption topic) async {
    try {
      await TdClient.shared.query({
        '@type': 'setDirectMessagesChatTopicIsMarkedAsUnread',
        'chat_id': widget.chatId,
        'topic_id': topic.id,
        'is_marked_as_unread': topic.isMarkedAsUnread != true,
      });
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
  }

  Future<void> _toggleDmTopicUnpaid(DmTopicOption topic) async {
    try {
      await TdClient.shared.query({
        '@type': 'toggleDirectMessagesChatTopicCanSendUnpaidMessages',
        'chat_id': widget.chatId,
        'topic_id': topic.id,
        'can_send_unpaid_messages': !topic.canSendUnpaidMessages,
        'refund_payments': false,
      });
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
  }

  Future<void> _deleteDmTopic(DmTopicOption topic) async {
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.channelDmTopicDelete),
      message: AppStrings.t(AppStringKeys.channelDmTopicDelete),
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    try {
      await TdClient.shared.query({
        '@type': 'deleteDirectMessagesChatTopicHistory',
        'chat_id': widget.chatId,
        'topic_id': topic.id,
      });
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementLoadFailed);
      }
    }
  }

  Widget _forumTopicIcon(ForumTopicOption? topic, bool all, AppColors c) {
    if (all) {
      return AppIcon(
        HeroAppIcons.hashtag,
        color: context.colors.action,
        size: 24,
      );
    }
    return _topicIcon(
      topic?.iconCustomEmojiId ?? 0,
      topic?.iconColor ?? 0,
      topic?.isGeneral ?? false,
      c,
    );
  }

  Widget _topicIcon(int iconId, int rawColor, bool general, AppColors c) {
    if (general) {
      return AppIcon(HeroAppIcons.hashtag, color: c.textSecondary, size: 22);
    }
    if (iconId != 0) {
      return CustomEmojiView(id: iconId, size: 24, loop: false);
    }
    final color = rawColor == 0
        ? c.textSecondary
        : Color(0xFF000000 | (rawColor & 0xFFFFFF));
    return AppIcon(HeroAppIcons.solidMessage, color: color, size: 24);
  }

  Widget _selectionHeader() {
    final c = context.colors;
    final count = _selection.count;
    return pageHeaderBar(
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _exitSelection,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    AppStringKeys.countryPickerCancel.l10n(context),
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  _reportSelectionDraft != null
                      ? AppStringKeys.chatReportSelectMessages.l10n(context)
                      : AppStrings.t(AppStringKeys.chatSelectedMessagesCount, {
                          'value1': count,
                        }),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.title(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: AppIcon(
                  HeroAppIcons.magnifyingGlass,
                  size: 22,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectToHereButton() {
    final align = _selection.scrollingUp
        ? Alignment.topLeft
        : Alignment.bottomLeft;
    final margin = EdgeInsets.only(
      left: 12,
      top: _selection.scrollingUp ? 12 : 0,
      bottom: _selection.scrollingUp ? 0 : 12,
    );
    return Align(
      alignment: align,
      child: Padding(
        padding: margin,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _selectToVisibleEdge,
          child: glassSurface(
            semantic: GlassSemantic.control,
            showShadow: true,
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _selection.scrollingUp
                      ? HeroAppIcons.arrowUp.data
                      : HeroAppIcons.chevronDown.data,
                  size: 18,
                  color: context.colors.action,
                ),
                const SizedBox(width: 5),
                Text(
                  AppStringKeys.chatSelectUntilHere.l10n(context),
                  style: AppTextStyle.body(context.colors.action),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingSelectionBar(Widget actions) => glassFloatingBar(
    semantic: GlassSemantic.control,
    margin: EdgeInsets.fromLTRB(
      AppMetric.floatingChromeInset,
      0,
      AppMetric.floatingChromeInset,
      MediaQuery.paddingOf(context).bottom + AppMetric.floatingChromeBottomGap,
    ),
    child: actions,
  );

  Widget _selectionActionBar() {
    final c = context.colors;
    final enabled = !_selection.isEmpty;
    if (_reportSelectionDraft != null) {
      return _floatingSelectionBar(
        SizedBox(
          height: 58,
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _exitSelection,
                  child: Text(AppStringKeys.countryPickerCancel.l10n(context)),
                ),
              ),
              Container(width: 0.5, height: 28, color: c.divider),
              Expanded(
                child: TextButton(
                  onPressed: enabled ? _submitReportSelection : null,
                  child: Text(
                    AppStringKeys.chatReportConfirm.l10n(context),
                    style: TextStyle(
                      color: enabled
                          ? Theme.of(context).colorScheme.error
                          : c.textTertiary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final color = enabled ? c.textPrimary : c.textTertiary;
    final actions = <(IconData, String, VoidCallback)>[
      if (_vm.canForwardFromChat)
        (
          HeroAppIcons.share.data,
          AppStrings.t('messageActionForward'),
          _forwardSelected,
        ),
      if (_vm.canForwardFromChat && !_vm.isSavedMessages)
        (
          HeroAppIcons.star.data,
          AppStrings.t('messageActionFavorite'),
          _saveSelected,
        ),
      (HeroAppIcons.trash.data, AppStrings.t('chatDelete'), _deleteSelected),
      if (!_vm.hasProtectedContent)
        (Icons.copy_rounded, AppStrings.t('messageActionCopy'), _copySelection),
      if (ct.ToolFlags.organize &&
          !_vm.hasProtectedContent &&
          !_vm.isSecretChat)
        (
          HeroAppIcons.tableCells.data,
          ct.tr('Organize'),
          () => _organize(
            _vm.messages.where((m) => _selection.isSelected(m.id)).toList(),
          ),
        ),
    ];
    return _floatingSelectionBar(
      SizedBox(
        height: 58,
        child: LayoutBuilder(
          builder: (context, box) {
            final slots = (box.maxWidth / 48).floor().clamp(1, actions.length);
            final count = slots < actions.length ? slots - 1 : slots;
            return Row(
              children: [
                for (final (icon, label, run) in actions.take(count))
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: IconButton(
                        tooltip: label,
                        onPressed: enabled ? run : null,
                        icon: Icon(icon, size: 25, color: color),
                      ),
                    ),
                  ),
                if (count < actions.length)
                  Expanded(
                    child: PopupMenuButton<int>(
                      enabled: enabled,
                      tooltip: AppStrings.t(
                        AppStringKeys.peerProfileActionMore,
                      ),
                      icon: Icon(Icons.more_horiz, color: color),
                      onSelected: (index) {
                        if (mounted && _isSelecting && !_selection.isEmpty) {
                          actions[index].$3();
                        }
                      },
                      itemBuilder: (_) => [
                        for (int i = count; i < actions.length; i++)
                          PopupMenuItem(
                            value: i,
                            child: Row(
                              children: [
                                Icon(actions[i].$1, size: 20),
                                const SizedBox(width: 10),
                                Expanded(child: Text(actions[i].$2)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 移动端“选择文字”模式下的操作条：复制所选 / 取消。
  Widget _textSelectionBar() {
    final c = context.colors;
    Widget button({
      required String label,
      required VoidCallback onTap,
      required Color color,
    }) => Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Center(
            child: Text(
              label,
              style: AppTextStyle.body(color, weight: AppTextWeight.semibold),
            ),
          ),
        ),
      ),
    );
    return _floatingSelectionBar(
      SizedBox(
        height: 52,
        child: Row(
          children: [
            button(
              label: AppStrings.t(AppStringKeys.messageActionCopy),
              onTap: _copySelectedText,
              color: context.colors.action,
            ),
            if (_selection.textLinkTargets.isNotEmpty) ...[
              Container(width: 0.5, height: 26, color: c.divider),
              button(
                label: AppStrings.t(AppStringKeys.messageActionCopyLink),
                onTap: _copySelectedLinks,
                color: context.colors.action,
              ),
            ],
            Container(width: 0.5, height: 26, color: c.divider),
            button(
              label: AppStrings.t(AppStringKeys.peerProfileActionMore),
              onTap: _openMoreTextActions,
              color: c.textPrimary,
            ),
            Container(width: 0.5, height: 26, color: c.divider),
            button(
              label: AppStrings.t(AppStringKeys.countryPickerCancel),
              onTap: _exitTextSelection,
              color: c.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  /// Promote the compact selection bar to the existing full message menu.
  /// Keep the selected text so its Copy action remains available there.
  void _openMoreTextActions() {
    final id = _selection.textSelectingMessageId;
    if (id == null) return;
    final message = _vm.messageById(id);
    if (message == null) return;
    final selectedText = _selection.textSelection;
    _selection.setTextSelecting(null);
    _showActionMenuForMessage(
      message,
      null,
      MessageActionSource.normal,
      selectedText,
    );
  }

  void _copySelectedText() {
    if (_vm.hasProtectedContent) return;
    final text = _selection.textSelection;
    if (text.trim().isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    showToast(context, AppStringKeys.topicPostContentCopied);
    _exitTextSelection();
  }

  void _copySelectedLinks() {
    if (_vm.hasProtectedContent) return;
    if (_selection.textLinkTargets.isEmpty) return;
    unawaited(
      Clipboard.setData(
        ClipboardData(text: _selection.textLinkTargets.join('\n')),
      ),
    );
    showToast(context, AppStringKeys.topicPostContentCopied);
    _exitTextSelection();
  }

  void _exitTextSelection() {
    if (_selection.textSelectingMessageId == null &&
        _selection.textSelection.isEmpty) {
      return;
    }
    _selection.setTextSelecting(null);
  }

  Widget _joinRequestsBar() {
    final c = context.colors;
    final count = _vm.pendingJoinRequestCount;
    final label = AppStrings.t(AppStringKeys.chatJoinRequestsBanner, {
      'value1': count,
    });
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openJoinRequests,
      child: glassSurface(
        semantic: GlassSemantic.notice,
        showShadow: true,
        height: 48,
        borderRadius: BorderRadius.circular(AppRadius.control),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            AppIcon(
              HeroAppIcons.userPlus,
              size: 18,
              color: context.colors.action,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.callout(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
            AppIcon(
              HeroAppIcons.next(context),
              size: 16,
              color: c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openJoinRequests() async {
    final remaining = await NavoRouter.pushPage<int>(
      context,
      ChatJoinRequestsView(
        chatId: _vm.chatId,
        title: _vm.peerTitle,
        onCountChanged: _vm.setPendingJoinRequestCount,
      ),
    );
    if (!mounted) return;
    if (remaining != null) {
      _vm.setPendingJoinRequestCount(remaining);
    }
    // A page-local result is immediate feedback only. getChat remains the
    // canonical source, including system-back and external updates.
    unawaited(_vm.refreshPendingJoinRequests());
  }

  Widget _pinnedBar(ChatMessage pinned, {double height = 52}) {
    final c = context.colors;
    final text = pinned.text.trim().isEmpty
        ? AppStringKeys.chatSearchMessageResultLabel
        : pinned.text.replaceAll('\n', ' ');
    return MotionCue(
      initial: true,
      event: pinned.id,
      kind: MotionKind.expand,
      anchor: Alignment.topCenter,
      child: glassSurface(
        semantic: GlassSemantic.notice,
        showShadow: true,
        height: height,
        borderRadius: BorderRadius.circular(AppRadius.control),
        padding: const EdgeInsets.only(left: 10, right: 2),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _cyclePinnedFromBar,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.chatPinnedMessageBar),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.tiny(c.textTertiary),
                    ),
                    Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.callout(c.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openPinnedMessagesList,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox(
                  width: 20,
                  height: 18,
                  child: CustomPaint(
                    painter: _PinnedMessagesGlyphPainter(color: c.textTertiary),
                  ),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissPinnedBar,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  HeroAppIcons.circleXmark,
                  size: 18,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _cyclePinnedFromBar() {
    final current = _vm.pinnedMessage;
    if (current == null) return;
    // Use the same album primary as jump/list so the bar and scroll agree.
    final id = _vm.pinTargetFor(current).id;
    // 点按置顶条：跳到当前显示的置顶，随后切到下一条预览，重复点按即可
    // 逐条定位所有置顶（话题与非话题聊天一致）。
    _suppressPinScrollSync = true;
    unawaited(() async {
      final ok = await _locateMessage(id);
      if (!mounted) return;
      if (!ok) {
        _suppressPinScrollSync = false;
        return;
      }
      if (_vm.pinnedMessages.length > 1) {
        _vm.nextPinnedMessage();
      } else {
        _suppressPinScrollSync = false;
      }
    }());
  }

  void _dismissPinnedBar() {
    _suppressPinScrollSync = false;
    _vm.dismissPinned();
  }

  void _openPinnedMessagesList() {
    unawaited(() async {
      final messageId = await NavoRouter.pushPage<int>(
        context,
        PinnedMessagesView(
          chatId: _vm.chatId,
          title: _vm.peerTitle,
          messageThreadId:
              _vm.isForum && _vm.isThreadMode && !_vm.isDirectMessagesTopic
              ? _vm.messageThreadId
              : null,
        ),
      );
      if (!mounted || messageId == null || messageId == 0) return;
      _suppressPinScrollSync = true;
      ChatMessage? pinned;
      for (final m in _vm.pinnedMessages) {
        if (m.id == messageId) {
          pinned = m;
          break;
        }
      }
      final targetId = pinned != null ? _vm.pinTargetFor(pinned).id : messageId;
      final ok = await _locateMessage(targetId);
      if (!mounted) return;
      if (!ok) _suppressPinScrollSync = false;
    }());
  }

  List<ReplyQuoteRoot> get _replyQuoteRoots => [
    if (_vm.isThreadMode && !_vm.isForum && !_vm.isDirectMessagesTopic)
      (chatId: widget.chatId, messageId: _vm.messageThreadId!),
  ];

  /// Scrolls the transcript to a message. If it is not loaded, ask TDLib for a
  /// page centered around that id instead of fetching the whole middle history.
  Future<void> _openReplyQuote(ChatMessage message) async {
    final targetId = message.replyToMessageId;
    if (targetId == null) return;
    final replyChatId = message.replyToChatId;
    if (replyChatId != null && replyChatId != widget.chatId) {
      var title = message.replyToSender ?? '';
      ChatSummary? summary;
      try {
        final chat = await TdClient.shared.query({
          '@type': 'getChat',
          'chat_id': replyChatId,
        });
        final name = chat.str('title');
        if (name != null && name.isNotEmpty) title = name;
        summary = TDParse.chat(chat);
      } catch (_) {}
      if (!mounted) return;
      if (title.isEmpty)
        title = AppStrings.t(AppStringKeys.messageRepliesTitle);
      NavoRouter.openChatById(
        context,
        chatId: replyChatId,
        title: title,
        messageId: targetId,
        chat: summary,
      );
      return;
    }
    await _scrollToMessage(targetId);
  }

  /// In-chat jump (pinned / reply / @ / deep-link while open). Mirrors official
  /// Telegram Android [ChatActivity.scrollToMessageId]: same window, manual
  /// scroll flag, album→primary, center in content area, load-around if needed.
  /// Returns whether the target row was brought into the center band.
  Future<bool> _locateMessage(int messageId) async {
    final ok = await _session.requestMessage(
      messageId,
      animate: _initialRevealed,
    );
    if (mounted && ok) {
      _lastJumpTargetId = _resolveLoadedMessageId(messageId);
      _flashJumpHighlight(_lastJumpTargetId!);
    }
    return ok;
  }

  void _flashJumpHighlight(int messageId) {
    if (!mounted) return;
    _highlightClearTimer?.cancel();
    _highlightMessageId = messageId;
    _highlightClearTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) _highlightMessageId = null;
    });
  }

  /// Prefer the public-post <<20 form when [loadAroundMessage] shifted the id.
  int _resolveLoadedMessageId(int requestedId) {
    if (_vm.messages.any((m) => m.id == requestedId)) return requestedId;
    const step = 1 << 20;
    if (requestedId > 0 && requestedId < step) {
      final shifted = requestedId << 20;
      if (_vm.messages.any((m) => m.id == shifted)) return shifted;
    }
    return requestedId;
  }

  Future<void> _scrollToMessage(int messageId) async {
    await _locateMessage(messageId);
  }

  Widget _transcript(EdgeInsets insets) {
    PerformanceWatchdog.shared.recordChatTranscriptBuild();
    // Mount usable rows immediately; the session reveals only after target layout.
    Stopwatch? stopwatch;
    if (kDebugMode && !_transcriptBuildLogged) {
      stopwatch = Stopwatch()..start();
    }
    final groupImages = context.watch<ThemeController>().groupImageMessages;
    final entries = _transcriptEntries(groupImages);
    _extentCache.setOrder([for (final e in entries) e.key]);
    final list = Scrollbar(
      controller: _scroll,
      thumbVisibility: isDesktopPlatform,
      child: AnchoredTranscriptViewport(
        key: _anchoredViewportKey,
        session: _session,
        contentInsets: insets,
        scrollController: _scroll,
        onScroll: _onScroll,
        onScrollActivityChanged: _onTranscriptScrollActivity,
        onExposure: _onExposure,
        rowIds: entries.map((entry) => entry.key).toList(),
        messageIds: (index) =>
            entries[index].messages.map((m) => m.id).toList(),
        cacheExtent: defaultTargetPlatform == TargetPlatform.android
            ? 520
            : 720,
        padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, 20),
        itemBuilder: (context, index) {
          final entry = entries[index];
          if (entry.isNativeAd) {
            if (_dismissedOwnerFeedSlots.contains(entry.adSlot)) {
              return KeyedSubtree(
                key: entry.key,
                child: const SizedBox.shrink(),
              );
            }
            final feeds = _ownerAds.hasEnabledFor(OwnerAdSlot.feed)
                ? _ownerAds.enabledFor(OwnerAdSlot.feed)
                : const <OwnerAdCreative>[];
            return KeyedSubtree(
              key: entry.key,
              child: MeasureSize(
                onSize: (size) => _extentCache.report(entry.key, size.height),
                child: RepaintBoundary(
                  child: feeds.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final layoutWidth =
                                    constraints.maxWidth.isFinite
                                    ? constraints.maxWidth
                                    : MediaQuery.sizeOf(context).width;
                                return ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: chatBubbleMaxWidth(layoutWidth),
                                  ),
                                  child: SizedBox(
                                    height: 300,
                                    child: OwnerAdCarousel(
                                      count: feeds.length,
                                      itemBuilder: (context, index) =>
                                          OwnerAdCard(
                                            creative: feeds[index],
                                            fill: true,
                                            onClose: () =>
                                                _dismissOwnerFeed(entry.adSlot),
                                            onReport: () =>
                                                _reportOwnerAd(feeds[index]),
                                          ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        )
                      : ChannelNativeAdCard(
                          slot: entry.adSlot,
                          loader: _channelAds,
                        ),
                ),
              ),
            );
          }
          if (entry.isAccountInfo) {
            final info = _vm.peerAccountInfo;
            if (info == null) return const SizedBox.shrink();
            return KeyedSubtree(
              key: entry.key,
              child: MeasureSize(
                onSize: (size) => _extentCache.report(entry.key, size.height),
                child: ChatAccountInfoCard(
                  info: info,
                  displayName: _vm.peerTitle,
                ),
              ),
            );
          }
          final message = entry.first;
          final cue = _vm.liveMotion.take(_vm.rowIdentityFor(message.id));
          final animate =
              cue != null &&
              _initialRevealed &&
              !_inOpenPhase &&
              _canReadViewport &&
              _isAtLoadedBottom(100) &&
              !_isSelecting;
          Widget content = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entry.showDate) DateSeparator(unix: message.date),
              if (entry.showUnread) _unreadDivider(),
              if (message.isService || message.serviceEvent != null)
                ServiceMessageRow(
                  message: message,
                  chatTitle: _vm.peerTitle,
                  isChannel: _vm.isChannel,
                  onOpenTopic: _openTopicMode,
                  onToggleReaction: _isSelecting
                      ? null
                      : (reaction) => _toggleMessageReaction(message, reaction),
                  onShowReactionUsers: _isSelecting ? null : _showReactionUsers,
                  onLongPress: _isSelecting
                      ? null
                      : (rect) => _showActionMenuForMessage(message, rect),
                )
              else if (entry.isImageGroup)
                _textSelectionModeEntry(
                  entry,
                  (_) => _selectionEntry(
                    entry,
                    MotionCue(
                      initial: animate,
                      shape: SendShape.album,
                      origin: cue?.origin,
                      kind: message.isOutgoing
                          ? MotionKind.send
                          : MotionKind.receive,
                      anchor: message.isOutgoing
                          ? Alignment.bottomRight
                          : Alignment.bottomLeft,
                      child: ViewportVisibility(
                        builder: (_, visible) => TickerMode(
                          enabled: visible,
                          child: _imageGroupBubble(entry.messages),
                        ),
                      ),
                    ),
                  ),
                )
              else
                _textSelectionModeEntry(
                  entry,
                  (textSelectMode) => _selectionEntry(
                    entry,
                    ChatMessagePlaybackRegion(
                      coordinator: _gifPlayback,
                      candidateId: (message.id, message.video?.id ?? 0),
                      fileId: message.video?.id ?? 0,
                      isGif: message.isAnimation,
                      builder: (_, visible, gifActive) => MessageBubble(
                        animateEntry: animate,
                        entryOrigin: cue?.origin,
                        message: message,
                        peerTitle: _vm.peerTitle,
                        peerPhoto: _vm.peerPhoto,
                        isGroup: _vm.isGroup,
                        meName: _vm.meName,
                        mePhoto: _vm.mePhoto,
                        onLongPress: _isSelecting
                            ? null
                            : _showActionMenuForMessage,
                        textSelectMode: textSelectMode,
                        onTextSelectionChanged: (text) {
                          _selection.setTextSelection(text ?? '');
                        },
                        onTextLinkSelectionChanged: (targets) {
                          _selection.setTextLinkTargets(targets);
                        },
                        onRequestTextSelection: () =>
                            _beginTextSelection(message),
                        onReply: _isSelecting || !_vm.canReplyHere
                            ? null
                            : (m) => _vm.setReply(m),
                        replyQuoteUpdates: _vm.replyQuoteUpdates,
                        replyQuoteRoots: _replyQuoteRoots,
                        onAvatarTap: _openSenderProfile,
                        onAvatarLongPress: (m) {
                          if (_vm.isGroup &&
                              (m.senderName?.isNotEmpty ?? false)) {
                            _vm.insertMention(m);
                          }
                        },
                        onOpenReply: _openReplyQuote,
                        onOpenForward: (m) => unawaited(_openForwardOrigin(m)),
                        onOpenContact: (contact) {
                          if (contact.userId <= 0) return;
                          unawaited(
                            NavoRouter.openUserProfile(
                              context,
                              userId: contact.userId,
                              name: contact.displayName,
                            ),
                          );
                        },
                        onViaBotTap: (username) {
                          _vm.startInlineQuery(botUsername: username);
                        },
                        onOpenComments: _openMessageComments,
                        showCommentAttachment: _vm.isChannel,
                        onOpenImage: _openImage,
                        onOpenImageFrom: (m, source) =>
                            _openMediaImage(m, source: source),
                        onOpenRichImage: (message, image) =>
                            _openMediaImage(message, selectedImage: image),
                        onOpenSticker: _openSticker,
                        onOpenCustomEmoji: (id) =>
                            unawaited(_openCustomEmojiPack(id)),
                        onPlayVideo: _playVideo,
                        onButtonTap: _pressMessageButton,
                        onBotCommandTap: _vm.sendCommand,
                        isRead: _vm.isRead(message),
                        isChannel: _vm.isChannel,
                        onCancelSend: (m) => _vm.cancelSendingMessage(m.id),
                        onToggleChecklistTask: (m, taskId, completed) {
                          unawaited(() async {
                            try {
                              await _vm.toggleChecklistTask(
                                m,
                                taskId,
                                completed,
                              );
                            } catch (_) {
                              if (!mounted) return;
                              showToast(
                                this.context,
                                AppStringKeys.checklistToggleFailed,
                              );
                            }
                          }());
                        },
                        onVotePoll: (m, optionIds) {
                          unawaited(() async {
                            try {
                              await _vm.setPollAnswer(m, optionIds);
                            } catch (_) {
                              if (!mounted) return;
                              showToast(
                                this.context,
                                AppStringKeys.tdMessagePoll,
                              );
                            }
                          }());
                        },
                        onToggleReaction: (r) =>
                            _toggleMessageReaction(message, r),
                        onShowReactionUsers: _showReactionUsers,
                        onRedial: _startCall,
                        animationsActive: visible,
                        gifAnimationsActive: gifActive,
                      ),
                    ),
                  ),
                ),
            ],
          );
          content = ListenableBuilder(
            listenable: _ui.highlightRevision,
            child: content,
            builder: (context, child) => Stack(
              fit: StackFit.passthrough,
              children: [
                child!,
                if (_highlightMessageId != null &&
                    entry.messages.any((m) => m.id == _highlightMessageId))
                  Positioned.fill(
                    child: IgnorePointer(
                      child: JumpHighlight(key: ValueKey(_highlightMessageId)),
                    ),
                  ),
              ],
            ),
          );
          return KeyedSubtree(
            key: entry.key,
            child: MeasureSize(
              onSize: (size) => _extentCache.report(entry.key, size.height),
              child: RepaintBoundary(child: content),
            ),
          );
        },
      ),
    );
    final result = isDesktopPlatform
        ? ScrollConfiguration(
            behavior: const ChatTranscriptScrollBehavior(),
            child: list,
          )
        : list;
    if (stopwatch != null) {
      _transcriptBuildLogged = true;
      debugPrint(
        '[chat-open] firstTranscriptBuildMs='
        '${(stopwatch.elapsedMicroseconds / 1000).toStringAsFixed(1)}ms '
        'chat=${widget.chatId}',
      );
    }
    return result;
  }

  // Compute grouping and separators once per transcript revision, outside
  // the lazy row builder. Both use the same visible message order.
  List<_TranscriptEntry>? _transcriptCache;
  List<ChatMessage>? _transcriptCacheMessages;
  bool _transcriptCacheGrouped = false;
  bool _transcriptCacheOwnerFeed = false;

  /// -2 unset; -1 means no frozen divider (null anchor).
  int _transcriptCacheUnreadDividerAfterId = -2;
  bool _transcriptCacheIsChannel = false;
  bool _transcriptCacheHasAccountInfo = false;
  int _transcriptCacheRevision = -1;

  List<_TranscriptEntry> _transcriptEntries(bool groupImages) {
    final messages = _vm.messages;
    final isChannelAds = _vm.isChannel && AdConfig.adsEnabled;
    final ownerFeed =
        AdConfig.ownerAdsEnabled &&
        _vm.isChannel &&
        _ownerAds.hasEnabledFor(OwnerAdSlot.feed);
    final hasAccountInfo = _vm.peerAccountInfo != null;
    final dividerAfterId = _vm.unreadDividerAfterMessageId ?? -1;
    final cached = _transcriptCache;
    if (cached != null &&
        _transcriptCacheRevision == _vm.transcriptListenable.value &&
        identical(_transcriptCacheMessages, messages) &&
        _transcriptCacheGrouped == groupImages &&
        _transcriptCacheUnreadDividerAfterId == dividerAfterId &&
        _transcriptCacheIsChannel == isChannelAds &&
        _transcriptCacheOwnerFeed == ownerFeed &&
        _transcriptCacheHasAccountInfo == hasAccountInfo) {
      return cached;
    }
    // Official Telegram always merges media_album_id groups regardless of the
    // "merge consecutive images" appearance toggle ([groupImages] only keys
    // the transcript cache today).
    var entries = _groupedTranscript();
    if (hasAccountInfo) {
      entries = [_TranscriptEntry.accountInfo(), ...entries];
    }
    if (ownerFeed) {
      entries = _injectOwnerFeedAds(entries);
    } else if (isChannelAds) {
      entries = _injectChannelAds(entries);
    }
    _transcriptCache = entries;
    _transcriptCacheRevision = _vm.transcriptListenable.value;
    _transcriptCacheMessages = messages;
    _transcriptCacheGrouped = groupImages;
    _transcriptCacheOwnerFeed = ownerFeed;
    _transcriptCacheUnreadDividerAfterId = dividerAfterId;
    _transcriptCacheIsChannel = isChannelAds;
    _transcriptCacheHasAccountInfo = hasAccountInfo;
    return entries;
  }

  /// Insert native ads into a channel transcript:
  /// - 仅一条：最新消息下方（无填充时占位 0 高度，不显示骨架）。
  List<_TranscriptEntry> _injectChannelAds(List<_TranscriptEntry> entries) {
    if (entries.isEmpty) return entries;
    final out = <_TranscriptEntry>[];
    out.addAll(entries);
    out.add(_TranscriptEntry.nativeAd(ChannelNativeAdLoader.latestMessageSlot));
    return out;
  }

  /// Owner 信息流位：频道/群/Bot 最新消息下方一条（素材取 feed 组）。
  List<_TranscriptEntry> _injectOwnerFeedAds(List<_TranscriptEntry> entries) {
    if (entries.isEmpty) return entries;
    final out = <_TranscriptEntry>[];
    out.addAll(entries);
    out.add(_TranscriptEntry.nativeAd(ChannelNativeAdLoader.latestMessageSlot));
    return out;
  }

  Widget _selectionEntry(_TranscriptEntry entry, Widget child) {
    if (!_isSelecting) return child;
    final selectable = entry.messages
        .where((m) => _reportSelectionDraft != null || !m.isService)
        .toList();
    if (selectable.isEmpty) return child;
    // 行勾选只监听选择控制器：逐条勾选不再重建整条转录。
    return ListenableBuilder(
      listenable: _selection,
      builder: (context, _) {
        final selected = selectable.every((m) => _selection.isSelected(m.id));
        final c = context.colors;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggleSelection(selectable),
          child: Row(
            children: [
              const SizedBox(width: 16),
              MotionCue(
                event: selected,
                child: Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected
                        ? context.colors.action
                        : Colors.transparent,
                    border: Border.all(
                      color: selected ? context.colors.action : c.textTertiary,
                      width: selected ? 0 : 1.4,
                    ),
                  ),
                  child: selected
                      ? AppIcon(
                          HeroAppIcons.check,
                          size: 17,
                          color: context.colors.onAction,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: IgnorePointer(child: child)),
            ],
          ),
        );
      },
    );
  }

  /// Text-selection mode only changes the row that owns the selected text.
  /// Keeping this listener below the transcript builder prevents entering or
  /// leaving selection from rebuilding every visible message and media tile.
  Widget _textSelectionModeEntry(
    _TranscriptEntry entry,
    Widget Function(bool selected) builder,
  ) {
    final modes = [
      for (final message in entry.messages)
        _selection.textModeForMessage(message.id),
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(modes),
      builder: (context, _) {
        return builder(modes.any((mode) => mode.value));
      },
    );
  }

  /// 「替换媒体」：选择新媒体文件（照片/视频/文件），提交 editMessageMedia。
  void _showActionMenuForMessage(
    ChatMessage message,
    Rect? rect, [
    MessageActionSource source = MessageActionSource.normal,
    String? selectedText,
  ]) {
    setState(() {
      _actionRequest++;
      _actionPermissions = null;
      _actionTarget = message;
      _actionRect = rect;
      _actionSource = source;
      _actionSelectedText = selectedText;
      _reactionExpanded = false;
      _reactionTab = 'standard';
      _quickReactionEmojis = List<String>.from(_defaultQuickReactions);
      _allReactionEmojis = List<String>.from(_defaultAllReactions);
      _allowCustomEmojiReactions = true;
      _paidReactionAvailable = false;
    });
    if (_selection.textSelectingMessageId != null &&
        _selection.textSelectingMessageId != message.id) {
      _selection.setTextSelecting(null);
    }
    if (!message.isCall) {
      unawaited(_loadAllowedReactionsFor(message));
    }
    unawaited(_loadMessageActionPermissions(message));
  }

  /// Conservative instant menu while TDLib resolves the authoritative
  /// per-message capabilities. The result below replaces it without reopening
  /// the overlay, so a rights change cannot leave a stale operation visible.
  MessageActionPermissions _fallbackActionPermissions(ChatMessage message) {
    final canReply = _vm.canReplyHere;
    final canDelete =
        _vm.isSavedMessages ||
        !_vm.isGroup ||
        message.isOutgoing ||
        _vm.canDeleteMessagesBySender;
    return MessageActionPermissions(
      canEdit: _canEditActionTarget(message),
      canReply: canReply,
      canOpenReplies: _vm.isChannel,
      canForward: false,
      canSave: false,
      canCopy: !_vm.hasProtectedContent,
      canPin: _vm.canPinMessages,
      canDelete: canDelete,
    );
  }

  Future<void> _loadMessageActionPermissions(ChatMessage message) async {
    final generation = _actionRequest;
    final td = TdClient.shared;
    final client = td.clientId(_accountSlot);
    if (client == null || !td.isClientActiveForSlot(_accountSlot, client))
      return;
    try {
      final properties = await td.queryTo({
        '@type': 'getMessageProperties',
        'chat_id': _vm.chatId,
        'message_id': message.id,
      }, client);
      if (!mounted ||
          generation != _actionRequest ||
          _actionTarget?.id != message.id ||
          !td.isClientActiveForSlot(_accountSlot, client))
        return;
      final fallback = _fallbackActionPermissions(message);
      final next = fallback.copyWith(
        canCopy: properties.boolean('can_be_copied'),
        canReadTime: properties.boolean('can_get_read_date'),
        canGetLink: properties.boolean('can_get_link'),
        canEdit: properties.boolean('can_be_edited'),
        canReply: properties.boolean('can_be_replied'),
        canOpenReplies: properties.boolean('can_get_message_thread'),
        canForward: properties.boolean('can_be_forwarded'),
        canPin: properties.boolean('can_be_pinned'),
        canSave: properties.boolean('can_be_saved'),
        canReport: properties.boolean('can_report_chat'),
        canDelete:
            properties.boolean('can_be_deleted_only_for_self') == true ||
            properties.boolean('can_be_deleted_for_all_users') == true,
      );
      setState(() => _actionPermissions = next);
    } catch (_) {
      // Keep the conservative menu. A subsequent open retries the lookup.
    }
  }

  Future<void> _loadAllowedReactionsFor(ChatMessage message) async {
    try {
      final available = await loadMessageAvailableReactions(
        chatId: _vm.chatId,
        messageId: message.id,
      );
      if (!mounted || _actionTarget?.id != message.id) return;
      final emojis = available.emojis;
      setState(() {
        _allowCustomEmojiReactions = available.allowCustomEmoji;
        _paidReactionAvailable = available.paidAvailable && _vm.isChannel;
        if (emojis.isEmpty) {
          // Empty list usually means reactions are disabled for this chat.
          _quickReactionEmojis = const [];
          _allReactionEmojis = const [];
        } else {
          _allReactionEmojis = emojis;
          _quickReactionEmojis = quickReactionsFromAllowed(emojis);
        }
      });
    } catch (_) {
      // Keep fallback defaults when the query fails.
    }
  }

  /// Channel admins can edit captions even when TDLib omits can_be_edited.
  bool _canEditActionTarget(ChatMessage message) {
    if (message.canEditInComposer || message.hasEditableMedia) return true;
    if (!_vm.isChannel || !_vm.canSendMessages) return false;
    return message.isPlainText || message.supportsCaptionEdit;
  }

  List<_TranscriptEntry> _groupedTranscript() {
    final messages = _vm.messages;
    final identity = _vm.rowIdentityFor;
    final entries = <_TranscriptEntry>[];
    final unreadIndex = _vm.unreadDividerAfterMessageId == null
        ? -1
        : _firstUnreadIndex();
    DateTime? previousDay;
    var i = 0;
    while (i < messages.length) {
      final first = messages[i];
      final day = first.date > 0
          ? DateTime.fromMillisecondsSinceEpoch(first.date * 1000)
          : null;
      final showDate =
          day != null &&
          previousDay != null &&
          !DateUtils.isSameDay(previousDay, day);
      if (day != null) previousDay = day;

      final album = _canGroupImage(first);
      var end = i + 1;
      if (album) {
        while (end < messages.length &&
            _sameImageGroup(messages[end - 1], messages[end])) {
          end++;
        }
      }
      entries.add(
        _TranscriptEntry(
          album ? messages.sublist(i, end) : [first],
          rowIdentity: identity,
          albumRow: album,
          showDate: showDate,
          showUnread: unreadIndex >= i && unreadIndex < end,
        ),
      );
      i = end;
    }
    return entries;
  }

  bool _canGroupImage(ChatMessage message) {
    return !message.isService &&
        message.mediaAlbumId != 0 &&
        message.isAlbumMedia;
  }

  bool _sameImageGroup(ChatMessage previous, ChatMessage next) {
    if (!_canGroupImage(next)) return false;
    if (previous.isOutgoing != next.isOutgoing) return false;
    if (previous.senderId != next.senderId) return false;
    return previous.mediaAlbumId == next.mediaAlbumId;
  }

  Widget _imageGroupBubble(List<ChatMessage> group) => MessageTypographyScope(
    child: Builder(builder: (context) => _buildImageGroupBubble(group)),
  );

  Widget _buildImageGroupBubble(List<ChatMessage> group) {
    final first = group.first;
    // Channel posts always left-align like official Telegram.
    final outgoing = first.isOutgoing && !_vm.isChannel;
    final avatarTitle = outgoing
        ? (_outgoingAsChatSender(first)
              ? (first.senderName ?? _vm.peerTitle)
              : _vm.meName)
        : (_vm.isGroup && (first.senderName?.isNotEmpty ?? false))
        ? first.senderName!
        : _vm.peerTitle;
    final avatarPhoto = outgoing
        ? (_outgoingAsChatSender(first)
              ? (first.senderPhoto ?? _vm.peerPhoto)
              : _vm.mePhoto)
        : (_vm.isGroup ? first.senderPhoto : _vm.peerPhoto);
    ChatMessage? captionMessage;
    for (final message in group) {
      if (!_isAlbumPlaceholderCaption(message)) {
        captionMessage = message;
        break;
      }
    }
    Widget avatar() => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openSenderProfile(first),
      onLongPress: outgoing
          ? null
          : () {
              if (_vm.isGroup && (first.senderName?.isNotEmpty ?? false)) {
                _vm.insertMention(first);
              }
            },
      onSecondaryTap: !outgoing && isDesktopPlatform
          ? () {
              if (_vm.isGroup && (first.senderName?.isNotEmpty ?? false)) {
                _vm.insertMention(first);
              }
            }
          : null,
      child: PhotoAvatar(title: avatarTitle, photo: avatarPhoto, size: 38),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // 与单媒体消息同一宽度基准：用全屏宽度算媒体上限，再夹紧到行内
        // 可用宽度。此前用 LayoutBuilder 的可用宽度再乘 0.72/0.55，等于
        // 二次缩小，相册比单张媒体窄一截，caption 一行被挤成换行。
        final screenWidth = MediaQuery.sizeOf(context).width;
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : screenWidth;
        final isFileAlbum = group.every((m) => m.isAlbumFileMedia);
        final mediaMax = math.min(
          _messageMediaMaxWidth(screenWidth),
          available,
        );
        // 文件组与相册同一宽度基准（不再单独限 280），避免文件组气泡
        // 比单条文件/相册窄一截。
        final galleryMax = mediaMax;
        final menuMessage = _albumMenuMessage(group);
        final commentMessage = _albumCommentMessage(group, captionMessage);
        final gallery = isFileAlbum
            ? _fileGroupGallery(
                group,
                outgoing,
                captionMessage,
                maxWidth: galleryMax,
                commentMessage: commentMessage,
              )
            : _imageGroupGallery(
                group,
                outgoing,
                captionMessage,
                maxWidth: mediaMax,
                commentMessage: commentMessage,
              );

        Widget content =
            !shouldShowReplyQuote(first, threadRoots: _replyQuoteRoots)
            ? gallery
            : Column(
                crossAxisAlignment: outgoing
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: mediaMax),
                    child: ReplyQuoteRegion(
                      message: first,
                      updates: _vm.replyQuoteUpdates,
                      builder: (current) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (current.hasReplyQuotePending)
                            _albumReplyQuotePlaceholder(current, outgoing)
                          else if (current.hasReplyQuoteContent)
                            _albumReplyQuote(current, outgoing),
                          if (current.replyQuoteState == ReplyQuoteState.failed)
                            TextButton.icon(
                              onPressed: () => _vm.retryReplyQuote(current.id),
                              icon: const Icon(
                                NavoGlyph.arrowsRotate,
                                size: 16,
                              ),
                              label: Text(
                                AppStrings.t(AppStringKeys.summaryRetry),
                              ),
                            ),
                          const SizedBox(height: 5),
                        ],
                      ),
                    ),
                  ),
                  gallery,
                ],
              );
        content = _albumWithAttachments(
          content,
          message: commentMessage,
          outgoing: outgoing,
          maxWidth: galleryMax,
        );
        if (_vm.canReplyHere &&
            !_isSelecting &&
            _selection.textSelectingMessageId == null) {
          content = SwipeReply(
            key: ValueKey(menuMessage.id),
            onReply: () => _vm.setReply(menuMessage),
            child: content,
          );
        }
        final Widget body = outgoing
            ? content
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_vm.isChannel &&
                      _vm.isGroup &&
                      (first.senderName?.isNotEmpty ?? false))
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 4),
                      child: MessageSenderHeader(
                        message: first,
                        onViaBotTap: (username) =>
                            _vm.startInlineQuery(botUsername: username),
                      ),
                    ),
                  content,
                ],
              );

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: outgoing
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: outgoing
                ? [
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: body,
                      ),
                    ),
                    if (!_vm.isChannel) ...[const SizedBox(width: 8), avatar()],
                  ]
                : [
                    if (!_vm.isChannel) ...[avatar(), const SizedBox(width: 8)],
                    Flexible(child: body),
                  ],
          ),
        );
      },
    );
  }

  Widget _albumReplyQuotePlaceholder(ChatMessage message, bool outgoing) =>
      MessageReplyContent(
        message: message,
        outgoing: outgoing,
        peerTitle: _vm.peerTitle,
      );
  Widget _albumReplyQuote(ChatMessage message, bool outgoing) =>
      MessageReplyContent(
        message: message,
        outgoing: outgoing,
        peerTitle: _vm.peerTitle,
        onOpenReply: _openReplyQuote,
      );

  Widget _fileGroupGallery(
    List<ChatMessage> group,
    bool outgoing,
    ChatMessage? captionMessage, {
    required double maxWidth,
    ChatMessage? commentMessage,
  }) {
    final c = context.colors;
    final titleColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.bubbleIncomingText;
    final secondaryColor = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    // 宽度由 _imageGroupBubble 统一计算（与相册同一基准），避免文件组
    // 内部再按 MediaQuery 宽度二次缩小。
    final menuMessage = captionMessage ?? _albumMenuMessage(group);
    final textSelectingCaption =
        captionMessage != null &&
        _selection.textSelectingMessageId != null &&
        group.any((message) => message.id == _selection.textSelectingMessageId);
    final commentHost =
        commentMessage ?? _albumCommentMessage(group, captionMessage);
    final showComments = _albumShowsComments(group);
    final forwardMessage = albumForwardMessage(group);

    return Builder(
      builder: (albumContext) {
        void showMenu([Offset? desktopAnchor]) {
          if (_isSelecting) return;
          final box = albumContext.findRenderObject() as RenderBox?;
          final rect = desktopAnchor != null
              ? Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0)
              : box != null && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
          _showActionMenuForMessage(menuMessage, rect);
        }

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: _isSelecting || textSelectingCaption ? null : showMenu,
          onSecondaryTapUp: !_isSelecting
              ? (details) => showMenu(details.globalPosition)
              : null,
          child: Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                outgoing
                    ? context.colors.outgoingBubble.fill
                    : c.bubbleIncoming,
                c.background,
              ).withValues(alpha: 1),
              borderRadius: BorderRadius.circular(AppRadius.bubble),
              border: messageSurfaceBorder(
                brightness: Theme.of(context).brightness,
                color: outgoing ? c.outgoingBubble.border : c.divider,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (forwardMessage != null) ...[
                        MessageForwardHeader(
                          message: forwardMessage,
                          outgoing: outgoing,
                          onOpen: (m) => unawaited(_openForwardOrigin(m)),
                        ),
                        const SizedBox(height: 6),
                      ],
                      for (var i = 0; i < group.length; i++) ...[
                        if (i > 0)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Divider(
                              height: 0.5,
                              thickness: 0.5,
                              color: outgoing
                                  ? context.colors.outgoingBubble.primary
                                        .withValues(alpha: 0.22)
                                  : c.divider,
                            ),
                          ),
                        _fileGroupRow(
                          group[i],
                          titleColor: titleColor,
                          secondaryColor: secondaryColor,
                          outgoing: outgoing,
                          showMeta:
                              i == group.length - 1 && captionMessage == null,
                        ),
                      ],
                      if (captionMessage != null) ...[
                        const SizedBox(height: 8),
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: outgoing
                              ? context.colors.outgoingBubble.primary
                                    .withValues(alpha: 0.22)
                              : c.divider,
                        ),
                        const SizedBox(height: 8),
                        _albumCaptionFooter(
                          onMessageMenu: _isSelecting ? null : showMenu,
                          captionMessage: captionMessage,
                          metaMessage: group.last,
                          group: group,
                          outgoing: outgoing,
                        ),
                      ] else if (_albumMergedReactions(group).isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _albumReactionRow(
                          group,
                          outgoing: outgoing,
                          showMeta: false,
                          metaMessage: group.last,
                        ),
                      ],
                    ],
                  ),
                ),
                if (showComments) ...[
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: c.divider.withValues(alpha: 0.7),
                  ),
                  _albumCommentFooter(commentHost),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Single message that owns album reactions (Telegram keeps them on one).
  /// Prefer an item that already has reactions; else caption; else last.
  ChatMessage _albumReactionTarget(
    List<ChatMessage> group,
    ChatMessage? caption,
  ) {
    for (var i = group.length - 1; i >= 0; i--) {
      if (group[i].reactions.isNotEmpty) return group[i];
    }
    return caption ?? group.last;
  }

  /// Album comment host (Telegram keeps `reply_info` on one primary item).
  /// Prefer thread owner; else highest comment count; else caption; else earliest id.
  ChatMessage _albumCommentMessage(
    List<ChatMessage> group,
    ChatMessage? captionOrFallback,
  ) {
    ChatMessage? bestThread;
    for (final message in group) {
      if (!message.hasCommentThread && message.commentCount <= 0) continue;
      if (bestThread == null ||
          message.commentCount > bestThread.commentCount ||
          (message.commentCount == bestThread.commentCount &&
              message.hasCommentThread &&
              !bestThread.hasCommentThread) ||
          (message.commentCount == bestThread.commentCount &&
              message.hasCommentThread == bestThread.hasCommentThread &&
              message.id < bestThread.id)) {
        bestThread = message;
      }
    }
    if (bestThread != null) return bestThread;
    if (captionOrFallback != null) return captionOrFallback;
    return group.reduce((a, b) => a.id <= b.id ? a : b);
  }

  /// When the action menu targets any album item, react on the canonical one.
  ChatMessage _resolveAlbumReactionTarget(ChatMessage message) {
    if (message.mediaAlbumId == 0) return message;
    final group = _vm.messages
        .where((m) => m.mediaAlbumId == message.mediaAlbumId)
        .toList();
    if (group.length <= 1) return message;
    ChatMessage? caption;
    for (final m in group) {
      if (!_isAlbumPlaceholderCaption(m)) {
        caption = m;
        break;
      }
    }
    return _albumReactionTarget(group, caption);
  }

  ChatMessage _albumMenuMessage(List<ChatMessage> group) {
    // Prefer an editable caption-bearing item so "编辑" targets the right msg.
    for (final message in group) {
      if (!_isAlbumPlaceholderCaption(message) && message.canEditInComposer) {
        return message;
      }
    }
    for (final message in group) {
      if (!_isAlbumPlaceholderCaption(message)) {
        return message;
      }
    }
    for (final message in group) {
      if (message.canEditInComposer) return message;
    }
    return group.first;
  }

  /// Resolves any file/member menu target to the message that owns the
  /// selectable caption. TDLib can omit media_album_id or attach the caption
  /// to a different member, so selection must not depend on the tapped row.
  ChatMessage? _textSelectionTargetFor(ChatMessage message) {
    if (!message.isAlbumMedia && message.mediaAlbumId == 0) {
      return _isAlbumPlaceholderCaption(message) ? null : message;
    }
    final group = message.mediaAlbumId == 0
        ? [message]
        : _vm.messages
              .where(
                (candidate) => candidate.mediaAlbumId == message.mediaAlbumId,
              )
              .toList();
    if (group.isEmpty) return null;
    for (final candidate in group) {
      if (!_isAlbumPlaceholderCaption(candidate)) return candidate;
    }
    // A partially hydrated transcript may only contain the tapped member;
    // still allow its real caption to enter selection mode.
    return _isAlbumPlaceholderCaption(message) ? null : message;
  }

  bool _isAlbumPlaceholderCaption(ChatMessage message) =>
      (message.supportsCaptionEdit ? message.captionText : message.text)
          .trim()
          .isEmpty;

  Widget _fileGroupRow(
    ChatMessage message, {
    required Color titleColor,
    required Color secondaryColor,
    required bool outgoing,
    required bool showMeta,
  }) {
    final doc = message.document;
    final music = message.music;
    final rowKey = GlobalKey();
    // 图片/视频文档下载完成后，行点击打开应用内置浏览器而非设备打开。
    final Future<void> Function()? builtinOpen;
    if (doc != null && doc.looksLikeVideo) {
      builtinOpen = () async => _playVideo(message);
    } else if (doc != null && doc.looksLikeImage) {
      builtinOpen = () async => _openImage(message);
    } else {
      builtinOpen = null;
    }

    void showMenu([Offset? desktopAnchor]) {
      if (_isSelecting) return;
      final box = rowKey.currentContext?.findRenderObject() as RenderBox?;
      final rect = desktopAnchor != null
          ? Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0)
          : box != null && box.hasSize
          ? box.localToGlobal(Offset.zero) & box.size
          : null;
      _showActionMenuForMessage(message, rect);
    }

    if (doc != null) {
      return GestureDetector(
        key: rowKey,
        behavior: HitTestBehavior.opaque,
        onLongPress: _isSelecting ? null : showMenu,
        onSecondaryTapUp: !_isSelecting
            ? (details) => showMenu(details.globalPosition)
            : null,
        child: Row(
          children: [
            Expanded(
              child: DocumentFileRow(
                revealOnContextGesture: false,
                doc: doc,
                chatId: message.chatId,
                messageId: message.id,
                titleColor: titleColor,
                secondaryColor: secondaryColor,
                compact: true,
                uploading: message.isSending,
                uploadGlyph: message.isSending
                    ? _albumUploadGlyph(message)
                    : null,
                onOpenBuiltin: builtinOpen,
              ),
            ),
            if (showMeta &&
                context.watch<ThemeController>().showMessageMetaIndicators)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: _albumMetaPill(
                  message,
                  onMedia: false,
                  compactSignature: true,
                  outgoing: outgoing,
                ),
              ),
          ],
        ),
      );
    }

    final name = music?.title ?? '—';
    final subtitle = [
      if ((music?.performer ?? '').isNotEmpty) music!.performer!,
      if ((music?.duration ?? 0) > 0) _albumDurationString(music!.duration),
    ].whereType<String>().join(' · ');
    const ext = 'MP3';
    final preview = message.image ?? music?.cover;

    return GestureDetector(
      key: rowKey,
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (music != null) MusicPlayerController.shared.play(message);
      },
      onLongPress: _isSelecting ? null : showMenu,
      onSecondaryTapUp: !_isSelecting
          ? (details) => showMenu(details.globalPosition)
          : null,
      child: Row(
        children: [
          _albumFileGlyph(ext, preview: preview),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(
                    titleColor,
                    weight: AppTextWeight.medium,
                  ).copyWith(height: 1.25),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(subtitle, style: AppTextStyle.footnote(secondaryColor)),
                ],
              ],
            ),
          ),
          if (showMeta &&
              context.watch<ThemeController>().showMessageMetaIndicators)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _albumMetaPill(
                message,
                onMedia: false,
                compactSignature: true,
                outgoing: outgoing,
              ),
            ),
        ],
      ),
    );
  }

  Widget _albumFileGlyph(String ext, {TdFileRef? preview}) {
    final normalized = ext.toUpperCase();
    if (preview != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.small),
        child: SizedBox(
          width: 42,
          height: 42,
          child: TDImage(
            photo: preview,
            cacheWidth: _cachePx(42),
            cacheHeight: _cachePx(42),
          ),
        ),
      );
    }
    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          AppIcon(
            HeroAppIcons.solidFile,
            size: 38,
            color: _albumFileColor(normalized),
          ),
          Positioned(
            bottom: 8,
            child: Text(
              _albumFileBadge(normalized),
              style: AppTextStyle.tiny(
                Colors.white,
                weight: AppTextWeight.bold,
              ).copyWith(fontSize: 8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _albumUploadGlyph(ChatMessage message) {
    return MessageMetadataRegion(
      message: message,
      updates: _vm.messageMetadataUpdates,
      builder: _albumUploadGlyphFor,
    );
  }

  Widget _albumUploadGlyphFor(ChatMessage message) {
    final progress = message.uploadProgress;
    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: 34,
            height: 34,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 2.5,
              valueColor: const AlwaysStoppedAnimation(Colors.white),
              backgroundColor: Colors.white.withValues(alpha: 0.25),
            ),
          ),
          const AppIcon(HeroAppIcons.arrowUp, size: 15, color: Colors.white),
        ],
      ),
    );
  }

  static Color _albumFileColor(String ext) {
    switch (ext) {
      case 'DOC':
      case 'DOCX':
        return const Color(0xFF2B7CD3);
      case 'XLS':
      case 'XLSX':
      case 'CSV':
        return const Color(0xFF21A366);
      case 'PPT':
      case 'PPTX':
        return const Color(0xFFD24726);
      case 'PDF':
        return const Color(0xFFE2453C);
      case 'ZIP':
      case 'RAR':
      case '7Z':
        return const Color(0xFFF4A100);
      case 'MP3':
      case 'M4A':
      case 'FLAC':
      case 'OGG':
      case 'WAV':
        return const Color(0xFFE67E22);
      default:
        return const Color(0xFF8E8E93);
    }
  }

  static String _albumFileBadge(String ext) {
    if (ext.isEmpty) return 'FILE';
    return ext.length > 4 ? ext.substring(0, 4) : ext;
  }

  static String _albumDurationString(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Widget _imageGroupGallery(
    List<ChatMessage> group,
    bool outgoing,
    ChatMessage? captionMessage, {
    required double maxWidth,
    ChatMessage? commentMessage,
  }) {
    final c = context.colors;
    final visible = group.take(10).toList();
    const padding = 4.0;
    final layout = buildTelegramMediaAlbumLayout(
      items: [
        for (final message in visible)
          MediaAlbumItem(
            width: message.imageWidth,
            height: message.imageHeight,
          ),
      ],
      maxWidth: maxWidth - padding * 2,
      gap: 4,
      maxSingleHeight: chatMediaMaxHeight(maxWidth),
      minRowHeight: 82,
      maxRowHeight: 230,
    );
    final menuMessage = captionMessage ?? _albumMenuMessage(group);
    final textSelectingCaption =
        captionMessage != null &&
        _selection.textSelectingMessageId != null &&
        group.any((message) => message.id == _selection.textSelectingMessageId);
    final hasCaption = captionMessage != null;
    final above = captionMessage?.captionAboveMedia == true;
    final hasReactions = _albumMergedReactions(group).isNotEmpty;
    final showMeta = context.watch<ThemeController>().showMessageMetaIndicators;
    final commentHost =
        commentMessage ?? _albumCommentMessage(group, captionMessage);
    final showComments = _albumShowsComments(group);
    final forwardMessage = albumForwardMessage(group);

    return Builder(
      builder: (albumContext) {
        void showMenu([Offset? desktopAnchor]) {
          if (_isSelecting) return;
          final box = albumContext.findRenderObject() as RenderBox?;
          final rect = desktopAnchor != null
              ? Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0)
              : box != null && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
          // Edit prefers caption; reactions resolve via _resolveAlbumReactionTarget.
          _showActionMenuForMessage(menuMessage, rect);
        }

        return GestureDetector(
          // Cover caption / padding; image tiles keep their own long-press handlers.
          behavior: HitTestBehavior.translucent,
          onLongPress: _isSelecting || textSelectingCaption ? null : showMenu,
          onSecondaryTapUp: !_isSelecting
              ? (details) => showMenu(details.globalPosition)
              : null,
          child: Container(
            constraints: BoxConstraints(maxWidth: layout.width + padding * 2),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                outgoing
                    ? context.colors.outgoingBubble.fill
                    : c.bubbleIncoming,
                c.background,
              ).withValues(alpha: 1),
              borderRadius: BorderRadius.circular(AppRadius.small),
              border: outgoing
                  ? null
                  : messageSurfaceBorder(
                      brightness: Theme.of(context).brightness,
                      color: c.divider,
                    ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(padding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (forwardMessage != null) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
                          child: MessageForwardHeader(
                            message: forwardMessage,
                            outgoing: outgoing,
                            onOpen: (m) => unawaited(_openForwardOrigin(m)),
                          ),
                        ),
                      ],
                      if (hasCaption && above)
                        _albumCaptionFooter(
                          onMessageMenu: _isSelecting ? null : showMenu,
                          captionMessage: captionMessage,
                          metaMessage: group.last,
                          group: group,
                          outgoing: outgoing,
                          padding: MessagePresentationStyle.contentPadding,
                          captionOnly: true,
                        ),
                      SizedBox(
                        width: layout.width,
                        height: layout.height,
                        child: Stack(
                          children: [
                            for (var i = 0; i < visible.length; i++)
                              Positioned.fromRect(
                                key: ValueKey((
                                  visible[i].chatId,
                                  visible[i].id,
                                )),
                                rect: layout.tiles[i],
                                child: _imageGroupTile(
                                  visible[i],
                                  width: layout.tiles[i].width,
                                  height: layout.tiles[i].height,
                                  extraCount: i == visible.length - 1
                                      ? math.max(
                                          0,
                                          group.length - visible.length,
                                        )
                                      : 0,
                                  // 逐张菜单：长按具体格子操作该条消息（替换媒体等）。
                                  menuMessage: null,
                                  outgoing: outgoing,
                                ),
                              ),
                            // Bare media: white meta pill on the collage.
                            if (showMeta &&
                                (!hasCaption || (above && !hasReactions)))
                              Positioned(
                                right: 4,
                                bottom: 4,
                                child: _albumMetaPill(
                                  group.last,
                                  outgoing: outgoing,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (hasCaption && !above)
                        _albumCaptionFooter(
                          onMessageMenu: _isSelecting ? null : showMenu,
                          captionMessage: captionMessage,
                          metaMessage: group.last,
                          group: group,
                          outgoing: outgoing,
                          padding: MessagePresentationStyle.contentPadding,
                        )
                      else if (hasReactions)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
                          child: _albumReactionRow(
                            group,
                            outgoing: outgoing,
                            showMeta: above && showMeta,
                            metaMessage: group.last,
                          ),
                        ),
                    ],
                  ),
                ),
                if (showComments) ...[
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: c.divider.withValues(alpha: 0.7),
                  ),
                  _albumCommentFooter(commentHost),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _albumCaptionFooter({
    required ValueChanged<Offset?>? onMessageMenu,
    required ChatMessage captionMessage,
    required ChatMessage metaMessage,
    required List<ChatMessage> group,
    required bool outgoing,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
    bool captionOnly = false,
  }) {
    final showMeta =
        !captionOnly &&
        context.watch<ThemeController>().showMessageMetaIndicators;
    final hasReactions =
        !captionOnly && _albumMergedReactions(group).isNotEmpty;
    return Padding(
      padding: padding,
      child: StatefulBuilder(
        builder: (context, updateCaption) => MessageCaptionContent(
          onMessageMenu: onMessageMenu,
          message: captionMessage,
          outgoing: outgoing,
          chatTitle: _vm.peerTitle,
          selectionMode: group.any(
            (m) => m.id == _selection.textSelectingMessageId,
          ),
          selectable:
              isDesktopPlatform ||
              (_selection.textSelectingMessageId != null &&
                  group.any((m) => m.id == _selection.textSelectingMessageId)),
          onToggleTranslation: () => updateCaption(
            () => captionMessage.showOriginal = !captionMessage.showOriginal,
          ),
          onSelectionChanged: (selection) {
            _selection.setTextSelection(selection.text);
            _selection.setTextLinkTargets(selection.linkTargets);
          },
          onOpenCustomEmoji: (id) => unawaited(_openCustomEmojiPack(id)),
          metadata: showMeta
              ? _albumMetaPill(metaMessage, onMedia: false, outgoing: outgoing)
              : null,
          reactions: hasReactions
              ? _albumReactionRow(
                  group,
                  outgoing: outgoing,
                  showMeta: showMeta,
                  metaMessage: metaMessage,
                )
              : null,
        ),
      ),
    );
  }

  Widget _albumReactionRow(
    List<ChatMessage> group, {
    required bool outgoing,
    required bool showMeta,
    required ChatMessage metaMessage,
  }) {
    final reactions = _albumReactionChips(group, outgoing: outgoing);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: showMeta
          ? MessageBodyLayout(
              body: reactions,
              footer: _albumMetaPill(
                metaMessage,
                onMedia: false,
                outgoing: outgoing,
              ),
            )
          : reactions,
    );
  }

  bool _sameAlbumReaction(MessageReaction a, MessageReaction b) {
    if (a.isPaid || b.isPaid) {
      return a.isPaid && b.isPaid;
    }
    if (a.customEmojiId != 0 || b.customEmojiId != 0) {
      return a.customEmojiId == b.customEmojiId && a.customEmojiId != 0;
    }
    return a.emoji != null && a.emoji == b.emoji;
  }

  Widget _albumReactionChips(
    List<ChatMessage> group, {
    required bool outgoing,
  }) {
    ChatMessage? caption;
    for (final m in group) {
      if (!_isAlbumPlaceholderCaption(m)) {
        caption = m;
        break;
      }
    }
    final reactionOwner = _albumReactionTarget(group, caption);
    final reactions = _albumMergedReactions(group);
    return Material(
      type: MaterialType.transparency,
      child: MessageReactionWrap(
        children: [
          for (final r in reactions)
            MessageReactionChip(
              reaction: r,
              outgoing: outgoing,
              onBubble: true,
              showAvatars: _vm.isGroup,
              onTap: () {
                ChatMessage? owner;
                MessageReaction? local;
                for (final m in group) {
                  for (final existing in m.reactions) {
                    if (_sameAlbumReaction(existing, r)) {
                      owner = m;
                      local = existing;
                    }
                  }
                }
                if (r.isPaid) {
                  final target = owner ?? reactionOwner;
                  _openStarsReaction(
                    target,
                    alreadyChosen: r.chosen,
                    totalStars: r.count,
                  );
                  return;
                }
                if (owner != null && local != null) {
                  _vm.toggleReaction(owner, local);
                } else {
                  _vm.toggleReaction(reactionOwner, r);
                }
              },
              onLongPress: () =>
                  unawaited(_showReactionUsers(reactionOwner, r)),
              onSecondaryTap: isDesktopPlatform
                  ? () => unawaited(_showReactionUsers(reactionOwner, r))
                  : null,
            ),
        ],
      ),
    );
  }

  List<MessageReaction> _albumMergedReactions(List<ChatMessage> group) {
    final all = <MessageReaction>[];
    for (final message in group) {
      all.addAll(message.reactions);
    }
    return TDParse.mergeReactionBuckets(all);
  }

  bool _albumShowsComments(List<ChatMessage> group) =>
      _vm.isChannel &&
      group.any((m) => m.hasCommentThread || m.commentCount > 0);

  Widget _albumWithAttachments(
    Widget body, {
    required ChatMessage message,
    required bool outgoing,
    required double maxWidth,
  }) {
    // Comment footer is fused into the album bubble itself; only buttons sit below.
    final rows = message.buttonRows
        .map((row) => row.where((b) => !b.isReplyKeyboard).toList())
        .where((row) => row.isNotEmpty)
        .toList();
    if (rows.isEmpty) return body;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        body,
        const SizedBox(height: 6),
        _albumButtonRows(message, rows, maxWidth: maxWidth),
      ],
    );
  }

  Widget _albumCommentFooter(ChatMessage message) => MessageCommentsContent(
    message: message,
    isChannel: _vm.isChannel,
    onOpen: (m) => unawaited(_openMessageComments(m)),
  );

  Widget _albumButtonRows(
    ChatMessage message,
    List<List<MessageButton>> rows, {
    required double maxWidth,
  }) {
    return SizedBox(
      width: maxWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var j = 0; j < rows[i].length; j++) ...[
                  if (j > 0) const SizedBox(width: 6),
                  Expanded(child: _albumButtonCell(message, rows[i][j])),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _albumButtonCell(ChatMessage message, MessageButton button) {
    final c = context.colors;
    final linkLike =
        button.isWebApp ||
        (button.url ?? '').isNotEmpty ||
        (button.copyText ?? '').isNotEmpty ||
        (button.switchInlineQuery ?? '').isNotEmpty ||
        button.type == 'inlineKeyboardButtonTypeUrl' ||
        button.type == 'inlineKeyboardButtonTypeLoginUrl' ||
        button.type == 'inlineKeyboardButtonTypeSwitchInline' ||
        button.type == 'inlineKeyboardButtonTypeSwitchInlineChosenChats' ||
        button.type == 'inlineKeyboardButtonTypeCopyText' ||
        button.type == 'inlineKeyboardButtonTypeUser';
    final radius = BorderRadius.circular(AppRadius.control);
    final fg = linkLike ? c.linkBlue : c.textPrimary;
    return Material(
      color: surfaceFill(context),
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () => unawaited(_pressMessageButton(message, button)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: c.divider.withValues(alpha: 0.65),
              width: 0.5,
            ),
          ),
          child: ButtonLabelText(
            button.text,
            style: AppTextStyle.footnote(
              fg,
              weight: AppTextWeight.semibold,
            ).copyWith(fontSize: 13.5, height: 1.2),
          ),
        ),
      ),
    );
  }

  Widget _albumMetaPill(
    ChatMessage message, {
    bool onMedia = true,
    bool compactSignature = false,
    required bool outgoing,
  }) {
    final color = onMedia
        ? Colors.white
        : outgoing
        ? context.colors.outgoingBubble.secondary
        : context.colors.textTertiary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: onMedia ? Colors.black.withValues(alpha: 0.45) : null,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: onMedia ? 5 : 0,
          vertical: onMedia ? 2 : 0,
        ),
        child: MessageMetadataRegion(
          message: message,
          updates: _vm.messageMetadataUpdates,
          builder: (current) => MessageMeta(
            message: MessageMetaSnapshot.fromMessage(current),
            outgoing: outgoing,
            color: color,
            isRead: _vm.isRead(current),
            isChannel: _vm.isChannel,
            compactSignature: compactSignature || onMedia,
          ),
        ),
      ),
    );
  }

  Widget _imageGroupTile(
    ChatMessage message, {
    required double width,
    required double height,
    required int extraCount,
    required bool outgoing,
    ChatMessage? menuMessage,
  }) {
    final actionMessage = menuMessage ?? message;
    return Builder(
      builder: (tileContext) {
        void showMenu([Offset? desktopAnchor]) {
          if (_isSelecting) return;
          final box = tileContext.findRenderObject() as RenderBox?;
          final rect = desktopAnchor != null
              ? Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0)
              : box != null && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
          _showActionMenuForMessage(
            actionMessage,
            rect,
            message.video != null
                ? MessageActionSource.video
                : MessageActionSource.normal,
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (message.video != null) {
              _playVideo(message);
            } else {
              final tile = tileContext.findRenderObject();
              _openMediaImage(
                message,
                source: tile is RenderBox && tile.attached && tile.hasSize
                    ? tile.localToGlobal(Offset.zero) & tile.size
                    : null,
              );
            }
          },
          onLongPress: _isSelecting ? null : showMenu,
          onSecondaryTapUp: !_isSelecting
              ? (details) => showMenu(details.globalPosition)
              : null,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                TDImage(
                  photo: message.image,
                  cornerRadius: 5,
                  cacheWidth: _cachePx(width),
                  cacheHeight: _cachePx(height),
                  showProgress: true,
                ),
                if (message.isSending)
                  Positioned.fill(
                    child: MessageMetadataRegion(
                      message: message,
                      updates: _vm.messageMetadataUpdates,
                      builder: (current) => ColoredBox(
                        color: Colors.black.withValues(alpha: 0.32),
                        child: Center(
                          child: SizedBox(
                            width: 42,
                            height: 42,
                            child: CircularProgressIndicator(
                              value: current.uploadProgress,
                              strokeWidth: 2.5,
                              valueColor: const AlwaysStoppedAnimation(
                                Colors.white,
                              ),
                              backgroundColor: Colors.white24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (message.video != null)
                  Center(
                    child: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: const AppIcon(
                        HeroAppIcons.play,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                  ),
                if (extraCount > 0)
                  Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '+$extraCount',
                      style: AppTextStyle.display(
                        Colors.white,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  int _cachePx(double logical) =>
      (logical * MediaQuery.devicePixelRatioOf(context)).ceil();

  static const _defaultQuickReactions = [
    '👍',
    '❤️',
    '🔥',
    '🎉',
    '😁',
    '😢',
    '😡',
  ];

  /// The fuller set shown when the quick bar is expanded (fallback only).
  static const _defaultAllReactions = [
    '👍',
    '👎',
    '❤️',
    '🔥',
    '🥰',
    '👏',
    '😁',
    '🤔',
    '🤯',
    '😱',
    '🤬',
    '😢',
    '🎉',
    '🤩',
    '🤮',
    '💩',
    '🙏',
    '👌',
    '🕊️',
    '🤡',
    '🥱',
    '🥴',
    '😍',
    '🐳',
    '🌚',
    '🌭',
    '💯',
    '🤣',
    '⚡',
    '🍌',
    '🏆',
    '💔',
    '🤨',
    '😐',
    '🍓',
    '🍾',
    '💋',
    '🖕',
    '😈',
    '😴',
  ];

  void _react(String emoji, BuildContext button) {
    final target = _actionTarget;
    final bounds = _actionRect;
    if (target != null && bounds != null && MotionLevel.of(context).spatial) {
      final box = _actionMenuHostKey.currentContext?.findRenderObject();
      final source = button.findRenderObject();
      if (box is RenderBox &&
          source is RenderBox &&
          box.hasSize &&
          source.hasSize &&
          box.attached &&
          source.attached) {
        final start = box.globalToLocal(
          source.localToGlobal(source.size.center(Offset.zero)),
        );
        final end = box.globalToLocal(
          bounds.isEmpty
              ? bounds.center
              : Offset(bounds.center.dx, bounds.bottom - 8),
        );
        final region = Offset.zero & box.size;
        if (region.contains(start) && region.contains(end)) {
          _reactionFlight = (
            emoji: emoji,
            start: start,
            end: end,
            chat: _vm.chatId,
          );
        }
      }
    }
    setState(() {
      _actionTarget = null;
      _actionSource = MessageActionSource.normal;
      _actionSelectedText = null;
      _reactionExpanded = false;
    });
    if (target != null) {
      _vm.addReaction(_resolveAlbumReactionTarget(target).id, emoji);
    }
  }

  /// 操作面板快捷 ⭐ 入口（仅在 [showStarsReactionSheet] 可用时渲染）。
  void _openPaidReactionFromPanel() {
    final target = _actionTarget;
    if (target == null) return;
    MessageReaction? paid;
    for (final r in target.reactions) {
      if (r.isPaid) {
        paid = r;
        break;
      }
    }
    _openStarsReaction(
      target,
      alreadyChosen: paid?.chosen ?? false,
      totalStars: paid?.count ?? 0,
    );
  }

  void _openStarsReaction(
    ChatMessage message, {
    required bool alreadyChosen,
    required int totalStars,
  }) {
    if (!_vm.isChannel) {
      showToast(context, AppStringKeys.starsReactionUnavailable);
      return;
    }
    unawaited(
      showStarsReactionSheet(
        context,
        vm: _vm,
        messageId: message.id,
        alreadyChosen: alreadyChosen,
        totalStars: totalStars,
        subtitle: _vm.peerTitle,
      ),
    );
  }

  void _onOwnerAdsChanged() {
    if (!mounted) return;
    if (!AdConfig.ownerAdsEnabled) {
      final modalContext = _ownerAdModalContext;
      _ownerAdModalContext = null;
      if (modalContext != null &&
          modalContext.mounted &&
          ModalRoute.of(modalContext)?.isCurrent == true) {
        Navigator.of(modalContext).pop(OwnerAdInterstitialAction.dismissed);
      }
    }
    setState(() {});
  }

  Future<void> _reportOwnerAd(OwnerAdCreative creative) async {
    final ok = await OwnerAdApi.reportCreative(creative.id);
    if (!mounted) return;
    showToast(
      context,
      ok
          ? AppStringKeys.ownerAdsReported
          : AppStringKeys.groupManagementSetFailed,
    );
  }

  void _reactCustom(int customEmojiId) {
    if (!EmojiStore.shared.isPremium) {
      setState(() {
        _actionTarget = null;
        _actionSource = MessageActionSource.normal;
        _actionSelectedText = null;
        _reactionExpanded = false;
      });
      showToast(context, AppStringKeys.premiumFeatureServerDenied);
      return;
    }
    final target = _actionTarget;
    setState(() {
      _actionTarget = null;
      _actionSource = MessageActionSource.normal;
      _reactionExpanded = false;
    });
    if (target != null) {
      _vm.addCustomReaction(
        _resolveAlbumReactionTarget(target).id,
        customEmojiId,
      );
    }
  }

  Widget _actionMenuOverlay() {
    void dismiss() => setState(() {
      _actionTarget = null;
      _actionRect = null;
      _actionSource = MessageActionSource.normal;
      _actionSelectedText = null;
      _reactionExpanded = false;
    });

    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final paneW = constraints.maxWidth;
          final paneH = constraints.maxHeight;
          final pad = MediaQuery.paddingOf(context);
          final menuMaxWidth = math.max(78.0, paneW - 32);
          final showActionMenu = !_reactionExpanded;
          final target = _actionTarget!;
          final isCall = target.isCall;
          final aiAssistantEnabled =
              context.watch<SummaryController>().enabled ||
              context.read<SummaryController>().integrated;
          final repeatEnabled = context.watch<RepeatController>().enabled;
          final actionMenu = MessageActionMenu(
            message: target,
            isPinned: _vm.isMessageOrAlbumPinned(target),
            canPinMessages: _vm.canPinMessages,
            permissions:
                (_actionPermissions ?? _fallbackActionPermissions(target))
                    .forChat(
                      protected: _vm.hasProtectedContent,
                      secret: _vm.isSecretChat,
                      saved: _vm.isSavedMessages,
                      canReplyHere: _vm.canReplyHere,
                    ),
            showCommentActions: _vm.isChannel,
            showCopyLink: _vm.isGroup,
            source: _actionSource,
            allowEdit: _canEditActionTarget(target),
            maxWidth: menuMaxWidth,
            selectedText: _actionSelectedText,
            hasSelectableText:
                _textSelectionTargetFor(target)?.text.trim().isNotEmpty == true,
            aiDraftEnabled:
                aiAssistantEnabled &&
                !_vm.isSecretChat &&
                !_vm.hasProtectedContent,
            inSavedMessages: _vm.isSavedMessages,
            allowReadLater: !_vm.isSecretChat && !_vm.hasProtectedContent,
            canRepeat: _canRepeatMessage(target, repeatEnabled),
            onSelect: (action) => _perform(action, target),
          );
          final menuLayout = actionMenu.layout(
            context.watch<TranslationController>().enabled,
          );
          final preferredReactionH =
              isCall || (_quickReactionEmojis.isEmpty && !_reactionExpanded)
              ? 0.0
              : (_reactionExpanded ? 268.0 : 56.0);
          final menuH = showActionMenu ? menuLayout.height : 0.0;
          const gap = 8.0;
          final topSafe = pad.top + 8;
          // Keep clear of home indicator / bottom chrome; pane already sits
          // above the composer so padding.bottom is enough here.
          final bottomSafe = paneH - pad.bottom - 12;
          final available = math.max(0.0, bottomSafe - topSafe);
          final naturalClusterH =
              preferredReactionH +
              (preferredReactionH > 0 && showActionMenu ? gap : 0) +
              menuH;
          // When the cluster is taller than the safe pane, shrink the reaction
          // picker and scroll the whole stack so nothing paints past the edges.
          final needsScroll = naturalClusterH > available;
          final reactionH = preferredReactionH <= 0
              ? 0.0
              : needsScroll
              ? math.min(
                  preferredReactionH,
                  math.max(
                    _reactionExpanded ? 96.0 : 48.0,
                    available - (showActionMenu ? menuH + gap : 0),
                  ),
                )
              : preferredReactionH;
          final clusterH =
              reactionH + (reactionH > 0 && showActionMenu ? gap : 0) + menuH;
          final maxTop = math.max(topSafe, bottomSafe - clusterH);

          Rect? localRect;
          final globalRect = _actionRect;
          final hostBox =
              _actionMenuHostKey.currentContext?.findRenderObject()
                  as RenderBox?;
          if (globalRect != null && hostBox != null && hostBox.attached) {
            localRect = Rect.fromPoints(
              hostBox.globalToLocal(globalRect.topLeft),
              hostBox.globalToLocal(globalRect.bottomRight),
            );
          }

          double clusterTop;
          if (localRect != null) {
            final preferBelow = localRect.bottom + gap;
            final preferAbove = localRect.top - gap - clusterH;
            final nearCenter = localRect.center.dy - clusterH / 2;
            // Small screens / last messages: prefer above so the reaction bar
            // is not clamped into the clipped bottom edge.
            final inLowerThird = localRect.center.dy > paneH * 0.58;
            if (inLowerThird && preferAbove >= topSafe) {
              clusterTop = preferAbove;
            } else if (preferBelow + clusterH <= bottomSafe) {
              clusterTop = preferBelow;
            } else if (preferAbove >= topSafe) {
              clusterTop = preferAbove;
            } else {
              clusterTop = nearCenter.clamp(topSafe, maxTop);
            }
          } else {
            clusterTop = ((paneH - clusterH) / 2).clamp(topSafe, maxTop);
          }

          final clusterChild = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isCall &&
                  (_reactionExpanded
                      ? _allReactionEmojis.isNotEmpty ||
                            _allowCustomEmojiReactions
                      : _quickReactionEmojis.isNotEmpty))
                Align(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: menuMaxWidth,
                      maxHeight: reactionH > 0 ? reactionH : double.infinity,
                    ),
                    child: _reactionExpanded
                        ? _expandedReactionPicker(maxHeight: reactionH)
                        : _quickReactionBar(),
                  ),
                ),
              if (reactionH > 0 && showActionMenu) const SizedBox(height: gap),
              if (showActionMenu) Align(child: actionMenu),
            ],
          );

          return EscDismissible(
            onEscape: dismiss,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: dismiss,
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.25),
                    ),
                  ),
                ),
                Positioned(
                  top: clusterTop,
                  left: 16,
                  right: 16,
                  height: math.min(clusterH, available),
                  child: MotionCue(
                    initial: true,
                    event: _reactionExpanded,
                    kind: MotionKind.expand,
                    anchor: Alignment.topCenter,
                    child: needsScroll
                        ? SingleChildScrollView(child: clusterChild)
                        : clusterChild,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _quickReactionBar() {
    return glassSurface(
      semantic: GlassSemantic.control,
      showShadow: true,
      borderRadius: BorderRadius.circular(AppRadius.sheet),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in _quickReactionEmojis)
              Builder(
                builder: (button) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _react(e, button),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 28)),
                  ),
                ),
              ),
            if (_paidReactionAvailable) ...[
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openPaidReactionFromPanel,
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.colors.action.withValues(alpha: 0.35),
                    shape: BoxShape.circle,
                  ),
                  child: const Text(
                    '⭐',
                    style: TextStyle(fontSize: AppTextSize.title),
                  ),
                ),
              ),
            ],
            // Expand → full (tabbed, for premium) reaction picker.
            if (_allReactionEmojis.length > _quickReactionEmojis.length ||
                _allowCustomEmojiReactions)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  EmojiStore.shared.loadIfNeeded();
                  _reactionExpanded = true;
                },
                child: Container(
                  margin: const EdgeInsets.only(left: 2),
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: surfaceFill(context),
                    shape: BoxShape.circle,
                  ),
                  child: AppIcon(
                    HeroAppIcons.chevronDown,
                    size: 22,
                    color: context.colors.textPrimary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _expandedReactionPicker({double maxHeight = 268}) {
    final store = EmojiStore.shared;
    final packs = _allowCustomEmojiReactions ? store.customPacks : const [];
    return glassSurface(
      semantic: GlassSemantic.control,
      showShadow: true,
      width: 300,
      height: maxHeight.clamp(72.0, 268.0),
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Column(
        children: [
          Expanded(child: _reactionContent(packs)),
          if (packs.isNotEmpty) _reactionTabStrip(packs),
        ],
      ),
    );
  }

  Widget _reactionContent(List packs) {
    const reactionEmojiSize = 26.0;
    if (_reactionTab != 'standard') {
      final id = int.tryParse(_reactionTab);
      CustomEmojiPack? pack;
      for (final p in packs) {
        if (p.id == id) {
          pack = p;
          break;
        }
      }
      if (pack != null) {
        return GridView.count(
          crossAxisCount: 7,
          padding: const EdgeInsets.all(10),
          children: [
            for (final item in pack.emoji)
              if (item.customEmojiId != 0)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _reactCustom(item.customEmojiId),
                  child: Center(
                    child: CustomEmojiView(
                      id: item.customEmojiId,
                      size: reactionEmojiSize,
                      color: Colors.white,
                    ),
                  ),
                ),
          ],
        );
      }
    }
    return GridView.count(
      crossAxisCount: 7,
      padding: const EdgeInsets.all(10),
      children: [
        for (final e in _allReactionEmojis)
          Builder(
            builder: (button) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _react(e, button),
              child: Center(
                child: Text(
                  e,
                  style: const TextStyle(fontSize: reactionEmojiSize),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _reactionTabStrip(List packs) {
    final c = context.colors;
    return Container(
      height: 46,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        children: [
          _reactionTab2(
            'standard',
            AppIcon(
              HeroAppIcons.solidFaceSmile,
              size: 22,
              color: c.textSecondary,
            ),
          ),
          for (final pack in packs)
            _reactionTab2(
              pack.id.toString(),
              pack.emoji.isNotEmpty && pack.emoji.first.customEmojiId != 0
                  ? CustomEmojiView(
                      id: pack.emoji.first.customEmojiId,
                      size: 26,
                      color: c.textPrimary,
                    )
                  : AppIcon(
                      HeroAppIcons.objectGroup,
                      size: 20,
                      color: c.textSecondary,
                    ),
            ),
        ],
      ),
    );
  }

  Widget _reactionTab2(String key, Widget child) {
    final selected = _reactionTab == key;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _reactionTab = key,
      child: Container(
        width: 40,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? surfaceFill(context) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        child: SizedBox(width: 28, height: 28, child: Center(child: child)),
      ),
    );
  }
}

class _ReactionUsersSheet extends StatefulWidget {
  const _ReactionUsersSheet({
    required this.viewModel,
    required this.message,
    required this.initialReaction,
    this.hosted = false,
  });

  final ChatViewModel viewModel;
  final ChatMessage message;
  final MessageReaction initialReaction;
  final bool hosted;

  @override
  State<_ReactionUsersSheet> createState() => _ReactionUsersSheetState();
}

class _ReactionUsersSheetState extends State<_ReactionUsersSheet> {
  late MessageReaction _selected;
  final Map<String, Future<List<MessageReactionUser>>> _loads = {};

  @override
  void initState() {
    super.initState();
    final initialKey = _reactionKey(widget.initialReaction);
    _selected = widget.message.reactions.firstWhere(
      (reaction) => _reactionKey(reaction) == initialKey,
      orElse: () => widget.message.reactions.first,
    );
  }

  Future<List<MessageReactionUser>> _load(MessageReaction reaction) {
    final key = _reactionKey(reaction);
    return _loads.putIfAbsent(
      key,
      () => widget.viewModel.reactionUsers(widget.message, reaction),
    );
  }

  String _reactionKey(MessageReaction reaction) => reaction.customEmojiId != 0
      ? 'custom:${reaction.customEmojiId}'
      : 'emoji:${reaction.emoji ?? ''}';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final height = math.min(MediaQuery.sizeOf(context).height * 0.62, 560.0);
    final content = SizedBox(
      height: height,
      width: double.infinity,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 42,
            height: 5,
            decoration: BoxDecoration(
              color: c.divider,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(height: 10),
          _reactionTabs(c),
          Divider(height: 1, thickness: 0.5, color: c.divider),
          Expanded(child: _reactionUsers(c)),
        ],
      ),
    );
    if (widget.hosted) return content;
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          child: glassSurface(
            semantic: GlassSemantic.control,
            blur: GlassBlur.thick,
            showShadow: true,
            borderRadius: BorderRadius.zero,
            showBorder: false,
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _reactionTabs(AppColors c) {
    return SizedBox(
      height: 52,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final reaction in widget.message.reactions)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _reactionTab(c, reaction),
              ),
          ],
        ),
      ),
    );
  }

  Widget _reactionTab(AppColors c, MessageReaction reaction) {
    final selected = _reactionKey(reaction) == _reactionKey(_selected);
    final foreground = selected ? context.colors.onAction : c.textSecondary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _selected = reaction),
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 140),
        ),
        curve: Curves.easeOutCubic,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? context.colors.action : c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _reactionGlyph(
              reaction,
              selected ? context.colors.onAction : c.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              '${reaction.count}',
              style: AppTextStyle.callout(
                foreground,
                weight: AppTextWeight.semibold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reactionUsers(AppColors c) {
    return FutureBuilder<List<MessageReactionUser>>(
      future: _load(_selected),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(
            child: Text(
              AppStrings.t(AppStringKeys.contactsLoading),
              style: AppTextStyle.callout(c.textSecondary),
            ),
          );
        }
        final users = snapshot.data ?? const <MessageReactionUser>[];
        if (users.isEmpty) {
          return const EmptyState(
            title: AppStringKeys.sharedMediaEmpty,
            icon: HeroAppIcons.users,
            compact: true,
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 6),
          itemCount: users.length,
          itemBuilder: (context, index) => _reactionUserRow(c, users[index]),
        );
      },
    );
  }

  Widget _reactionUserRow(AppColors c, MessageReactionUser user) {
    final time = DateText.listLabel(user.date);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      child: Row(
        children: [
          PhotoAvatar(title: user.title, photo: user.photo, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              user.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.title(c.textPrimary),
            ),
          ),
          if (time.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(time, style: AppTextStyle.caption(c.textTertiary)),
          ],
        ],
      ),
    );
  }

  Widget _reactionGlyph(MessageReaction reaction, Color color) {
    if (reaction.customEmojiId != 0) {
      return CustomEmojiView(
        id: reaction.customEmojiId,
        size: 18,
        color: color,
        loop: false,
      );
    }
    return Text(
      reaction.emoji ?? '',
      style: const TextStyle(fontSize: AppTextSize.bodyLarge),
    );
  }
}

/// Official-style pinned-messages glyph: three list lines + thumbtack.
class _PinnedMessagesGlyphPainter extends CustomPainter {
  const _PinnedMessagesGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final lineLeft = size.width * 0.06;
    final lineRight = size.width * 0.42;
    final y0 = size.height * 0.22;
    final y1 = size.height * 0.50;
    final y2 = size.height * 0.78;
    canvas.drawLine(Offset(lineLeft, y0), Offset(lineRight, y0), stroke);
    canvas.drawLine(Offset(lineLeft, y1), Offset(lineRight, y1), stroke);
    canvas.drawLine(Offset(lineLeft, y2), Offset(lineRight, y2), stroke);

    // Thumbtack: head (circle) + shaft + tip, tilted slightly like Telegram.
    final cx = size.width * 0.72;
    final cy = size.height * 0.38;
    final headR = size.height * 0.20;
    canvas.drawCircle(Offset(cx, cy), headR, stroke);
    canvas.drawLine(
      Offset(cx, cy + headR * 0.55),
      Offset(cx + size.width * 0.02, size.height * 0.88),
      stroke,
    );
    // Cross bar under the head.
    canvas.drawLine(
      Offset(cx - headR * 0.85, cy + headR * 0.35),
      Offset(cx + headR * 0.95, cy + headR * 0.55),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _PinnedMessagesGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ClearReplyAction extends Action<ClearReplyIntent> {
  _ClearReplyAction({required this.hasReply, required this.clear});

  final bool Function() hasReply;
  final VoidCallback clear;

  @override
  bool isEnabled(ClearReplyIntent intent) =>
      hasReply() && !isEditableTextFocused;

  @override
  Object? invoke(ClearReplyIntent intent) {
    clear();
    return null;
  }
}

/// 首屏占位骨架：几条左右错落的圆角气泡条，带轻微呼吸动画，模拟官方
/// 打开聊天时的加载样式。纯视觉层，无文字、无 shimmer 依赖。
class _ChatLoadingSkeleton extends StatefulWidget {
  const _ChatLoadingSkeleton();

  @override
  State<_ChatLoadingSkeleton> createState() => _ChatLoadingSkeletonState();
}

class _ChatLoadingSkeletonState extends State<_ChatLoadingSkeleton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _motionAllowed = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    if (!_foreground || !_motionAllowed) {
      _pulseStartTimer?.cancel();
      _pulseStartTimer = null;
      _controller.stop();
      _controller.value = 0.5;
    } else if (_routeHandled && _routeAnimation == null) {
      _schedulePulse();
    }
  }

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Animation<double>? _routeAnimation;
  AnimationStatusListener? _routeStatusListener;
  Timer? _pulseStartTimer;
  bool _routeHandled = false;

  void _schedulePulse() {
    if (!_foreground ||
        !_motionAllowed ||
        _controller.isAnimating ||
        _pulseStartTimer != null) {
      return;
    }
    // Most cached/local chat opens reveal before this expires. Keep that path
    // completely static so a skeleton ticker cannot compete with route and
    // first-transcript painting.
    _pulseStartTimer = Timer(const Duration(milliseconds: 180), () {
      _pulseStartTimer = null;
      if (mounted && _foreground && _motionAllowed) {
        _controller.repeat(reverse: true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed =
        !AppMotion.reduced(context) && TickerMode.valuesOf(context).enabled;
    _syncMotion();
    if (_routeHandled) return;
    _routeHandled = true;
    // 路由滑入过渡期间保持静止：骨架的呼吸动画会逐帧失效页面级
    // RepaintBoundary 缓存，使过渡重绘卡顿。过渡结束后再启动呼吸；
    // 桌面分栏/嵌入等无路由动画场景立即启动。
    // ModalRoute.of 会注册对 _ModalScopeStatus 的依赖，必须在
    // didChangeDependencies（而非 initState）中调用。
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _schedulePulse();
      return;
    }
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      final routeAnimation = _routeAnimation;
      final listener = _routeStatusListener;
      if (routeAnimation != null && listener != null) {
        routeAnimation.removeStatusListener(listener);
      }
      _routeAnimation = null;
      _routeStatusListener = null;
      if (mounted) _schedulePulse();
    }

    _routeAnimation = animation;
    _routeStatusListener = onStatus;
    animation.addStatusListener(onStatus);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseStartTimer?.cancel();
    _pulseStartTimer = null;
    final routeAnimation = _routeAnimation;
    final listener = _routeStatusListener;
    if (routeAnimation != null && listener != null) {
      routeAnimation.removeStatusListener(listener);
    }
    _routeAnimation = null;
    _routeStatusListener = null;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 透明骨架：转录内容在揭示前被 AnimatedOpacity 隐藏，骨架直接露出
    // 壁纸（背景与揭示后一致，无底色跳变/阴影）；气泡条本身呼吸。
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.45,
        end: 0.9,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final rows = <Widget>[
            _bubbleRow(incoming: true, bars: const [0.62, 0.40]),
            _bubbleRow(incoming: true, bars: const [0.48]),
            _bubbleRow(incoming: false, bars: const [0.58, 0.34]),
            _bubbleRow(incoming: true, bars: const [0.66, 0.42]),
            _bubbleRow(incoming: false, bars: const [0.52]),
            _bubbleRow(incoming: true, bars: const [0.60, 0.38]),
          ];
          // 骨架铺满整块消息区：内容不足视口高度时用 spaceEvenly 把
          // 行均匀撑开，不再只在顶部露出一小撮；视口过矮时自然布局
          // 不溢出。
          return SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: rows,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _bubbleRow({required bool incoming, required List<double> bars}) {
    final c = context.colors;
    final barColor = Theme.of(context).brightness == Brightness.dark
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.26)
        : Colors.black.withValues(alpha: 0.07);
    final avatar = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(color: c.searchFill, shape: BoxShape.circle),
    );
    final bubble = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.68,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < bars.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              FractionallySizedBox(
                widthFactor: bars[i],
                child: Container(
                  height: 12,
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(AppRadius.small),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        mainAxisAlignment: incoming
            ? MainAxisAlignment.start
            : MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (incoming) ...[avatar, const SizedBox(width: 8)],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}
