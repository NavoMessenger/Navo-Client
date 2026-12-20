import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The on-screen preview and headless PNG export must use the same ink, panel
/// and artwork colors. A canvas may render without a BuildContext.
class SummarySharePalette {
  SummarySharePalette({required Brightness brightness, required this.brand})
    : isDark = brightness == Brightness.dark,
      colors = brightness == Brightness.dark ? AppColors.dark : AppColors.light;

  final bool isDark;
  final Color brand;
  final AppColors colors;

  Color get bgTop => colors.background;
  Color get bgBottom => colors.searchFill;
  Color get panelFill => colors.card.withValues(alpha: .96);
  Color get panelBorder => colors.divider;
  Color get primary => colors.textPrimary;
  Color get secondary => colors.textSecondary;
  Color get mist => colors.action.withValues(alpha: isDark ? .12 : .10);
}
