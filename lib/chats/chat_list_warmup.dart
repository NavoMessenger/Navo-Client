//
//  chat_list_warmup.dart
//
//  Kept as a lifecycle-compatible hook. Chat-list loading must begin only
//  after ChatListViewModel has subscribed to TDLib updates; preloading here
//  can consume the first updateNewChat/updateChatPosition burst on a fresh
//  install before the list has an observer.
//

class ChatListWarmup {
  ChatListWarmup._();
  static final ChatListWarmup shared = ChatListWarmup._();

  void start() {}

  void dispose() {}
}
