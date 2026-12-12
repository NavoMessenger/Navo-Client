import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';

import '../platform/download_file_name.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart' show TdError;
import '../tdlib/td_models.dart';

typedef ChatHistoryExportQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

enum ChatExportMedia {
  photos,
  videos,
  voice,
  videoNotes,
  stickers,
  animations,
  files,
}

class ChatHistoryExportOptions {
  const ChatHistoryExportOptions({
    this.media = const {},
    this.start,
    this.end,
    this.maxMediaBytes,
  });

  final Set<ChatExportMedia> media;
  final DateTime? start;
  final DateTime? end;
  final int? maxMediaBytes;

  bool get includesAttachments => media.isNotEmpty;

  int? get lastSecond {
    final end = this.end;
    if (end == null) return null;
    return DateTime(end.year, end.month, end.day + 1).millisecondsSinceEpoch ~/
            1000 -
        1;
  }

  int? get firstSecond {
    final start = this.start;
    return start == null
        ? null
        : DateTime(start.year, start.month, start.day).millisecondsSinceEpoch ~/
              1000;
  }

  bool includesAttachment(ChatHistoryAttachment attachment) {
    final limit = maxMediaBytes;
    return media.contains(attachment.kind) &&
        (limit == null || (attachment.size > 0 && attachment.size <= limit));
  }
}

typedef ChatHistoryAttachment = ({
  int fileId,
  String? originalName,
  ChatExportMedia kind,
  int size,
});
typedef ChatHistoryArchiveEntry = ({String name, String path});

String chatHistoryArchiveAttachmentName(
  ChatHistoryAttachment attachment,
  String localPath,
) {
  final name = sanitizeExportFileName(
    attachment.originalName ?? File(localPath).uri.pathSegments.last,
  );
  return 'attachments/${attachment.fileId}/$name';
}

Future<void> writeChatHistoryArchive(
  String outputPath,
  List<ChatHistoryArchiveEntry> entries,
) => Isolate.run(() async {
  final archive = ZipFileEncoder()..create(outputPath);
  try {
    for (final entry in entries) {
      // Images, video and audio are already compressed. STORE streams the
      // source without creating an in-memory compressed copy of the file.
      await archive.addFile(File(entry.path), entry.name, ZipFileEncoder.STORE);
    }
  } finally {
    await archive.close();
  }
});

ChatHistoryAttachment? _archiveAttachment(Map<String, dynamic> content) {
  final (container, fileKey, kind) = switch (content.type) {
    'messageAnimation' => (
      'animation',
      'animation',
      ChatExportMedia.animations,
    ),
    'messageAudio' => ('audio', 'audio', ChatExportMedia.files),
    'messageDocument' => ('document', 'document', ChatExportMedia.files),
    'messageSticker' => ('sticker', 'sticker', ChatExportMedia.stickers),
    'messageVideo' => ('video', 'video', ChatExportMedia.videos),
    'messageVideoNote' => ('video_note', 'video', ChatExportMedia.videoNotes),
    'messageVoiceNote' => ('voice_note', 'voice', ChatExportMedia.voice),
    'messagePhoto' => ('photo', 'photo', ChatExportMedia.photos),
    _ => (null, null, null),
  };
  if (container == null || fileKey == null || kind == null) return null;
  final media = content.obj(container);
  final sizes = kind == ChatExportMedia.photos ? media?.objects('sizes') : null;
  final file = sizes != null && sizes.isNotEmpty
      ? TDParse.bestPhotoSize(sizes).obj('photo')
      : media?.obj(fileKey);
  final id = file?.integer('id');
  if (id == null || id <= 0) return null;
  final name = media?.str('file_name');
  final knownSize = file?.int64('size') ?? 0;
  final expectedSize = file?.int64('expected_size') ?? 0;
  return (
    fileId: id,
    originalName: name == null || name.isEmpty ? null : name,
    kind: kind,
    size: knownSize > 0 ? knownSize : expectedSize,
  );
}

