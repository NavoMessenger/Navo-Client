//
//  message_bubble_chrome.dart
//
//  Shared bubble surface decoration used by MessageBubble variants.
//

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Decorative outer strokes are light-theme only. Functional quote/selection
/// indicators are deliberately not routed through this policy.
Border? messageSurfaceBorder({
  required Brightness brightness,
  required Color color,
  double width = 0.5,
}) => brightness == Brightness.dark
    ? null
    : Border.all(color: color, width: width);

/// The short corner follows the actual side of the message.
BorderRadius messageBubbleCorners(
  bool outgoing, [
  double radius = AppRadius.bubble,
]) {
  final full = Radius.circular(radius);
  final joint = Radius.circular(radius.clamp(0.0, AppRadius.bubbleSm));
  return BorderRadius.only(
    topLeft: full,
    topRight: full,
    bottomLeft: outgoing ? full : joint,
    bottomRight: outgoing ? joint : full,
  );
}

/// Filled bubble chrome for text / voice / call surfaces.
BoxDecoration messageBubbleDecoration({
  required bool outgoing,
  required Color incomingColor,
  required OutgoingBubblePalette outgoingPalette,
  required Brightness brightness,
  double radius = AppRadius.bubble,
}) {
  return BoxDecoration(
    color: outgoing ? outgoingPalette.fill : incomingColor,
    borderRadius: messageBubbleCorners(outgoing, radius),
    border: messageSurfaceBorder(
      brightness: brightness,
      color: outgoing
          ? outgoingPalette.border.withValues(alpha: .12)
          : Colors.white.withValues(alpha: 0.34),
      width: 0.6,
    ),
  );
}

/// Soft card chrome for music / location / attachment tiles.
BoxDecoration messageCardDecoration({
  required Color color,
  required Brightness brightness,
  double radius = AppRadius.control,
}) {
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: messageSurfaceBorder(
      brightness: brightness,
      color: Colors.white.withValues(alpha: 0.28),
      width: 0.6,
    ),
  );
}
