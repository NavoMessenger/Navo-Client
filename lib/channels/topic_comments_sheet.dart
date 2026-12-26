//
//  topic_comments_sheet.dart
//
//  Bottom sheet for topic post comment threads.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/components/scroll_under_chrome.dart';
import 'package:provider/provider.dart';

import '../chat/comment_message_body.dart';
import '../chat/chat_initial_surface.dart';
import '../chat/chat_metadata_retry.dart';
import '../auth/account_store.dart';
import '../chat/anchored_transcript_viewport.dart';
import '../chat/conversation_session_controller.dart';
import '../chat/conversation_history_repository.dart';
import '../chat/composer_enter_handling.dart';
import '../chat/full_image_viewer.dart';
import '../chat/message_optimistic.dart';
import '../chat/outgoing_send_context.dart';
import '../chat/reply_quote_resolver.dart';
import '../chat/reply_quote_updates.dart';
import '../chat/rich_text_format.dart';
import '../chat/sticker_set_detail_view.dart';
import '../chat/sticker_viewer.dart';
import '../chat/video_player_view.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'topic_post_actions.dart';

class _CommentThreadTarget {
  const _CommentThreadTarget({
    required this.chatId,
    required this.messageThreadId,
  });

  final int chatId;
  final int messageThreadId;
}

class TopicCommentsSheet extends StatefulWidget {
  const TopicCommentsSheet({
    super.key,
    required this.chatId,
    required this.message,
    required this.loadSender,
    required this.onSent,
    this.forumTopicId = 0,
    this.peerTitle,
    this.client,
  });

  final int chatId;
  final ChatMessage message;
  final int forumTopicId;
  final Future<TopicPostSenderInfo?> Function(int? id) loadSender;
  final VoidCallback onSent;
  final String? peerTitle;
  final TdClient? client;

  @override
  State<TopicCommentsSheet> createState() => _TopicCommentsSheetState();
}

