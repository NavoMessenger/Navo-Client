import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  test('clears a draft transferred to an attachment caption', () {
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: true)
      ..draft = 'unfinished message';
    var notifications = 0;
    vm.addListener(() => notifications++);

    vm.clearDraftIfUnchanged('unfinished message', syncRemote: false);

    expect(vm.draft, isEmpty);
    expect(notifications, 1);
  });

  test('preserves a draft changed while the media preview is open', () {
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: true)
      ..draft = 'newer text';

    vm.clearDraftIfUnchanged('old text');

    expect(vm.draft, 'newer text');
  });
}
