import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  test(
    'identical history skips transcript and chrome; edits are not hidden',
    () {
      final vm = ChatViewModel(chatId: 1, title: 'chat', markReadOnOpen: true);
      var transcript = 0, chrome = 0;
      vm.transcriptListenable.addListener(() => transcript++);
      vm.chromeListenable.addListener(() => chrome++);
      Map<String, dynamic> page(String text, int views) => {
        'messages': [
          {
            '@type': 'message',
            'id': 1048576,
            'chat_id': 1,
            'date': 1,
            'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
            'content': {
              '@type': 'messageText',
              'text': {'@type': 'formattedText', 'text': text, 'entities': []},
            },
            'interaction_info': {'view_count': views},
          },
        ],
      };
      expect(vm.mergeHistoryPageForTesting(page('hello', 1)).structure, isTrue);
      final original = vm.messages.single;
      original.senderName = 'hydrated sender';
      expect(vm.mergeHistoryPageForTesting(page('hello', 1)).changed, isFalse);
      expect(identical(original, vm.messages.single), isTrue);
      expect(vm.messages.single.senderName, 'hydrated sender');
      expect(transcript, 1);
      expect(chrome, 0);
      expect(vm.mergeHistoryPageForTesting(page('edited', 1)).content, isTrue);
      expect(
        vm.mergeHistoryPageForTesting(page('edited', 2)).interaction,
        isTrue,
      );
      expect(transcript, 3);
      vm.dispose();
    },
  );
}
