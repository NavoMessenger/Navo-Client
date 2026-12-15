import 'dart:async';
import 'dart:isolate';
import 'dart:math';

String discoveryId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

int discoveryNow() => DateTime.now().millisecondsSinceEpoch;

typedef Json = Map<String, dynamic>;

enum AlertMode { silent, instant, digest }

class DiscoveryRule {
  final String id, title, all, any, exclude, regex, kind;
  final Set<int> sources, blocked, senders;
  final bool paused, archived;
  final int created;
  bool get series => id.startsWith('series:');
  bool get advanced =>
      any.isNotEmpty ||
      all.isNotEmpty ||
      regex.isNotEmpty ||
      senders.isNotEmpty ||
      kind.isNotEmpty ||
      (series && sources.length != 1);
  bool get enabled => !paused && !archived;
  DiscoveryRule({
    required this.id,
    required this.title,
    this.all = '',
    this.any = '',
    this.exclude = '',
    this.regex = '',
    this.kind = '',
    this.sources = const {},
    this.blocked = const {},
    this.senders = const {},
    this.paused = false,
    this.archived = false,
    required this.created,
  });
  bool covers(int chat) =>
      !blocked.contains(chat) && (sources.isEmpty || sources.contains(chat));
  Json get data => {
    'title': title,
    'all': all,
    'any': any,
    'exclude': exclude,
    'regex': regex,
    'kind': kind,
    'sources': sources.map((x) => '$x').toList(),
    'blocked': blocked.map((x) => '$x').toList(),
    'senders': senders.map((x) => '$x').toList(),
    'paused': paused,
    'archived': archived,
    'created': created,
  };
  static Set<int> ids(dynamic v) {
    if (v is! List || v.length > 300) {
      throw const FormatException('source_count');
    }
    return v.map<int>((e) {
      final n = int.parse(e as String);
      if (n == 0) throw const FormatException('source_id');
      return n;
    }).toSet();
  }

  factory DiscoveryRule.read(String id, Json data) {
    String field(String k) {
      final v = (data[k] as String).trim();
      if (v.length > 256) throw const FormatException('condition_length');
      return v;
    }

    final rule = DiscoveryRule(
      id: id,
      title: field('title'),
      all: field('all'),
      any: field('any'),
      exclude: field('exclude'),
      regex: field('regex'),
      kind: field('kind'),
      sources: ids(data['sources']),
      blocked: ids(data['blocked']),
      senders: ids(data['senders']),
      paused: data['paused'] as bool,
      archived: data['archived'] as bool,
      created: data['created'] as int,
    );
    if (rule.title.isEmpty ||
        !RegExp(r'^(series|rule):[\w.-]{1,100}$').hasMatch(id) ||
        rule.series && rule.sources.isEmpty ||
        rule.sources.any(rule.blocked.contains)) {
      throw const FormatException('invalid_rule');
    }
    if (rule.regex.isNotEmpty) RegExp(rule.regex, caseSensitive: false);
    return rule;
  }
  DiscoveryRule change(Json patch) =>
      DiscoveryRule.read(id, {...data, ...patch});
}

