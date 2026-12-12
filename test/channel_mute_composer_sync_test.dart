import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  test('channel mute state publishes a bottom-composer update immediately', () {
    final vm = ChatViewModel(
      chatId: -1001,
      title: 'channel',
      markReadOnOpen: false,
    );
    addTearDown(vm.dispose);
    vm.primeComposerSnapshot();
    final before = vm.composerListenable.value;

    vm.isMuted = true;
    vm.notifyChrome();

    expect(vm.composerListenable.value, before + 1);
  });
}
