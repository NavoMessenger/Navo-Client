import 'navo_links.dart';

// Pure, shared parsing for Telegram usernames and deep links.

enum TelegramLinkTargetKind {
  user,
  publicUsername,
  publicMessage,
  channel,
  privateMessage,
  invite,
  deepLink,
  telegramLink,
  externalTelegramPage,
}

enum BotAdminInviteKind { group, channel }

class BotAdminInvite {
  const BotAdminInvite({
    required this.kind,
    required this.username,
    required this.rights,
    required this.startParameter,
  });

  final BotAdminInviteKind kind;
  final String username;
  final Set<String> rights;
  final String startParameter;
}

class TelegramLinkTarget {
  const TelegramLinkTarget({
    required this.kind,
    required this.normalizedUrl,
    this.username,
    this.userId,
    this.channelId,
  });

  final TelegramLinkTargetKind kind;
  final String normalizedUrl;
  final String? username;
  final int? userId;
  final int? channelId;

  bool get isUser => kind == TelegramLinkTargetKind.user && userId != null;

  bool get isSimplePublicUsername =>
      kind == TelegramLinkTargetKind.publicUsername && username != null;

  bool get opensExternally =>
      kind == TelegramLinkTargetKind.externalTelegramPage;
}

abstract final class TelegramLinkParser {
  static final RegExp _username = RegExp(r'^[A-Za-z0-9_]{3,32}$');
  static final _subdomain = RegExp(
    r'^(?!www\.)([a-z][a-z0-9_]{2,30}[a-z0-9])\.t\.me$',
  );
  // Reserved by TDLib LinkManager::get_internal_link_type.
  static const _reserved = {
    'addemoji',
    'addlist',
    'addstickers',
    'addstyle',
    'addtheme',
    'auction',
    'auth',
    'boost',
    'call',
    'confirmphone',
    'contact',
    'giftcode',
    'invoice',
    'joinchat',
    'login',
    'nft',
    'proxy',
    'setlanguage',
    'share',
    'socks',
    'web',
    'webproxy',
    'oauth',
  };
  static const Set<String> _hosts = {
    NavoLinks.host,
    't.me',
    'www.t.me',
    'telegram.me',
    'www.telegram.me',
    'telegram.dog',
    'www.telegram.dog',
  };

  static TelegramLinkTarget? parse(String raw) {
    final input = _stripCopiedPunctuation(raw);
    if (input.isEmpty || RegExp(r'\s').hasMatch(input)) return null;

    if (input.startsWith('@')) {
      final username = normalizeUsername(input);
      if (username == null) return null;
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.publicUsername,
        normalizedUrl: 'https://t.me/$username',
        username: username,
      );
    }

    final scheme = RegExp(
      r'^([a-zA-Z][a-zA-Z0-9+.\-]*):',
    ).firstMatch(input)?.group(1)?.toLowerCase();
    if (scheme != null &&
        scheme != 'http' &&
        scheme != 'https' &&
        scheme != 'tg') {
      return null;
    }

