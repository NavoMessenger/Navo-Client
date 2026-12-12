import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> content(String type, [String caption = '']) => {
  '@type': type,
  'caption': {'@type': 'formattedText', 'text': caption, 'entities': []},
  if (type == 'messageDocument')
    'document': {
      'file_name': 'report.pdf',
      'document': {'id': 42},
    },
  if (type == 'messageAnimation')
    'animation': {
      'width': 160,
      'height': 120,
      'animation': {'id': 43},
    },
  if (type == 'messageVideo')
    'video': {
      'width': 160,
      'height': 120,
      'video': {'id': 44},
    },
};

Map<String, dynamic> raw(
  Map<String, dynamic> content, {
  bool pending = false,
}) => {
  '@type': 'message',
  'id': 100,
  'chat_id': 1,
  'date': 1,
  'is_outgoing': true,
  'content': content,
  if (pending) 'sending_state': {'@type': 'messageSendingStatePending'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'replacing uncaptioned media does not send the list label as a caption',
    () async {
      final requests = <Map<String, dynamic>>[];
      final vm = ChatViewModel(
        chatId: 1,
        title: 'Chat',
        markReadOnOpen: false,
        conversationQuery: (request, _, _) async {
          requests.add(request);
          return {'@type': 'ok'};
        },
      );
      addTearDown(vm.dispose);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': raw(content('messageAnimation')),
      });
      expect(
        await vm.replaceMessageMedia(
          100,
          kind: ComposerLocalMediaKind.animation,
          path: '/tmp/navo-caption-fixture.gif',
        ),
        isTrue,
      );
      final sent = requests.singleWhere(
        (request) => request['@type'] == 'editMessageMedia',
      );
      final formatted = sent['input_message_content']['caption'];
      expect(formatted, isNull);
    },
  );

  test('caption display text follows parsed markdown entity offsets', () {
    final message = TDParse.message(raw(content('messagePhoto', '**hello**')))!;
    expect(message.captionText, message.text);
    expect(message.captionText, 'hello');
    expect(message.textEntities.single.length, 5);
  });

  for (final type in [
    'messageAnimation',
    'messagePhoto',
    'messageVideo',
    'messageDocument',
    'messageAudio',
    'messageVoiceNote',
    'messagePaidMedia',
  ]) {
    test('$type separates the preview label from an empty caption', () {
      for (final pending in [true, false]) {
        final payload = content(type);
        final message = TDParse.message(raw(payload, pending: pending))!;
        expect(message.text, isNotEmpty);
        expect(message.mediaCaption, '');
        expect(message.captionText, '');
        expect(
          message.editableComposerText,
          type == 'messagePaidMedia' ? message.text : '',
        );
        payload.remove('caption');
        expect(TDParse.message(raw(payload))!.captionText, '');
      }
    });
  }

  for (final caption in ['GIF', '[图片]', 'report.pdf', '  原始说明 😀  ']) {
    test(
      'real caption "$caption" survives placeholder-like contents and entity offsets',
      () {
        final payload = content('messageDocument', caption);
        payload['caption']['entities'] = [
          {
            '@type': 'textEntity',
            'offset': 0,
            'length': caption.length,
            'type': {'@type': 'textEntityTypeBold'},
          },
        ];
        final message = TDParse.message(raw(payload))!;
        expect(message.captionText, caption);
        expect(message.editableComposerText, caption);
        expect(message.textEntities.single.offset, 0);
        expect(message.textEntities.single.length, caption.length);
      },
    );
  }

  testWidgets(
    'editing an uncaptioned GIF starts empty and content updates can add/clear captions',
    (tester) async {
      final vm = ChatViewModel(
        chatId: 1,
        title: 'Chat',
        markReadOnOpen: false,
        conversationQuery: (_, _, _) async => {'@type': 'error', 'code': 404},
      );
      addTearDown(vm.dispose);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': raw(content('messageAnimation')),
      });
      vm.setEdit(vm.messages.single);
      expect(vm.draft, '');
      for (final caption in ['GIF', '[图片]', '']) {
        vm.applyConversationUpdateForTesting({
          '@type': 'updateMessageContent',
          'chat_id': 1,
          'message_id': 100,
          'new_content': content('messageAnimation', caption),
        });
        await tester.pump();
        expect(vm.messages.single.captionText, caption);
      }
    },
  );

  testWidgets(
    'media bubble has no preview caption but renders a real GIF caption',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('navo-caption-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final poster = File('${dir.path}/poster.png');
      poster.writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZlS8AAAAASUVORK5CYII=',
        ),
      );
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      for (final caption in ['', 'GIF', '[图片]']) {
        final message =
            TDParse.message(raw(content('messageAnimation', caption)))!
              ..image = TdFileRef(id: 45, localPath: poster.path)
              ..imageWidth = 160
              ..imageHeight = 120;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: Scaffold(
                body: MessageBubble(
                  message: message,
                  peerTitle: 'Peer',
                  isGroup: false,
                  animationsActive: false,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final captions = tester
            .widgetList<MessageTextContent>(find.byType(MessageTextContent))
            .map((widget) => widget.text);
        expect(captions, caption.isEmpty ? isEmpty : contains(caption));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
}
