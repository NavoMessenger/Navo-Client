//
//  briefing_result.dart
//
//  Structured unread briefing: headline + forYou / fyi / skip sections.
//

class BriefingResult {
  const BriefingResult({
    required this.headline,
    required this.forYou,
    required this.fyi,
    required this.skip,
    required this.raw,
    this.unreadCount = 0,
  });

  final String headline;
  final List<String> forYou;
  final List<String> fyi;
  final List<String> skip;
  final String raw;
  final int unreadCount;

  bool get isEmpty =>
      headline.trim().isEmpty &&
      forYou.isEmpty &&
      fyi.isEmpty &&
      skip.isEmpty &&
      raw.trim().isEmpty;

  /// Localized section labels used by prompts, rendering and share text.
  static ({String headline, String forYou, String fyi, String skip})
  localizedLabels(String languageCode) {
    return switch (languageCode) {
      'zhHans' => (headline: '标题', forYou: '待你处理', fyi: '可略读', skip: '可忽略'),
      'zhHant' => (headline: '標題', forYou: '待你處理', fyi: '可略讀', skip: '可忽略'),
      'ja' => (headline: '見出し', forYou: 'あなたへの対応', fyi: '参考情報', skip: 'スキップ'),
      'ko' => (headline: '제목', forYou: '처리할 항목', fyi: '참고', skip: '건너뛰기'),
      'fr' => (
        headline: 'Titre',
        forYou: 'Pour vous',
        fyi: 'À savoir',
        skip: 'Ignorer',
      ),
      'es' => (
        headline: 'Título',
        forYou: 'Para ti',
        fyi: 'Para saber',
        skip: 'Omitir',
      ),
      'de' => (
        headline: 'Überschrift',
        forYou: 'Für dich',
        fyi: 'Zur Info',
        skip: 'Überspringen',
      ),
      _ => (headline: 'Headline', forYou: 'For you', fyi: 'FYI', skip: 'Skip'),
    };
  }

  String formatPlain({
    ({String headline, String forYou, String fyi, String skip})? labels,
  }) {
    final l = labels ?? localizedLabels('en');
    final buf = StringBuffer();
    if (headline.trim().isNotEmpty) buf.writeln(headline.trim());
    if (forYou.isNotEmpty) {
      buf.writeln();
      buf.writeln('${l.forYou}:');
      for (final line in forYou) {
        buf.writeln('• $line');
      }
    }
    if (fyi.isNotEmpty) {
      buf.writeln();
      buf.writeln('${l.fyi}:');
      for (final line in fyi) {
        buf.writeln('• $line');
      }
    }
    if (skip.isNotEmpty) {
      buf.writeln();
      buf.writeln('${l.skip}:');
      for (final line in skip) {
        buf.writeln('• $line');
      }
    }
    if (buf.isEmpty && raw.trim().isNotEmpty) return raw.trim();
    return buf.toString().trimRight();
  }

  Map<String, dynamic> toJson() => {
    'headline': headline,
    'forYou': forYou,
    'fyi': fyi,
    'skip': skip,
    'raw': raw,
    'unreadCount': unreadCount,
  };

