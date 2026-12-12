//
//  mini_app_viewport.dart
//
//  Pure helpers for Telegram WebApp viewport / safe-area payloads.
//

import 'package:flutter/painting.dart';

/// System insets for `safe_area_changed` (notch / status bar / home indicator).
Map<String, int> miniAppSafeAreaInsets(EdgeInsets viewPadding) => {
      'top': viewPadding.top.round(),
      'bottom': viewPadding.bottom.round(),
      'left': viewPadding.left.round(),
      'right': viewPadding.right.round(),
    };

/// Content insets for `content_safe_area_changed` after host chrome.
Map<String, int> miniAppContentSafeAreaInsets({
  required EdgeInsets viewPadding,
  double chromeTop = 0,
  double chromeBottom = 0,
  double chromeLeft = 0,
  double chromeRight = 0,
}) {
  return {
    'top': (viewPadding.top + chromeTop).round(),
    'bottom': (viewPadding.bottom + chromeBottom).round(),
    'left': (viewPadding.left + chromeLeft).round(),
    'right': (viewPadding.right + chromeRight).round(),
  };
}

/// Payload for `viewport_changed`.
Map<String, Object> miniAppViewportPayload({
  required double height,
  required bool isExpanded,
  bool isStateStable = true,
}) =>
    {
      'height': height.round(),
      'is_state_stable': isStateStable,
      'is_expanded': isExpanded,
    };
