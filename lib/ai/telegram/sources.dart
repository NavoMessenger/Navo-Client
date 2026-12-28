import '../../chat_tools/tools_store.dart' show bodyOf, topicOf;
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../tdlib/json_helpers.dart';
import '../ai_safety.dart';
import 'coordination.dart';
import 'preferences.dart';
import 'settings.dart';

String get unavailableSource => tgText(
  '消息已更改、已删除或受保护，请重新选择。',
  'Message changed, deleted or protected. Choose another message.',
);

enum SourceIssue {
  chat,
  lookup,
  changed,
  protected,
  ephemeral,
  forwarded,
  sensitive,
  noText,
  copy,
  topic,
}

String sourceIssueText(SourceIssue issue) => switch (issue) {
  SourceIssue.chat => tgText(
    '暂时无法核对聊天信息，请重新打开聊天。',
    'Reopen the conversation to check its details.',
  ),
  SourceIssue.lookup => tgText(
    '暂时取不到原消息，请稍后重试。',
    'The original message is unavailable. Try again later.',
  ),
  SourceIssue.changed => tgText(
    '消息已变化，请重新选择。',
    'The message changed. Select it again.',
  ),
  SourceIssue.protected => tgText(
    '这条消息受保护，无法使用原文。',
    'This message is protected.',
  ),
  SourceIssue.ephemeral => tgText(
    '原消息即将过期或仅可查看一次。',
    'This message is expiring or view-once.',
  ),
  SourceIssue.forwarded => tgText(
    '无法直接用转发或机器人消息拟稿。',
    'Forwarded or bot-mediated messages are excluded.',
  ),
  SourceIssue.sensitive => tgText(
    '原文可能含有验证码或密码，已跳过。',
    'Skipped possible passwords or verification codes.',
  ),
  SourceIssue.noText => tgText('没有可供拟稿的文字。', 'No text to draft from.'),
  SourceIssue.copy => tgText(
    '无法核对消息的复制权限，请稍后重试。',
    'Could not check copying permissions. Try again later.',
  ),
  SourceIssue.topic => tgText(
    '消息话题已变化，请从原话题重试。',
    'Try again in the original topic.',
  ),
};

// Ordinary Telegram auto-delete is a retention limit. Only these live
// operations may use timed messages, never durable tools or archives.
bool liveAiEligible(ChatMessage m) {
  if (m.id <= 0 ||
      m.isOneTimeNote ||
      m.isService ||
      m.isSending ||
      m.isFailed ||
      m.protectedForTools)
    return false;
  final deadline = m.autoDeleteAt;
  // A message that may expire during the 4s copy check is not a stable source.
  return deadline == null ||
      deadline.isAfter(DateTime.now().add(const Duration(seconds: 4)));
}

String get temporaryAiLabel =>
    tgText('含自动删除消息 · 不保存记录', 'Timed messages · Not saved to history');

String sourceDigest(ChatMessage m) =>
    ExecutionDevice.marker([m.id, m.date, bodyOf(m)]);

class Evidence {
  const Evidence(
    this.chat,
    this.id,
    this.topic,
    this.digest,
    this.title, [
    this.snippet = '',
    this.author,
    this.sent,
    this.autoDeleteAt,
  ]);
  final DateTime? autoDeleteAt;
  final int chat, id;
  final int? author, sent;
  final int? topic;
  final String digest, title, snippet;
  List<Object?> encode() => [id, digest];
  factory Evidence.live(int chat, int? topic, String title, ChatMessage m) =>
      Evidence(
        chat,
        m.id,
        topic ?? m.forumTopicId,
        sourceDigest(m),
        title,
        bodyOf(m),
        m.senderId,
        m.date,
        m.autoDeleteAt,
      );
  SourceIssue? check(Map<String, dynamic> raw, ChatMessage? m) {
    if (m == null || m.id != id || raw.int64('chat_id') != chat)
      return SourceIssue.lookup;
    if (m.protectedForTools ||
        m.isOneTimeNote ||
        (m.autoDeleteAt != null && autoDeleteAt == null) ||
        autoDeleteAt?.isAfter(DateTime.now()) == false) {
      return (raw.dbl('auto_delete_in') ?? 0) > 0 ||
              raw['self_destruct_type'] != null
          ? SourceIssue.ephemeral
          : SourceIssue.protected;
    }
    if ((raw.int64('via_bot_user_id') ?? 0) != 0 || raw['forward_info'] != null)
      return SourceIssue.forwarded;
    if (topic != null && (topicOf(raw) ?? 0) != topic) return SourceIssue.topic;
    if (bodyOf(m).isEmpty || m.isService) return SourceIssue.noText;
    if (AiSafety.isSensitive(bodyOf(m))) return SourceIssue.sensitive;
    if (!liveAiEligible(m) ||
        (author != null && m.senderId != author) ||
        sourceDigest(m) != digest)
      return SourceIssue.changed;
    return null;
  }

