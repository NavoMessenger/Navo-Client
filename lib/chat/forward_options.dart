import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class ForwardOptions {
  const ForwardOptions({this.removeCaption = false, this.removeSender = false});

  final bool removeCaption;
  final bool removeSender;

  bool get sendCopy => removeSender || removeCaption;
}

class ForwardBlockedException implements Exception {
  const ForwardBlockedException();

  @override
  String toString() => 'ForwardBlockedException';
}

bool isForwardProtectedError(Object error) {
  if (error is ForwardBlockedException) return true;
  final text = error.toString().toLowerCase();
  return text.contains('can_be_forwarded') ||
      text.contains('can_be_copied') ||
      text.contains('protected') ||
      text.contains('forwards restricted') ||
      text.contains('message was not forwarded') ||
      text.contains('message can\'t be forwarded') ||
      text.contains('message cannot be forwarded') ||
      text.contains('message_copy_forbidden') ||
      text.contains('chat_forwards_restricted');
}

Future<void> forwardMessagesWithOptions({
  required TdClient client,
  required int targetChatId,
  required int fromChatId,
  required List<int> messageIds,
  ForwardOptions options = const ForwardOptions(),
  bool secret = false,
}) async {
  if (messageIds.isEmpty) return;
  final accountSlot = client.activeSlot;
  final clientId = client.clientId(accountSlot);
  if (clientId == null) {
    throw StateError('forward account unavailable');
  }
  await submitForward(
    query: (request) {
      if (!client.isClientActiveForSlot(accountSlot, clientId)) {
        throw StateError('forward account unavailable');
      }
      return client.queryTo(request, clientId);
    },
    targetChatId: targetChatId,
    fromChatId: fromChatId,
    messageIds: messageIds,
    options: options,
    secret: secret,
  );
}

class ForwardIncomplete implements Exception {
  const ForwardIncomplete(this.sent, this.total);
  final int sent;
  final int total;
  @override
  String toString() => '$sent/$total';
}

typedef ForwardQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

Future<void> submitForward({
  required ForwardQuery query,
  required int targetChatId,
  required int fromChatId,
  required List<int> messageIds,
  ForwardOptions options = const ForwardOptions(),
  bool secret = false,
  Map<String, dynamic>? topicId,
}) async {
  final ids = messageIds.toSet().toList()..sort();
  if (ids.isEmpty) return;
  final copy = secret || options.sendCopy;
  for (final id in ids) {
    Map<String, dynamic> properties;
    try {
      properties = await query({
        '@type': 'getMessageProperties',
        'chat_id': fromChatId,
        'message_id': id,
      });
    } on TdError catch (e) {
      // Old TDLib builds without messageProperties still enforce rights at send.
      if (e.code == 400 &&
          e.message.toLowerCase().contains('unknown function')) {
        continue;
      }
      rethrow;
    }
    final key = secret
        ? 'can_be_copied_to_secret_chat'
        : copy
        ? 'can_be_copied'
        : 'can_be_forwarded';
    if (properties.boolean(key) != true) throw const ForwardBlockedException();
  }
  var sent = 0;
  for (var offset = 0; offset < ids.length; offset += 100) {
    final batch = ids.skip(offset).take(100).toList();
    try {
      final result = await query({
        '@type': 'forwardMessages',
        'chat_id': targetChatId,
        'topic_id': ?topicId,
        'from_chat_id': fromChatId,
        'message_ids': batch,
        'options': {'@type': 'messageSendOptions'},
        'send_copy': copy,
        'remove_caption': options.removeCaption,
      });
      final messages = result['messages'];
      final accepted = messages is List
          ? messages
                .take(batch.length)
                .whereType<Map>()
                .where(
                  (m) =>
                      m['id'] != null &&
                      (m['sending_state'] as Map?)?['@type'] !=
                          'messageSendingStateFailed',
                )
                .length
          : 0;
      sent += accepted;
      if (accepted != batch.length) throw ForwardIncomplete(sent, ids.length);
    } catch (_) {
      if (sent > 0) throw ForwardIncomplete(sent, ids.length);
      rethrow;
    }
  }
}
