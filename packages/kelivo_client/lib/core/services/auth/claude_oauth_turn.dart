part of 'claude_oauth_request.dart';

/// Kept on the local request, never serialized as model input. A tool round
/// or a retry belongs to the same prompt, even when a client is reused.
class ClaudeMessagesRequest extends http.Request {
  ClaudeMessagesRequest(Uri url, this.turn) : super('POST', url);
  final ClaudeOAuthTurn turn;
}

class ClaudeOAuthTurn {
  String? _previousMessage;
  static final _messageId = RegExp(r'^msg_[A-Za-z0-9_]{1,64}$');

  void recordReply(String? requestId, Object? messageId) {
    _previousMessage = messageId is String && _messageId.hasMatch(messageId)
        ? messageId
        : null;
  }

  void _prepare(List messages, Map<String, String> headers) {
    headers['x-client-request-id'] = const Uuid().v4();
    for (final message in messages.whereType<Map>()) {
      final content = message['content'];
      if (content is! List) continue;
      for (final block in content.whereType<Map>()) {
        if (block['type'] == 'tool_use' && block['name'] is String) {
          block['name'] = encodeClaudeOAuthToolName(block['name'] as String);
        }
      }
    }
  }
}
