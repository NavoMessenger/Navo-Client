//
//  archived_chats_tab_root.dart
//
//  Bottom-tab root for Archive (chatListArchive).
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../channels/dms_chat_detection.dart';
import '../channels/forum_topic_controller.dart';
import '../tdlib/td_models.dart';
import 'archived_chats_view.dart';
import 'chat_list_view_model.dart';
import 'package:navo/app/navo_router.dart';

class ArchivedChatsTabRoot extends StatefulWidget {
  const ArchivedChatsTabRoot({
    super.key,
    this.onOpenDetail,
    this.showBackButton = false,
    this.onBack,
  });

  final ValueChanged<Widget>? onOpenDetail;
  final bool showBackButton;
  final VoidCallback? onBack;

  @override
  State<ArchivedChatsTabRoot> createState() => _ArchivedChatsTabRootState();
}

class _ArchivedChatsTabRootState extends State<ArchivedChatsTabRoot> {
  final ChatListViewModel _model = ChatListViewModel();
  int _openGeneration = 0;

  @override
  void initState() {
    super.initState();
    _model.onAppear();
    _model.addListener(_onModel);
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _model.removeListener(_onModel);
    _model.dispose();
    super.dispose();
  }

  Future<void> _openChat(ChatSummary chat) async {
    final generation = ++_openGeneration;
    var title = chat.title;
    int? threadId;
    var forumTopicsMode = false;
    if (chat.isForum) {
      // 频道私信群（管理员侧）：进入普通聊天窗口，头部提供“选择会话”。
      final isDmGroup = await isAdministeredDirectMessagesGroup(chat.id);
      if (!mounted || generation != _openGeneration) return;
      if (!isDmGroup) {
        // 简化交互：论坛群直接进入“话题模式”聊天（默认话题）。
        final controller = ForumTopicController.shared;
        await controller.load(chat.id);
        if (!mounted || generation != _openGeneration) return;
        final topics = controller
            .topicsOf(chat.id)
            .where((t) => !(t.isGeneral && t.isHidden))
            .toList();
        ForumTopicItem? defaultTopic;
        if (topics.isNotEmpty) {
          defaultTopic = topics.firstWhere(
            (t) => t.isGeneral,
            orElse: () => topics.firstWhere(
              (t) =>
                  t.unreadCount > 0 ||
                  controller.isLocallyUnread(chat.id, t.id),
              orElse: () => topics.first,
            ),
          );
        }
        title = defaultTopic?.name ?? chat.title;
        threadId = defaultTopic?.id;
        forumTopicsMode = true;
      }
    }
    if (!mounted || generation != _openGeneration) return;
    NavoRouter.openChatById(
      context,
      chatId: chat.id,
      title: title,
      threadId: threadId,
      chat: chat,
      forumTopicsMode: forumTopicsMode,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ArchivedChatsView(
      chats: _model.archived,
      model: _model,
      showBackButton: widget.showBackButton,
      onBack: widget.onBack,
      onClearUnread: _model.markRead,
      onOpenChat: (chat) => unawaited(_openChat(chat)),
    );
  }
}
