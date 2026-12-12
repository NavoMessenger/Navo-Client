//
//  Document send upload progress: parsing (isSending + file id + local path)
//  and bubble rendering (upload ring carries the progress value).
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/document_file_row.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'document displays progress from its TDLib snapshot on the first frame',
    (tester) async {
      final file = TDParse.fileRef({
        'id': 778,
        'size': 1024,
        'local': {
          'is_downloading_active': true,
          'downloaded_size': 256,
          'downloaded_prefix_size': 128,
        },
      });
      expect(file?.hasLocalState, isTrue);
      expect(TDParse.fileRef({'id': 779})?.hasLocalState, isFalse);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: DocumentFileRow(
              doc: MessageDocument(
                fileName: 'report.pdf',
                size: 1024,
                ext: 'PDF',
                file: file,
              ),
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        .25,
      );
    },
  );

  test('pending document message parses isSending + file id + local path', () {
    final raw = <String, dynamic>{
      '@type': 'message',
      'id': 123,
      'chat_id': 1,
      'date': 1,
      'is_outgoing': true,
      'sender_id': {'@type': 'messageSenderUser', 'user_id': 99},
      'sending_state': {'@type': 'messageSendingStatePending'},
      'content': {
        '@type': 'messageDocument',
        'document': {
          'file_name': 'report.pdf',
          'mime_type': 'application/pdf',
          'document': {
            'id': 777,
            'size': 1024,
            'expected_size': 1024,
            'local': {'path': '/tmp/report.pdf'},
            'remote': {'is_uploading_active': true},
          },
        },
      },
    };
    final m = TDParse.message(raw);
    expect(m, isNotNull);
    expect(m!.isSending, isTrue);
    expect(m.isOutgoing, isTrue);
    expect(m.document, isNotNull);
    expect(m.document!.file?.id, 777);
    expect(m.document!.file?.localPath, '/tmp/report.pdf');
  });

  testWidgets('sending document bubble shows upload ring with progress', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final message = ChatMessage(
      id: 1,
      isOutgoing: true,
      text: '',
      date: 1,
      isSending: true,
      document: MessageDocument(
        fileName: 'report.pdf',
        size: 2048,
        ext: 'PDF',
        file: TdFileRef(id: 777, localPath: '/tmp/report.pdf'),
      ),
      uploadProgress: 0.42,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>(
        create: (_) => theme,
        child: MaterialApp(
          home: Scaffold(
            body: MessageBubble(
              message: message,
              peerTitle: 'Chat',
              isGroup: false,
            ),
          ),
        ),
      ),
    );

    final indicators = tester
        .widgetList<CircularProgressIndicator>(
          find.byType(CircularProgressIndicator),
        )
        .toList();
    expect(indicators, isNotEmpty, reason: 'upload glyph must render');
    final ring = indicators.firstWhere(
      (i) => (i.value ?? -1) == 0.42,
      orElse: () => const CircularProgressIndicator(),
    );
    expect(
      ring.value,
      0.42,
      reason: 'progress ring must carry the upload value',
    );
    expect(
      ring.valueColor?.value,
      AppColors.light.outgoingBubble.status,
      reason: 'upload ring follows the actual outgoing palette',
    );
    expect(
      contrastRatio(
        ring.valueColor!.value!,
        AppColors.light.outgoingBubble.fill,
      ),
      greaterThanOrEqualTo(3),
    );
  });

  testWidgets('document bubble renders exactly one metadata region', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final message = ChatMessage(
      id: 42,
      isOutgoing: true,
      text: '',
      date: 1700000000,
      document: MessageDocument(
        fileName: 'navo-arm64-v8a.aab',
        size: 65200000,
        ext: 'AAB',
        file: TdFileRef(id: 778),
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>(
        create: (_) => ThemeController(prefs),
        child: MaterialApp(
          home: Scaffold(
            body: MessageBubble(
              message: message,
              peerTitle: 'Chat',
              isGroup: false,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('message-meta-42')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
