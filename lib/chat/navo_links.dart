import '../tdlib/td_models.dart';

/// Public presentation only. TDLib still receives the original message and
/// UTF-16 entities, including inline bot commands and real mention notifications.
abstract final class NavoLinks {
  static const host = 'navo.social';
  static final _prefix = RegExp(
    r'(?<![\w@./+%=?&#-])(?:(?:https?://)?(?:www\.)?(?:t\.me|telegram\.me|telegram\.dog)/(?=[a-z0-9_]{3,32}(?![a-z0-9_])|(?:[cs]|bg)/|\+[a-z0-9_-])|@(?=[a-z0-9_]{3,32}(?![a-z0-9_]|\.[a-z0-9])))',
    caseSensitive: false,
  );
  static final _sensitive = RegExp(
    r'(?:_navo|proxy|socks|login|confirmphone|setpassport|passport|iv|share|oauth)(?:[/?#]|$)',
    caseSensitive: false,
  );

  static final _proof = RegExp(
    r'[a-z0-9_]+\?start=(?:navo_(?!install_)|plus_|plusbuy_)',
    caseSensitive: false,
  );

  static bool publicPath(String path) =>
      path.startsWith('/') &&
      _sensitive.matchAsPrefix(path, 1) == null &&
      RegExp(
        r'^/(?:[a-zA-Z0-9_]{3,32}(?:[/?#]|$)|(?:[cs]|bg)/|\+[a-zA-Z0-9_-])',
      ).hasMatch(path);

  static String display(String text) => project(text, const []).$1;

  static String share(
    String text, [
    List<MessageTextEntity> entities = const [],
  ]) {
    final value = project(text, entities).$1;
    return value.startsWith('$host/') && !value.contains(RegExp(r'\s'))
        ? 'https://$value'
        : value;
  }

  static (String, List<MessageTextEntity>) project(
    String text,
    List<MessageTextEntity> entities,
  ) {
    if (!text.contains('@') && !text.contains('/')) return (text, entities);
    final edits = <(int, int, int)>[];
    final output = StringBuffer();
    var last = 0;
    for (final match in _prefix.allMatches(text)) {
      final mention = match[0] == '@';
      if (!mention && _sensitive.matchAsPrefix(text, match.end) != null) {
        continue;
      }
      // One-time binding and purchase proofs belong to the bot only.
      if (!mention && _proof.matchAsPrefix(text, match.end) != null) continue;
      if (entities.any(
        (e) =>
            e.offset < match.end &&
            e.end > match.start &&
            const {
              'textEntityTypePre',
              'textEntityTypePreCode',
              'textEntityTypeCode',
              'textEntityTypeTextUrl',
              'textEntityTypeEmailAddress',
              'textEntityTypeBotCommand',
            }.contains(e.type),
      )) {
        continue;
      }
      final prefix = match[0]!.contains('://') ? 'https://$host/' : '$host/';
      output
        ..write(text.substring(last, match.start))
        ..write(prefix);
      edits.add((match.start, match.end, prefix.length));
      last = match.end;
    }
    if (edits.isEmpty) return (text, entities);
    output.write(text.substring(last));
    final visible = output.toString();
    int mapped(int index) {
      var result = index;
      for (final (start, end, size) in edits) {
        if (index <= start) break;
        if (index < end) {
          return result -
              (index - start) +
              (index - start) * size ~/ (end - start);
        }
        result += size - (end - start);
      }
      return result;
    }

    MessageTextEntity remap(MessageTextEntity e) {
      final start = mapped(e.offset);
      final end = mapped(e.end);
      final promoted =
          e.type == 'textEntityTypeMention' &&
          start >= 0 &&
          start < visible.length &&
          visible.startsWith('$host/', start);
      return MessageTextEntity(
        offset: start,
        length: end - start,
        type: promoted ? 'textEntityTypeUrl' : e.type,
        url: e.url,
        userId: e.userId,
        customEmojiId: e.customEmojiId,
        language: e.language,
        loginUrlId: e.loginUrlId,
        unixTime: e.unixTime,
      );
    }

    return (visible, entities.map(remap).toList(growable: false));
  }
}
