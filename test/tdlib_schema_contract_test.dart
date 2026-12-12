import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/edit_admin_rights_view.dart';
import 'package:navo/chat/message_report.dart';
import 'package:navo/chat/outgoing_send_context.dart';
import 'package:navo/chat/sticker_item.dart';
import 'package:navo/chat/voice_waveform.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/td_request_builders.dart';

import '../tool/audit_tdlib_schema.dart';

void main() {
  final schema = loadSchema();

  test(
    'all TDLib literal types and fields match shipped schema and patches',
    () {
      final findings = <Object>[];
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        if (!source.contains('@type')) continue;
        final audit = SchemaAudit(file.path, source, schema);
        parseString(
          content: source,
          path: file.path,
          throwIfDiagnostics: false,
        ).unit.accept(audit);
        findings.addAll(audit.findings);
      }
      expect(findings, isEmpty);
    },
  );

  test(
    'audit rejects old nested media, renamed fields, and removed methods',
    () {
      const oldRequests = """
      final sticker = {'@type': 'inputMessageSticker', 'sticker': {'@type': 'inputFileId', 'id': 1}};
      final tasks = {'@type': 'markChecklistTasksAsDone', if (true) 'done_task_ids': [1]};
      final settings = {'@type': 'getAutoDownloadSettings'};
      final call = query('getGroupCall', {'groupCallId': 1});
    """;
      final audit = SchemaAudit('fixture.dart', oldRequests, schema);
      parseString(content: oldRequests).unit.accept(audit);
      expect(
        audit.findings.map((f) => f['problem']),
        contains('expects inputSticker, got inputFileId'),
      );
      expect(audit.findings.map((f) => f['field']), contains('done_task_ids'));
      expect(audit.findings.map((f) => f['field']), contains('groupCallId'));
      expect(
        audit.findings.map((f) => f['problem']),
        contains('unknown constructor'),
      );
    },
  );

  test('voice and stickers contain the nested file and metadata envelopes', () {
    final voice = voiceNoteInput(
      '/tmp/recording.ogg',
      3,
      encodeVoiceWaveform([1, 4, 31]),
    );
    expect(
      validateTdObject(voice, schema, expected: 'InputMessageContent'),
      isEmpty,
    );
    final note = voice['voice_note'] as Map;
    expect(note['@type'], 'inputVoiceNote');
    expect(note['voice_note'], {
      '@type': 'inputFileLocal',
      'path': '/tmp/recording.ogg',
    });
    expect(note['duration'], 3);
    for (final remote in [null, '', 'remote-file']) {
      final sticker = StickerItem(
        id: 9,
        remoteId: remote,
        width: 512,
        height: 512,
        emoji: '🙂',
      );
      expect(
        validateTdObject(
          sticker.inputMessageContent,
          schema,
          expected: 'InputMessageContent',
        ),
        isEmpty,
      );
    }
  });

  test('all outgoing topic kinds use the typed topic schema', () {
    for (final kind in OutgoingMessageTopicKind.values) {
      final context = OutgoingSendContext(
        clientId: 1,
        chatId: 2,
        topicKind: kind,
        sendingId: 3,
        messageThreadId: 77,
      );
      final request = context.attach({
        '@type': 'sendMessage',
        'input_message_content': voiceNoteInput('/tmp/recording.ogg', 3, ''),
      });
      expect(validateTdObject(request, schema), isEmpty, reason: kind.name);
      expect(request.containsKey('message_thread_id'), isFalse);
    }
  });

  test('dynamic entity types retain type-specific data inside type', () {
    const entities = [
      MessageTextEntity(offset: 0, length: 4, type: 'textEntityTypeBold'),
      MessageTextEntity(
        offset: 0,
        length: 4,
        type: 'textEntityTypeTextUrl',
        url: 'https://example.com',
      ),
      MessageTextEntity(
        offset: 0,
        length: 4,
        type: 'textEntityTypeMentionName',
        userId: 42,
      ),
      MessageTextEntity(
        offset: 0,
        length: 2,
        type: 'textEntityTypeCustomEmoji',
        customEmojiId: 123,
      ),
      MessageTextEntity(
        offset: 0,
        length: 4,
        type: 'textEntityTypePreCode',
        language: 'dart',
      ),
      MessageTextEntity(
        offset: 0,
        length: 4,
        type: 'textEntityTypeDateTime',
        unixTime: 1800000000,
      ),
    ];
    for (final entity in entities) {
      expect(
        validateTdObject(entity.toTdJson(), schema),
        isEmpty,
        reason: entity.type,
      );
    }
  });

  test(
    'poll, contact, admin rights, report and proxy builders match schema',
    () {
      const proxy = ProxyConfig(
        configured: true,
        enabled: true,
        type: 'socks5',
        server: 'example.invalid',
        port: 1080,
      );
      final values = [
        TdRequestBuilders.inputMessagePoll(
          question: 'Question?',
          options: ['Yes', 'No'],
        ),
        TdRequestBuilders.addContact(
          userId: 42,
          phoneNumber: '123',
          firstName: 'Ada',
          lastName: '',
        ),
        AdminRightsKeys.toTd({
          for (final key in AdminRightsKeys.all) key: true,
        }),
        const MessageReportDraft(messageIds: [3]).toRequest(2),
        proxy.addProxyRequest,
        proxy.editProxyRequest(proxyId: 1, enable: true),
      ];
      for (final value in values) {
        expect(
          validateTdObject(value, schema),
          isEmpty,
          reason: value['@type'] as String,
        );
      }
    },
  );
}
