//
//  telegram_url.dart
//
//  Normalize / validate http(s) and tg:// URLs for composer link formatting.
//

import 'telegram_link_parser.dart';

/// Telegram text links and URL buttons accept only `http(s)://` and `tg://`.
/// Bare domains like `t.me/foo` are normalized to `https://…`.
abstract final class TelegramUrl {
  static String? normalize(String raw) {
    // Only a bare handle needs resolving. The navigation parser translates
    // deep links for TDLib, which must never change the URL saved by the editor.
    var input = raw.trim();
    if (input.startsWith('@')) {
      return TelegramLinkParser.parse(input)?.normalizedUrl;
    }
    if (input.isEmpty) return null;

    if (RegExp(r'\s').hasMatch(input)) return null;

    final schemeMatch = RegExp(
      r'^([a-zA-Z][a-zA-Z0-9+.\-]*):',
    ).firstMatch(input);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (scheme != 'http' && scheme != 'https' && scheme != 'tg') {
        return null;
      }
    } else {
      if (!_looksLikeHostOrPath(input)) return null;
      input = 'https://$input';
    }

    final uri = Uri.tryParse(input);
    if (uri == null || !uri.hasScheme) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'tg') {
      if (uri.host.isEmpty &&
          (uri.path.isEmpty || uri.path == '/') &&
          uri.query.isEmpty) {
        return null;
      }
      return input;
    }
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.trim();
    if (host.isEmpty) return null;
    if (!_isPlausibleHttpHost(host)) return null;
    return input;
  }

  static bool isAllowed(String raw) => normalize(raw) != null;

  static bool _looksLikeHostOrPath(String input) {
    final lower = input.toLowerCase();
    if (lower.startsWith('t.me/') || lower == 't.me') return true;
    if (lower.startsWith('telegram.me/') || lower.startsWith('telegram.dog/')) {
      return true;
    }
    final host = input.split('/').first;
    return host.contains('.') && !host.contains('://');
  }

  static bool _isPlausibleHttpHost(String host) {
    if (host == 'localhost') return true;
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return true;
    return RegExp(
      r'^[a-zA-Z0-9]([a-zA-Z0-9\-]*[a-zA-Z0-9])?'
      r'(\.[a-zA-Z0-9]([a-zA-Z0-9\-]*[a-zA-Z0-9])?)+$',
    ).hasMatch(host);
  }
}
