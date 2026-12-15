import 'dart:math';

typedef Candidate = ({
  int chat,
  int id,
  int date,
  int views,
  int interest,
  bool seen,
  bool followed,
  bool series,
});

List<Candidate> recommend(List<Candidate> candidates, int now) {
  final totals = <int, int>{}, counts = <int, int>{};
  for (final c in candidates) {
    if (c.views > 0) {
      totals[c.chat] = (totals[c.chat] ?? 0) + c.views;
      counts[c.chat] = (counts[c.chat] ?? 0) + 1;
    }
  }
  double score(Candidate c) {
    final age = max(0, now - c.date) / 3600;
    final relative = c.views > 0
        ? c.views * counts[c.chat]! / totals[c.chat]!
        : 0;
    return (c.series
            ? 10
            : c.followed
            ? 7
            : 0) +
        log(1 + c.interest) +
        min(2, relative) -
        log(1 + age) * 2 -
        (c.seen ? 9 : 0);
  }

  final scores = {for (final c in candidates) c: score(c)};
  final pool = candidates.toList()
    ..sort((a, b) {
      final cmp = scores[b]!.compareTo(scores[a]!);
      return cmp == 0 ? b.date.compareTo(a.date) : cmp;
    });
  final result = <Candidate>[];
  final recent = <int>[];
  while (pool.isNotEmpty) {
    final index = pool.indexWhere((c) => !recent.contains(c.chat));
    final next = pool.removeAt(index < 0 ? 0 : index);
    result.add(next);
    recent.add(next.chat);
    if (recent.length > 2) recent.removeAt(0);
  }
  return result;
}

// Only bounded, local ranking features are retained. The hash is a bucket
// identifier, never an account identifier or a security boundary.
final _topicWords = RegExp(
  r'[\u3400-\u9fff\u3040-\u30ff]+|[\p{L}\p{M}]{2,}',
  unicode: true,
);
final _eastAsian = RegExp(r'^[\u3400-\u9fff\u3040-\u30ff]');
const _commonWords = {
  'the',
  'and',
  'with',
  'this',
  'that',
  'for',
  'from',
  'http',
  'https',
  'www',
  'com',
  'les',
  'des',
  'une',
  'der',
  'die',
  'und',
  'das',
  'para',
  'con',
  'las',
  'los',
};
Set<String> topicSignals(String text) {
  final result = <String>{};
  final prefix = text.substring(0, min(text.length, 256)).toLowerCase();
  for (final match in _topicWords.allMatches(prefix)) {
    final word = match[0]!;
    if (_eastAsian.hasMatch(word)) {
      for (var i = 1; i < word.length && result.length < 16; i++) {
        result.add('topic:${word.substring(i - 1, i + 1).hashCode}');
      }
    } else if (!_commonWords.contains(word)) {
      result.add('topic:${word.hashCode}');
    }
    if (result.length == 16) break;
  }
  return result;
}

int sharedInterest(String text, Map<String, int> signals) {
  if (signals.isEmpty) return 0;
  var score = 0;
  for (final key in topicSignals(text)) {
    score += signals[key] ?? 0;
  }
  return min(24, score);
}
