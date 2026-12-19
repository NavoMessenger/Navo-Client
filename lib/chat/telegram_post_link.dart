import '../tdlib/json_helpers.dart';
import 'telegram_link_parser.dart';

/// URL numbers are server post numbers. TDLib message IDs, in contrast,
/// arrive already shifted and must be passed through untouched.
class TelegramPostLink {
  const TelegramPostLink._(
    this.username,
    this.channelId,
    this.topic,
    this.post,
  );

  final String? username;
  final int? channelId;
  final int? topic;
  final int post;

  static int? _number(String? raw) {
    if (raw == null || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(raw)) return null;
    final value = int.parse(raw);
    return value <= 0x7fffffff ? value : null;
  }

  static TelegramPostLink? parse(String raw) {
    final target = TelegramLinkParser.parse(raw);
    if (target == null) return null;
    final uri = Uri.parse(target.normalizedUrl);
    final params = uri.queryParameters;
    String? username;
    int? channel;
    String? topic = params['thread'];
    String? post;
    if (uri.scheme == 'tg') {
      if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
      if (uri.host == 'privatepost') {
        channel = TelegramLinkParser.parseChannelId(params['channel'] ?? '');
      } else if (uri.host == 'resolve') {
        username = target.username;
      } else {
        return null;
      }
      post = params['post'];
    } else {
      final path = uri.pathSegments.toList();
      if (path.isNotEmpty && path.last.isEmpty) path.removeLast();
      if (path.isNotEmpty && path.first == 's') path.removeAt(0);
      if (path.length < 2) return null;
      final first = path.removeAt(0);
      if (first.toLowerCase() == 'c') {
        channel = TelegramLinkParser.parseChannelId(path.removeAt(0));
      } else {
        username = target.username;
      }
      if (path.length == 2) topic = path.removeAt(0);
      if (path.length != 1) return null;
      post = path.single;
    }
    final number = _number(post);
    final thread = _number(topic);
    if (number == null ||
        (channel == null && username == null) ||
        (topic != null && thread == null)) {
      return null;
    }
    return TelegramPostLink._(username, channel, thread, number);
  }
}

/// TDLib can return a topic without a message for a topic's own link.
/// A missing post inside a topic still has its own, separate URL number.
({int? messageId, int? threadId, int? fallbackPost}) telegramPostDestination(
  TdObject info,
  TelegramPostLink? address,
) {
  final message = info.obj('message');
  final topic = info.obj('topic_id') ?? message?.obj('topic_id');
  final threadId = switch (topic?.type) {
    'messageTopicForum' => topic?.int64('forum_topic_id'),
    'messageTopicThread' => topic?.int64('message_thread_id'),
    _ => null,
  };
  final id = message?.int64('id');
  final hasMessage = id != null && id > 0;
  final hasThread = threadId != null && threadId > 0;
  return (
    messageId: hasMessage ? id : null,
    threadId: hasThread ? threadId : null,
    fallbackPost: hasMessage || (hasThread && address?.topic == null)
        ? null
        : address?.post,
  );
}
