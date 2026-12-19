//
//  chat_message_navigation_scope.dart
//
//  Lets link_handler scroll to a message inside the already-open ChatView
//  instead of pushing another chat page for the same conversation.
//

import 'package:flutter/widgets.dart';

class ChatMessageNavigationScope extends InheritedWidget {
  const ChatMessageNavigationScope({
    super.key,
    required this.chatId,
    this.currentThreadId,
    required this.scrollToMessage,
    required super.child,
  });

  final int chatId;
  final int? Function()? currentThreadId;

  bool matches(int chat, int? thread) =>
      chatId == chat && (currentThreadId?.call() ?? 0) == (thread ?? 0);

  final Future<void> Function(int messageId) scrollToMessage;

  static ChatMessageNavigationScope? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<ChatMessageNavigationScope>();
  }

  @override
  bool updateShouldNotify(ChatMessageNavigationScope oldWidget) =>
      chatId != oldWidget.chatId ||
      currentThreadId != oldWidget.currentThreadId ||
      scrollToMessage != oldWidget.scrollToMessage;
}
