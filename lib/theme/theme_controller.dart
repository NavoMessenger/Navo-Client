//
//  theme_controller.dart
//
//  Drives the app-wide appearance (跟随系统 / 浅色 / 深色), text scale, and chat
//  appearance preferences. Values are persisted in SharedPreferences and
//  applied through providers at the app root.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/l10n/preview_texts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/bottom_tab_destinations.dart';
import '../components/app_icons.dart';
import 'app_theme.dart';
import 'background_store.dart';
import 'chat_wallpaper.dart';
import 'emoji_font_catalog.dart';
import 'glass_profile.dart';
import 'glass_performance_controller.dart';
import 'system_font_catalog.dart';
import 'wallpaper_source.dart';

/// Where chat-folder tabs sit relative to the chat list (desktop wide layout).
enum ChatFolderTabsPlacement {
  top,
  side;

  static ChatFolderTabsPlacement fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return ChatFolderTabsPlacement.side;
  }
}

enum AppearanceMode {
  system(AppStringKeys.appLocaleFollowSystem, HeroAppIcons.circleHalfStroke),
  light(AppStringKeys.themeModeLight, HeroAppIcons.solidSun),
  dark(AppStringKeys.themeModeDark, HeroAppIcons.solidMoon);

  const AppearanceMode(this.label, this._icon);
  final String label;
  final AppIconData _icon;

  IconData get icon => _icon.data;

  ThemeMode get themeMode => switch (this) {
    AppearanceMode.system => ThemeMode.system,
    AppearanceMode.light => ThemeMode.light,
    AppearanceMode.dark => ThemeMode.dark,
  };
}

enum UnreadBadgeMode {
  messages(AppStringKeys.themeUnreadMessageCount, HeroAppIcons.solidMessage),
  chats(AppStringKeys.themeUnreadChatCount, HeroAppIcons.comments);

  const UnreadBadgeMode(this.label, this._icon);
  final String label;
  final AppIconData _icon;

  IconData get icon => _icon.data;
}

enum UnreadBadgeOverflowMode {
  capped(AppStringKeys.themeUnreadCountCapAt99, HeroAppIcons.solidBell),
  exact(AppStringKeys.themeUnreadCountShowActual, HeroAppIcons.thumbtack);

  const UnreadBadgeOverflowMode(this.label, this._icon);
  final String label;
  final AppIconData _icon;

  IconData get icon => _icon.data;

  String format(int count) => switch (this) {
    UnreadBadgeOverflowMode.capped => count > 99 ? '99+' : '$count',
    UnreadBadgeOverflowMode.exact => '$count',
  };
}

enum AppFontChoice {
  system(
    AppStringKeys.emojiFontCatalogSystemDefault,
    appFontPreviewText,
    cjk: true,
  ),
  apple(AppStringKeys.themeApplePingFangFamily, appFontPreviewText, cjk: true),
  pingFang(
    AppStringKeys.themePingFangSimplifiedChinese,
    appFontPreviewText,
    cjk: true,
  ),
  pingFangHk(
    AppStringKeys.themePingFangHongKong,
    appFontPreviewText,
    cjk: true,
  ),
  pingFangTw(
    AppStringKeys.themePingFangTraditionalChinese,
    appFontPreviewText,
    cjk: true,
  ),
  hiraginoSansJp('Hiragino [JP]', appFontPreviewText, cjk: true),
  customCjk('Custom Font', appFontPreviewText, cjk: true),
  helvetica('Helvetica Neue', appFontPreviewText),
  avenirNext('Avenir Next', appFontPreviewText),
  avenir('Avenir', appFontPreviewText),
  futura('Futura', appFontPreviewText),
  optima('Optima', appFontPreviewText),
  palatino('Palatino', appFontPreviewText),
  georgia('Georgia', appFontPreviewText),
  timesNewRoman('Times New Roman', appFontPreviewText),
  verdana('Verdana', appFontPreviewText),
  trebuchetMs('Trebuchet MS', appFontPreviewText),
  gillSans('Gill Sans', appFontPreviewText),
  didot('Didot', appFontPreviewText),
  americanTypewriter('American Typewriter', appFontPreviewText),
  menlo('Menlo', appFontPreviewText),
  courierNew('Courier New', appFontPreviewText),
  custom('Custom Font', appFontPreviewText),
  noteworthy('Noteworthy', appFontPreviewText),
  markerFelt('Marker Felt', appFontPreviewText),
  roboto('Roboto', appFontPreviewText),
  notoSans('Noto Sans', appFontPreviewText),
  notoSansCjk('Noto Sans CJK [CN]', appFontPreviewText, cjk: true),
  googleInter('Inter', appFontPreviewText, googleFamily: 'Inter'),
  googleOpenSans('Open Sans', appFontPreviewText, googleFamily: 'Open Sans'),
  googleLato('Lato', appFontPreviewText, googleFamily: 'Lato'),
  googleMontserrat(
    'Montserrat',
    appFontPreviewText,
    googleFamily: 'Montserrat',
  ),
  googlePoppins('Poppins', appFontPreviewText, googleFamily: 'Poppins'),
  googleNunito('Nunito', appFontPreviewText, googleFamily: 'Nunito'),
  googleRaleway('Raleway', appFontPreviewText, googleFamily: 'Raleway'),
  googleSourceSans3(
    'Source Sans 3',
    appFontPreviewText,
    googleFamily: 'Source Sans 3',
  ),
  googleMerriweather(
    'Merriweather',
    appFontPreviewText,
    googleFamily: 'Merriweather',
  ),
  googlePlayfairDisplay(
    'Playfair Display',
    appFontPreviewText,
    googleFamily: 'Playfair Display',
  ),
  googleNotoSerif('Noto Serif', appFontPreviewText, googleFamily: 'Noto Serif'),
  googleKleeOne(
    'Klee One [JP]',
    appFontPreviewText,
    googleFamily: 'Klee One',
    cjk: true,
  ),
  googleDotGothic16(
    'DotGothic16 [JP]',
    appFontPreviewText,
    googleFamily: 'DotGothic16',
    cjk: true,
  ),
  googleStick(
    'Stick [JP]',
    appFontPreviewText,
    googleFamily: 'Stick',
    cjk: true,
  ),
  googleMPlus1p(
    'M PLUS 1p [JP]',
    appFontPreviewText,
    googleFamily: 'M PLUS 1p',
    cjk: true,
  ),
  lineSeedJp('LINE Seed JP [JP]', appFontPreviewText, cjk: true),
  googleChocolateClassicalSans(
    'Chocolate Classical Sans [TW]',
    appFontPreviewText,
    googleFamily: 'Chocolate Classical Sans',
    cjk: true,
  ),
  googleNotoSansSc(
    'Noto Sans SC [CN]',
    appFontPreviewText,
    googleFamily: 'Noto Sans SC',
    cjk: true,
  ),
  googleNotoSansHk(
    'Noto Sans HK [HK]',
    appFontPreviewText,
    googleFamily: 'Noto Sans HK',
    cjk: true,
  ),
  googleNotoSansTc(
    'Noto Sans TC [TW]',
    appFontPreviewText,
    googleFamily: 'Noto Sans TC',
    cjk: true,
  ),
  googleNotoSansJp(
    'Noto Sans JP [JP]',
    appFontPreviewText,
    googleFamily: 'Noto Sans JP',
    cjk: true,
  ),
  googleLxgwWenKaiTc(
    'LXGW WenKai TC [TW]',
    appFontPreviewText,
    googleFamily: 'LXGW WenKai TC',
    cjk: true,
  ),
  googleZcoolXiaoWei(
    'ZCOOL XiaoWei [CN]',
    appFontPreviewText,
    googleFamily: 'ZCOOL XiaoWei',
    cjk: true,
  );

  const AppFontChoice(
    this.label,
    this.previewText, {
    this.googleFamily,
    this.cjk = false,
  });

  final String label;
  final String previewText;
  final String? googleFamily;
  final bool cjk;

  static List<AppFontChoice> get primaryOptions => [
    ...AppFontChoice.values.where((font) => font.cjk && !font.isCustom),
    ...AppFontChoice.values.where((font) => !font.cjk),
  ];

  static List<AppFontChoice> get cjkOptions => AppFontChoice.values
      .where((font) => font.cjk && font != AppFontChoice.system)
      .toList(growable: false);

  bool get isGoogleFont => googleFamily != null;
  bool get isCjk => cjk;
  bool get isCustom =>
      this == AppFontChoice.custom || this == AppFontChoice.customCjk;

