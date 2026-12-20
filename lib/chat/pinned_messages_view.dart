//
//  pinned_messages_view.dart
//
//  精华消息: pinned-message browser for a chat. Opens pinned messages from
//  TDLib's searchMessagesFilterPinned and can jump back to the original message.
//

import '../tdlib/chat_search_cursor.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'full_image_viewer.dart';
import 'video_player_view.dart';

class PinnedMessagesView extends StatefulWidget {
  const PinnedMessagesView({
    super.key,
    required this.chatId,
    required this.title,
    this.messageThreadId,
  });

  final int chatId;
  final String title;

  /// 论坛话题线程 id：非空时只列出该话题的置顶消息（官方按话题隔离）。
  final int? messageThreadId;

  @override
  State<PinnedMessagesView> createState() => _PinnedMessagesViewState();
}

class _PinnedMessagesViewState extends State<PinnedMessagesView> {
  static const _pageSize = 50;

  final TdClient _client = TdClient.shared;
  final Map<int, String> _names = {};
  final Map<int, TdFileRef?> _photos = {};
  StreamSubscription<Map<String, dynamic>>? _updates;
  bool _loading = true;
  bool _loadingMore = false;
  int _cursor = 0;
  bool _hasMore = true;
  bool _loadFailed = false;
  bool _failedLoadingMore = false;
  int _requestVersion = 0;
  List<ChatMessage> _items = [];

  @override
  void initState() {
    super.initState();
    _updates = _client.subscribe().listen(_onUpdate);
    _load();
  }

