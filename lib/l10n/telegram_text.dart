import 'app_localizations.dart';

/// Presentation capability supplied by the language runtime. Models can format
/// previews without importing a controller that owns TDLib and network work.
class TelegramText {
  static String Function(String key, Map<String, Object?> placeholders)?
  resolver;
}

String telegramText(
  String appFallbackKey, [
  Map<String, Object?> placeholders = const {},
]) =>
    TelegramText.resolver?.call(appFallbackKey, placeholders) ??
    AppStrings.t(appFallbackKey, placeholders);
