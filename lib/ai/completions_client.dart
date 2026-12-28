//
//  completions_client.dart
//
//  Shared OpenAI-compatible helpers + legacy exception for Navo AI features.
//  HTTP is handled by ai_gateway.dart.
//

import '../summary/summary_controller.dart';
import 'ai_gateway.dart';
import 'telegram/preferences.dart';

class AiCompletionsException implements Exception {
  AiCompletionsException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AiCompletionsClient {
  AiCompletionsClient._();

  static const defaultTimeout = Duration(seconds: 45);
  static const maxMessages = 80;
  static const maxCharsPerMessage = 280;

  /// Clips message lines to the shared token budget.
  static List<String> clipLines(
    Iterable<String> lines, {
    int maxLines = maxMessages,
    int maxChars = maxCharsPerMessage,
  }) {
    return lines
        .map((line) {
          final t = line.trim();
          if (t.isEmpty) return '';
          if (t.length <= maxChars) return t;
          return '${t.substring(0, maxChars)}…';
        })
        .where((l) => l.isNotEmpty)
        .take(maxLines)
        .toList();
  }

  static String languageHint(String languageCode) => switch (languageCode) {
    'zhHans' || 'zh-Hans' || 'zh' => 'Simplified Chinese',
    'zhHant' || 'zh-Hant' => 'Traditional Chinese',
    'ja' => 'Japanese',
    'ko' => 'Korean',
    'fr' => 'French',
    'es' => 'Spanish',
    'de' => 'German',
    _ => 'English',
  };

  /// POST `{baseUrl}/chat/completions` and return the assistant message text.
  /// Delegates to the unified [AiGateway] (timeouts, retry, breaker, quota).
  static Future<String> complete({
    TelegramTask task = TelegramTask.summary,
    required SummaryController controller,
    required String system,
    required String user,
    double temperature = 0.2,
    Duration? timeout,
  }) async {
    try {
      final text = await AiGateway.complete(
        task: task,
        controller: controller,
        system: system,
        user: user,
        temperature: temperature,
        timeout: timeout,
      );
      return text;
    } on AiGatewayException catch (e) {
      // Keep legacy callers working with stable message codes.
      final code = switch (e.kind) {
        AiErrorKind.notConfigured => 'not_configured',
        AiErrorKind.timeout => 'timeout',
        AiErrorKind.network => 'network',
        AiErrorKind.auth => 'auth',
        AiErrorKind.quota => 'quota',
        AiErrorKind.modelNotFound => 'model_not_found',
        AiErrorKind.rateLimited => 'rate_limited',
        AiErrorKind.server => 'server',
        AiErrorKind.empty => 'empty',
        AiErrorKind.cancelled => 'cancelled',
      };
      throw AiCompletionsException(code);
    }
  }
}
