import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';

void main() {
  test('mobile picker search focus does not close the picker', () {
    expect(
      shouldCloseMobileComposerPanelOnBlur(
        isDesktop: false,
        composerHasFocus: false,
        panelOpen: true,
        anotherEditableHasFocus: true,
      ),
      isFalse,
    );
  });

  test('mobile transcript blur still closes an open composer panel', () {
    expect(
      shouldCloseMobileComposerPanelOnBlur(
        isDesktop: false,
        composerHasFocus: false,
        panelOpen: true,
        anotherEditableHasFocus: false,
      ),
      isTrue,
    );
  });
}
