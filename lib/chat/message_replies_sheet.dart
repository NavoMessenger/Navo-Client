//
//  message_replies_sheet.dart
//
//  Channel / discussion reply list for a message, with composer to send a new
//  reply into the message thread.
//

import '../miniapp/telegram_invoice_checkout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/components/scroll_under_chrome.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../miniapp/mini_app_launcher.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'comment_message_body.dart';
import 'composer_enter_handling.dart';
import 'full_image_viewer.dart';
import 'link_handler.dart';
import 'login_url_handler.dart';
import 'message_optimistic.dart';
import 'outgoing_send_context.dart';
import 'reply_quote_resolver.dart';
import 'reply_quote_updates.dart';
import 'sticker_set_detail_view.dart';
import 'sticker_viewer.dart';
import 'telegram_link_parser.dart';
import 'video_player_view.dart';

Future<void> showMessageRepliesSheet({
  required BuildContext context,
  required int chatId,
  required ChatMessage message,
  required String peerTitle,
  VoidCallback? onReplySent,
  ValueChanged<ChatMessage>? onOpenImage,
  ValueChanged<ChatMessage>? onPlayVideo,
  ValueChanged<ChatMessage>? onOpenSticker,
  void Function(ChatMessage message, MessageButton button)? onButtonTap,
  void Function(ChatMessage message, List<int> optionIds)? onVotePoll,
  void Function(ChatMessage message, int taskId, bool completed)?
  onToggleChecklistTask,
  ValueChanged<ChatMessage>? onOpenForward,
}) {
  final clientId = TdClient.shared.requestClientId;
  return showFixedGlassSheet<void>(
    context: context,
    heightFraction: 0.78,
    useSafeArea: true,
    builder: (context) => _MessageRepliesSheet(
      clientId: clientId,
      chatId: chatId,
      message: message,
      peerTitle: peerTitle,
      onReplySent: onReplySent,
      onOpenImage: onOpenImage,
      onPlayVideo: onPlayVideo,
      onOpenSticker: onOpenSticker,
      onButtonTap: onButtonTap,
      onVotePoll: onVotePoll,
      onToggleChecklistTask: onToggleChecklistTask,
      onOpenForward: onOpenForward,
    ),
  );
}

class _ThreadTarget {
  const _ThreadTarget({required this.chatId, required this.messageThreadId});
  final int chatId;
  final int messageThreadId;
}

class _MessageRepliesSheet extends StatefulWidget {
  const _MessageRepliesSheet({
    required this.clientId,
    required this.chatId,
    required this.message,
    required this.peerTitle,
    this.onReplySent,
    this.onOpenImage,
    this.onPlayVideo,
    this.onOpenSticker,
    this.onButtonTap,
    this.onVotePoll,
    this.onToggleChecklistTask,
    this.onOpenForward,
  });

  final int clientId;
  final int chatId;
  final ChatMessage message;
  final String peerTitle;
  final VoidCallback? onReplySent;
  final ValueChanged<ChatMessage>? onOpenImage;
  final ValueChanged<ChatMessage>? onPlayVideo;
  final ValueChanged<ChatMessage>? onOpenSticker;
  final void Function(ChatMessage message, MessageButton button)? onButtonTap;
  final void Function(ChatMessage message, List<int> optionIds)? onVotePoll;
  final void Function(ChatMessage message, int taskId, bool completed)?
  onToggleChecklistTask;
  final ValueChanged<ChatMessage>? onOpenForward;

  @override
  State<_MessageRepliesSheet> createState() => _MessageRepliesSheetState();
}

class _MessageRepliesSheetState extends State<_MessageRepliesSheet> {
  final _messages = <ChatMessage>[];
  final _senders = <int, _ReplySender>{};
  final _replyController = TextEditingController();
  final _replyFocus = FocusNode();
  final _listController = ScrollController();

