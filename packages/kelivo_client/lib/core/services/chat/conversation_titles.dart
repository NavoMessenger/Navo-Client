import 'package:flutter/widgets.dart' show StringCharacters;
import '../subagent/delegation.dart';
import '../../models/chat_message.dart';
import '../../models/message_part.dart';
import 'chat_service.dart';

/// Local naming also works for offline chats and previously untitled history.
abstract final class ConversationTitles {
  // Include previous UI languages since an account can switch locale.
  static const _defaults = {
    '',
    'New Chat',
    '新对话',
    '新對話',
    '新しいチャット',
    '새 대화',
    'Nouvelle discussion',
    'Nuevo chat',
    'Neuer Chat',
    'Новый чат',
    'Yeni Sohbet',
  };

  static bool isDefault(String title) => _defaults.contains(title.trim());

  static String clean(String text) {
    final lines = text
        .replaceAll(
          RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
          '',
        )
        .split(RegExp(r'[\r\n]+'));
    for (final line in lines) {
      var value = line
          .trim()
          .replaceFirst(
            RegExp(
              r'^(?:#+\s*|[-*•]\s+|(?:标题|標題|title)\s*[:：]\s*)',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll(RegExp(r'^[“”"「『*`]+|[“”"」』*`。！？.!?]+$'), '')
          .trim();
      value = value.replaceAll(RegExp(r'\s+'), ' ');
      if (value.isEmpty) continue;
      if (isDefault(value) || value.startsWith('<') || value.startsWith('{'))
        return '';
      final chars = value.characters;
      return chars.length <= 36
          ? value
          : '${chars.take(35).toString().trimRight()}…';
    }
    return '';
  }

  static String local(String text) {
    final normalized = text.trim().replaceFirst(
      RegExp(
        r'^please\s+|^(?:你好[，,！! ]*)?(?:请问|請問|麻烦你|麻煩你|请|請)?(?:帮我|幫我|给我|給我)?\s*',
        caseSensitive: false,
      ),
      '',
    );
    return clean(normalized.isEmpty ? text : normalized);
  }

  static String fromMessages(Iterable<ChatMessage> messages) {
    String attachment = '', answer = '';
    for (final message in messages) {
      if (message.role == 'user') {
        final title = local(message.content);
        if (title.isNotEmpty) return title;
        final file = message.parts.whereType<FilePart>().firstOrNull;
        if (file != null && attachment.isEmpty) {
          attachment = clean(file.name.split(RegExp(r'[/\\]')).last);
        }
      } else if (message.role == 'assistant' &&
          !message.isStreaming &&
          answer.isEmpty) {
        answer = clean(message.content);
      }
    }
    return attachment.isEmpty ? answer : attachment;
  }

  /// One small, selected-version page per candidate. Do not call providers
  /// or push old conversations to the top of the drawer.
  static Future<void> backfill(ChatService chat, bool Function() active) async {
    for (final c in chat.getAllConversations()) {
      if (!active()) return;
      final original = c.title;
      if (!isDefault(original) ||
          c.subagent != null ||
          chat.isTemporaryConversation(c.id))
        continue;
      try {
        final page = await chat.loadTimelinePage(
          c.id,
          fromStart: true,
          limit: 6,
        );
        if (!active()) return;
        if (page == null || page.slots.isEmpty) continue;
        final title = fromMessages(page.slots.map((s) => s.message));
        if (title.isNotEmpty) {
          await chat.renameConversation(
            c.id,
            title,
            expectedTitle: original,
            preserveUpdatedAt: true,
          );
        }
      } catch (_) {
        // A missing or deleted conversation must not delay the next one.
        continue;
      }
    }
  }
}
