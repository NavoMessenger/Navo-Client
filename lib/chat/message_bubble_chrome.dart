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
    borderRadius: BorderRadius.circular(radius),
    border: messageSurfaceBorder(
      brightness: brightness,
      color: outgoing
          ? outgoingPalette.border
          : Colors.white.withValues(alpha: 0.34),
      width: 0.6,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.055),
        blurRadius: 10,
        offset: const Offset(0, 3),
      ),
    ],
  );
}

/// Soft card chrome for music / location / attachment tiles.
BoxDecoration messageCardDecoration({
  required Color color,
  required Brightness brightness,
  double radius = AppRadius.control + 1,
}) {
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: messageSurfaceBorder(
      brightness: brightness,
      color: Colors.white.withValues(alpha: 0.28),
      width: 0.6,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.045),
        blurRadius: 9,
        offset: const Offset(0, 2),
      ),
    ],
  );
}