/// Streams the messages that TDLib permits saving, in newest-first order.
Future<void> writeChatHistory(
  IOSink output, {
  required int chatId,
  required String title,
  required ChatHistoryExportQuery query,
  ChatHistoryExportOptions? options,
  Future<String?> Function(ChatHistoryAttachment)? exportAttachment,
}) async {
  output.writeln(title);
  final lastSecond = options?.lastSecond;
  final firstSecond = options?.firstSecond;

  Future<Map<String, dynamic>?> messageAt(int seconds) async {
    if (seconds <= 0) return null;
    try {
      return await query({
        '@type': 'getChatMessageByDate',
        'chat_id': chatId,
        'date': seconds,
      });
    } on TdError catch (error) {
      if (error.code == 404) return null;
      rethrow;
    }
  }

  final [endMessage, beforeStart] = await Future.wait([
    if (lastSecond != null)
      messageAt(lastSecond)
    else
      Future<Map<String, dynamic>?>.value(),
    if (firstSecond != null)
      messageAt(firstSecond - 1)
    else
      Future<Map<String, dynamic>?>.value(),
  ]);
  if (lastSecond != null && endMessage == null) return;
  var anchor = endMessage;
  final lowerId = beforeStart?.int64('id');
  var cursor = 0;
  while (true) {
    final List<Map<String, dynamic>>? messages;
    if (anchor != null) {
      messages = [anchor];
      anchor = null;
    } else {
      final response = await query({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': cursor,
        'offset': 0,
        'limit': 100,
        'only_local': false,
      });
      messages = response.objects('messages');
    }
    if (messages == null) throw StateError('Invalid chat history response');
    if (messages.isEmpty) break;
    final page = <int, Map<String, dynamic>>{};
    for (final message in messages) {
      final id = message.int64('id') ?? 0;
      if (id > 0 &&
          (cursor == 0 || id < cursor) &&
          (lowerId == null || id > lowerId)) {
        page[id] = message;
      }
    }
    // Offset zero pages backward from the actual TDLib message ID. Skip
    // an overlapping cursor without manufacturing a potentially invalid ID.
    if (page.isEmpty) break;

    final ids = page.keys.toList()..sort((a, b) => b.compareTo(a));
    for (var start = 0; start < ids.length; start += 8) {
      final chunk = ids.skip(start).take(8);
      final allowed = await Future.wait(
        chunk.map((id) async {
          final message = page[id]!;
          final timestamp = message.integer('date') ?? 0;
          if ((firstSecond != null && timestamp < firstSecond) ||
              (lastSecond != null && timestamp > lastSecond) ||
              message.obj('sending_state') != null ||
              message.boolean('has_protected_content') == true ||
              message.obj('self_destruct_type') != null) {
            return null;
          }
          final canSave = message.boolean('can_be_saved');
          if (canSave != null) return canSave ? message : null;
          final properties = await query({
            '@type': 'getMessageProperties',
            'chat_id': chatId,
            'message_id': id,
          });
          return properties.boolean('can_be_saved') == true ? message : null;
        }),
      );
      for (final message in allowed.whereType<Map<String, dynamic>>()) {
        final content = message.obj('content');
        if (content == null) continue;
        final text = TDParse.messageText(content);
        final sender = message.obj('sender_id');
        final author = message.str('author_signature');
        final senderLabel = author != null && author.isNotEmpty
            ? author
            : (sender?.int64('user_id') ?? sender?.int64('chat_id') ?? '')
                  .toString();
        final time = DateTime.fromMillisecondsSinceEpoch(
          (message.integer('date') ?? 0) * 1000,
          isUtc: true,
        );
        output
          ..writeln()
          ..writeln('[${time.toIso8601String()}] $senderLabel')
          ..writeln(text);
        if (exportAttachment != null) {
          final attachment = _archiveAttachment(content);
          if (attachment != null &&
              (options?.includesAttachment(attachment) ?? true)) {
            final name = await exportAttachment(attachment);
            if (name != null) output.writeln(name);
          }
        }
      }
      await output.flush();
    }
    cursor = ids.last;
    if (cursor == 1) break;
  }
}
