import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> content({String state = '{}', String caption = ''}) => {
  '@type': 'messageWidget',
  'width': 300,
  'height': 350,
  'html':
      '<button onclick="hit()">Whack</button><script>function hit(){}</script>',
  'chat_data': state,
  'public_data': '{"score":1}',
  'widget_id': '98765432101234',
  'is_copy': false,
  'can_send_queries': true,
  'can_send_background_queries': false,
  'show_caption_above_media': true,
  'caption': {
    '@type': 'formattedText',
    'text': caption,
    'entities': caption.isEmpty
        ? []
        : [
            {
              'offset': 0,
              'length': caption.length,
              'type': {'@type': 'textEntityTypeBold'},
            },
          ],
  },
};
Map<String, dynamic> message(Map<String, dynamic> value) => {
  '@type': 'message',
  'id': 101,
  'chat_id': 7,
  'date': 1,
  'content': value,
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('layer-233 widgets preserve code, state and server permissions', () {
    final parsed = TDParse.message(message(content(caption: 'Whack-a-Troll')))!;
    final widget = parsed.htmlWidget!;
    expect(widget.html, contains('<button'));
    expect(widget.width, 300);
    expect(widget.height, 350);
    expect(widget.widgetId, 98765432101234);
    expect(widget.canQuery, isTrue);
    expect(widget.backgroundQuery, isFalse);
    expect(widget.isCopy, isFalse);
    expect(widget.captionAbove, isTrue);
    expect(parsed.text, 'Whack-a-Troll');
    expect(parsed.textEntities.single.type, 'textEntityTypeBold');
    expect(parsed.game, isNull);
    expect(parsed.isService, isFalse);
  });
  test('no caption does not render a placeholder inside the widget bubble', () {
    final parsed = TDParse.message(message(content()))!;
    expect(parsed.mediaCaption, '');
    expect(parsed.text, '');
    expect(parsed.htmlWidget, isNotNull);
  });
  test(
    'state updates replace bot data without refetching or losing code',
    () async {
      final vm = ChatViewModel(chatId: 7, title: 'Game', markReadOnOpen: false);
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [message(content())],
      });
      final initialHtml = vm.messages.single.htmlWidget!.html;
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageContent',
        'chat_id': 7,
        'message_id': 101,
        'new_content': content(state: '{"hits":9}'),
      });
      await Future<void>.delayed(Duration.zero);
      expect(vm.messages.single.htmlWidget!.chatData, '{"hits":9}');
      expect(vm.messages.single.htmlWidget!.html, initialHtml);
      expect(vm.messages.single.text, '');
    },
  );
}