  String get fontFamily {
    return switch (this) {
      AppFontChoice.system => _platformFontFamily(),
      AppFontChoice.apple => '.AppleSystemUIFont',
      AppFontChoice.pingFang => 'PingFang SC',
      AppFontChoice.pingFangHk => 'PingFang HK',
      AppFontChoice.pingFangTw => 'PingFang TC',
      AppFontChoice.hiraginoSansJp => 'Hiragino Sans',
      AppFontChoice.customCjk => _platformFontFamily(),
      AppFontChoice.helvetica => 'Helvetica Neue',
      AppFontChoice.avenirNext => 'Avenir Next',
      AppFontChoice.avenir => 'Avenir',
      AppFontChoice.futura => 'Futura',
      AppFontChoice.optima => 'Optima',
      AppFontChoice.palatino => 'Palatino',
      AppFontChoice.georgia => 'Georgia',
      AppFontChoice.timesNewRoman => 'Times New Roman',
      AppFontChoice.verdana => 'Verdana',
      AppFontChoice.trebuchetMs => 'Trebuchet MS',
      AppFontChoice.gillSans => 'Gill Sans',
      AppFontChoice.didot => 'Didot',
      AppFontChoice.americanTypewriter => 'American Typewriter',
      AppFontChoice.menlo => 'Menlo',
      AppFontChoice.courierNew => 'Courier New',
      AppFontChoice.custom => _platformFontFamily(),
      AppFontChoice.noteworthy => 'Noteworthy',
      AppFontChoice.markerFelt => 'Marker Felt',
      AppFontChoice.roboto => 'Roboto',
      AppFontChoice.notoSans => 'Noto Sans',
      AppFontChoice.notoSansCjk => 'Noto Sans CJK SC',
      AppFontChoice.lineSeedJp => 'LINE Seed Sans JP',
      _ => googleFamily!.replaceAll(' ', ''),
    };
  }

  List<String> get fontFamilyFallback {
    return switch (this) {
      AppFontChoice.system => _platformFontFallback(),
      AppFontChoice.apple => const [
        'PingFang SC',
        'PingFang TC',
        'Hiragino Sans',
        'Helvetica Neue',
        'Arial',
      ],
      AppFontChoice.pingFang => const [
        'PingFang HK',
        'PingFang TC',
        'Hiragino Sans',
        'Helvetica Neue',
        'Arial',
      ],
      AppFontChoice.pingFangHk => const [
        'PingFang TC',
        'PingFang SC',
        'Hiragino Sans',
        'Helvetica Neue',
        'Arial',
      ],
      AppFontChoice.pingFangTw => const [
        'PingFang HK',
        'PingFang SC',
        'Hiragino Sans',
        'Helvetica Neue',
        'Arial',
      ],
      AppFontChoice.hiraginoSansJp => const [
        'Hiragino Sans GB',
        'PingFang SC',
        'PingFang TC',
        'Helvetica Neue',
        'Arial',
      ],
      AppFontChoice.customCjk => _platformFontFallback(),
      AppFontChoice.helvetica => const ['PingFang SC', 'PingFang TC', 'Arial'],
      AppFontChoice.avenirNext ||
      AppFontChoice.avenir ||
      AppFontChoice.futura ||
      AppFontChoice.optima ||
      AppFontChoice.palatino ||
      AppFontChoice.georgia ||
      AppFontChoice.timesNewRoman ||
      AppFontChoice.verdana ||
      AppFontChoice.trebuchetMs ||
      AppFontChoice.gillSans ||
      AppFontChoice.didot ||
      AppFontChoice.americanTypewriter ||
      AppFontChoice.menlo ||
      AppFontChoice.courierNew ||
      AppFontChoice.custom ||
      AppFontChoice.noteworthy ||
      AppFontChoice.markerFelt => const [
        'PingFang SC',
        'PingFang HK',
        'PingFang TC',
        'Hiragino Sans',
        'Arial',
      ],
      AppFontChoice.roboto => const [
        'Noto Sans CJK SC',
        'Noto Sans CJK TC',
        'Noto Sans',
        'sans-serif',
      ],
      AppFontChoice.notoSans => const [
        'Noto Sans CJK SC',
        'Noto Sans CJK TC',
        'Arial',
      ],
      AppFontChoice.notoSansCjk => const [
        'Noto Sans CJK TC',
        'Noto Sans',
        'Arial',
      ],
      AppFontChoice.lineSeedJp => const [
        'LINE Seed Sans JP',
        'LINE Seed JP',
        'Hiragino Sans',
        'PingFang SC',
        'PingFang TC',
        'Arial',
      ],
      AppFontChoice.googleNotoSansSc => const [
        'PingFang SC',
        'PingFang TC',
        'Hiragino Sans',
        'Arial',
      ],
      AppFontChoice.googleNotoSansHk => const [
        'PingFang HK',
        'PingFang TC',
        'PingFang SC',
        'Arial',
      ],
      AppFontChoice.googleNotoSansTc => const [
        'PingFang TC',
        'PingFang HK',
        'PingFang SC',
        'Arial',
      ],
      AppFontChoice.googleNotoSansJp => const [
        'Hiragino Sans',
        'PingFang SC',
        'Arial',
      ],
      AppFontChoice.googleLxgwWenKaiTc => const [
        'PingFang TC',
        'PingFang SC',
        'Hiragino Sans',
        'Arial',
      ],
      AppFontChoice.googleZcoolXiaoWei => const [
        'PingFang SC',
        'PingFang TC',
        'Arial',
      ],
      _ => const ['PingFang SC', 'PingFang TC', 'Hiragino Sans', 'Arial'],
    };
  }

  List<String> effectiveFallback(
    AppFontChoice cjkFallback, [
    TextStyle? base,
    String? customCjkFamily,
  ]) {
    if (isCjk) {
      final ownGoogleFallback = isGoogleFont
          ? _googleFamiliesForStyle(base)
          : const <String>[];
      return _dedupe([
        ...ownGoogleFallback,
        ...fontFamilyFallback,
        ..._platformFontFallback(),
      ]);
    }
    final customCjk = customCjkFamily?.trim();
    if (cjkFallback.isCustom) {
      return _dedupe([
        if (customCjk != null && customCjk.isNotEmpty) customCjk,
        if (customCjk == null || customCjk.isEmpty)
          ...AppFontChoice.pingFang.familiesForStyle(base),
        ..._platformFontFallback(),
      ]);
    }
    return _dedupe([
      ...cjkFallback.familiesForStyle(base),
      ..._platformFontFallback(),
    ]);
  }

