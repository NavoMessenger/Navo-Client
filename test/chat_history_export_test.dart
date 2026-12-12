import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_history_export.dart';

Map<String, dynamic> message(int id, String text, {bool? canSave}) => {
  'id': id,
  'date': id,
  'sender_id': {'user_id': 123},
  'can_be_saved': ?canSave,
  'content': {
    '@type': 'messageText',
    'text': {'text': text},
  },
};

void main() {
  test(
    'export walks short and overlapping pages and skips protected messages',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-export-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/history.txt');
      final sink = file.openWrite();
      final cursors = <int>[];
      final propertyRequests = <int>[];
      final latest = message(80, '最新消息', canSave: true);
      final protected = message(70, 'protected', canSave: false);
      final older = message(50, 'older');
      final expired = {
        ...message(30, 'expiring', canSave: true),
        'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer'},
      };
      try {
        await writeChatHistory(
          sink,
          chatId: 99,
          title: 'Chat title',
          query: (request) async {
            expect(request['chat_id'], 99);
            if (request['@type'] == 'getMessageProperties') {
              propertyRequests.add(request['message_id'] as int);
              return {'can_be_saved': true};
            }
            final cursor = request['from_message_id'] as int;
            cursors.add(cursor);
            return {
              'messages': switch (cursor) {
                0 => [latest],
                80 => [latest, protected, older],
                50 => [older, expired],
                30 => [expired],
                _ => throw StateError('Unexpected request: $request'),
              },
            };
          },
        );
      } finally {
        await sink.close();
      }
      final result = await file.readAsString();
      expect(cursors, [0, 80, 50, 30]);
      expect(propertyRequests, [50]);
      expect(result, startsWith('Chat title\n'));
      expect('最新消息'.allMatches(result), hasLength(1));
      expect(result.indexOf('最新消息'), lessThan(result.indexOf('older')));
      expect(result, isNot(contains('protected')));
      expect(result, isNot(contains('expiring')));
    },
  );

  test(
    'ZIP keeps original file names and references only permitted media',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-archive-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final history = File('${directory.path}/history.txt');
      final media = await File(
        '${directory.path}/download.bin',
      ).writeAsBytes([1, 2, 3]);
      const originalName = '活动海报 📷.png';
      final entries = <ChatHistoryArchiveEntry>[];
      final sink = history.openWrite();
      Map<String, dynamic> attachment(int id, bool canSave) => {
        ...message(id, '', canSave: canSave),
        'content': {
          '@type': 'messageDocument',
          'caption': {'text': '附件说明'},
          'document': {
            'file_name': originalName,
            'document': {'id': id},
          },
        },
      };
      try {
        await writeChatHistory(
          sink,
          chatId: 77,
          title: 'Chat',
          query: (request) async => {
            'messages': request['from_message_id'] == 0
                ? [attachment(42, true), attachment(41, false)]
                : [],
          },
          exportAttachment: (attachment) async {
            final name = chatHistoryArchiveAttachmentName(
              attachment,
              media.path,
            );
            entries.add((name: name, path: media.path));
            return name;
          },
        );
      } finally {
        await sink.close();
      }
      final zip = File('${directory.path}/history.zip');
      await writeChatHistoryArchive(zip.path, [
        (name: 'history.txt', path: history.path),
        ...entries,
      ]);
      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      expect(archive.files.map((file) => file.name), [
        'history.txt',
        'attachments/42/$originalName',
      ]);
      expect(archive.files.last.content, [1, 2, 3]);
      expect(
        await history.readAsString(),
        contains('attachments/42/$originalName'),
      );
    },
  );

  test(
    'date boundaries are local calendar days and only selected media under the cap is downloaded',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-filtered-export-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/history.txt');
      final sink = file.openWrite();
      final day = DateTime(2026, 6, 15);
      final start = day.millisecondsSinceEpoch ~/ 1000;
      final options = ChatHistoryExportOptions(
        media: const {ChatExportMedia.files},
        start: day,
        end: day,
        maxMediaBytes: 100,
      );
      final downloaded = <int>[];
      Map<String, dynamic> media(
        int id,
        int date, {
        required int size,
        bool video = false,
      }) {
        final key = video ? 'video' : 'document';
        return {
          ...message(id, '', canSave: true),
          'date': date,
          'content': {
            '@type': video ? 'messageVideo' : 'messageDocument',
            'caption': {'text': 'message-$id'},
            key: {
              key: {'id': id, 'size': size},
            },
          },
        };
      }

      try {
        await writeChatHistory(
          sink,
          chatId: 88,
          title: 'Selection',
          options: options,
          query: (request) async {
            if (request['@type'] == 'getChatMessageByDate') {
              final date = request['date'];
              if (date == start - 1) return media(46, start - 1, size: 2);
              expect(date, options.lastSecond);
              return media(50, options.lastSecond!, size: 100);
            }
            return {
              'messages': request['from_message_id'] == 50
                  ? [
                      media(49, start + 3, size: 1, video: true),
                      media(48, start + 1, size: 101),
                      media(47, start, size: 2),
                      media(46, start - 1, size: 2),
                    ]
                  : [],
            };
          },
          exportAttachment: (item) async {
            downloaded.add(item.fileId);
            return 'attachment-${item.fileId}';
          },
        );
      } finally {
        await sink.close();
      }
      final result = await file.readAsString();
      expect(downloaded, [50, 47]);
      expect(result, contains('message-50'));
      expect(result, contains('message-49'));
      expect(result, contains('message-48'));
      expect(result, contains('message-47'));
      expect(result, isNot(contains('message-46')));
    },
  );
}
