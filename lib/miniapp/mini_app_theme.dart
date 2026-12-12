//
//  mini_app_theme.dart
//
//  Maps Navo [AppColors] into TDLib themeParameters / WebApp theme JSON.
//

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// TDLib themeParameters colors are RGB int32 (0xRRGGBB), not hex strings.
int _rgbInt(Color color) => color.toARGB32() & 0xFFFFFF;

String _hexColor(Color color) {
  final rgb = _rgbInt(color);
  return '#${rgb.toRadixString(16).padLeft(6, '0')}';
}

/// TDLib `themeParameters` object for openWebApp / getWebAppUrl / etc.
Map<String, dynamic> miniAppThemeParameters(BuildContext context) {
  final c = context.colors;
  final bg = c.background;
  final text = c.textPrimary;
  final hint = c.textSecondary;
  final link = c.linkBlue;
  final button = AppTheme.brand;
  final header = c.navBar;
  final secondary = c.card;
  const destructive = Color(0xFFFF3B30);
  return {
    '@type': 'themeParameters',
    'background_color': _rgbInt(bg),
    'secondary_background_color': _rgbInt(secondary),
    'header_background_color': _rgbInt(header),
    'bottom_bar_background_color': _rgbInt(c.inputBarBackground),
    'section_background_color': _rgbInt(secondary),
    'section_separator_color': _rgbInt(c.divider),
    'text_color': _rgbInt(text),
    'accent_text_color': _rgbInt(button),
    'section_header_text_color': _rgbInt(hint),
    'subtitle_text_color': _rgbInt(hint),
    'destructive_text_color': _rgbInt(destructive),
    'hint_color': _rgbInt(hint),
    'link_color': _rgbInt(link),
    'button_color': _rgbInt(button),
    'button_text_color': _rgbInt(readableForeground(button)),
  };
}

/// Theme params for injecting into the WebView JS API (`Telegram.WebApp`).
Map<String, String> miniAppThemeParamsJs(BuildContext context) {
  final c = context.colors;
  final button = AppTheme.brand;
  const destructive = Color(0xFFFF3B30);
  return {
    'bg_color': _hexColor(c.background),
    'secondary_bg_color': _hexColor(c.card),
    'header_bg_color': _hexColor(c.navBar),
    'bottom_bar_bg_color': _hexColor(c.inputBarBackground),
    'section_bg_color': _hexColor(c.card),
    'section_separator_color': _hexColor(c.divider),
    'text_color': _hexColor(c.textPrimary),
    'accent_text_color': _hexColor(button),
    'section_header_text_color': _hexColor(c.textSecondary),
    'subtitle_text_color': _hexColor(c.textSecondary),
    'destructive_text_color': _hexColor(destructive),
    'hint_color': _hexColor(c.textSecondary),
    'link_color': _hexColor(c.linkBlue),
    'button_color': _hexColor(button),
    'button_text_color': _hexColor(readableForeground(button)),
  };
}

Map<String, dynamic> miniAppOpenParameters(BuildContext context) => {
  '@type': 'webAppOpenParameters',
  'theme': miniAppThemeParameters(context),
  'application_name': 'navo',
  'mode': {'@type': 'webAppOpenModeFullSize'},
};
