//
//  smart_reply_api.dart
//
//  Generates a single auto-reply for private chats (never returns meta text).
//

import 'package:navo/ai/telegram/preferences.dart';
import '../../summary/summary_controller.dart';
import '../ai_safety.dart';
import '../completions_client.dart';

class SmartReplyApi {
  SmartReplyApi._();

  static Future<String> generate({
    required SummaryController controller,
    required String languageCode,
    required String targetMessage,
    required List<String> contextLines,
    String? chatTitle,
    String? senderName,
    String? customTone,
    String? knowledgeSnippet,
  }) async {
    final clipped = AiCompletionsClient.clipLines(
      AiSafety.sanitizeContext(contextLines),
      maxLines: 16,
      maxChars: 200,
    );
    final safeTarget = AiSafety.isSensitive(targetMessage)
        ? '[Sensitive content omitted]'
        : targetMessage.trim();
    final lang = AiCompletionsClient.languageHint(languageCode);
    final tone = (customTone ?? '').trim();
    final system =
        '''
You are an automatic reply assistant for a messenger app.
Reply in $lang only.
Output EXACTLY one reply message the user would send — no preamble, no labels, no quotes, no markdown fences.
Keep it natural and under 120 words unless the tone asks otherwise.
${tone.isEmpty ? 'Tone: friendly and concise.' : 'Tone / style instructions from the user:\n$tone'}
Do not invent facts not supported by the knowledge base or recent context.
If unsure, ask a short clarifying question.
''';
    final kb = (knowledgeSnippet ?? '').trim();
    final user = [
      if (chatTitle != null && chatTitle.trim().isNotEmpty)
        'Chat: ${chatTitle.trim()}',
      if (senderName != null && senderName.trim().isNotEmpty)
        'From: ${senderName.trim()}',
      'Incoming message:',
      safeTarget,
      if (clipped.isNotEmpty) ...['Recent context:', ...clipped],
      if (kb.isNotEmpty) ...['Knowledge base:', kb],
    ].join('\n');

    final text = await AiCompletionsClient.complete(
      task: TelegramTask.reply,
      controller: controller,
      system: system,
      user: user,
      temperature: 0.5,
    );
    return _sanitize(text);
  }

  static String _sanitize(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final lines = text.split('\n');
      if (lines.length >= 2) {
        text = lines
            .skip(1)
            .takeWhile((l) => !l.trim().startsWith('```'))
            .join('\n')
            .trim();
      }
    }
    if ((text.startsWith('"') && text.endsWith('"')) ||
        (text.startsWith('“') && text.endsWith('”')) ||
        (text.startsWith("'") && text.endsWith("'"))) {
      text = text.substring(1, text.length - 1).trim();
    }
    return text;
  }
}
