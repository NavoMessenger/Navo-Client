import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_back_swipe_policy.dart';

void main() {
  bool eligible({
    bool isDesktop = false,
    PointerDeviceKind pointerKind = PointerDeviceKind.touch,
    bool showBackButton = true,
    bool messageSelectionActive = false,
    bool textSelectionActive = false,
    bool actionMenuVisible = false,
  }) => canStartChatBackSwipe(
    isDesktop: isDesktop,
    pointerKind: pointerKind,
    showBackButton: showBackButton,
    messageSelectionActive: messageSelectionActive,
    textSelectionActive: textSelectionActive,
    actionMenuVisible: actionMenuVisible,
  );

  test('desktop text drags can never start chat navigation', () {
    for (final pointerKind in <PointerDeviceKind>[
      PointerDeviceKind.mouse,
      PointerDeviceKind.trackpad,
      PointerDeviceKind.stylus,
      PointerDeviceKind.touch,
    ]) {
      expect(
        eligible(isDesktop: true, pointerKind: pointerKind),
        isFalse,
        reason: pointerKind.name,
      );
    }
  });

  test('only an unclaimed mobile touch may start chat back swipe', () {
    expect(eligible(), isTrue);
    expect(eligible(pointerKind: PointerDeviceKind.mouse), isFalse);
    expect(eligible(pointerKind: PointerDeviceKind.trackpad), isFalse);
    expect(eligible(pointerKind: PointerDeviceKind.stylus), isFalse);
    expect(eligible(showBackButton: false), isFalse);
    expect(eligible(messageSelectionActive: true), isFalse);
    expect(eligible(textSelectionActive: true), isFalse);
    expect(eligible(actionMenuVisible: true), isFalse);
  });
}