class _TopicCommentsSheetState extends State<TopicCommentsSheet> {
  final _replyController = TextEditingController();
  final _replyFocus = FocusNode();
  final _session = ConversationSessionController();
  StreamSubscription<Map<String, dynamic>>? _reconnect;
  late final _client = widget.client ?? TdClient.shared;
  late final int _clientId = _client.requestClientId;
  late final String _accountId =
      context.read<AccountStore>().activeSummary?.userId.toString() ??
      _clientId.toString();
  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) async {
    if (!mounted || _clientId != _client.requestClientId)
      throw StateError('Conversation cancelled');
    final result = await _client.queryTo(
      request,
      _clientId,
      timeout:
          const {
            'getMessageProperties',
            'getMessageThread',
            'getForumTopics',
          }.contains(request['@type'])
          ? const Duration(seconds: 2)
          : const Duration(seconds: 45),
    );
    if (!mounted || _clientId != _client.requestClientId)
      throw StateError('Conversation cancelled');
    return result;
  }

  late final _history = widget.client == null
      ? ConversationHistoryRepository.shared
      : ConversationHistoryRepository(
          query: (request, id, timeout) =>
              _client.queryTo(request, id, timeout: timeout),
        );
  ConversationScope get _scope => ConversationScope(
    accountId: _accountId,
    clientId: _clientId,
    chatId: widget.chatId,
    kind: ConversationKind.comments,
    topicId: widget.message.id,
  );
  final _comments = <ChatMessage>[];
  final _senders = <int, TopicPostSenderInfo>{};
  _CommentThreadTarget? _thread;
  int _loadGeneration = 0;
  late final ReplyQuoteUpdates _quoteUpdates = ReplyQuoteUpdates(
    lookup: (id) => _comments.where((m) => m.id == id).firstOrNull,
    retry: (id) {
      final message = _comments.where((m) => m.id == id).firstOrNull;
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
  bool _loading = false;
  bool _hasOlder = true;
  bool _pagingError = false;
  bool _loadError = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _session.changeScope(_scope);
    unawaited(_session.dispatch(ConversationIntent.latest, awaitingData: true));
    unawaited(_load());
  }

  @override
  void dispose() {
    _loadGeneration++;
    _quoteUpdates.dispose();
    _replyController.dispose();
    _replyFocus.dispose();
    unawaited(_reconnect?.cancel());
    _session.dispose();
    super.dispose();
  }

  Future<_CommentThreadTarget?> _resolveThread() async {
    if (_thread != null) return _thread;
    try {
      try {
        final properties = await _query({
          '@type': 'getMessageProperties',
          'chat_id': widget.chatId,
          'message_id': widget.message.id,
        });
        if (properties.boolean('can_get_message_thread') == false) {
          return null;
        }
      } catch (_) {}

      final thread = await _query({
        '@type': 'getMessageThread',
        'chat_id': widget.chatId,
        'message_id': widget.message.id,
      });
      final chatId = thread.int64('chat_id');
      final threadId = thread.int64('message_thread_id');
      if (chatId == null || threadId == null || threadId == 0) return null;
      _thread = _CommentThreadTarget(chatId: chatId, messageThreadId: threadId);
      return _thread;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load({bool older = false}) async {
    if (_loading || (older && !_hasOlder)) return;
    unawaited(_reconnect?.cancel());
    final fromId = older && _comments.isNotEmpty ? _comments.first.id : 0;
    final generation = older ? _loadGeneration : ++_loadGeneration;
    final clientId = _clientId;
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        clientId == _client.requestClientId;
    setState(() {
      _loading = true;
      _loadError = false;
      _pagingError = false;
    });
    try {
      final target = await _resolveThread();
      if (!current()) return;
      final response = await _history.raw(_scope, {
        '@type': 'getMessageThreadHistory',
        'chat_id': widget.chatId,
        'message_id': widget.message.id,
        'from_message_id': fromId,
        'offset': 0,
        'limit': 100,
      });
      final messages = <ChatMessage>[];
      for (final raw
          in response.objects('messages') ?? const <Map<String, dynamic>>[]) {
        final message = TDParse.message(raw);
        if (message == null) continue;
        if (message.id == widget.message.id) continue;
        if (target != null && message.id == target.messageThreadId) continue;
        message.chatId ??=
            raw.int64('chat_id') ?? target?.chatId ?? widget.chatId;
        messages.add(message);
      }
      messages.sort((a, b) => a.date.compareTo(b.date));
      if (!current()) return;
      for (final message in messages) {
        message.chatId ??= widget.chatId;
      }
      setState(() {
        if (older) {
          final known = {for (final message in _comments) message.id: message};
          for (final message in messages) {
            known.putIfAbsent(message.id, () => message);
          }
          _comments
            ..clear()
            ..addAll(known.values);
          _comments.sort((a, b) => a.id.compareTo(b.id));
          // TDLib includes the cursor on the terminal page.
          _hasOlder = messages.any((message) => message.id < fromId);
        } else {
          _comments
            ..clear()
            ..addAll(messages);
          _hasOlder = messages.isNotEmpty;
        }
        _loading = false;
      });
      if (!_session.hasReadableContent || _session.followingLatest) {
        unawaited(_session.dispatch(ConversationIntent.latest));
      }
      unawaited(
        resolveReplyQuotes(
          messages,
          onUpdated: (m) => _quoteUpdates.changed(m.id),
          isCurrent: current,
          chatId: target?.chatId ?? widget.chatId,
          resolveSenderName: (quoted) async {
            final sid = quoted.senderId;
            if (sid == null) return quoted.senderName;
            final cached = _senders[sid];
            if (cached != null) return cached.name;
            final sender = await widget.loadSender(sid);
            if (!current()) return null;
            if (sender != null) _senders[sid] = sender;
            return sender?.name ?? quoted.senderName;
          },
        ),
      );
      for (final message in messages) {
        // Sender decoration is independent of the committed history page.
        TopicPostSenderInfo? sender;
        try {
          sender = await widget.loadSender(message.senderId);
        } catch (_) {
          if (!current()) return;
          continue;
        }
        if (!current()) return;
        if (sender != null && message.senderId != null) {
          _senders[message.senderId!] = sender;
          message.senderName ??= sender.name;
          message.senderPhoto ??= sender.photo;
        }
      }

      if (!current()) return;
      setState(() {});
    } catch (error) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _loadError = !older && _comments.isEmpty;
        _pagingError = older;
      });
      if (_loadError) {
        _session.fail(_session.version, ConversationFailure.network);
      }
      if (_loadError || older) {
        _reconnect = retryChatReadOnReconnect(error, clientId, () {
          if (current()) unawaited(_load(older: older));
        }, client: _client);
      }
    }
  }

  int get _displayCommentCount {
    final reported = widget.message.commentCount;
    return reported > _comments.length ? reported : _comments.length;
  }

  Future<void> _sendPlainReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty) return;
    await _sendReply(FormattedTextPayload(text, const []));
  }

  bool _isTopicSchemaError(Object error) =>
      error is TdError &&
      error.code == 400 &&
      RegExp(
        'TOPIC_ID|MESSAGE_THREAD_ID|FIELD|CONSTRUCTOR|TYPE',
        caseSensitive: false,
      ).hasMatch(error.message);

  Future<Map<String, dynamic>?> _sendForumMessage(
    Map<String, dynamic> request,
  ) async {
    try {
      return await _query(request);
    } catch (error) {
      if (!_isTopicSchemaError(error) || !request.containsKey('topic_id'))
        rethrow;
    }
    try {
      return await _query(
        Map<String, dynamic>.from(request)..remove('message_thread_id'),
      );
    } catch (error) {
      if (!_isTopicSchemaError(error)) rethrow;
    }
    return _query(Map<String, dynamic>.from(request)..remove('topic_id'));
  }

  Future<void> _sendReply(FormattedTextPayload formatted) async {
    final text = formatted.text.trim();
    if (text.isEmpty || _sending) return;
    if (!mounted) return;
    setState(() => _sending = true);
    final content = {'@type': 'inputMessageText', 'text': formatted.toTdJson()};
    final target = await _resolveThread();
    Map<String, dynamic>? sentRaw;
    Object? error;
    try {
      if (target != null) {
        try {
          sentRaw = await _query({
            '@type': 'sendMessage',
            'chat_id': target.chatId,
            'topic_id': {
              '@type': 'messageTopicThread',
              'message_thread_id': target.messageThreadId,
            },
            'input_message_content': content,
          });
        } catch (error) {
          if (!_isTopicSchemaError(error)) rethrow;
          sentRaw = await _query({
            '@type': 'sendMessage',
            'chat_id': target.chatId,
            'reply_to': inputMessageReplyToMessage(target.messageThreadId),
            'input_message_content': content,
          });
        }
      } else {
        final request = {
          '@type': 'sendMessage',
          'chat_id': widget.chatId,
          'reply_to': inputMessageReplyToMessage(widget.message.id),
          'input_message_content': content,
        };
        if (widget.forumTopicId != 0) {
          request['topic_id'] = {
            '@type': 'messageTopicForum',
            'forum_topic_id': widget.forumTopicId,
          };
          request['message_thread_id'] = widget.forumTopicId;
        }
        sentRaw = await _sendForumMessage(request);
      }
    } catch (e) {
      if (target != null) {
        try {
          sentRaw = await _query({
            '@type': 'sendMessage',
            'chat_id': widget.chatId,
            'reply_to': inputMessageReplyToMessage(widget.message.id),
            'input_message_content': content,
          });
        } catch (e2) {
          error = e2;
        }
      } else {
        error = e;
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
      widget.onSent();
      return;
    }
    _replyController.clear();
    widget.onSent();
    await _appendSentMessage(sentRaw, target);
    await _load();
  }

  Future<void> _appendSentMessage(
    Map<String, dynamic>? sentRaw,
    _CommentThreadTarget? target,
  ) async {
    if (sentRaw == null) return;
    final parsed = TDParse.message(sentRaw);
    if (parsed == null) return;
    parsed.chatId ??=
        sentRaw.int64('chat_id') ?? target?.chatId ?? widget.chatId;
    final sender = await widget.loadSender(parsed.senderId);
    if (sender != null && parsed.senderId != null) {
      _senders[parsed.senderId!] = sender;
      parsed.senderName ??= sender.name;
      parsed.senderPhoto ??= sender.photo;
    }
    if (!mounted) return;
    setState(() {
      if (!_comments.any((message) => message.id == parsed.id)) {
        _comments.add(parsed);
      }
    });
    unawaited(_session.dispatch(ConversationIntent.outgoing));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enterToSend = context.watch<ThemeController>().enterToSend;
    final height = MediaQuery.of(context).size.height * 0.72;
    final fallbackPeer =
        widget.peerTitle ?? AppStrings.t(AppStringKeys.topicChatUsers);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          glassSurface(
            semantic: GlassSemantic.overlay,
            blur: GlassBlur.thick,
            showShadow: true,
            height: height,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: NavoFixedChrome(
              bodyBackgroundColor: Colors.transparent,
              header: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 54,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c.divider,
                      borderRadius: BorderRadius.circular(AppRadius.small),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        AppStrings.t(AppStringKeys.topicChatCommentCount, {
                          'value1': _displayCommentCount,
                        }),
                        style: AppTextStyle.bodyLarge(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              body: ScrollUnderChrome(
                frostFooter: true,
                bodyBuilder: (_, insets) => ListenableBuilder(
                  listenable: _session,
                  builder: (_, _) => ChatInitialSurface(
                    revealed: _session.hasReadableContent,
                    status: _loadError
                        ? TextButton.icon(
                            onPressed: _load,
                            icon: const Icon(NavoGlyph.arrowsRotate),
                            label: Text(
                              AppStrings.t(
                                AppStringKeys.chatInitialRequestRetry,
                              ),
                            ),
                          )
                        : _loading && _comments.isEmpty
                        ? const CircularProgressIndicator()
                        : !_loading && _comments.isEmpty
                        ? Text(
                            AppStringKeys.topicChatBeKindPrompt.l10n(context),
                          )
                        : null,
                    child: AnchoredTranscriptViewport(
                      session: _session,
                      contentInsets: insets,
                      onExposure: (exposure) {
                        if (_session.hasReadableContent &&
                            exposure.atOldest &&
                            !_loading &&
                            !_pagingError &&
                            _hasOlder)
                          unawaited(_load(older: true));
                      },
                      rowIds: [for (final m in _comments) m.id],
                      messageIds: (index) => [_comments[index].id],
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemBuilder: (context, index) {
                        final message = _comments[index];
                        final sender = _senders[message.senderId];
                        if (sender != null) {
                          message.senderName ??= sender.name;
                          message.senderPhoto ??= sender.photo;
                        } else {
                          message.senderName ??= AppStrings.t(
                            AppStringKeys.topicChatUsers,
                          );
                        }
                        final body = CommentMessageBody(
                          replyQuoteUpdates: _quoteUpdates,
                          replyQuoteRoots: [
                            (
                              chatId: widget.chatId,
                              messageId: widget.message.id,
                            ),
                            if (_thread case final target?)
                              (
                                chatId: target.chatId,
                                messageId: target.messageThreadId,
                              ),
                          ],
                          message: message,
                          peerTitle: fallbackPeer,
                          onOpenImage: (m) {
                            final image = m.image;
                            if (image == null) return;
                            showAdaptiveMediaRoute<void>(
                              context: context,
                              builder: (_) => FullImageViewer(
                                items: [image],
                                messages: [m],
                                startIndex: 0,
                              ),
                            );
                          },
                          onPlayVideo: (m) {
                            final video = m.playbackVideo;
                            if (video == null) return;
                            showAdaptiveMediaRoute<void>(
                              context: context,
                              builder: (_) => VideoPlayerView(
                                video: video,
                                thumb: m.playbackThumbnail,
                                width: m.playbackWidth,
                                height: m.playbackHeight,
                                messageId: m.id,
                              ),
                            );
                          },
                          onOpenSticker: (m) {
                            final setId = m.stickerSetId;
                            if (setId != null && setId != 0) {
                              unawaited(openStickerSetDetail(context, setId));
                              return;
                            }
                            showAdaptiveMediaRoute<void>(
                              context: context,
                              builder: (_) => StickerViewer(message: m),
                            );
                          },
                          onVotePoll: (m, ids) {
                            unawaited(() async {
                              final previous = m.poll;
                              if (previous == null) return;
                              setState(() {
                                m.poll = optimisticPollAnswer(previous, ids);
                              });
                              try {
                                await _query({
                                  '@type': 'setPollAnswer',
                                  'chat_id': m.chatId ?? widget.chatId,
                                  'message_id': m.id,
                                  'option_ids': ids,
                                });
                              } catch (_) {
                                if (mounted) {
                                  setState(() => m.poll = previous);
                                }
                              }
                            }());
                          },
                        );
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (index == 0 && _pagingError)
                              TextButton(
                                onPressed: () => _load(older: true),
                                child: Text(
                                  AppStringKeys.chatInitialRequestRetry.l10n(
                                    context,
                                  ),
                                ),
                              ),
                            body,
                          ],
                        );
                      },
                    ),
                  ),
                ),
                footer: SafeArea(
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
                                    onSend: _sendPlainReply,
                                  ),
                                  child: TextField(
                                    controller: _replyController,
                                    focusNode: _replyFocus,
                                    minLines: 1,
                                    maxLines: 4,
                                    keyboardType: TextInputType.multiline,
                                    textInputAction: composerTextInputAction(
                                      enterToSend,
                                    ),
                                    onEditingComplete:
                                        composerOnEditingComplete(
                                          enterToSend,
                                          _sendPlainReply,
                                        ),
                                    onChanged: (_) => setState(() {}),
                                    style: AppTextStyle.body(c.textPrimary),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: glassFieldFill(context),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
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
                            const SizedBox(width: 14),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                final text = _replyController.text;
                                final selection = _replyController.selection;
                                final offset = selection.isValid
                                    ? selection.start.clamp(0, text.length)
                                    : text.length;
                                final next =
                                    '${text.substring(0, offset)}@${text.substring(offset)}';
                                _replyController.value = TextEditingValue(
                                  text: next,
                                  selection: TextSelection.collapsed(
                                    offset: offset + 1,
                                  ),
                                );
                                _replyFocus.requestFocus();
                              },
                              child: AppIcon(
                                HeroAppIcons.at,
                                size: 25,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 14),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap:
                                  _sending ||
                                      _replyController.text.trim().isEmpty
                                  ? null
                                  : _sendPlainReply,
                              child: AppIcon(
                                HeroAppIcons.solidPaperPlane,
                                size: 25,
                                color: _replyController.text.trim().isEmpty
                                    ? c.textTertiary
                                    : context.colors.action,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
