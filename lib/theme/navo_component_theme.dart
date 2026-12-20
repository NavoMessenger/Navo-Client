import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared by the main engine, auxiliary desktop windows and Mini App hosts.
/// Only build this at a theme boundary, never during a row or frame update.
ColorScheme navoColorScheme(AppColors c, Brightness brightness) =>
    ColorScheme.fromSeed(
      seedColor: AppTheme.brand,
      brightness: brightness,
    ).copyWith(
      primary: c.action,
      onPrimary: c.onAction,
      primaryContainer: c.selectionFill,
      onPrimaryContainer: c.textPrimary,
      secondary: c.action,
      onSecondary: c.onAction,
      secondaryContainer: c.selectionFill,
      onSecondaryContainer: c.textPrimary,
      surface: c.background,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLowest: c.background,
      surfaceContainerLow: c.card,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.panelBackground,
      surfaceContainerHighest: c.searchFill,
      surfaceTint: Colors.transparent,
      outline: c.textTertiary,
      outlineVariant: c.divider,
      error: c.danger,
      onError: readableForeground(c.danger),
      inverseSurface: c.textPrimary,
      onInverseSurface: c.background,
      inversePrimary: c.background,
    );

/// Engines without the signed-in app's font and navigation settings.
ThemeData navoWindowTheme(Brightness brightness, {bool noSplash = false}) {
  final base = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final colors = base.withAccent(AppTheme.brand);
  return navoComponentTheme(
    ThemeData(
      brightness: brightness,
      useMaterial3: true,
      colorScheme: navoColorScheme(colors, brightness),
      scaffoldBackgroundColor: colors.background,
      extensions: [colors],
      splashFactory: noSplash ? NoSplash.splashFactory : null,
    ),
  );
}

ThemeData navoComponentTheme(ThemeData base) {
  final c = base.extension<AppColors>()!;
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppRadius.control)),
  );
  const panel = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppRadius.sheet)),
  );
  final focused = WidgetStateProperty.resolveWith<BorderSide?>(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: c.action, width: AppMetric.focusRingWidth)
        : null,
  );
  final selectedFill = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.disabled)) return null;
    return states.contains(WidgetState.selected) ? c.action : null;
  });
  return base.copyWith(
    // Only supply the fallback border. Explicit InputBorder.none in embedded
    // editors must also win while focused, disabled, or showing an error.
    inputDecorationTheme: InputDecorationThemeData(
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.control)),
      ),
      activeIndicatorBorder: WidgetStateBorderSide.resolveWith((states) {
        final focused = states.contains(WidgetState.focused);
        final error = states.contains(WidgetState.error);
        return BorderSide(
          color: error
              ? c.danger
              : focused
              ? c.action
              : c.divider,
          width: focused ? AppMetric.focusRingWidth : 1,
        );
      }),
      fillColor: c.searchFill,
      hintStyle: TextStyle(color: c.textTertiary),
      helperStyle: TextStyle(color: c.textSecondary),
      counterStyle: TextStyle(color: c.textSecondary),
      errorStyle: TextStyle(color: c.danger),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      fillColor: selectedFill,
      checkColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? null : c.onAction,
      ),
    ),
    radioTheme: RadioThemeData(fillColor: selectedFill),
    expansionTileTheme: ExpansionTileThemeData(
      textColor: c.textPrimary,
      collapsedTextColor: c.textPrimary,
      iconColor: c.action,
      collapsedIconColor: c.textSecondary,
      shape: const Border(),
      collapsedShape: const Border(),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.textPrimary,
      contentTextStyle: AppTextStyle.callout(c.background),
      actionTextColor: c.background,
      shape: shape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.textPrimary,
        borderRadius: BorderRadius.circular(AppRadius.small),
      ),
      textStyle: AppTextStyle.footnote(c.background),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.panelBackground,
      elevation: 8,
      shape: shape,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.panelBackground),
        shape: const WidgetStatePropertyAll(shape),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.panelBackground,
      shape: panel,
      headerForegroundColor: c.textPrimary,
      dividerColor: c.divider,
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: c.panelBackground,
      shape: panel,
    ),
    iconTheme: base.iconTheme.copyWith(color: c.textPrimary),
    dividerColor: c.divider,
    dividerTheme: DividerThemeData(
      color: c.divider,
      thickness: AppMetric.divider,
    ),
    cardTheme: CardThemeData(
      color: c.card,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.panelBackground,
      shape: panel,
      elevation: 4,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.panelBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
      dragHandleColor: c.textTertiary,
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: c.background,
      foregroundColor: c.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(
        color: c.textPrimary,
        fontSize: AppTextSize.title,
        fontWeight: AppTextWeight.semibold,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: shape).copyWith(side: focused),
    ),
    listTileTheme: ListTileThemeData(
      textColor: c.textPrimary,
      iconColor: c.textSecondary,
      selectedColor: c.action,
      selectedTileColor: c.selectionFill,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: c.searchFill,
      selectedColor: c.selectionFill,
      checkmarkColor: c.textPrimary,
      labelStyle: base.textTheme.labelLarge?.copyWith(color: c.textPrimary),
      secondaryLabelStyle: base.textTheme.labelLarge?.copyWith(
        color: c.textPrimary,
      ),
      shape: shape,
      side: BorderSide.none,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.action),
    tabBarTheme: TabBarThemeData(
      labelColor: c.action,
      unselectedLabelColor: c.textSecondary,
      indicatorColor: c.action,
      dividerColor: c.divider,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.linkBlue,
      selectionColor: c.linkBlue.withValues(alpha: .24),
      selectionHandleColor: c.linkBlue,
    ),
    hoverColor: c.hover,
    highlightColor: c.pressed,
    focusColor: c.selectedRow,
  );
}
