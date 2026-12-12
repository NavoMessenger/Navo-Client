import 'dart:convert';
import 'dart:math';

enum BroadcastKind { private, group, channel }

enum BroadcastTaskState { draft, running, paused, finished, cancelled }

enum BroadcastRecipientState {
  pending,
  sending,
  sent,
  failed,
  skipped,
  uncertain,
  cancelled,
}

String broadcastId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

class BroadcastTarget {
  BroadcastTarget({
    required this.chatId,
    required this.title,
    this.topicId = 0,
    this.topicTitle = '',
    this.name = '',
  });
  final int chatId;
  final String title;
  final int topicId;
  final String topicTitle;
  final String name;
  String get key => '$chatId:$topicId';
  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'title': title,
    'topicId': topicId,
    'topicTitle': topicTitle,
    'name': name,
  };
  factory BroadcastTarget.fromJson(Map<String, dynamic> j) => BroadcastTarget(
    chatId: j['chatId'] as int,
    title: j['title'] as String,
    topicId: j['topicId'] as int? ?? 0,
    topicTitle: j['topicTitle'] as String? ?? '',
    name: j['name'] as String? ?? '',
  );
}

class BroadcastRecipient {
  BroadcastRecipient(
    this.target, {
    this.state = BroadcastRecipientState.pending,
    this.text,
    this.reason = '',
    this.messageId,
    this.sendingId,
    this.retryAt = 0,
    this.sentAt = 0,
    this.submittedAt = 0,
    this.handled = false,
    this.errorCode = 0,
    this.retryAllowed = true,
  });
  final BroadcastTarget target;
  BroadcastRecipientState state;
  Map<String, dynamic>? text;
  String reason;
  int? messageId;
  int? sendingId;
  int retryAt;
  int sentAt;
  int submittedAt;
  bool handled;
  int errorCode;
  bool retryAllowed;
  Map<String, dynamic> toJson() => {
    'target': target.toJson(),
    'state': state.name,
    'text': text,
    'reason': reason,
    'messageId': messageId,
    'sendingId': sendingId,
    'retryAt': retryAt,
    'sentAt': sentAt,
    'submittedAt': submittedAt,
    'handled': handled,
    'errorCode': errorCode,
    'retryAllowed': retryAllowed,
  };
  factory BroadcastRecipient.fromJson(Map<String, dynamic> j) =>
      BroadcastRecipient(
        BroadcastTarget.fromJson(Map<String, dynamic>.from(j['target'] as Map)),
        state: BroadcastRecipientState.values.byName(j['state'] as String),
        text: j['text'] == null
            ? null
            : Map<String, dynamic>.from(j['text'] as Map),
        reason: j['reason'] as String? ?? '',
        messageId: j['messageId'] as int?,
        sendingId: j['sendingId'] as int?,
        retryAt: j['retryAt'] as int? ?? 0,
        sentAt: j['sentAt'] as int? ?? 0,
        submittedAt: j['submittedAt'] as int? ?? 0,
        handled: j['handled'] == true,
        errorCode: j['errorCode'] as int? ?? 0,
        retryAllowed: j['retryAllowed'] != false,
      );
}

class BroadcastTask {
  BroadcastTask({
    required this.id,
    required this.slot,
    required this.userId,
    required this.accountName,
    required this.kind,
    this.title = '',
    this.source = '',
    this.markdown = false,
    this.fallback = '',
    this.photo,
    this.state = BroadcastTaskState.draft,
    List<BroadcastRecipient>? recipients,
    this.reason = '',
    this.retryAt = 0,
    int? createdAt,
  }) : recipients = recipients ?? [],
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  final String id;
  final int slot;
  final int userId;
  final String accountName;
  BroadcastKind kind;
  String title;
  String source;
  bool markdown;
  String fallback;
  String? photo;
  BroadcastTaskState state;
  List<BroadcastRecipient> recipients;
  String reason;
  int retryAt;
  final int createdAt;
  Map<String, dynamic> toJson() => {
    'id': id,
    'slot': slot,
    'userId': userId,
    'accountName': accountName,
    'kind': kind.name,
    'title': title,
    'source': source,
    'markdown': markdown,
    'fallback': fallback,
    'photo': photo,
    'state': state.name,
    'recipients': recipients.map((r) => r.toJson()).toList(),
    'reason': reason,
    'retryAt': retryAt,
    'createdAt': createdAt,
  };
  factory BroadcastTask.fromJson(Map<String, dynamic> j) => BroadcastTask(
    id: j['id'] as String,
    slot: j['slot'] as int,
    userId: j['userId'] as int,
    accountName: j['accountName'] as String,
    kind: BroadcastKind.values.byName(j['kind'] as String),
    title: j['title'] as String,
    source: j['source'] as String,
    markdown: j['markdown'] == true,
    fallback: j['fallback'] as String,
    photo: j['photo'] as String?,
    state: BroadcastTaskState.values.byName(j['state'] as String),
    recipients: (j['recipients'] as List)
        .map(
          (r) =>
              BroadcastRecipient.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList(),
    reason: j['reason'] as String? ?? '',
    retryAt: j['retryAt'] as int? ?? 0,
    createdAt: j['createdAt'] as int,
  );
  BroadcastTask clone() => BroadcastTask.fromJson(
    jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>,
  );
}

/// TDLib entity offsets and Dart string offsets both use UTF-16 code units.
/// Parse formatting first, then replace variables without interpreting names as markup.
Map<String, dynamic> personalizeBroadcast(
  Map<String, dynamic> formatted,
  String name,
  String fallback,
) {
  return replaceBroadcastToken(
    formatted,
    '{{name}}',
    name.trim().isEmpty ? fallback : name,
  );
}

Map<String, dynamic> replaceBroadcastToken(
  Map<String, dynamic> formatted,
  String token,
  String replacement,
) {
  final original = formatted['text'] as String;
  final matches = token.allMatches(original).toList();
  int translate(int offset, {bool end = false}) {
    var delta = 0;
    for (final m in matches) {
      if (offset >= m.end) {
        delta += replacement.length - (m.end - m.start);
      } else if (offset > m.start) {
        return m.start + delta + (end ? replacement.length : 0);
      }
    }
    return offset + delta;
  }

  final entities = <Map<String, dynamic>>[];
  for (final raw in formatted['entities'] as List? ?? const []) {
    final e = Map<String, dynamic>.from(raw as Map);
    final start = translate(e['offset'] as int);
    final end = translate(
      (e['offset'] as int) + (e['length'] as int),
      end: true,
    );
    if (end > start) {
      entities.add({...e, 'offset': start, 'length': end - start});
    }
  }
  return {
    '@type': 'formattedText',
    'text': original.replaceAll(token, replacement),
    'entities': entities,
  };
}