  TextTheme applyTextTheme(
    TextTheme textTheme, {
    required AppFontChoice cjkFallback,
    String? customPrimaryFamily,
    String? customCjkFamily,
  }) {
    return textTheme.copyWith(
      displayLarge: _applyNullableStyle(
        textTheme.displayLarge,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      displayMedium: _applyNullableStyle(
        textTheme.displayMedium,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      displaySmall: _applyNullableStyle(
        textTheme.displaySmall,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      headlineLarge: _applyNullableStyle(
        textTheme.headlineLarge,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      headlineMedium: _applyNullableStyle(
        textTheme.headlineMedium,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      headlineSmall: _applyNullableStyle(
        textTheme.headlineSmall,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      titleLarge: _applyNullableStyle(
        textTheme.titleLarge,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      titleMedium: _applyNullableStyle(
        textTheme.titleMedium,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      titleSmall: _applyNullableStyle(
        textTheme.titleSmall,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      bodyLarge: _applyNullableStyle(
        textTheme.bodyLarge,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      bodyMedium: _applyNullableStyle(
        textTheme.bodyMedium,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      bodySmall: _applyNullableStyle(
        textTheme.bodySmall,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      labelLarge: _applyNullableStyle(
        textTheme.labelLarge,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      labelMedium: _applyNullableStyle(
        textTheme.labelMedium,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
      labelSmall: _applyNullableStyle(
        textTheme.labelSmall,
        cjkFallback,
        customPrimaryFamily,
        customCjkFamily,
      ),
    );
  }

  TextStyle previewStyle(TextStyle base) {
    return applyTextStyle(base, cjkFallback: this);
  }

  TextStyle applyTextStyle(
    TextStyle base, {
    required AppFontChoice cjkFallback,
    String? customPrimaryFamily,
    String? customCjkFamily,
  }) {
    final customPrimary = customPrimaryFamily?.trim();
    final withPrimary =
        isCustom && customPrimary != null && customPrimary.isNotEmpty
        ? base.copyWith(fontFamily: customPrimary)
        : isGoogleFont
        ? GoogleFonts.getFont(googleFamily!, textStyle: base)
        : base.copyWith(fontFamily: fontFamily);
    return withPrimary.copyWith(
      fontFamilyFallback: effectiveFallback(cjkFallback, base, customCjkFamily),
    );
  }

  TextStyle? _applyNullableStyle(
    TextStyle? style,
    AppFontChoice cjkFallback,
    String? customPrimaryFamily,
    String? customCjkFamily,
  ) {
    if (style == null) return null;
    return applyTextStyle(
      style,
      cjkFallback: cjkFallback,
      customPrimaryFamily: customPrimaryFamily,
      customCjkFamily: customCjkFamily,
    );
  }

  List<String> familiesForStyle(TextStyle? base) {
    if (isGoogleFont) {
      return _dedupe([..._googleFamiliesForStyle(base), ...fontFamilyFallback]);
    }
    return _dedupe([fontFamily, ...fontFamilyFallback]);
  }

  List<String> _googleFamiliesForStyle(TextStyle? base) {
    final family = googleFamily;
    if (family == null) return const <String>[];
    final style = GoogleFonts.getFont(
      family,
      textStyle: base ?? const TextStyle(),
    );
    return [
      if (style.fontFamily != null) style.fontFamily!,
      ...?style.fontFamilyFallback,
    ];
  }

  static List<String> _dedupe(List<String> values) {
    final seen = <String>{};
    return [
      for (final value in values)
        if (value.isNotEmpty && seen.add(value)) value,
    ];
  }

  static String _platformFontFamily() {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => '.AppleSystemUIFont',
      TargetPlatform.android => 'Roboto',
      _ => 'system-ui',
    };
  }

  static List<String> _platformFontFallback() {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        'PingFang SC',
        'PingFang TC',
        'Hiragino Sans',
        'Helvetica Neue',
        'Arial',
      ],
      TargetPlatform.android => const [
        'Noto Sans CJK SC',
        'Noto Sans CJK TC',
        'Noto Sans',
        'sans-serif',
      ],
      _ => const ['Noto Sans CJK SC', 'Noto Sans', 'Arial'],
    };
  }
}

List<String> dedupeFontFamilies(Iterable<String> values) {
  final seen = <String>{};
  return [
    for (final value in values)
      if (value.trim().isNotEmpty && seen.add(value.trim())) value.trim(),
  ];
}

const googleFontFamilyStoragePrefix = 'google:';

String encodeGoogleFontFamily(String family) =>
    '$googleFontFamilyStoragePrefix$family';

String? decodeGoogleFontFamily(String value) {
  final trimmed = value.trim();
  if (!trimmed.startsWith(googleFontFamilyStoragePrefix)) return null;
  final family = trimmed.substring(googleFontFamilyStoragePrefix.length).trim();
  return family.isEmpty ? null : family;
}

String displayStoredFontFamily(String value) =>
    decodeGoogleFontFamily(value) ?? value.trim();

enum AppMonospaceFontChoice {
  system(AppStringKeys.themeSystemMonospace, appMonospaceFontPreviewText),
  sfMono('SF Mono', appMonospaceFontPreviewText),
  menlo('Menlo', appMonospaceFontPreviewText),
  monaco('Monaco', appMonospaceFontPreviewText),
  courierNew('Courier New', appMonospaceFontPreviewText),
  googleRobotoMono(
    'Roboto Mono',
    appMonospaceFontPreviewText,
    googleFamily: 'Roboto Mono',
  ),
  googleSourceCodePro(
    'Source Code Pro',
    appMonospaceFontPreviewText,
    googleFamily: 'Source Code Pro',
  ),
  googleJetBrainsMono(
    'JetBrains Mono',
    appMonospaceFontPreviewText,
    googleFamily: 'JetBrains Mono',
  ),
  custom('Custom Font', appMonospaceFontPreviewText);

  const AppMonospaceFontChoice(
    this.label,
    this.previewText, {
    this.googleFamily,
  });

  final String label;
  final String previewText;
  final String? googleFamily;

  bool get isGoogleFont => googleFamily != null;
  bool get isCustom => this == AppMonospaceFontChoice.custom;

  String get fontFamily {
    return switch (this) {
      AppMonospaceFontChoice.system => _platformMonospaceFontFamily(),
      AppMonospaceFontChoice.sfMono => 'SF Mono',
      AppMonospaceFontChoice.menlo => 'Menlo',
      AppMonospaceFontChoice.monaco => 'Monaco',
      AppMonospaceFontChoice.courierNew => 'Courier New',
      AppMonospaceFontChoice.custom => _platformMonospaceFontFamily(),
      _ => googleFamily!.replaceAll(' ', ''),
    };
  }

  TextStyle applyTextStyle(TextStyle base, {String? customFamily}) {
    final custom = customFamily?.trim();
    final customGoogleFamily = custom == null
        ? null
        : decodeGoogleFontFamily(custom);
    final withFamily = isCustom && customGoogleFamily != null
        ? GoogleFonts.getFont(customGoogleFamily, textStyle: base)
        : isCustom && custom != null && custom.isNotEmpty
        ? base.copyWith(fontFamily: custom)
        : isGoogleFont
        ? GoogleFonts.getFont(googleFamily!, textStyle: base)
        : base.copyWith(fontFamily: fontFamily);
    final selectedCustomFamily = customGoogleFamily ?? custom;
    return withFamily.copyWith(
      fontFamilyFallback: _dedupe([
        if (isCustom &&
            selectedCustomFamily != null &&
            selectedCustomFamily.isNotEmpty)
          selectedCustomFamily,
        fontFamily,
        // Emoji fonts also cover ASCII digits for keycaps. Try real code
        // faces first when the selected family is missing on this device.
        ..._platformMonospaceFontFallback(),
        ?base.fontFamily,
        ...?withFamily.fontFamilyFallback,
        ...AppFontChoice._platformFontFallback(),
      ]),
    );
  }

  static List<String> _dedupe(List<String> values) {
    final seen = <String>{};
    return [
      for (final value in values)
        if (value.isNotEmpty && seen.add(value)) value,
    ];
  }

  static String _platformMonospaceFontFamily() {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'Menlo',
      TargetPlatform.windows => 'Consolas',
      TargetPlatform.android => 'monospace',
      _ => 'monospace',
    };
  }

  static List<String> _platformMonospaceFontFallback() {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        'SF Mono',
        'Menlo',
        'Monaco',
        'Courier New',
      ],
      TargetPlatform.android => const [
        'monospace',
        'Roboto Mono',
        'Noto Sans Mono',
      ],
      TargetPlatform.windows => const ['Consolas', 'Courier New'],
      _ => const ['monospace', 'Courier New'],
    };
  }
}

class ThemeController extends ChangeNotifier {
  static const _displayInstallKey = 'navo.display.installation.v1';
  static const _displayKeys = {
    _groupAvatarCircleKey,
    _hideSidebarPhoneKey,
    _memberTagsKey,
    _groupImageMessagesKey,
    _chatPremiumNameColorsKey,
    _chatPremiumEmojiStatusKey,
    _messageMetaIndicatorsKey,
    _premiumNameColorsKey,
    _premiumEmojiStatusKey,
    _unreadBadgeModeKey,
    _unreadBadgeOverflowModeKey,
  };

  /// A restored preferences file can outlive an installation. Keep existing
  /// choices on upgrade, and never use an executable's update date as evidence
  /// of an uninstall.
  static Future<void> prepareDisplayPreferences(SharedPreferences prefs) async {
    try {
      if (Platform.isWindows) {
        final directory = File(Platform.resolvedExecutable).parent;
        final marker = File.fromUri(directory.uri.resolve('navo.install'));
        if (!await marker.exists()) return;
        final stamp = (await marker.readAsString()).trim();
        if (!RegExp(r'^\d{14}$').hasMatch(stamp)) return;
        await applyDisplayInstallation(prefs, stamp, freshInstall: true);
      } else if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
        final info = await PackageInfo.fromPlatform();
        final installed = info.installTime;
        // A non-sandboxed Mac build falls back to the bundle modification time.
        if (installed == null ||
            (Platform.isMacOS && installed == info.updateTime)) {
          return;
        }
        await applyDisplayInstallation(
          prefs,
          installed.millisecondsSinceEpoch.toString(),
        );
      }
    } catch (_) {
      // Missing install metadata must not block launch or erase user choices.
    }
  }

  @visibleForTesting
  static Future<void> applyDisplayInstallation(
    SharedPreferences prefs,
    String stamp, {
    bool freshInstall = false,
  }) async {
    final previous = prefs.getString(_displayInstallKey);
    if (previous == stamp) return;
    // The first upgrade from a version without a marker just sets a baseline.
    if (previous != null || freshInstall) {
      final removed = await Future.wait(
        _displayKeys.where(prefs.containsKey).map(prefs.remove),
      );
      if (removed.contains(false)) return;
    }
    await prefs.setString(_displayInstallKey, stamp);
  }

  ThemeController(this._prefs) {
    _mode = AppearanceMode.values.firstWhere(
      (m) => m.name == _prefs.getString(_modeKey),
      orElse: () => AppearanceMode.system,
    );
    _brandColor = Color(
      _prefs.getInt(_brandKey) ?? (0xFF000000 | AppTheme.defaultBrand),
    );
    _fontChoice = AppFontChoice.values.firstWhere(
      (m) => m.name == _prefs.getString(_fontChoiceKey),
      orElse: () => AppFontChoice.system,
    );
    _cjkFontChoice = AppFontChoice.cjkOptions.firstWhere(
      (m) => m.name == _prefs.getString(_cjkFontChoiceKey),
      orElse: () => AppFontChoice.pingFang,
    );
    _customPrimaryFontFamily =
        _prefs.getString(_customPrimaryFontFamilyKey)?.trim() ?? '';
    _customCjkFontFamily =
        _prefs.getString(_customCjkFontFamilyKey)?.trim() ?? '';
    _monospaceFontChoice = AppMonospaceFontChoice.values.firstWhere(
      (m) => m.name == _prefs.getString(_monospaceFontChoiceKey),
      orElse: () => AppMonospaceFontChoice.menlo,
    );
    _customMonospaceFontFamily =
        _prefs.getString(_customMonospaceFontFamilyKey)?.trim() ?? '';
    final emojiFontKey = _normalizeEmojiFontKey(
      _prefs.getString(_emojiFontChoiceKey),
    );
    _emojiFontChoice = EmojiFontChoice(
      key: emojiFontKey,
      label: emojiFontKey == EmojiFontChoice.system.key
          ? EmojiFontChoice.system.label
          : _prefs.getString(_emojiFontLabelKey) ?? emojiFontKey,
      license: _prefs.getString(_emojiFontLicenseKey),
    );
    _fontFallbackChain = dedupeFontFamilies(
      _prefs.getStringList(_fontFallbackChainKey) ?? const <String>[],
    );
    unawaited(_normalizeStoredPlatformFontFamilies());
    _fontScale = _prefs.getDouble(_fontKey) ?? 1.0;
    _interfaceScale = _prefs.getDouble(_interfaceScaleKey) ?? 1.0;
    _chatFontScale = (_prefs.getDouble(_chatFontScaleKey) ?? 1.0).clamp(
      minChatFontScale,
      maxChatFontScale,
    );
    _circularGroupAvatars = _prefs.getBool(_groupAvatarCircleKey) ?? false;
    _chatFolderTabsPlacement = ChatFolderTabsPlacement.fromName(
      _prefs.getString(_chatFolderTabsPlacementKey),
    );
    _hideSidebarPhone = _prefs.getBool(_hideSidebarPhoneKey) ?? false;
    _archiveCollapsed = _prefs.getBool(_archiveCollapsedKey) ?? true;
    _hideArchivedChats = _prefs.getBool(_hideArchivedChatsKey) ?? false;
    _hideDeletedAccounts = _prefs.getBool(_hideDeletedAccountsKey) ?? true;
    _showMemberTags = _prefs.getBool(_memberTagsKey) ?? true;
    _showPremiumNameColors = _prefs.getBool(_premiumNameColorsKey) ?? true;
    _showPremiumEmojiStatus = _prefs.getBool(_premiumEmojiStatusKey) ?? true;
    _showChatPremiumNameColors =
        _prefs.getBool(_chatPremiumNameColorsKey) ?? true;
    _showChatPremiumEmojiStatus =
        _prefs.getBool(_chatPremiumEmojiStatusKey) ?? true;
    _showMessageMetaIndicators =
        _prefs.getBool(_messageMetaIndicatorsKey) ?? true;
    _openChatsAtLatest = _prefs.getBool(_openChatsAtLatestKey) ?? false;
    _enterToSend = _prefs.getBool(_enterToSendKey) ?? false;
    _groupImageMessages = _prefs.getBool(_groupImageMessagesKey) ?? true;
    _bottomShortcuts = _loadBottomShortcuts();
    _unreadBadgeMode = UnreadBadgeMode.values.firstWhere(
      (m) => m.name == _prefs.getString(_unreadBadgeModeKey),
      orElse: () => UnreadBadgeMode.chats,
    );
    _unreadBadgeOverflowMode = UnreadBadgeOverflowMode.values.firstWhere(
      (m) => m.name == _prefs.getString(_unreadBadgeOverflowModeKey),
      orElse: () => UnreadBadgeOverflowMode.exact,
    );
    _chatWallpaperId =
        _prefs.getString(_chatWallpaperIdKey) ?? ChatWallpapers.defaultId;
    _wallpaperSource = WallpaperSource.fromName(
      _prefs.getString(_wallpaperSourceKey),
    );
    _tdBackgroundId = _readPersistedInt(_tdBackgroundIdKey);
    _tdDocumentFileId = _readPersistedInt(_tdDocumentFileIdKey);
    _tdBackgroundName = _prefs.getString(_tdBackgroundNameKey) ?? '';
    _customWallpaperPath = _prefs.getString(_customWallpaperPathKey) ?? '';
    _wallpaperFillColors =
        _prefs.getStringList(_wallpaperFillColorsKey) ?? const <String>[];
    _wallpaperIsPattern = _prefs.getBool(_wallpaperIsPatternKey) ?? false;
    _wallpaperBlur = _prefs.getBool(_wallpaperBlurKey) ?? false;
    _wallpaperIntensity = _prefs.getInt(_wallpaperIntensityKey) ?? 50;
    _wallpaperIsInverted = _prefs.getBool(_wallpaperIsInvertedKey) ?? false;
    _wallpaperIsMoving = _prefs.getBool(_wallpaperIsMovingKey) ?? false;
    _wallpaperRotationAngle = _prefs.getInt(_wallpaperRotationAngleKey) ?? 0;
    // If a custom/td path is missing on disk, try re-download later via file id;
    // only fall back to builtin when there is nothing to restore.
    if (_wallpaperSource == WallpaperSource.customLocal &&
        (_customWallpaperPath.isEmpty ||
            !File(_customWallpaperPath).existsSync())) {
      _wallpaperSource = WallpaperSource.builtin;
    } else if (_wallpaperSource == WallpaperSource.tdBackground &&
        (_customWallpaperPath.isEmpty ||
            !File(_customWallpaperPath).existsSync()) &&
        _tdDocumentFileId <= 0 &&
        _wallpaperFillColors.isEmpty) {
      _wallpaperSource = WallpaperSource.builtin;
    }
    _glassStrength = _loadGlassStrength();
    _loadGlassStyle();
    AppTheme.applyBrand(_brandColor); // before the first MaterialApp build
  }

  /// Legacy 0–100 value kept for non-glass backdrop/bubble compatibility.
  /// New installs start at the standard preset's value.
  int _loadGlassStrength() {
    final storedInt = _prefs.getInt(_glassStrengthKey);
    if (storedInt != null) return storedInt.clamp(0, 100);
    final stored = _prefs.getString(_glassQualityKey);
    if (stored != null) {
      return switch (stored) {
        'off' => 0,
        'low' => 45,
        'high' => 100,
        _ => (int.tryParse(stored) ?? 0).clamp(0, 100),
      };
    }
    // 更旧的 reduceTransparency bool → 关闭。
    if (_prefs.getBool(_reduceTransparencyKey) ?? false) return 0;
    return 70;
  }

  void _loadGlassStyle() {
    _glassPerformanceMode = GlassPerformanceMode.decode(
      _prefs.get(_glassPerformanceModeKey),
    );
    _glassTint = decodeGlassTint(
      tint: _prefs.get(_glassTintKey),
      preset: _prefs.get(_glassPresetKey),
      strength: _prefs.get(_glassStrengthKey),
      quality: _prefs.get(_glassQualityKey),
      reduceTransparency: _prefs.getBool(_reduceTransparencyKey) ?? false,
    );
    if (_prefs.get(_glassTintKey) != _glassTint) {
      unawaited(_prefs.setInt(_glassTintKey, _glassTint));
    }
    // Advanced liquid-glass tuning was removed in v3. Clear its persisted
    // values once; presets are now the only source of renderer parameters.
    for (final key in _legacyGlassAdvancedKeys) {
      unawaited(_prefs.remove(key));
    }
  }

  int _readPersistedInt(String key) {
    final value = _prefs.get(key);
    if (value is int) return value;
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  static const _modeKey = 'appearanceMode';
  static const _brandKey = 'brandColor';
  static const _fontChoiceKey = 'fontChoice';
  static const _cjkFontChoiceKey = 'cjkFontChoice';
  static const _customPrimaryFontFamilyKey = 'customPrimaryFontFamily';
  static const _customCjkFontFamilyKey = 'customCjkFontFamily';
  static const _monospaceFontChoiceKey = 'monospaceFontChoice';
  static const _customMonospaceFontFamilyKey = 'customMonospaceFontFamily';
  static const _emojiFontChoiceKey = 'emojiFontChoice';
  static const _emojiFontLabelKey = 'emojiFontLabel';
  static const _emojiFontLicenseKey = 'emojiFontLicense';
  static const _fontFallbackChainKey = 'fontFallbackChain';
  static const _fontKey = 'fontScale';
  static const _interfaceScaleKey = 'interfaceScale';
  static const _chatFontScaleKey = 'chatFontScale';
  static const _groupAvatarCircleKey = 'circularGroupAvatars';
  static const _chatFolderTabsPlacementKey = 'chatFolderTabsPlacement';
  static const _hideSidebarPhoneKey = 'hideSidebarPhone';
  static const _archiveCollapsedKey = 'archiveCollapsed';
  static const _hideArchivedChatsKey = 'hideArchivedChats';
  static const _hideDeletedAccountsKey = 'hideDeletedAccounts';
  static const _memberTagsKey = 'showMemberTags';
  static const _premiumNameColorsKey = 'showPremiumNameColors';
  static const _premiumEmojiStatusKey = 'showPremiumEmojiStatus';
  static const _chatPremiumNameColorsKey = 'showChatPremiumNameColors';
  static const _chatPremiumEmojiStatusKey = 'showChatPremiumEmojiStatus';
  static const _messageMetaIndicatorsKey = 'showMessageMetaIndicators';
  static const _openChatsAtLatestKey = 'openChatsAtLatest';
  static const _enterToSendKey = 'enterToSend';
  static const _groupImageMessagesKey = 'groupImageMessages';
  static const _wideShortcutsKey = 'navo.wideShortcuts.v1';
  static const _bottomShortcutsKey = 'bottomShortcuts';
  static const _showChannelsTabKey = 'showChannelsTab';
  static const _showContactsTabKey = 'showContactsTab';
  static const _showMomentsTabKey = 'showMomentsTab';
  static const _unreadBadgeModeKey = 'unreadBadgeMode';
  static const _unreadBadgeOverflowModeKey = 'unreadBadgeOverflowMode';
  static const _chatWallpaperIdKey = 'chatWallpaperId';
  static const _wallpaperSourceKey = 'wallpaperSource';
  static const _tdBackgroundIdKey = 'tdBackgroundId';
  static const _tdDocumentFileIdKey = 'tdDocumentFileId';
  static const _tdBackgroundNameKey = 'tdBackgroundName';
  static const _customWallpaperPathKey = 'customWallpaperPath';
  static const _wallpaperFillColorsKey = 'wallpaperFillColors';
  static const _wallpaperIsPatternKey = 'wallpaperIsPattern';
  static const _wallpaperBlurKey = 'wallpaperBlur';
  static const _wallpaperIntensityKey = 'wallpaperIntensity';
  static const _wallpaperIsInvertedKey = 'wallpaperIsInverted';
  static const _wallpaperIsMovingKey = 'wallpaperIsMoving';
  static const _wallpaperRotationAngleKey = 'wallpaperRotationAngle';
  static const _reduceTransparencyKey = 'reduceTransparency';
  static const _glassQualityKey = 'glassQuality';
  static const _glassStrengthKey = 'glassStrength';
  static const _glassPresetKey = 'glassPreset.v2';
  static const _glassTintKey = 'glassTint.v1';
  static const _glassPerformanceModeKey = 'glassPerformanceMode.v1';
  static const _legacyGlassAdvancedKeys = <String>[
    'glassAdvanced.v2',
    'glassGlow.v2',
    'glassOpacity.v2',
    'glassBlurScale.v2',
    'glassThicknessScale.v2',
    'glassRefraction.v2',
    'glassChromatic.v2',
    'glassLight.v2',
    'glassAmbient.v2',
    'glassSaturation.v2',
    'glassShadow.v2',
    'glassSurfaceOpacity.v1',
    'glass.adaptive.quality.v1',
  ];

  static const double minFontScale = 0.8;
  static const double maxFontScale = 1.4;
  static const double minInterfaceScale = 0.66;
  static const double maxInterfaceScale = 1.50;
  static const double minChatFontScale = 0.8;
  static const double maxChatFontScale = 1.4;

  final SharedPreferences _prefs;
  late AppearanceMode _mode;
  late Color _brandColor;
  late AppFontChoice _fontChoice;
  late AppFontChoice _cjkFontChoice;
  late String _customPrimaryFontFamily;
  late String _customCjkFontFamily;
  late AppMonospaceFontChoice _monospaceFontChoice;
  late String _customMonospaceFontFamily;
  late EmojiFontChoice _emojiFontChoice;
  late List<String> _fontFallbackChain;
  late double _fontScale;
  late double _interfaceScale;
  late double _chatFontScale;
  late bool _circularGroupAvatars;
  ChatFolderTabsPlacement _chatFolderTabsPlacement =
      ChatFolderTabsPlacement.side;
  late bool _hideSidebarPhone;
  bool _archiveCollapsed = true;
  bool _hideArchivedChats = false;
  bool _hideDeletedAccounts = true;
  late bool _showMemberTags;
  late bool _showPremiumNameColors;
  late bool _showPremiumEmojiStatus;
  late bool _showChatPremiumNameColors;
  late bool _showChatPremiumEmojiStatus;
  late bool _showMessageMetaIndicators;
  bool _openChatsAtLatest = false;
  bool _enterToSend = false;
  late bool _groupImageMessages;
  List<String> _bottomShortcuts = List<String>.from(
    BottomTabIds.defaultShortcuts,
  );
  late UnreadBadgeMode _unreadBadgeMode;
  late UnreadBadgeOverflowMode _unreadBadgeOverflowMode;
  late String _chatWallpaperId;
  WallpaperSource _wallpaperSource = WallpaperSource.builtin;
  int _tdBackgroundId = 0;
  int _tdDocumentFileId = 0;
  String _tdBackgroundName = '';
  String _customWallpaperPath = '';
  List<String> _wallpaperFillColors = const [];
  bool _wallpaperIsPattern = false;
  bool _wallpaperBlur = false;
  int _wallpaperIntensity = 50;
  bool _wallpaperIsInverted = false;
  bool _wallpaperIsMoving = false;
  int _wallpaperRotationAngle = 0;
  // Default (not `late`) so hot reload of an existing controller stays safe.
  int _glassStrength = 70;
  int _glassTint = 50;
  GlassPerformanceMode _glassPerformanceMode = GlassPerformanceMode.auto;
  Timer? _glassTintSave;

  AppearanceMode get mode => _mode;
  ThemeMode get themeMode => _mode.themeMode;
  Color get brandColor => _brandColor;
  AppFontChoice get fontChoice => _fontChoice;
  AppFontChoice get cjkFontChoice => _cjkFontChoice;
  String get customPrimaryFontFamily => _customPrimaryFontFamily;
  String get customCjkFontFamily => _customCjkFontFamily;
  AppMonospaceFontChoice get monospaceFontChoice => _monospaceFontChoice;
  String get customMonospaceFontFamily => _customMonospaceFontFamily;
  EmojiFontChoice get emojiFontChoice => _emojiFontChoice;
  List<String> get fontFallbackChain => List.unmodifiable(_fontFallbackChain);
  bool get usesCustomFontFallbackChain => _fontFallbackChain.isNotEmpty;
  String get effectivePrimaryFontLabel =>
      _fontChoice.isCustom && _customPrimaryFontFamily.isNotEmpty
      ? _customPrimaryFontFamily
      : AppStrings.t(_fontChoice.label);
  String get effectiveCjkFontLabel =>
      _cjkFontChoice.isCustom && _customCjkFontFamily.isNotEmpty
      ? _customCjkFontFamily
      : AppStrings.t(_cjkFontChoice.label);
  String get effectiveMonospaceFontLabel =>
      _monospaceFontChoice.isCustom && _customMonospaceFontFamily.isNotEmpty
      ? displayStoredFontFamily(_customMonospaceFontFamily)
      : AppStrings.t(_monospaceFontChoice.label);
  String get effectiveFontChainLabel {
    if (_fontFallbackChain.isEmpty) {
      return AppStrings.t(AppStringKeys.groupManagementNotSet);
    }
    if (_fontFallbackChain.length == 1) return _fontFallbackChain.first;
    final head = _fontFallbackChain.take(2).join(' / ');
    return _fontFallbackChain.length > 2
        ? '$head / +${_fontFallbackChain.length - 2}'
        : head;
  }

  bool get circularGroupAvatars => _circularGroupAvatars;
  ChatFolderTabsPlacement get chatFolderTabsPlacement =>
      _chatFolderTabsPlacement;
  bool get hideSidebarPhone => _hideSidebarPhone;
  // Separate from the server-side view_as_topics and the group opening mode.
  bool topicRailVertical(int slot, int chatId, {required bool fallback}) =>
      _prefs.getBool('topicRail.vertical.$slot.$chatId') ?? fallback;

  Future<bool> saveTopicRailVertical(int slot, int chatId, bool vertical) =>
      _prefs.setBool('topicRail.vertical.$slot.$chatId', vertical);

  bool get archiveCollapsed => _archiveCollapsed;
  set archiveCollapsed(bool value) {
    if (_archiveCollapsed == value) return;
    _archiveCollapsed = value;
    _prefs.setBool(_archiveCollapsedKey, value);
    notifyListeners();
  }

  bool get hideArchivedChats => _hideArchivedChats;
  bool get hideDeletedAccounts => _hideDeletedAccounts;
  bool get showMemberTags => _showMemberTags;
  bool get showPremiumNameColors => _showPremiumNameColors;
  bool get showPremiumEmojiStatus => _showPremiumEmojiStatus;
  bool get showChatPremiumNameColors => _showChatPremiumNameColors;
  bool get showChatPremiumEmojiStatus => _showChatPremiumEmojiStatus;
  bool get showMessageMetaIndicators => _showMessageMetaIndicators;
  bool get openChatsAtLatest => _openChatsAtLatest;
  bool get enterToSend => _enterToSend;
  bool get groupImageMessages => _groupImageMessages;

  /// Ordered bottom-bar shortcut destination ids (excludes messages).
  List<String> get bottomShortcuts => List.unmodifiable(_bottomShortcuts);

  /// Legacy derived flags — prefer [bottomShortcuts].
  bool get showChannelsTab => _bottomShortcuts.contains(BottomTabIds.channels);
  bool get showContactsTab => _bottomShortcuts.contains(BottomTabIds.contacts);
  bool get showMomentsTab => _bottomShortcuts.contains(BottomTabIds.moments);
  UnreadBadgeMode get unreadBadgeMode => _unreadBadgeMode;
  bool get unreadBadgeShowsChatCount =>
      _unreadBadgeMode == UnreadBadgeMode.chats;
  UnreadBadgeOverflowMode get unreadBadgeOverflowMode =>
      _unreadBadgeOverflowMode;
  bool get capUnreadBadgeAt99 =>
      _unreadBadgeOverflowMode == UnreadBadgeOverflowMode.capped;
  String get chatWallpaperId => _chatWallpaperId;
  WallpaperSource get wallpaperSource => _wallpaperSource;
  int get tdBackgroundId => _tdBackgroundId;
  int get tdDocumentFileId => _tdDocumentFileId;
  String get tdBackgroundName => _tdBackgroundName;
  bool conversationUsesThemeColors(int accountId, int chatId) =>
      _prefs.getBool('conversationThemeColors.$accountId.$chatId') ?? true;

  Future<void> setConversationThemeColors(
    int accountId,
    int chatId,
    bool value,
  ) async {
    await _prefs.setBool('conversationThemeColors.$accountId.$chatId', value);
    notifyListeners();
  }

  static String _conversationWallpaperKey(int accountId, int chatId) =>
      'conversationWallpaper.$accountId.$chatId';

  ({String path, bool blur, bool isMoving})? conversationWallpaper(
    int accountId,
    int chatId,
  ) {
    if (accountId <= 0) return null;
    final key = _conversationWallpaperKey(accountId, chatId);
    final values = _prefs.getStringList(key);
    if (values == null || values.length != 3 || values[0].isEmpty) return null;
    return (
      path: values[0],
      blur: values[1] == '1',
      isMoving: values[2] == '1',
    );
  }

  Future<void> setConversationWallpaper(
    int accountId,
    int chatId, {
    String? path,
    bool blur = false,
    bool isMoving = false,
  }) async {
    final key = _conversationWallpaperKey(accountId, chatId);
    if (path == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setStringList(key, [
        path,
        blur ? '1' : '0',
        isMoving ? '1' : '0',
      ]);
    }
    notifyListeners();
  }

  String get customWallpaperPath => _customWallpaperPath;
  List<int> get wallpaperFillColors => [
    for (final s in _wallpaperFillColors) int.tryParse(s) ?? 0,
  ];
  bool get wallpaperIsPattern => _wallpaperIsPattern;
  bool get wallpaperBlur => _wallpaperBlur;
  int get wallpaperIntensity => _wallpaperIntensity;
  bool get wallpaperIsInverted => _wallpaperIsInverted;
  bool get wallpaperIsMoving => _wallpaperIsMoving;
  int get wallpaperRotationAngle => _wallpaperRotationAngle;
  int get glassStrength => _glassStrength;

  /// 0–1 连续强度，驱动模糊 sigma / 高光 / 阴影。
  double get glassStrengthFactor => _glassStrength / 100.0;

  GlassPerformanceMode get glassPerformanceMode => _glassPerformanceMode;
  set glassPerformanceMode(GlassPerformanceMode value) {
    if (_glassPerformanceMode == value) return;
    _glassPerformanceMode = value;
    unawaited(_prefs.setString(_glassPerformanceModeKey, value.name));
    notifyListeners();
  }

  int get glassTint => _glassTint;
  GlassPreset get glassPreset => legacyGlassPresetForTint(_glassTint);
  GlassStyleSnapshot get glassStyle => GlassStyleSnapshot.forTint(
    _glassTint,
  ).copyWith(mode: _glassPerformanceMode);

  set glassTint(int value) {
    final next = normalizeGlassTint(value);
    if (_glassTint == next) return;
    _glassTint = next;
    _glassTintSave ??= Timer(const Duration(milliseconds: 200), flushGlassTint);
    notifyListeners();
  }

  void flushGlassTint() {
    _glassTintSave?.cancel();
    _glassTintSave = null;
    unawaited(_prefs.setInt(_glassTintKey, _glassTint));
  }

  @override
  void dispose() {
    flushGlassTint();
    super.dispose();
  }

  /// App-wide text scale factor, applied at the root via MediaQuery.textScaler.
  double get fontScale => _fontScale;
  double get interfaceScale => _interfaceScale;
  double get chatFontScale => _chatFontScale;
  double get rowHeight => AppMetric.listRowHeight;
  double get avatarSize => AppMetric.avatarSize;
  double get navHeaderHeight => AppMetric.navHeaderHeight;
  double scaled(double base) => base;
  List<String> effectiveFontFamilyChain([TextStyle? base]) {
    final textFamilies = _fontFallbackChain.isNotEmpty
        ? _fontFallbackChain
        : [AppFontChoice._platformFontFamily()];
    return dedupeFontFamilies([
      textFamilies.first,
      ..._emojiFontChoice.fontFamilies,
      ...textFamilies.skip(1),
      ...AppFontChoice._platformFontFallback(),
    ]);
  }

  TextStyle applyAppTextStyle(TextStyle base, {bool boldText = false}) {
    final families = effectiveFontFamilyChain(base);
    final weightedBase = boldText ? _applyBoldTextWeight(base) : base;
    if (families.isEmpty) return weightedBase;
    final first = families.first;
    final googleFamily = _googleFamilyFor(first);
    final withPrimary = googleFamily == null
        ? weightedBase.copyWith(fontFamily: first)
        : GoogleFonts.getFont(googleFamily, textStyle: weightedBase);
    return withPrimary.copyWith(
      fontFamilyFallback: dedupeFontFamilies([
        ..._emojiFontChoice.fontFamilies,
        ...?withPrimary.fontFamilyFallback,
        ...families.skip(1),
      ]),
    );
  }

  TextTheme applyAppTextTheme(TextTheme textTheme, {bool boldText = false}) {
    TextStyle? apply(TextStyle? style) =>
        style == null ? null : applyAppTextStyle(style, boldText: boldText);
    return textTheme.copyWith(
      displayLarge: apply(textTheme.displayLarge),
      displayMedium: apply(textTheme.displayMedium),
      displaySmall: apply(textTheme.displaySmall),
      headlineLarge: apply(textTheme.headlineLarge),
      headlineMedium: apply(textTheme.headlineMedium),
      headlineSmall: apply(textTheme.headlineSmall),
      titleLarge: apply(textTheme.titleLarge),
      titleMedium: apply(textTheme.titleMedium),
      titleSmall: apply(textTheme.titleSmall),
      bodyLarge: apply(textTheme.bodyLarge),
      bodyMedium: apply(textTheme.bodyMedium),
      bodySmall: apply(textTheme.bodySmall),
      labelLarge: apply(textTheme.labelLarge),
      labelMedium: apply(textTheme.labelMedium),
      labelSmall: apply(textTheme.labelSmall),
    );
  }

  TextStyle _applyBoldTextWeight(TextStyle style) {
    final current = style.fontWeight ?? FontWeight.w400;
    final next = switch (current) {
      FontWeight.w100 => FontWeight.w400,
      FontWeight.w200 => FontWeight.w500,
      FontWeight.w300 => FontWeight.w500,
      FontWeight.w400 => FontWeight.w600,
      FontWeight.w500 => FontWeight.w700,
      FontWeight.w600 => FontWeight.w800,
      _ => FontWeight.w900,
    };
    return style.copyWith(fontWeight: next);
  }

  TextStyle codeTextStyle(TextStyle base) => _monospaceFontChoice
      .applyTextStyle(base, customFamily: _customMonospaceFontFamily);

  static String? _googleFamilyFor(String family) {
    final storedGoogleFamily = decodeGoogleFontFamily(family);
    if (storedGoogleFamily != null) return storedGoogleFamily;
    for (final font in AppFontChoice.values) {
      if (font.googleFamily == family || font.fontFamily == family) {
        return font.googleFamily;
      }
    }
    for (final font in AppMonospaceFontChoice.values) {
      if (font.googleFamily == family || font.fontFamily == family) {
        return font.googleFamily;
      }
    }
    return null;
  }

  set mode(AppearanceMode value) {
    _mode = value;
    _prefs.setString(_modeKey, value.name);
    notifyListeners();
  }

  /// The app's accent / brand color. Persisted and applied app-wide.
  set brandColor(Color value) {
    _brandColor = value;
    _prefs.setInt(_brandKey, value.toARGB32());
    AppTheme.applyBrand(value);
    notifyListeners();
  }

  set fontChoice(AppFontChoice value) {
    _fontChoice = value;
    _prefs.setString(_fontChoiceKey, value.name);
    notifyListeners();
  }

  set cjkFontChoice(AppFontChoice value) {
    if (!value.isCjk) return;
    _cjkFontChoice = value;
    _prefs.setString(_cjkFontChoiceKey, value.name);
    notifyListeners();
  }

  set customPrimaryFontFamily(String value) {
    _customPrimaryFontFamily = value.trim();
    _prefs.setString(_customPrimaryFontFamilyKey, _customPrimaryFontFamily);
    notifyListeners();
  }

  set customCjkFontFamily(String value) {
    _customCjkFontFamily = value.trim();
    _prefs.setString(_customCjkFontFamilyKey, _customCjkFontFamily);
    notifyListeners();
  }

  set monospaceFontChoice(AppMonospaceFontChoice value) {
    _monospaceFontChoice = value;
    _prefs.setString(_monospaceFontChoiceKey, value.name);
    notifyListeners();
  }

  set customMonospaceFontFamily(String value) {
    _customMonospaceFontFamily = value.trim();
    _prefs.setString(_customMonospaceFontFamilyKey, _customMonospaceFontFamily);
    notifyListeners();
  }

  void useSystemEmojiFont() {
    _emojiFontChoice = EmojiFontChoice.system;
    _prefs.setString(_emojiFontChoiceKey, EmojiFontChoice.system.key);
    _prefs.remove(_emojiFontLabelKey);
    _prefs.remove(_emojiFontLicenseKey);
    notifyListeners();
  }

  Future<void> loadSelectedEmojiFontIfAvailable() async {
    final key = _emojiFontChoice.key;
    if (key == EmojiFontChoice.system.key) return;
    final family = await EmojiFontCatalog.shared.loadCached(key);
    if (family == null) return;
    _emojiFontChoice = EmojiFontChoice(
      key: key,
      label: _emojiFontChoice.label,
      license: _emojiFontChoice.license,
      fontFamily: family,
    );
    notifyListeners();
  }

  Future<void> setEmojiFont(EmojiFontManifestEntry entry) async {
    final family = await EmojiFontCatalog.shared.downloadAndLoad(entry);
    _emojiFontChoice = EmojiFontChoice(
      key: entry.key,
      label: entry.label,
      license: entry.license,
      fontFamily: family,
    );
    unawaited(_prefs.setString(_emojiFontChoiceKey, entry.key));
    unawaited(_prefs.setString(_emojiFontLabelKey, entry.label));
    unawaited(_prefs.setString(_emojiFontLicenseKey, entry.license));
    notifyListeners();
  }

  /// Apply an emoji font preference from a shared ThemePack (family name /
  /// catalog key only — binary fonts are re-downloaded when needed).
  Future<void> applySharedEmojiFont({
    required String key,
    String? label,
    String? license,
  }) async {
    final normalized = _normalizeEmojiFontKey(key);
    if (normalized == EmojiFontChoice.system.key) {
      useSystemEmojiFont();
      return;
    }
    final resolvedLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : normalized;
    _emojiFontChoice = EmojiFontChoice(
      key: normalized,
      label: resolvedLabel,
      license: license,
    );
    unawaited(_prefs.setString(_emojiFontChoiceKey, normalized));
    unawaited(_prefs.setString(_emojiFontLabelKey, resolvedLabel));
    if (license != null && license.isNotEmpty) {
      unawaited(_prefs.setString(_emojiFontLicenseKey, license));
    } else {
      unawaited(_prefs.remove(_emojiFontLicenseKey));
    }
    notifyListeners();

    final cached = await EmojiFontCatalog.shared.loadCached(normalized);
    if (cached != null) {
      _emojiFontChoice = EmojiFontChoice(
        key: normalized,
        label: resolvedLabel,
        license: license,
        fontFamily: cached,
      );
      notifyListeners();
      return;
    }
    try {
      final entries = await EmojiFontCatalog.shared.loadManifest();
      for (final entry in entries) {
        if (entry.key == normalized) {
          await setEmojiFont(entry);
          return;
        }
      }
    } catch (_) {
      // Keep the preference; font binary may load later.
    }
  }

  static String _normalizeEmojiFontKey(String? value) {
    return switch (value?.trim()) {
      null || '' || 'system' => EmojiFontChoice.system.key,
      'notoColor' => 'noto',
      'noto' => 'noto-mono',
      'blobmoji' => 'blobmoji',
      'fluent' => 'fluent',
      'fluentMono' => 'fluent-mono',
      'fluentFlat' => 'fluent-flat',
      'twemoji' => 'twemoji',
      'openMoji' => 'openmoji',
      'emojiTwo' => 'emojitwo',
      'tossFace' => 'tossface',
      final key => key,
    };
  }

  void setFontFallbackChain(List<String> value) {
    _fontFallbackChain = dedupeFontFamilies(value);
    _prefs.setStringList(_fontFallbackChainKey, _fontFallbackChain);
    notifyListeners();
  }

  Future<void> _normalizeStoredPlatformFontFamilies() async {
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    final beforePrimary = _customPrimaryFontFamily;
    final beforeCjk = _customCjkFontFamily;
    final beforeMono = _customMonospaceFontFamily;
    final beforeChain = [..._fontFallbackChain];
    final values = [beforePrimary, beforeCjk, beforeMono, ...beforeChain];
    final normalized = await SystemFontCatalog.normalizeFamilies(values);
    if (normalized.length != values.length) return;
    if (_customPrimaryFontFamily != beforePrimary ||
        _customCjkFontFamily != beforeCjk ||
        _customMonospaceFontFamily != beforeMono ||
        !listEquals(_fontFallbackChain, beforeChain)) {
      return;
    }

    final nextPrimary = normalized[0];
    final nextCjk = normalized[1];
    final nextMono = normalized[2];
    final nextChain = dedupeFontFamilies(normalized.skip(3));
    var changed = false;
    if (nextPrimary != _customPrimaryFontFamily) {
      _customPrimaryFontFamily = nextPrimary;
      unawaited(_prefs.setString(_customPrimaryFontFamilyKey, nextPrimary));
      changed = true;
    }
    if (nextCjk != _customCjkFontFamily) {
      _customCjkFontFamily = nextCjk;
      unawaited(_prefs.setString(_customCjkFontFamilyKey, nextCjk));
      changed = true;
    }
    if (nextMono != _customMonospaceFontFamily) {
      _customMonospaceFontFamily = nextMono;
      unawaited(_prefs.setString(_customMonospaceFontFamilyKey, nextMono));
      changed = true;
    }
    if (!listEquals(nextChain, _fontFallbackChain)) {
      _fontFallbackChain = nextChain;
      unawaited(_prefs.setStringList(_fontFallbackChainKey, nextChain));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void addFontToFallbackChain(String family) {
    setFontFallbackChain([..._fontFallbackChain, family]);
  }

  void removeFontFromFallbackChainAt(int index) {
    if (index < 0 || index >= _fontFallbackChain.length) return;
    final next = [..._fontFallbackChain]..removeAt(index);
    setFontFallbackChain(next);
  }

  void moveFontInFallbackChain(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _fontFallbackChain.length) return;
    final next = [..._fontFallbackChain];
    newIndex = newIndex.clamp(0, next.length - 1);
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    setFontFallbackChain(next);
  }

  set fontScale(double value) {
    _fontScale = value.clamp(minFontScale, maxFontScale);
    _prefs.setDouble(_fontKey, _fontScale);
    notifyListeners();
  }

  set interfaceScale(double value) {
    _interfaceScale = value.clamp(minInterfaceScale, maxInterfaceScale);
    _prefs.setDouble(_interfaceScaleKey, _interfaceScale);
    notifyListeners();
  }

  set chatFontScale(double value) {
    _chatFontScale = value.clamp(minChatFontScale, maxChatFontScale);
    _prefs.setDouble(_chatFontScaleKey, _chatFontScale);
    notifyListeners();
  }

  set circularGroupAvatars(bool value) {
    _circularGroupAvatars = value;
    _prefs.setBool(_groupAvatarCircleKey, value);
    notifyListeners();
  }

  set chatFolderTabsPlacement(ChatFolderTabsPlacement value) {
    if (_chatFolderTabsPlacement == value) return;
    _chatFolderTabsPlacement = value;
    _prefs.setString(_chatFolderTabsPlacementKey, value.name);
    notifyListeners();
  }

  set hideSidebarPhone(bool value) {
    _hideSidebarPhone = value;
    _prefs.setBool(_hideSidebarPhoneKey, value);
    notifyListeners();
  }

  set hideArchivedChats(bool value) {
    _hideArchivedChats = value;
    _prefs.setBool(_hideArchivedChatsKey, value);
    notifyListeners();
  }

  set hideDeletedAccounts(bool value) {
    if (_hideDeletedAccounts == value) return;
    _hideDeletedAccounts = value;
    _prefs.setBool(_hideDeletedAccountsKey, value);
    notifyListeners();
  }

  set showMemberTags(bool value) {
    _showMemberTags = value;
    _prefs.setBool(_memberTagsKey, value);
    notifyListeners();
  }

  set showPremiumNameColors(bool value) {
    _showPremiumNameColors = value;
    _prefs.setBool(_premiumNameColorsKey, value);
    notifyListeners();
  }

  set showPremiumEmojiStatus(bool value) {
    _showPremiumEmojiStatus = value;
    _prefs.setBool(_premiumEmojiStatusKey, value);
    notifyListeners();
  }

  set showChatPremiumNameColors(bool value) {
    _showChatPremiumNameColors = value;
    _prefs.setBool(_chatPremiumNameColorsKey, value);
    notifyListeners();
  }

  set showChatPremiumEmojiStatus(bool value) {
    _showChatPremiumEmojiStatus = value;
    _prefs.setBool(_chatPremiumEmojiStatusKey, value);
    notifyListeners();
  }

  set showMessageMetaIndicators(bool value) {
    _showMessageMetaIndicators = value;
    _prefs.setBool(_messageMetaIndicatorsKey, value);
    notifyListeners();
  }

  set openChatsAtLatest(bool value) {
    _openChatsAtLatest = value;
    _prefs.setBool(_openChatsAtLatestKey, value);
    notifyListeners();
  }

  set enterToSend(bool value) {
    _enterToSend = value;
    _prefs.setBool(_enterToSendKey, value);
    notifyListeners();
  }

  set groupImageMessages(bool value) {
    _groupImageMessages = value;
    _prefs.setBool(_groupImageMessagesKey, value);
    notifyListeners();
  }

  set chatWallpaperId(String value) {
    useBuiltinWallpaper(value);
  }

  void useBuiltinWallpaper(String id, {bool isMoving = false}) {
    final next = ChatWallpapers.all.any((w) => w.id == id)
        ? id
        : ChatWallpapers.defaultId;
    final changed =
        _chatWallpaperId != next || _wallpaperSource != WallpaperSource.builtin;
    _chatWallpaperId = next;
    _wallpaperSource = WallpaperSource.builtin;
    _tdBackgroundId = 0;
    _tdDocumentFileId = 0;
    _tdBackgroundName = '';
    _customWallpaperPath = '';
    _wallpaperFillColors = const [];
    _wallpaperIsPattern = false;
    _wallpaperBlur = false;
    _wallpaperIntensity = 50;
    _wallpaperIsInverted = false;
    _wallpaperIsMoving = isMoving;
    _wallpaperRotationAngle = 0;
    _prefs.setString(_chatWallpaperIdKey, _chatWallpaperId);
    _prefs.setString(_wallpaperSourceKey, _wallpaperSource.name);
    _prefs.setString(_tdBackgroundIdKey, '0');
    _prefs.setString(_tdDocumentFileIdKey, '0');
    _prefs.setString(_tdBackgroundNameKey, '');
    _prefs.setString(_customWallpaperPathKey, '');
    _prefs.setStringList(_wallpaperFillColorsKey, const []);
    _prefs.setBool(_wallpaperIsPatternKey, false);
    _prefs.setBool(_wallpaperBlurKey, false);
    _prefs.setInt(_wallpaperIntensityKey, 50);
    _prefs.setBool(_wallpaperIsInvertedKey, false);
    _prefs.setBool(_wallpaperIsMovingKey, isMoving);
    _prefs.setInt(_wallpaperRotationAngleKey, 0);
    if (changed) notifyListeners();
  }

  void useCustomWallpaper(
    String path, {
    bool blur = false,
    bool isMoving = false,
  }) {
    if (path.isEmpty) return;
    _wallpaperSource = WallpaperSource.customLocal;
    _customWallpaperPath = path;
    _wallpaperBlur = blur;
    _tdBackgroundId = 0;
    _tdDocumentFileId = 0;
    _tdBackgroundName = '';
    _wallpaperFillColors = const [];
    _wallpaperIsPattern = false;
    _wallpaperIntensity = 50;
    _wallpaperIsInverted = false;
    _wallpaperIsMoving = isMoving;
    _wallpaperRotationAngle = 0;
    _prefs.setString(_wallpaperSourceKey, _wallpaperSource.name);
    _prefs.setString(_customWallpaperPathKey, path);
    _prefs.setBool(_wallpaperBlurKey, blur);
    _prefs.setString(_tdBackgroundIdKey, '0');
    _prefs.setString(_tdDocumentFileIdKey, '0');
    _prefs.setString(_tdBackgroundNameKey, '');
    _prefs.setStringList(_wallpaperFillColorsKey, const []);
    _prefs.setBool(_wallpaperIsPatternKey, false);
    _prefs.setInt(_wallpaperIntensityKey, 50);
    _prefs.setBool(_wallpaperIsInvertedKey, false);
    _prefs.setBool(_wallpaperIsMovingKey, isMoving);
    _prefs.setInt(_wallpaperRotationAngleKey, 0);
    notifyListeners();
  }

  /// Resets to the default builtin wallpaper when the deleted wallpaper is
  /// the one currently applied (TDLib background or local custom path).
  void clearWallpaperIfMatching({int? tdId, String? localPath}) {
    final matchesTd =
        tdId != null &&
        tdId != 0 &&
        _wallpaperSource == WallpaperSource.tdBackground &&
        _tdBackgroundId == tdId;
    final matchesLocal =
        localPath != null &&
        localPath.isNotEmpty &&
        ((_wallpaperSource == WallpaperSource.customLocal &&
                _customWallpaperPath == localPath) ||
            (_wallpaperSource == WallpaperSource.tdBackground &&
                _customWallpaperPath == localPath));
    final matchesAnyCustomLocal =
        tdId == null &&
        localPath == null &&
        _wallpaperSource == WallpaperSource.customLocal;
    if (!matchesTd && !matchesLocal && !matchesAnyCustomLocal) return;
    useBuiltinWallpaper(ChatWallpapers.defaultId);
  }

  Future<void> useTdBackground(
    TdBackground background, {
    String? localPath,
    bool? blur,
    int? intensity,
    bool? isInverted,
    bool? isMoving,
    int? rotationAngle,
    List<int>? fillColors,
  }) async {
    var path = localPath ?? '';
    if (path.isEmpty || !File(path).existsSync()) {
      path = await BackgroundStore.materializeLocalFile(background) ?? '';
    }
    _wallpaperSource = WallpaperSource.tdBackground;
    _tdBackgroundId = background.id;
    _tdDocumentFileId = background.documentFileId ?? 0;
    _tdBackgroundName = background.name;
    _customWallpaperPath = path;
    _wallpaperFillColors = [
      for (final c in fillColors ?? background.fills) c.toString(),
    ];
    _wallpaperIsPattern = background.isPattern;
    _wallpaperBlur = blur ?? background.isBlurred;
    _wallpaperIntensity = (intensity ?? background.intensity).clamp(0, 100);
    _wallpaperIsInverted = isInverted ?? background.isInverted;
    _wallpaperIsMoving = isMoving ?? background.isMoving;
    _wallpaperRotationAngle = (rotationAngle ?? background.rotationAngle) % 360;
    _prefs.setString(_wallpaperSourceKey, _wallpaperSource.name);
    // Persist large TDLib ids as strings (SharedPreferences int can truncate).
    _prefs.setString(_tdBackgroundIdKey, _tdBackgroundId.toString());
    _prefs.setString(_tdDocumentFileIdKey, _tdDocumentFileId.toString());
    _prefs.setString(_tdBackgroundNameKey, _tdBackgroundName);
    _prefs.setString(_customWallpaperPathKey, _customWallpaperPath);
    _prefs.setStringList(_wallpaperFillColorsKey, _wallpaperFillColors);
    _prefs.setBool(_wallpaperIsPatternKey, _wallpaperIsPattern);
    _prefs.setBool(_wallpaperBlurKey, _wallpaperBlur);
    _prefs.setInt(_wallpaperIntensityKey, _wallpaperIntensity);
    _prefs.setBool(_wallpaperIsInvertedKey, _wallpaperIsInverted);
    _prefs.setBool(_wallpaperIsMovingKey, _wallpaperIsMoving);
    _prefs.setInt(_wallpaperRotationAngleKey, _wallpaperRotationAngle);
    notifyListeners();
  }

  /// Compatibility for old theme consumers; never changes bubble strength.
  set glassPreset(GlassPreset value) {
    glassTint = glassTintFromPreset(value);
    flushGlassTint();
  }

  set bottomShortcuts(List<String> value) {
    _bottomShortcuts = BottomTabCatalog.sanitize(value);
    _prefs.setStringList(_bottomShortcutsKey, _bottomShortcuts);
    notifyListeners();
  }

  // Keep the two lists independent. Hiding a duplicate while a destination is
  // pinned on the phone must not discard the user's preferred rail order.
  late List<String> _wideShortcuts = BottomTabCatalog.sanitize(
    _prefs.getStringList(_wideShortcutsKey) ?? BottomTabIds.defaultWide,
    limit: BottomTabIds.allShortcutIds.length,
  );
  List<String> get wideShortcuts => List.unmodifiable(
    _wideShortcuts.where((id) => !_bottomShortcuts.contains(id)),
  );

  set wideShortcuts(List<String> value) {
    _wideShortcuts = BottomTabCatalog.sanitize([
      ...value,
      ..._wideShortcuts.where(_bottomShortcuts.contains),
    ], limit: BottomTabIds.allShortcutIds.length);
    _prefs.setStringList(_wideShortcutsKey, _wideShortcuts);
    notifyListeners();
  }

  void resetBottomShortcuts() {
    _wideShortcuts = List.of(BottomTabIds.defaultWide);
    _prefs.remove(_wideShortcutsKey);
    bottomShortcuts = BottomTabIds.defaultShortcuts;
  }

  /// 当前底部快捷入口（完整列表）。
  List<String> visibleBottomShortcuts() => bottomShortcuts;

  /// Legacy setters keep old call sites working.
  set showChannelsTab(bool value) =>
      _setShortcutPresent(BottomTabIds.channels, value);

  set showContactsTab(bool value) =>
      _setShortcutPresent(BottomTabIds.contacts, value);

  set showMomentsTab(bool value) =>
      _setShortcutPresent(BottomTabIds.moments, value);

  void _setShortcutPresent(String id, bool present) {
    final next = List<String>.from(_bottomShortcuts)..remove(id);
    if (present) next.add(id);
    bottomShortcuts = next;
  }

  List<String> _loadBottomShortcuts() {
    final stored = _prefs.getStringList(_bottomShortcutsKey);
    if (stored != null) {
      return BottomTabCatalog.sanitize(stored);
    }
    final migrated = BottomTabCatalog.sanitize([
      if (_prefs.getBool(_showChannelsTabKey) ?? false) BottomTabIds.channels,
      if (_prefs.getBool(_showContactsTabKey) ?? true) BottomTabIds.contacts,
      if (_prefs.getBool(_showMomentsTabKey) ?? true) BottomTabIds.moments,
    ]);
    _prefs.setStringList(_bottomShortcutsKey, migrated);
    return migrated;
  }

  set unreadBadgeMode(UnreadBadgeMode value) {
    _unreadBadgeMode = value;
    _prefs.setString(_unreadBadgeModeKey, value.name);
    notifyListeners();
  }

  set unreadBadgeShowsChatCount(bool value) {
    unreadBadgeMode = value ? UnreadBadgeMode.chats : UnreadBadgeMode.messages;
  }

  set unreadBadgeOverflowMode(UnreadBadgeOverflowMode value) {
    _unreadBadgeOverflowMode = value;
    _prefs.setString(_unreadBadgeOverflowModeKey, value.name);
    notifyListeners();
  }

  set capUnreadBadgeAt99(bool value) {
    unreadBadgeOverflowMode = value
        ? UnreadBadgeOverflowMode.capped
        : UnreadBadgeOverflowMode.exact;
  }
}
