// Public covers remain ordinary PNGs for older clients. The local fragment
// selects a trusted bundled timeline and never becomes part of a fetch.
const badgeEffects = {
  'original': ['原样展示', 'Original'],
  'glow': ['流光', 'Gleam'],
  'bounce': ['Q 弹', 'Bounce'],
  'float': ['悬浮', 'Float'],
  'party': ['庆祝', 'Celebrate'],
  'ice': ['水晶', 'Prism'],
  'flame': ['烈焰', 'Fire'],
  'pulse': ['心动', 'Heartbeat'],
  'sky': ['星空', 'Galaxy'],
  'gold': ['黄金', 'Gold'],
  'magic': ['魔法', 'Magic'],
  'compass': ['航海罗盘', 'Compass'],
  'chest': ['宝箱', 'Treasure'],
  'crown': ['皇冠', 'Crown'],
  'trophy': ['奖杯', 'Trophy'],
  'coin': ['金币', 'Coin'],
  'orb': ['水晶球', 'Crystal ball'],
  'rocket': ['火箭', 'Rocket'],
  'stamp': ['纪念邮票', 'Postage stamp'],
};
String? badgeEffect(String url) {
  final k = RegExp(r'#nv1-([a-z]+)$').firstMatch(url)?.group(1);
  return badgeEffects.containsKey(k) && k != 'original' ? k : null;
}

String badgeCover(String url) =>
    badgeEffect(url) == null ? url : url.split('#nv1-').first;
String badgeLook(String url, String? key) {
  if (url.isEmpty || key == null) return url;
  final base = badgeCover(url);
  return key == 'original' || !badgeEffects.containsKey(key)
      ? base
      : '$base#nv1-$key';
}

List<List<String>> badgeOptions(dynamic data) {
  if (data is! Map || data['v'] != 1 || data['looks'] is! List) return [];
  return [
    for (final row in data['looks'] as List)
      if (row is List)
        row
            .whereType<String>()
            .where(badgeEffects.containsKey)
            .take(8)
            .toList(),
  ];
}
