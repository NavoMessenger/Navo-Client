// Use integer nanoton for both signing and display. A microton is divisible by 40.
int? badgeMarketPrice(String input) {
  final pieces = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,7}(\.\d{1,6})?$').hasMatch(pieces)) return null;
  final parts = pieces.split('.');
  final value =
      int.parse(parts.first) * 1000000000 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(9, '0')));
  return value >= 100000000 && value <= 1000000000000000 ? value : null;
}

String badgeMarketAmount(int nano) {
  final fraction = (nano % 1000000000)
      .toString()
      .padLeft(9, '0')
      .replaceAll(RegExp(r'0+$'), '');
  return (nano ~/ 1000000000).toString() +
      (fraction.isEmpty ? '' : '.$fraction');
}

Uri? badgeMarketTicket(Object? value, Uri? origin) {
  final u = value is String ? Uri.tryParse(value) : null;
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.origin != origin?.origin ||
      u.path != '/market' ||
      u.hasQuery ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(u.fragment)) {
    return null;
  }
  return u;
}

/// Never treat a private sale as a claim or forward its fragment to a Mini App.
({String id, String? link})? badgeMarketLink(String text) {
  const prefix = 'https://badge.navo.im/market/';
  if (!text.startsWith(prefix) || text.length > prefix.length + 73) return null;
  final fields = text.substring(prefix.length).split('#');
  final valid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');
  if (fields.length > 2 || !fields.every(valid.hasMatch)) return null;
  return (id: fields.first, link: fields.length == 2 ? fields.last : null);
}

// Block only first-party sale actions, never unrelated links shared in chats.
bool isBadgeMarketUrl(String text) {
  final uri = Uri.tryParse(text);
  if (uri == null || !{'https', 'http'}.contains(uri.scheme)) return false;
  final path = uri.pathSegments;
  return {'badge.navo.im', 'ton-testnet.navo.im'}.contains(uri.host) &&
      path.isNotEmpty &&
      path.first.toLowerCase() == 'market';
}

String? marketReturnId(String raw) {
  const prefix = 'navo://passport?market=';
  if (!raw.startsWith(prefix)) return null;
  final id = raw.substring(prefix.length);
  final parsed = badgeMarketLink('https://badge.navo.im/market/$id');
  return parsed?.id == id ? id : null;
}