  @override
  void dispose() {
    _updates?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateDeleteMessages':
        if (update.int64('chat_id') != widget.chatId) return;
        final ids = update.int64Array('message_ids')?.toSet() ?? const <int>{};
        if (ids.isEmpty) return;
        final next = _items.where((m) => !ids.contains(m.id)).toList();
        if (next.length == _items.length) return;
        setState(() => _items = next);

      case 'updateMessageIsPinned':
        if (update.int64('chat_id') != widget.chatId) return;
        final id = update.int64('message_id');
        if (id == null) return;
        if (update.boolean('is_pinned') ?? false) {
          unawaited(_load());
        } else {
          final next = _items.where((m) => m.id != id).toList();
          if (next.length == _items.length) return;
          setState(() => _items = next);
        }

      case 'updateChatPinnedMessage':
        if (update.int64('chat_id') != widget.chatId) return;
        unawaited(_load());
    }
  }

  Future<void> _load({bool loadMore = false}) async {
    if (loadMore) {
      if (_loading || _loadingMore || !_hasMore) return;
      setState(() {
        _loadingMore = true;
        _loadFailed = false;
        _failedLoadingMore = false;
      });
    } else {
      _requestVersion++;
      setState(() {
        _loading = true;
        _loadingMore = false;
        _loadFailed = false;
        _failedLoadingMore = false;
        _hasMore = true;
      });
    }
    final version = _requestVersion;
    final existing = loadMore ? _items : const <ChatMessage>[];
    final fromMessageId = loadMore ? _cursor : 0;
    ChatMessage? serverNewest;
    final isForumTopic = widget.messageThreadId != null;
    if (!loadMore && !isForumTopic) {
      // 与聊天顶栏一致：先取服务端权威的最新置顶，避免本地缓存滞后。
      // 话题线程内不使用：getChatPinnedMessage 是聊天级的，可能返回
      // 其他话题的置顶。
      try {
        final raw = await _client.query({
          '@type': 'getChatPinnedMessage',
          'chat_id': widget.chatId,
        });
        serverNewest = TDParse.message(raw);
      } catch (_) {
        serverNewest = null;
      }
    }
    try {
      final res = await _client.query({
        '@type': 'searchChatMessages',
        'chat_id': widget.chatId,
        if (isForumTopic)
          'topic_id': {
            '@type': 'messageTopicForum',
            'forum_topic_id': widget.messageThreadId,
          },
        'query': '',
        'sender_id': null,
        'from_message_id': fromMessageId,
        'offset': 0,
        'limit': _pageSize,
        'filter': {'@type': 'searchMessagesFilterPinned'},
      });
      final list = res.objects('messages') ?? const <Map<String, dynamic>>[];
      final parsed = list
          .map(TDParse.message)
          .whereType<ChatMessage>()
          .toList();
      final newest = serverNewest;
      if (newest != null) {
        final idx = parsed.indexWhere((m) => m.id == newest.id);
        if (idx >= 0) {
          parsed[idx] = newest;
        } else {
          parsed.insert(0, newest);
        }
      }
      await Future.wait(parsed.map(_resolveSender));
      if (!mounted || version != _requestVersion) return;
      final seen = existing.map((message) => message.id).toSet();
      final combined = [
        ...existing,
        for (final message in parsed)
          if (seen.add(message.id)) message,
      ];
      setState(() {
        _items = combined;
        _loading = false;
        _loadingMore = false;
        _loadFailed = false;
        _failedLoadingMore = false;
        _cursor = chatSearchCursor(res, fromMessageId, _pageSize);
        _hasMore = _cursor != 0;
      });
    } catch (_) {
      if (mounted && version == _requestVersion) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          _loadFailed = true;
          _failedLoadingMore = loadMore;
        });
      }
    }
  }

  Future<void> _resolveSender(ChatMessage message) async {
    final id = message.senderId;
    if (id == null || _names.containsKey(id)) return;
    try {
      if (id > 0) {
        final user = await _client.query({'@type': 'getUser', 'user_id': id});
        _names[id] = TDParse.userName(user);
        _photos[id] = TDParse.smallPhoto(user.obj('profile_photo'));
      } else {
        final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
        _names[id] = chat.str('title') ?? widget.title;
        _photos[id] = TDParse.smallPhoto(chat.obj('photo'));
      }
    } catch (_) {
      _names[id] = widget.title;
      _photos[id] = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(header: _header(), body: _body()),
      ),
    );
  }

  Widget _header() {
    return NavHeader(
      title: telegramText(AppStringKeys.chatInfoPinnedHighlights),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(strokeWidth: 2),
        ),
      );
    }
    if (_loadFailed && _items.isEmpty) {
      return _loadError();
    }
    if (_items.isEmpty && !_hasMore) {
      return Center(
        child: EmptyState(
          title: telegramText(AppStringKeys.pinnedMessagesEmpty),
          compact: true,
        ),
      );
    }
    return RefreshIndicator.adaptive(
      color: context.colors.action,
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (!_failedLoadingMore && notification.metrics.extentAfter < 360) {
            _load(loadMore: true);
          }
          return false;
        },
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            20 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount:
              _items.length +
              ((_hasMore || _loadingMore || _failedLoadingMore) ? 1 : 0),
          itemBuilder: (context, i) {
            if (i < _items.length) return _card(_items[i]);
            return AutoPaginationTrigger(
              hasMore: _hasMore,
              loading: _loadingMore,
              failed: _failedLoadingMore,
              pageKey: _cursor,
              onLoadMore: () => _load(loadMore: true),
              onRetry: () => unawaited(_load(loadMore: true)),
            );
          },
        ),
      ),
    );
  }

  Widget _loadError() {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 30, color: c.textTertiary),
          const SizedBox(height: 8),
          NavoGlassButton(
            onPressed: _load,
            child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
          ),
        ],
      ),
    );
  }

  Widget _card(ChatMessage message) {
    final c = context.colors;
    final senderId = message.senderId;
    final name = senderId == null
        ? widget.title
        : (_names[senderId] ?? widget.title);
    final photo = senderId == null ? null : _photos[senderId];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(message.id),
      onLongPress: () => _showCardMenu(message, null),
      onSecondaryTapDown: isDesktopPlatform
          ? (details) => _showCardMenu(
              message,
              Rect.fromLTWH(
                details.globalPosition.dx,
                details.globalPosition.dy,
                0,
                0,
              ),
            )
          : null,
      child: glassCard(
        enableBlur: false,
        borderRadius: BorderRadius.circular(AppRadius.control),
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PhotoAvatar(title: name, photo: photo, size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: AppTextWeight.medium,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          telegramText(AppStringKeys.pinnedMessagesSentBy, {
                            'value1': DateText.listLabel(message.date),
                          }),
                          style: AppTextStyle.footnote(c.textTertiary),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showCardMenu(message, null),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.ellipsis,
                        size: 22,
                        color: c.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _messageBody(message),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCardMenu(ChatMessage message, Rect? anchor) async {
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
                  telegramText(AppStringKeys.pinnedMessagesSentBy, {
                    'value1': DateText.listLabel(message.date),
                  }),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.callout(c.textTertiary),
                ),
              ),
              ListTile(
                leading: AppIcon(
                  HeroAppIcons.trash,
                  size: 22,
                  color: c.textPrimary,
                ),
                title: Text(
                  AppStrings.t(AppStringKeys.chatUnpinMessage),
                  style: AppTextStyle.bodyLarge(c.textPrimary),
                ),
                onTap: () => Navigator.pop(ctx, 'unpin'),
              ),
              ListTile(
                title: Text(
                  AppStrings.t(AppStringKeys.countryPickerCancel),
                  style: AppTextStyle.bodyLarge(c.textSecondary),
                ),
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
      },
    );
    if (choice == 'unpin') await _unpin(message);
  }

  Future<void> _unpin(ChatMessage message) async {
    try {
      await _client
          .query({
            '@type': 'unpinChatMessage',
            'chat_id': widget.chatId,
            'message_id': message.id,
          })
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() => _items.removeWhere((m) => m.id == message.id));
      showToast(context, AppStringKeys.chatUnpinned);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatUnpinFailed, {'value1': e}),
      );
    }
  }

  Widget _messageBody(ChatMessage message) {
    final c = context.colors;
    final caption = _caption(message);
    final media = message.image;
    if (media != null) {
      final size = _mediaSize(message);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openMedia(message),
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TDImage(photo: media, fit: BoxFit.contain),
                  if (message.video != null)
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          shape: BoxShape.circle,
                        ),
                        child: const AppIcon(
                          HeroAppIcons.play,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 8),
            Text(
              caption,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.title(c.textPrimary).copyWith(height: 1.3),
            ),
          ],
        ],
      );
    }

    final text = message.text.trim().isEmpty
        ? telegramText(AppStringKeys.chatSearchMessageResultLabel)
        : message.text.replaceAll('\n', ' ');
    return Text(
      text,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.bodyLarge(
        c.textPrimary,
      ).copyWith(fontSize: 18, height: 1.3),
    );
  }

  String? _caption(ChatMessage message) {
    final text = message.captionText.trim();
    if (text.isEmpty) return null;
    return text.replaceAll('\n', ' ');
  }

  Size _mediaSize(ChatMessage message) {
    const maxW = 320.0;
    const maxH = 360.0;
    final w = message.imageWidth;
    final h = message.imageHeight;
    if (w == null || h == null || w <= 0 || h <= 0) {
      return const Size(maxW, 220);
    }
    final aspect = w / h;
    var dw = maxW;
    var dh = dw / aspect;
    if (dh > maxH) {
      dh = maxH;
      dw = dh * aspect;
    }
    return Size(dw, dh);
  }

  void _openMedia(ChatMessage message) {
    if (message.video != null) {
      showAdaptiveMediaRoute<void>(
        context: context,
        maxWidthFraction: 0.86,
        maxHeightFraction: 0.9,
        builder: (_) => VideoPlayerView(
          video: message.video!,
          thumb: message.image,
          width: message.imageWidth,
          height: message.imageHeight,
          sourceChatId: widget.chatId,
          messageId: message.id,
        ),
      );
      return;
    }
    if (message.image == null) return;
    showAdaptiveMediaRoute<void>(
      context: context,
      maxWidthFraction: 0.86,
      maxHeightFraction: 0.9,
      builder: (_) =>
          FullImageViewer(items: [message.image!], messages: [message]),
    );
  }
}