List<DiscoveryRule> entitled(
  Iterable<DiscoveryRule> entries,
  bool plus,
  Map<String, int> used,
) {
  final list = entries.where((e) => e.enabled && (plus || !e.advanced)).toList()
    ..sort((a, b) {
      final c = (used[b.id] ?? b.created).compareTo(used[a.id] ?? a.created);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  return [
    for (final series in [false, true])
      ...list
          .where((e) => e.series == series)
          .take(plus ? (series ? 100 : 30) : 3),
  ];
}

// Episode markers for season/episode codes, CJK ordinals and localized titles.
final _episode = RegExp(
  r'(?:\bS(\d{1,3})\s*E(\d{1,4})|(?:\u7b2c|\uc81c)\s*(\d{1,4})\s*[\u96c6\u671f\u8bdd\u8a71\u7ae0\u56de\ud68c\ud654]|(?:^|[\s._-])(?:EP?|[E\u00c9]pisode|Episodio|Cap[i\u00ed]tulo|Folge)[\s._-]*(\d{1,4})\b|(?:^|[\s._-])(\d{1,4})\s*[\ud68c\ud654])',
  caseSensitive: false,
);
int? episodeNumber(String text) {
  final m = _episode.firstMatch(text);
  return m == null
      ? null
      : int.parse(m[1] ?? '1') * 10000 +
            int.parse((m[2] ?? m[3] ?? m[4] ?? m[5])!);
}

String candidateTitle(String text, bool series) {
  final line = text.trim().split('\n').first;
  final tag = RegExp(r'#[^\s#，。]+').firstMatch(line)?[0];
  final start = series
      ? line
            .split(_episode)
            .first
            .replaceFirst(RegExp(r'\.[a-zA-Z0-9]{2,4}$'), '')
            .replaceFirst(RegExp(r'[\s._-]+$'), '')
      : (tag ?? line);
  return String.fromCharCodes(start.trim().runes.take(40));
}

class Sample {
  final int chat, id, date, sender;
  final String text, kind;
  final String? origin;
  const Sample(
    this.chat,
    this.id,
    this.date,
    this.sender,
    this.text,
    this.kind, {
    this.origin,
  });
}

List<String> _words(String value) => value
    .toLowerCase()
    .split(RegExp(r'[,，\n]+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

class _Matcher {
  final DiscoveryRule rule;
  final List<String> all, any, exclude;
  final RegExp? pattern;
  _Matcher(this.rule)
    : all = [rule.title.toLowerCase(), ..._words(rule.all)],
      any = _words(rule.any),
      exclude = _words(rule.exclude),
      pattern = rule.regex.isEmpty
          ? null
          : RegExp(rule.regex, caseSensitive: false);
  bool accepts(Sample message, String text) {
    if (!rule.covers(message.chat) ||
        rule.senders.isNotEmpty && !rule.senders.contains(message.sender) ||
        rule.kind.isNotEmpty && message.kind != rule.kind) {
      return false;
    }
    return all.every(text.contains) &&
        (any.isEmpty || any.any(text.contains)) &&
        !exclude.any(text.contains) &&
        (pattern?.hasMatch(message.text) ?? true);
  }
}

typedef Matches = Map<int, List<String>>;
Matches _batch((List<DiscoveryRule>, List<Sample>) input) {
  final filters = input.$1.map(_Matcher.new).toList();
  final out = <int, List<String>>{};
  for (final sample in input.$2) {
    final text = sample.text.toLowerCase();
    out[sample.id] = [
      for (final f in filters)
        if (f.accepts(sample, text)) f.rule.id,
    ];
  }
  return out;
}

void _runRegex((SendPort, DiscoveryRule, List<Sample>) job) {
  Isolate.exit(job.$1, _batch(([job.$2], job.$3)));
}

Future<Matches> matchSamples(
  List<DiscoveryRule> rules,
  List<Sample> samples, {
  required void Function(String) onTimeout,
}) async {
  final normal = rules.where((e) => e.regex.isEmpty).toList();
  final result = await Isolate.run(() => _batch((normal, samples)));
  for (final rule in rules.where((e) => e.regex.isNotEmpty)) {
    final port = ReceivePort();
    final worker = await Isolate.spawn(_runRegex, (
      port.sendPort,
      rule,
      samples,
    ), onError: port.sendPort);
    try {
      final hits = await port.first.timeout(
        const Duration(milliseconds: 300),
        onTimeout: () => null,
      );
      if (hits is! Matches) {
        onTimeout(rule.id);
        continue;
      }
      for (final entry in hits.entries) {
        result[entry.key]!.addAll(entry.value);
      }
    } finally {
      worker.kill(priority: Isolate.immediate);
      port.close();
    }
  }
  return result;
}

Json mergePlayback(Json a, Json b) {
  for (final key in ['rewind', 'position', 'updated']) {
    if (key == 'position' && a['watched'] != b['watched']) {
      return a['watched'] == true ? a : b;
    }
    if (a[key] != b[key]) return (a[key] as int) > (b[key] as int) ? a : b;
  }
  return b;
}
