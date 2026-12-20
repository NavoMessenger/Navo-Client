import 'package:flutter/material.dart';
import 'package:navo/theme/navo_component_theme.dart';

/// Use the real application palette for both Flutter and Navo controls.
/// The fixture loads a local font explicitly to render legible snapshots.
ThemeData navoReviewTheme(Brightness brightness) {
  final theme = navoWindowTheme(brightness);
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'NavoReview'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'NavoReview'),
  );
}
