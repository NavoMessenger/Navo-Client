import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tdlib/json_helpers.dart';
import 'app_theme.dart';
import 'background_store.dart';

/// Account-scoped TDLib chat appearance, separate from the app theme.
class ConversationAppearance {
  const ConversationAppearance({this.theme, this.background});

  final Map<String, dynamic>? theme;
  final Map<String, dynamic>? background;

  String? get emojiName => theme?.str('name');

  static Map<String, dynamic>? settingsFor(
    Map<String, dynamic>? theme,
    Brightness brightness,
  ) => theme?.obj(
    brightness == Brightness.dark ? 'dark_settings' : 'light_settings',
  );

  Map<String, dynamic>? themeSettings(
    List<Map<String, dynamic>> emojiThemes,
    Brightness brightness,
  ) {
    if (theme?.type == 'chatThemeGift') {
      return settingsFor(theme?.obj('gift_theme'), brightness);
    }
    return settingsFor(emojiTheme(emojiThemes, emojiName), brightness);
  }

  static Map<String, dynamic>? emojiTheme(
    List<Map<String, dynamic>> themes,
    String? name,
  ) {
    if (name == null) return null;
    final normalized = name.replaceAll('\uFE0F', '');
    for (final theme in themes) {
      if (theme.str('name')?.replaceAll('\uFE0F', '') == normalized) {
        return theme;
      }
    }
    return null;
  }

  TdBackground? effectiveBackground(
    List<Map<String, dynamic>> emojiThemes,
    Brightness brightness,
  ) {
    final wallpaper = background?.obj('background');
    if (wallpaper?.obj('type')?.type == 'backgroundTypeChatTheme') {
      final selected = emojiTheme(
        emojiThemes,
        wallpaper?.obj('type')?.str('theme_name'),
      );
      final themed = TdBackground.fromJson(
        settingsFor(selected, brightness)?.obj('background'),
      );
      if (themed != null && (themed.hasImage || themed.hasFill)) return themed;
    }
    final direct = TdBackground.fromJson(wallpaper);
    if (direct != null && (direct.hasImage || direct.hasFill)) return direct;
    final themed = TdBackground.fromJson(
      themeSettings(emojiThemes, brightness)?.obj('background'),
    );
    return themed != null && (themed.hasImage || themed.hasFill)
        ? themed
        : null;
  }

  static List<Color> outgoingColors(Map<String, dynamic>? settings) => [
    for (final rgb in TdBackground.parseFill(
      settings?.obj('outgoing_message_fill'),
    ).colors)
      Color(0xFF000000 | (rgb & 0xFFFFFF)),
  ];
}

class ConversationWallpaperPermissions {
  const ConversationWallpaperPermissions({
    this.peer = false,
    this.themeBackgroundCount = 0,
    this.customGroupBackground = false,
  });

  static bool isPeer(
    Map<String, dynamic> chat, {
    required bool savedMessages,
    required bool deletedPeer,
    required bool sponsored,
  }) {
    final type = chat.obj('type');
    final userId = type?.int64('user_id');
    return !savedMessages &&
        !deletedPeer &&
        !sponsored &&
        userId != null &&
        userId > 0 &&
        userId != 777000 &&
        (type?.type == 'chatTypePrivate' || type?.type == 'chatTypeSecret');
  }

  final bool peer;
  final int themeBackgroundCount;
  final bool customGroupBackground;
  bool get canChange =>
      peer || themeBackgroundCount > 0 || customGroupBackground;
}

/// Colors are installed below the chat route so account-wide appearance and
/// adjacent desktop columns keep their own colors.
class ConversationBubbleFill extends ThemeExtension<ConversationBubbleFill> {
  const ConversationBubbleFill(this.gradient, {this.accent, this.motion});

  final Gradient? gradient;
  final Color? accent;
  final Animation<double>? motion;

  BoxDecoration decorate(BoxDecoration decoration) {
    final fill = gradient;
    if (fill == null) return decoration;
    final painted = decoration.copyWith(gradient: fill);
    final animation = motion;
    return animation == null || fill is! LinearGradient
        ? painted
        : _AnimatedBubbleDecoration(painted, fill, animation);
  }

  @override
  ConversationBubbleFill copyWith({
    Gradient? gradient,
    Color? accent,
    Animation<double>? motion,
  }) => ConversationBubbleFill(
    gradient ?? this.gradient,
    accent: accent ?? this.accent,
    motion: motion ?? this.motion,
  );