  Future<String?> read(
    int client, {
    void Function(SourceIssue)? onIssue,
  }) async {
    final td = TdClient.shared;
    var stage = SourceIssue.lookup;
    try {
      final args = {'chat_id': chat, 'message_id': id};
      final raw = await td.queryTo(
        {'@type': 'getMessage', ...args},
        client,
        refresh: true,
      );
      final m = TDParse.message(raw);
      final issue = check(raw, m);
      if (issue != null) {
        onIssue?.call(issue);
        return null;
      }
      stage = SourceIssue.copy;
      final props = await td.queryTo(
        {'@type': 'getMessageProperties', ...args},
        client,
        refresh: true,
        timeout: const Duration(seconds: 4),
      );
      if (props.boolean('can_be_copied') != true) {
        onIssue?.call(
          props.boolean('can_be_copied') == false
              ? SourceIssue.protected
              : stage,
        );
        return null;
      }
      if (autoDeleteAt?.isAfter(DateTime.now()) == false) {
        onIssue?.call(SourceIssue.ephemeral);
        return null;
      }
      return bodyOf(m!);
    } catch (_) {
      onIssue?.call(stage);
      return null;
    }
  }
}

// Keep the original sequence without disclosing names, IDs, chat titles
// or references to excluded messages.
List<String> chatModelLines(List<Evidence> newestFirst) {
  final aliases = <int?, int>{};
  return [
    for (final e in newestFirst.reversed)
      '[${DateTime.fromMillisecondsSinceEpoch(e.sent! * 1000).toString().substring(0, 16)} · P${aliases.putIfAbsent(e.author, () => aliases.length + 1)}] ${e.snippet}',
  ];
}

Future<List<String>?> verifiedSources(
  List<Evidence> sources,
  TelegramTask task,
  bool Function() valid, {
  void Function(SourceIssue)? onIssue,
}) async {
  if (sources.isEmpty || !valid()) return null;
  final td = TdClient.shared;
  final client = td.requestClientId;
  final result = <String>[];

  final scopes = <(int, int?)>{};
  for (final item in sources) {
    if (!valid() || td.requestClientId != client) return null;
    if (!scopes.add((item.chat, item.topic))) continue;
    try {
      final info = await td.queryTo(
        {'@type': 'getChat', 'chat_id': item.chat},
        client,
        refresh: true,
      );
      if (info.type != 'chat' ||
          info.int64('id') != item.chat ||
          !const {
            'chatTypeBasicGroup',
            'chatTypePrivate',
            'chatTypeSupergroup',
          }.contains(info.obj('type')?.type) ||
          info.boolean('has_protected_content') == true ||
          !valid()) {
        onIssue?.call(
          info.boolean('has_protected_content') == true
              ? SourceIssue.protected
              : SourceIssue.chat,
        );
        return null;
      }
    } catch (_) {
      onIssue?.call(SourceIssue.chat);
      return null;
    }
  }
  for (var i = 0; i < sources.length; i += 8) {
    if (!valid() || td.requestClientId != client) return null;
    final rows = await Future.wait(
      sources.skip(i).take(8).map((e) => e.read(client, onIssue: onIssue)),
    );
    if (rows.contains(null)) return null;
    result.addAll(rows.cast<String>());
  }

  return valid() && client == td.requestClientId ? result : null;
}