  int _loadGeneration = 0;
  late final ReplyQuoteUpdates _quoteUpdates = ReplyQuoteUpdates(
    lookup: (id) => _messages.where((m) => m.id == id).firstOrNull,
    retry: (id) {
      final message = _messages.where((m) => m.id == id).firstOrNull;
      if (message == null || message.replyQuoteState != ReplyQuoteState.failed)
        return;
      final generation = _loadGeneration;
      message.replyQuoteState = ReplyQuoteState.resolving;
      _quoteUpdates.changed(id);
      unawaited(
        resolveReplyQuotes(
          [message],
          chatId: message.chatId ?? widget.chatId,
          onUpdated: (m) => _quoteUpdates.changed(m.id),
          isCurrent: () => mounted && generation == _loadGeneration,
        ),
      );
    },
  );
  bool _loading = true;
  bool _unavailable = false;
  bool _sending = false;
  _ThreadTarget? _thread;

  int get _actionChatId =>
      _thread?.chatId ?? widget.message.chatId ?? widget.chatId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _loadGeneration++;
    _quoteUpdates.dispose();
    _replyController.dispose();
    _replyFocus.dispose();
    _listController.dispose();
    super.dispose();
  }

  Future<_ThreadTarget?> _resolveThread() async {
    if (_thread != null) return _thread;
    try {
      try {
        final properties = await TdClient.shared.query({
          '@type': 'getMessageProperties',
          'chat_id': widget.chatId,
          'message_id': widget.message.id,
        });
        if (properties.boolean('can_get_message_thread') == false) {
          return null;
        }
      } catch (_) {}

      final thread = await TdClient.shared.query({
        '@type': 'getMessageThread',
        'chat_id': widget.chatId,
        'message_id': widget.message.id,
      });
      final chatId = thread.int64('chat_id');
      final threadId = thread.int64('message_thread_id');
      if (chatId == null || threadId == null || threadId == 0) return null;
      final target = _ThreadTarget(chatId: chatId, messageThreadId: threadId);
      _thread = target;
      return target;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final clientId = widget.clientId;
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        clientId == TdClient.shared.requestClientId;
    if (!current()) return;
    setState(() {
      _loading = true;
      _unavailable = false;
    });
    try {
      final target = await _resolveThread();
      if (target == null) throw const _RepliesUnavailable();

      final response = await TdClient.shared.query({
        '@type': 'getMessageThreadHistory',
        'chat_id': widget.chatId,
        'message_id': widget.message.id,
        'from_message_id': 0,
        'offset': 0,
        'limit': 100,
      });
      final loaded =
          (response.objects('messages') ?? const <Map<String, dynamic>>[])
              .map(TDParse.message)
              .whereType<ChatMessage>()
              .where((message) => message.id != widget.message.id)
              .where((message) => message.id != target.messageThreadId)
              .toList()
            ..sort((a, b) => a.date.compareTo(b.date));
      if (!current()) return;
      for (final message in loaded) {
        message.chatId ??= target.chatId;
      }
      setState(() {
        _messages
          ..clear()
          ..addAll(loaded);
        _loading = false;
      });
      _scrollToBottom();
      unawaited(
        resolveReplyQuotes(
          loaded,
          onUpdated: (m) => _quoteUpdates.changed(m.id),
          isCurrent: current,
          chatId: target.chatId,
          resolveSenderName: (quoted) async {
            final sid = quoted.senderId;
            if (sid == null) return quoted.senderName;
            final cached = _senders[sid];
            if (cached != null) return cached.name;
            final sender = await _resolveSender(sid);
            if (!current()) return null;
            if (sender != null) _senders[sid] = sender;
            return sender?.name ?? quoted.senderName;
          },
        ),
      );
      for (final message in loaded) {
        message.chatId ??= target.chatId;
        final senderId = message.senderId;
        if (senderId == null || _senders.containsKey(senderId)) continue;
        final sender = await _resolveSender(senderId);
        if (!current()) return;
        if (sender != null) {
          _senders[senderId] = sender;
          message.senderName ??= sender.name;
          message.senderPhoto ??= sender.photo;
        }
      }

      if (!current()) return;
      setState(() {});
    } on _RepliesUnavailable {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _unavailable = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _unavailable = true;
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_listController.hasClients) return;
      _listController.jumpTo(_listController.position.maxScrollExtent);
    });
  }

  Future<_ReplySender?> _resolveSender(int senderId) async {
    try {
      if (senderId > 0) {
        final user = await TdClient.shared.query({
          '@type': 'getUser',
          'user_id': senderId,
        });
        return _ReplySender(
          name: TDParse.userName(user),
          photo: TDParse.smallPhoto(user.obj('profile_photo')),
        );
      }
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': senderId,
      });
      return _ReplySender(
        name: chat.str('title') ?? AppStringKeys.topicChatUsers,
        photo: TDParse.smallPhoto(chat.obj('photo')),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _sending || _unavailable) return;
    final target = await _resolveThread();
    if (target == null) {
      if (mounted) {
        showToast(context, AppStringKeys.momentsReplyUnavailable);
      }
      return;
    }

    setState(() => _sending = true);
    final content = {
      '@type': 'inputMessageText',
      'text': {'@type': 'formattedText', 'text': text},
    };
    Object? error;
    try {
      await TdClient.shared.query({
        '@type': 'sendMessage',
        'chat_id': target.chatId,
        'topic_id': {
          '@type': 'messageTopicThread',
          'message_thread_id': target.messageThreadId,
        },
        'input_message_content': content,
      });
    } catch (_) {
      try {
        await TdClient.shared.query({
          '@type': 'sendMessage',
          'chat_id': target.chatId,
          'reply_to': inputMessageReplyToMessage(target.messageThreadId),
          'input_message_content': content,
        });
      } catch (e) {
        try {
          await TdClient.shared.query({
            '@type': 'sendMessage',
            'chat_id': widget.chatId,
            'reply_to': inputMessageReplyToMessage(widget.message.id),
            'input_message_content': content,
          });
        } catch (e2) {
          error = e2;
        }
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }

    if (error != null) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.momentsReplyFailed, {'value1': error}),
        );
      }
      return;
    }

    if (!mounted) {
      widget.onReplySent?.call();
      return;
    }
    _replyController.clear();
    widget.onReplySent?.call();
    await _load();
  }

  Future<void> _votePoll(ChatMessage message, List<int> optionIds) async {
    final chatId = message.chatId ?? _actionChatId;
    final previous = message.poll;
    if (previous == null) return;
    setState(() => message.poll = optimisticPollAnswer(previous, optionIds));
    try {
      await TdClient.shared.query({
        '@type': 'setPollAnswer',
        'chat_id': chatId,
        'message_id': message.id,
        'option_ids': optionIds,
      });
      await _reloadMessage(message.id, chatId);
    } catch (_) {
      if (mounted) {
        setState(() => message.poll = previous);
        showToast(context, AppStringKeys.tdMessagePoll);
      }
    }
  }

  Future<void> _toggleChecklist(
    ChatMessage message,
    int taskId,
    bool completed,
  ) async {
    final chatId = message.chatId ?? _actionChatId;
    final checklist = message.checklist;
    if (checklist == null || !checklist.canMarkAsDone) return;
    final taskIndex = checklist.tasks.indexWhere((t) => t.id == taskId);
    if (taskIndex < 0) return;
    final task = checklist.tasks[taskIndex];
    final previous = task.isCompleted;
    if (previous == completed || task.updating) return;
    task.updating = true;
    setState(() => task.isCompleted = completed);
    try {
      await TdClient.shared.query({
        '@type': 'markChecklistTasksAsDone',
        'chat_id': chatId,
        'message_id': message.id,
        if (completed) 'marked_as_done_task_ids': [taskId],
        if (!completed) 'marked_as_not_done_task_ids': [taskId],
      });
      await _reloadMessage(message.id, chatId);
    } catch (_) {
      if (mounted) {
        setState(() => task.isCompleted = previous);
        showToast(context, AppStringKeys.checklistToggleFailed);
      }
    } finally {
      task.updating = false;
      // A failed reload keeps the old row mounted. Re-enable its task.
      if (mounted && _messages.contains(message)) setState(() {});
    }
  }

  Future<void> _reloadMessage(int messageId, int chatId) async {
    try {
      final raw = await TdClient.shared.query({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      final parsed = TDParse.message(raw);
      if (parsed == null || !mounted) return;
      final sender = parsed.senderId == null
          ? null
          : _senders[parsed.senderId!];
      if (sender != null) {
        parsed.senderName ??= sender.name;
        parsed.senderPhoto ??= sender.photo;
      }
      parsed.chatId ??= chatId;
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx < 0) return;
      setState(() => _messages[idx] = parsed);
    } catch (_) {}
  }

  Future<void> _pressButton(ChatMessage message, MessageButton button) async {
    if (button.isBuy && widget.clientId != TdClient.shared.requestClientId) {
      return;
    }
    if (widget.onButtonTap != null) {
      widget.onButtonTap!(message, button);
      return;
    }
    if (button.isWebApp) {
      final url = button.url;
      if (url == null || url.isEmpty) {
        showToast(context, AppStringKeys.chatButtonUnsupported);
        return;
      }
      if (TelegramLinkParser.isTelegramLink(url)) {
        await openLink(context, url);
        return;
      }
      final botUserId = message.senderId;
      if (botUserId == null || botUserId <= 0) {
        showToast(context, AppStringKeys.miniAppOpenFailed);
        return;
      }
      await openMiniAppFromButton(
        context,
        chatId: message.chatId ?? _actionChatId,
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
        chatId: message.chatId ?? _actionChatId,
        messageId: message.id,
        buttonId: button.loginUrlId,
        fallbackUrl: url,
        buttonText: button.text,
      );
      return;
    }
    if (url != null && url.isNotEmpty) {
      await openLink(context, url);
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
    if (button.isBuy) {
      await openMessageInvoice(
        context,
        message.chatId ?? _actionChatId,
        message.id,
        clientId: widget.clientId,
      );
      return;
    }
    if (button.isCallback) {
      try {
        final answer = await TdClient.shared.query({
          '@type': 'getCallbackQueryAnswer',
          'chat_id': message.chatId ?? _actionChatId,
          'message_id': message.id,
          'payload': {
            '@type': 'callbackQueryPayloadData',
            'data': button.data ?? '',
          },
        });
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
      } catch (_) {
        if (mounted) {
          showToast(context, AppStringKeys.topicPostContentActionFailed);
        }
      }
      return;
    }
    showToast(context, AppStringKeys.chatButtonUnsupported);
  }

  void _openImage(ChatMessage message) {
    if (widget.onOpenImage != null) {
      widget.onOpenImage!(message);
      return;
    }
    final image = message.image;
    if (image == null) return;
    showAdaptiveMediaRoute<void>(
      context: context,
      builder: (_) =>
          FullImageViewer(items: [image], messages: [message], startIndex: 0),
    );
  }

  void _playVideo(ChatMessage message) {
    if (widget.onPlayVideo != null) {
      widget.onPlayVideo!(message);
      return;
    }
    final video = message.playbackVideo;
    if (video == null) return;
    showAdaptiveMediaRoute<void>(
      context: context,
      builder: (_) => VideoPlayerView(
        video: video,
        thumb: message.playbackThumbnail,
        width: message.playbackWidth,
        height: message.playbackHeight,
        sourceChatId: message.chatId ?? _actionChatId,
        messageId: message.id,
      ),
    );
  }

  void _openSticker(ChatMessage message) {
    if (widget.onOpenSticker != null) {
      widget.onOpenSticker!(message);
      return;
    }
    final setId = message.stickerSetId;
    if (setId != null && setId != 0) {
      unawaited(openStickerSetDetail(context, setId));
      return;
    }
    showAdaptiveMediaRoute<void>(
      context: context,
      builder: (_) => StickerViewer(message: message),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: NavoFixedChrome(
        bodyBackgroundColor: Colors.transparent,
        header: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: c.textTertiary.withValues(alpha: 0.38),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 10, 12),
              child: Row(
                children: [
                  AppIcon(HeroAppIcons.comments, size: 22, color: c.linkBlue),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStringKeys.messageRepliesTitle.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodyLarge(
                        c.textPrimary,
                        weight: AppTextWeight.bold,
                      ).copyWith(fontSize: 18, decoration: TextDecoration.none),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: AppIcon(
                        HeroAppIcons.xmark,
                        size: 22,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        body: ScrollUnderChrome(
          frostFooter: true,
          footer: _unavailable ? const SizedBox.shrink() : _composer(context),
          bodyBuilder: (context, insets) => _body(context, insets),
        ),
      ),
    );
  }

  Widget _composer(BuildContext context) {
    final c = context.colors;
    final enterToSend = context.watch<ThemeController>().enterToSend;
    final canSend = !_sending && _replyController.text.trim().isNotEmpty;
    return SoftKeyboardKeepAlive(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: glassSurface(
            semantic: GlassSemantic.control,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Shortcuts(
                      shortcuts: composerEnterShortcuts(enterToSend),
                      child: Actions(
                        actions: composerEnterActions(
                          controller: _replyController,
                          onSend: _sendReply,
                        ),
                        child: TextField(
                          controller: _replyController,
                          focusNode: _replyFocus,
                          enabled: !_loading && !_sending,
                          minLines: 1,
                          maxLines: 4,
                          keyboardType: TextInputType.multiline,
                          textInputAction: composerTextInputAction(enterToSend),
                          onEditingComplete: composerOnEditingComplete(
                            enterToSend,
                            _sendReply,
                          ),
                          onChanged: (_) => setState(() {}),
                          style: AppTextStyle.body(c.textPrimary),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: glassFieldFill(context),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            hintText: AppStrings.t(
                              AppStringKeys.topicChatBeKindPrompt,
                            ),
                            hintStyle: AppTextStyle.body(
                              glassFieldHintColor(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: canSend ? _sendReply : null,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.solidPaperPlane,
                        size: 25,
                        color: canSend ? context.colors.action : c.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, EdgeInsets insets) {
    final c = context.colors;
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(c.linkBlue),
          ),
        ),
      );
    }
    if (_unavailable) {
      return _emptyState(AppStringKeys.messageRepliesUnavailable);
    }
    if (_messages.isEmpty) {
      return _emptyState(AppStringKeys.messageRepliesEmpty);
    }
    return ListView.separated(
      controller: _listController,
      padding: insets + const EdgeInsets.fromLTRB(8, 8, 8, 16),
      itemCount: _messages.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) => _replyRow(_messages[index]),
    );
  }

  Widget _emptyState(String key) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Text(
          key.l10n(context),
          textAlign: TextAlign.center,
          style: AppTextStyle.body(
            c.textTertiary,
          ).copyWith(height: 1.4, decoration: TextDecoration.none),
        ),
      ),
    );
  }

  Widget _replyRow(ChatMessage message) {
    final sender = message.senderId == null ? null : _senders[message.senderId];
    if (sender != null) {
      message.senderName ??= sender.name;
      message.senderPhoto ??= sender.photo;
    } else {
      message.senderName ??= message.senderTitle ?? widget.peerTitle;
    }
    return CommentMessageBody(
      replyQuoteUpdates: _quoteUpdates,
      replyQuoteRoots: [
        (chatId: widget.chatId, messageId: widget.message.id),
        if (_thread case final target?)
          (chatId: target.chatId, messageId: target.messageThreadId),
      ],
      message: message,
      peerTitle: widget.peerTitle,
      onOpenImage: _openImage,
      onPlayVideo: _playVideo,
      onOpenSticker: _openSticker,
      onButtonTap: (m, b) => unawaited(_pressButton(m, b)),
      onVotePoll: widget.onVotePoll ?? (m, ids) => unawaited(_votePoll(m, ids)),
      onToggleChecklistTask:
          widget.onToggleChecklistTask ??
          (m, taskId, completed) =>
              unawaited(_toggleChecklist(m, taskId, completed)),
      onOpenForward: widget.onOpenForward,
    );
  }
}

class _ReplySender {
  const _ReplySender({required this.name, this.photo});

  final String name;
  final TdFileRef? photo;
}

class _RepliesUnavailable implements Exception {
  const _RepliesUnavailable();
}
