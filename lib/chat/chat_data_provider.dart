import 'package:flutter/foundation.dart';

import '../tdlib/telegram_entity_store.dart';
import 'chat_state_store.dart';

/// Shared, account-scoped chat metadata facade.
///
/// Chat list rows, chat headers and chat information pages use this provider
/// for the common `getChat` payload.  Message history and composer state stay
/// route-local in [ChatViewModel]; keeping that boundary prevents a typing or
/// scroll update from invalidating other chat pages.
class ChatDataProvider extends ChangeNotifier {
  ChatDataProvider(this._entities);

  final TelegramEntityStore _entities;

  Map<String, dynamic>? cached(int chatId) {
    final raw =
        ChatStateStore.shared.state(chatId)?.raw ??
        _entities.cached(TelegramEntityType.chat, chatId);
    return raw?['navo_partial'] == true ? null : raw;
  }

  Future<Map<String, dynamic>> ensureChat(int chatId) async {
    final chat = await _entities.getChat(chatId);
    ChatStateStore.shared.seedChat(chat);
    return chat;
  }

  void seed(Map<String, dynamic> chat) {
    ChatStateStore.shared.seedChat(chat);
  }
}