    final candidate = scheme == null ? 'https://$input' : input;
    var uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() == 'tg') return _parseTg(uri);
    if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
    if (!_hosts.contains(uri.host)) {
      // TDLib also accepts https://username.t.me[/post]. Never treat
      // Telegram service subdomains or nested hosts as peer usernames.
      final name = _subdomain.firstMatch(uri.host)?.group(1);
      if (name == null || name.contains('__') || _reserved.contains(name)) {
        return null;
      }
      uri = uri.replace(host: 't.me', path: '/$name${uri.path}');
    }
    final social = uri.host == NavoLinks.host;
    if (social && !NavoLinks.publicPath(uri.path)) return null;
    // TDLib resolves Telegram's native link format only.
    final normalized = uri
        .replace(scheme: 'https', host: social ? 't.me' : uri.host)
        .toString();
    final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    if (segments.isEmpty) {
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.telegramLink,
        normalizedUrl: normalized,
      );
    }
    if (segments.length > 1 && segments.first == 's') {
      segments.removeAt(0);
      if (social && !NavoLinks.publicPath('/${segments.join('/')}')) {
        return null;
      }
    }
    final first = segments.first;
    final lowerFirst = first.toLowerCase();
    if (lowerFirst == 'addtheme' && segments.length == 2) {
      final slug = segments[1].trim();
      if (slug.isNotEmpty) {
        return TelegramLinkTarget(
          kind: TelegramLinkTargetKind.externalTelegramPage,
          normalizedUrl: 'https://t.me/addtheme/${Uri.encodeComponent(slug)}',
        );
      }
    }
    if (first.startsWith('+') || lowerFirst == 'joinchat') {
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.invite,
        normalizedUrl: normalized,
      );
    }
    if (lowerFirst == 'c') {
      // A bot's follow button may identify the channel without a post.
      // Leave boost, message and topic links to TDLib.
      if (segments.length == 2 &&
          uri.queryParameters.keys.every(_isTrackingParameter) &&
          !uri.path.contains('//')) {
        final id = parseChannelId(segments[1]);
        if (id != null) {
          return TelegramLinkTarget(
            kind: TelegramLinkTargetKind.channel,
            normalizedUrl: normalized,
            channelId: id,
          );
        }
      }
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.privateMessage,
        normalizedUrl: normalized,
      );
    }
    final username = normalizeUsername(first);
    if (username == null) {
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.telegramLink,
        normalizedUrl: normalized,
      );
    }
    final simple =
        segments.length == 1 && uri.queryParameters.isEmpty && !uri.hasFragment;
    return TelegramLinkTarget(
      kind: simple
          ? TelegramLinkTargetKind.publicUsername
          : TelegramLinkTargetKind.publicMessage,
      normalizedUrl: normalized,
      username: username,
    );
  }

  static bool _isTrackingParameter(String key) =>
      key.startsWith('utm_') || key == 'single';

  static int? parseChannelId(String value) {
    if (!RegExp(r'^[1-9][0-9]{0,11}$').hasMatch(value)) return null;
    final id = int.parse(value);
    // Upper bound for regular channels in TDLib's ChannelId.h.
    return id < 1000000000000 - (1 << 31) ? id : null;
  }

  static String? normalizeUsername(String raw) {
    final value = raw.trim().replaceFirst(RegExp(r'^@'), '');
    return _username.hasMatch(value) ? value : null;
  }

  static bool isTelegramLink(String raw) => parse(raw) != null;

  /// Telegram bot invitation links carry requested administrator rights in
  /// `admin`, separated by plus signs. Only recognized rights are passed on.
  static BotAdminInvite? parseBotAdminInvite(TelegramLinkTarget target) {
    final uri = Uri.tryParse(target.normalizedUrl);
    if (uri == null || target.username == null) return null;
    final query = uri.queryParameters;
    final kind = query.containsKey('startgroup')
        ? BotAdminInviteKind.group
        : query.containsKey('startchannel')
        ? BotAdminInviteKind.channel
        : null;
    if (kind == null || !query.containsKey('admin')) return null;
    const known = <String>{
      'change_info',
      'post_messages',
      'edit_messages',
      'delete_messages',
      'invite_users',
      'restrict_members',
      'pin_messages',
      'manage_topics',
      'promote_members',
      'manage_video_chats',
      'post_stories',
      'edit_stories',
      'delete_stories',
      'manage_direct_messages',
      'manage_chat',
      'anonymous',
    };
    final requested = (query['admin'] ?? '')
        .split(RegExp(r'[+\s]+'))
        .where(known.contains)
        .map((right) => right == 'anonymous' ? 'is_anonymous' : 'can_$right')
        .toSet();
    if (requested.isEmpty) return null;
    return BotAdminInvite(
      kind: kind,
      username: target.username!,
      rights: requested,
      startParameter: kind == BotAdminInviteKind.group
          ? query['startgroup'] ?? ''
          : '',
    );
  }

  static TelegramLinkTarget _parseTg(Uri uri) {
    if (!uri.hasAuthority &&
        (uri.path == 'privatepost' || uri.path == 'resolve')) {
      uri = uri.replace(host: uri.path, path: '');
    }
    final host = uri.host.toLowerCase();
    // TDLib recognizes packed TON Connect requests on resolve/sendgrams
    // and t.me/sendgrams, but classifies this alias as a money transfer.
    if (host == 'sendgrams' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        (uri.path.isEmpty || uri.path == '/') &&
        uri.queryParametersAll.length == 1 &&
        uri.queryParametersAll['startapp']?.length == 1 &&
        uri.queryParameters['startapp']!.startsWith('tonconnect-')) {
      return TelegramLinkTarget(
        kind: TelegramLinkTargetKind.deepLink,
        normalizedUrl: Uri(
          scheme: 'tg',
          host: 'resolve',
          queryParameters: {
            'domain': 'sendgrams',
            'startapp': uri.queryParameters['startapp']!,
          },
        ).toString(),
        username: 'sendgrams',
      );
    }
    if (host == 'privatepost' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        (uri.path.isEmpty || uri.path == '/') &&
        uri.queryParametersAll['channel']?.length == 1 &&
        uri.queryParameters.keys.every(
          (key) => key == 'channel' || _isTrackingParameter(key),
        )) {
      final id = parseChannelId(uri.queryParameters['channel']!);
      if (id != null) {
        return TelegramLinkTarget(
          kind: TelegramLinkTargetKind.channel,
          channelId: id,
          normalizedUrl: uri.toString(),
        );
      }
    }
    if (host == 'user') {
      final userId = int.tryParse(uri.queryParameters['id']?.trim() ?? '');
      if (userId != null && userId > 0) {
        return TelegramLinkTarget(
          kind: TelegramLinkTargetKind.user,
          normalizedUrl: uri.toString(),
          userId: userId,
        );
      }
    }
    if (host == 'addtheme') {
      final slug = uri.queryParameters['slug']?.trim() ?? '';
      if (slug.isNotEmpty) {
        return TelegramLinkTarget(
          kind: TelegramLinkTargetKind.externalTelegramPage,
          normalizedUrl: 'https://t.me/addtheme/${Uri.encodeComponent(slug)}',
        );
      }
    }
    final username = host == 'resolve'
        ? normalizeUsername(
            uri.queryParameters['domain'] ??
                uri.queryParameters['username'] ??
                '',
          )
        : null;
    final simple =
        host == 'resolve' &&
        username != null &&
        uri.queryParameters.keys.every(
          (key) => key == 'domain' || key == 'username',
        ) &&
        !uri.hasFragment;
    return TelegramLinkTarget(
      kind: simple
          ? TelegramLinkTargetKind.publicUsername
          : TelegramLinkTargetKind.deepLink,
      normalizedUrl: uri.toString(),
      username: username,
    );
  }

  static String _stripCopiedPunctuation(String raw) {
    var value = raw.trim();
    const wrappers = <String, String>{
      '"': '"',
      "'": "'",
      '“': '”',
      '‘': '’',
      '<': '>',
    };
    var previous = '';
    while (previous != value && value.isNotEmpty) {
      previous = value;
      value = value.replaceFirst(RegExp(r'[.,!;，。！；：]+$'), '');
      if (value.length < 2) continue;
      final close = wrappers[value[0]];
      if (close != null && value.endsWith(close)) {
        value = value.substring(1, value.length - close.length).trim();
      }
    }
    for (final pair in const [('(', ')'), ('[', ']'), ('{', '}')]) {
      while (value.endsWith(pair.$2) &&
          _count(value, pair.$2) > _count(value, pair.$1)) {
        value = value.substring(0, value.length - 1).trimRight();
      }
    }
    return value;
  }

  static int _count(String value, String character) =>
      value.split(character).length - 1;
}
