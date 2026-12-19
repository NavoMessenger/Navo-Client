/// Validation for incoming Navo deep links only.
abstract final class NavoLinks {
  static const host = 'navo.social';
  static final _sensitive = RegExp(
    r'(?:_navo|proxy|socks|login|confirmphone|setpassport|passport|iv|share|oauth)(?:[/?#]|$)',
    caseSensitive: false,
  );

  static bool publicPath(String path) =>
      path.startsWith('/') &&
      _sensitive.matchAsPrefix(path, 1) == null &&
      RegExp(
        r'^/(?:[a-zA-Z0-9_]{3,32}(?:[/?#]|$)|(?:[cs]|bg)/|\+[a-zA-Z0-9_-])',
      ).hasMatch(path);
}
