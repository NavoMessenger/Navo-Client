//
//  drafts_api.dart
//
//  AI reply drafts in three tones — never auto-sends.
//

import 'package:navo/ai/telegram/preferences.dart';
import '../../summary/summary_controller.dart';
import '../completions_client.dart';
import '../ai_gateway.dart';

enum DraftTone {
  formal,
  concise,
  friendly;

  String get promptLabel => switch (this) {
    DraftTone.formal => 'formal / professional',
    DraftTone.concise => 'concise / short',
    DraftTone.friendly => 'friendly / warm',
  };
}

class DraftBundle {
  const DraftBundle({
    required this.formal,
    required this.concise,
    required this.friendly,
  });

  final String formal;
  final String concise;
  final String friendly;

  String forTone(DraftTone tone) => switch (tone) {
    DraftTone.formal => formal,
    DraftTone.concise => concise,
    DraftTone.friendly => friendly,
  };

  bool get isEmpty =>
      formal.trim().isEmpty &&
      concise.trim().isEmpty &&
      friendly.trim().isEmpty;
}

class DraftsApi {
  DraftsApi._();

  static Stream<String> generateStream({
    required SummaryController controller,
    required String languageCode,
    required String targetMessage,
    required List<String> contextLines,
    String? chatTitle,
    String? senderName,
  }) {
    final clipped = AiCompletionsClient.clipLines(
      contextLines,
      maxLines: 20,
      maxChars: 200,
    );
    final lang = AiCompletionsClient.languageHint(languageCode);
    final system =
        '''
You draft reply suggestions for a messenger app.
Reply in $lang only.
Never send messages — only draft text the user will review.
Output format EXACTLY (no preamble, no markdown fences):
Formal: <one reply>
Concise: <one reply>
Friendly: <one reply>
Each reply must be ready to send as-is. Keep Concise under 40 words.
Do not include quotes around replies. Do not @-mention unless the target already did.
''';
    final user = [
      if (chatTitle != null && chatTitle.trim().isNotEmpty)
        'Chat: ${chatTitle.trim()}',
      if (senderName != null && senderName.trim().isNotEmpty)
        'Replying to: ${senderName.trim()}',
      'Target message:',
      targetMessage.trim(),
      if (clipped.isNotEmpty) ...['Recent context:', ...clipped],
    ].join('\n');

    return AiGateway.streamComplete(
      task: TelegramTask.draft,
      controller: controller,
      system: system,
      user: user,
      temperature: 0.5,
    );
  }

  static DraftBundle parse(String text) {
    var formal = '';
    var concise = '';
    var friendly = '';
    for (final line in text.trim().split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final formalMatch = RegExp(
        r'^(?:formal|正式)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (formalMatch != null) {
        formal = formalMatch.group(1)?.trim() ?? '';
        continue;
      }
      final conciseMatch = RegExp(
        r'^(?:concise|简洁|簡潔|short)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (conciseMatch != null) {
        concise = conciseMatch.group(1)?.trim() ?? '';
        continue;
      }
      final friendlyMatch = RegExp(
        r'^(?:friendly|友好|warm)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (friendlyMatch != null) {
        friendly = friendlyMatch.group(1)?.trim() ?? '';
      }
    }
    if (formal.isEmpty && concise.isEmpty && friendly.isEmpty) {
      final raw = text.trim();
      return DraftBundle(formal: raw, concise: raw, friendly: raw);
    }
    return DraftBundle(
      formal: formal,
      concise: concise.isNotEmpty ? concise : formal,
      friendly: friendly.isNotEmpty ? friendly : formal,
    );
  }
}
