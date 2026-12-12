//
//  chat_input_panels.dart
//
//  Shared chrome for ChatInputBar emoji / sticker / voice / feature panels.
//

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Rounded panel tile used by the input feature grid.
BoxDecoration chatInputPanelTileDecoration(Color fill) {
  return BoxDecoration(
    color: fill,
    borderRadius: BorderRadius.circular(AppRadius.control + 2),
  );
}

/// Bottom-sheet style panel container.
BoxDecoration chatInputSheetDecoration(Color fill) {
  return BoxDecoration(
    color: fill,
    borderRadius: const BorderRadius.vertical(
      top: Radius.circular(AppRadius.sheet),
    ),
  );
}

/// Composer text field outline.
BoxDecoration chatInputFieldDecoration(Color fill, {Color? border}) {
  return BoxDecoration(
    color: fill,
    borderRadius: BorderRadius.circular(AppRadius.pill),
    border: border == null
        ? null
        : Border.all(color: border, width: AppMetric.divider),
  );
}