  @override
  ConversationBubbleFill lerp(
    covariant ConversationBubbleFill? other,
    double t,
  ) => ConversationBubbleFill(
    Gradient.lerp(gradient, other?.gradient, t),
    accent: Color.lerp(accent, other?.accent, t),
    motion: t < .5 ? motion : other?.motion,
  );
}

extension ConversationThemeAccent on BuildContext {
  Color get chatThemeAccent =>
      Theme.of(this).extension<ConversationBubbleFill>()?.accent ??
      colors.action;

  Color get chatThemeAccentForeground {
    final local = Theme.of(this).extension<ConversationBubbleFill>()?.accent;
    return local == null ? colors.onAction : readableForeground(local);
  }
}

class _AnimatedBubbleDecoration extends BoxDecoration {
  _AnimatedBubbleDecoration(this.base, this.fill, this.motion)
    : super(
        color: base.color,
        gradient: fill,
        border: base.border,
        borderRadius: base.borderRadius,
        boxShadow: base.boxShadow,
      );

  final BoxDecoration base;
  final LinearGradient fill;
  final Animation<double> motion;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _AnimatedBubblePainter(base, fill, motion, onChanged);
}

/// One shared animation per chat. Each mounted outgoing bubble invalidates
/// paint only, so the transcript, bubble layout and inline media stay idle.
class _AnimatedBubblePainter extends BoxPainter {
  _AnimatedBubblePainter(this.base, this.fill, this.motion, super.onChanged) {
    if (onChanged case final callback?) motion.addListener(callback);
  }

  final BoxDecoration base;
  final LinearGradient fill;
  final Animation<double> motion;
  double? _phase;
  BoxPainter? _painter;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final phase = motion.value;
    if (_painter == null || phase != _phase) {
      _phase = phase;
      _painter?.dispose();
      final angle = math.sin(phase * math.pi) * math.pi / 5;
      _painter = base
          .copyWith(
            gradient: LinearGradient(
              begin: fill.begin,
              end: fill.end,
              colors: fill.colors,
              stops: fill.stops,
              transform: GradientRotation(angle),
            ),
          )
          .createBoxPainter();
    }
    _painter!.paint(canvas, offset, configuration);
  }

  @override
  void dispose() {
    if (onChanged case final callback?) motion.removeListener(callback);
    _painter?.dispose();
    super.dispose();
  }
}

ThemeData withConversationTheme(
  ThemeData base,
  Map<String, dynamic>? settings, {
  Animation<double>? motion,
}) {
  if (settings == null) return base;
  final colors = base.extension<AppColors>();
  if (colors == null) return base;
  final accent = settings.int64('accent_color');
  final outgoing = ConversationAppearance.outgoingColors(settings);
  final text = outgoing.isEmpty
      ? colors.outgoingBubble.primary
      : readableForegroundForGradient(outgoing);
  final palette = outgoing.isEmpty
      ? colors.outgoingBubble
      : OutgoingBubblePalette(
          fill: outgoing.first,
          glassFill: outgoing.first,
          primary: text,
          secondary: text,
          link: text,
          border: text.withValues(alpha: .22),
          status: text,
        );
  final fill = TdBackground.parseFill(settings.obj('outgoing_message_fill'));
  final angle = fill.rotation * math.pi / 180;
  final direction = Alignment(math.sin(angle), -math.cos(angle));
  final gradient = outgoing.length > 1
      ? LinearGradient(
          begin: outgoing.length == 2 ? direction : Alignment.topLeft,
          end: outgoing.length == 2 ? -direction : Alignment.bottomRight,
          colors: outgoing,
        )
      : null;
  final themeAccent = accent == null
      ? null
      : Color(0xFF000000 | (accent & 0xFFFFFF));
  final scoped = colors.copyWith(
    outgoingBubble: palette,
    linkBlue: themeAccent == null
        ? null
        : readableAccent(themeAccent, colors.background),
  );
  return base.copyWith(
    colorScheme: themeAccent == null
        ? null
        : base.colorScheme.copyWith(
            primary: themeAccent,
            onPrimary: readableForeground(themeAccent),
          ),
    extensions: [
      ...base.extensions.values.where(
        (extension) =>
            extension is! AppColors && extension is! ConversationBubbleFill,
      ),
      scoped,
      ConversationBubbleFill(
        gradient,
        accent: themeAccent,
        motion: settings.boolean('animate_outgoing_message_fill') == true
            ? motion
            : null,
      ),
    ],
  );
}