  static BriefingResult fromJson(Map<String, dynamic> json) {
    List<String> list(dynamic v) {
      if (v is! List) return const [];
      return [
        for (final e in v)
          if ('$e'.trim().isNotEmpty) '$e'.trim(),
      ];
    }

    return BriefingResult(
      headline: (json['headline'] as String?)?.trim() ?? '',
      forYou: list(json['forYou']),
      fyi: list(json['fyi']),
      skip: list(json['skip']),
      raw: (json['raw'] as String?)?.trim() ?? '',
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }

  static BriefingResult parse(String text, {int unreadCount = 0}) {
    final raw = text.trim();
    if (raw.isEmpty) {
      return BriefingResult(
        headline: '',
        forYou: const [],
        fyi: const [],
        skip: const [],
        raw: '',
        unreadCount: unreadCount,
      );
    }

    var headline = '';
    final forYou = <String>[];
    final fyi = <String>[];
    final skip = <String>[];
    var section = 'none';

    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      final headMatch = RegExp(
        r'^(?:headline|title|结论|結論|标题|標題|見出し|제목|titre|título|überschrift)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (headMatch != null) {
        headline = headMatch.group(1)?.trim() ?? '';
        continue;
      }

      final forYouHeader = RegExp(
        r'^(?:for\s*you|待你处理|待你處理|あなたへの対応|処理する項目|처리할\s*항목|pour\s*vous|para\s*ti|für\s*dich|action)\s*[:：]?\s*$',
        caseSensitive: false,
      ).hasMatch(trimmed);
      if (forYouHeader) {
        section = 'forYou';
        continue;
      }
      final forYouInline = RegExp(
        r'^(?:for\s*you|待你处理|待你處理|あなたへの対応|処理する項目|처리할\s*항목|pour\s*vous|para\s*ti|für\s*dich)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (forYouInline != null) {
        section = 'forYou';
        final v = forYouInline.group(1)?.trim() ?? '';
        if (v.isNotEmpty) forYou.add(v);
        continue;
      }

      final fyiHeader = RegExp(
        r'^(?:fyi|可略读|可略讀|参考情報|참고|à\s*savoir|para\s*saber|zur\s*info|结论|結論|summary)\s*[:：]?\s*$',
        caseSensitive: false,
      ).hasMatch(trimmed);
      // Avoid colliding with Headline "结论:" — already handled above.
      if (fyiHeader &&
          !RegExp(
            r'^(?:headline|title)',
            caseSensitive: false,
          ).hasMatch(trimmed)) {
        section = 'fyi';
        continue;
      }
      final fyiInline = RegExp(
        r'^(?:fyi|可略读|可略讀|参考情報|참고|à\s*savoir|para\s*saber|zur\s*info)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (fyiInline != null) {
        section = 'fyi';
        final v = fyiInline.group(1)?.trim() ?? '';
        if (v.isNotEmpty) fyi.add(v);
        continue;
      }

      final skipHeader = RegExp(
        r'^(?:skip|可忽略|可跳過|スキップ|건너뛰기|ignorer|omitir|überspringen|noise)\s*[:：]?\s*$',
        caseSensitive: false,
      ).hasMatch(trimmed);
      if (skipHeader) {
        section = 'skip';
        continue;
      }
      final skipInline = RegExp(
        r'^(?:skip|可忽略|可跳過|スキップ|건너뛰기|ignorer|omitir|überspringen)\s*[:：]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (skipInline != null) {
        section = 'skip';
        final v = skipInline.group(1)?.trim() ?? '';
        if (v.isNotEmpty) skip.add(v);
        continue;
      }

      final bullet = RegExp(r'^(?:[-*•]|\d+[.)、])\s*(.+)$').firstMatch(trimmed);
      final item = (bullet?.group(1) ?? trimmed).trim();
      if (item.isEmpty) continue;
      switch (section) {
        case 'forYou':
          forYou.add(item);
        case 'fyi':
          fyi.add(item);
        case 'skip':
          skip.add(item);
        default:
          if (headline.isEmpty) {
            headline = item;
          } else {
            fyi.add(item);
          }
      }
    }

    if (headline.isEmpty && forYou.isEmpty && fyi.isEmpty && skip.isEmpty) {
      return BriefingResult(
        headline: '',
        forYou: const [],
        fyi: const [],
        skip: const [],
        raw: raw,
        unreadCount: unreadCount,
      );
    }

    return BriefingResult(
      headline: headline,
      forYou: forYou.take(5).toList(),
      fyi: fyi.take(5).toList(),
      skip: skip.take(5).toList(),
      raw: raw,
      unreadCount: unreadCount,
    );
  }
}
