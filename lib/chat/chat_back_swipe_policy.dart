import 'package:flutter/gestures.dart';

/// The chat's custom full-surface back swipe is a mobile touch interaction.
/// Desktop pointer drags belong to text selection, scrolling, or resizing and
/// must never be interpreted as navigation.
bool canStartChatBackSwipe({
  required bool isDesktop,
  required PointerDeviceKind pointerKind,
  required bool showBackButton,
  required bool messageSelectionActive,
  required bool textSelectionActive,
  required bool actionMenuVisible,
}) {
  return !isDesktop &&
      pointerKind == PointerDeviceKind.touch &&
      showBackButton &&
      !messageSelectionActive &&
      !textSelectionActive &&
      !actionMenuVisible;
}
