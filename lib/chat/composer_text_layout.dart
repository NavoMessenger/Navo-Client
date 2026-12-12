import 'package:flutter/material.dart';

/// Shared line metrics. Never compensate for a font baseline with one-sided
/// padding: the editable line, hint and caret must use the same font metrics.
abstract final class ComposerTextLayout {
  static StrutStyle strut(TextStyle style) =>
      StrutStyle.fromTextStyle(style, forceStrutHeight: true);

  /// Keep a small-font line centered when the adjacent controls impose 40px.
  static EdgeInsets paddingFor(
    TextScaler scaler, {
    double fontSize = 16,
    double lineHeight = 1.35,
  }) {
    if (scaler.scale(fontSize) >= fontSize) return padding;
    final remaining = (40 - scaler.scale(fontSize) * lineHeight) / 2;
    return EdgeInsets.symmetric(vertical: remaining > 9 ? remaining : 9);
  }

  static const padding = EdgeInsets.symmetric(vertical: 9);
  static const captionPadding = EdgeInsets.symmetric(
    horizontal: 14,
    vertical: 9,
  );
}
