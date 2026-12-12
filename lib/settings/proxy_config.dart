import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/prefs_migration.dart';
import '../tdlib/json_helpers.dart';
import 'web_proxy/web_proxy_address.dart';

class ProxyConfig {
  const ProxyConfig({
    required this.configured,
    required this.enabled,
    required this.type,
    required this.server,
    required this.port,
    this.username = '',
    this.password = '',
    this.secret = '',
  });

  final bool configured;
  final bool enabled;
  final String type;
  final String server;
  final int port;
  final String username;
  final String password;
  final String secret;

  static const _enabledKey = 'navo.proxy.enabled';
  static const _typeKey = 'navo.proxy.type';
  static const _serverKey = 'navo.proxy.server';
  static const _portKey = 'navo.proxy.port';
  static const _usernameKey = 'navo.proxy.username';
  static const _passwordKey = 'navo.proxy.password';
  static const _secretKey = 'navo.proxy.secret';
  static const _autoSwitchKey = 'navo.proxy.autoSwitch';

  /// Live flag for chrome that shows whether a usable proxy is active
  /// (chat-list globe dot, etc.). Updated by [save] / [load].
  static final ValueNotifier<bool> usableListenable = ValueNotifier(false);

  bool get isWebProxy => type == 'webproxy';

  bool get isUsable =>
      enabled &&
      server.trim().isNotEmpty &&
      port > 0 &&
      (!isWebProxy ||
          (port == 443 &&
              WebProxyAddress.tryParse(server) != null &&
              WebProxyAddress.secretBytes(secret) != null));

  /// Stable id for comparing whether the user changed the active proxy.
  String get fingerprint {
    if (!isUsable) return '';
    return '${type.trim().toLowerCase()}|'
        '${isWebProxy ? server.trim() : server.trim().toLowerCase()}|'
        '$port|'
        '${secret.trim()}|'
        '${username.trim()}';
  }

  /// Opaque, stable identity used by speed-test caches and in-flight
  /// coalescing. Credentials are included in the digest so two proxies on the
  /// same endpoint are never conflated, but are never exposed as map keys,
  /// diagnostics or logs in plaintext.
  String get pingIdentity {
    final canonical = <String>[
      type.trim().toLowerCase(),
      isWebProxy ? server.trim() : server.trim().toLowerCase(),
      '$port',
      normalizeMtprotoSecret(secret),
      username.trim(),
      password,
    ].join('\u0000');
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  ProxyConfig copy({
    bool? configured,
    bool? enabled,
    String? type,
    String? server,
    int? port,
    String? username,
    String? password,
    String? secret,
  }) {
    return ProxyConfig(
      configured: configured ?? this.configured,
      enabled: enabled ?? this.enabled,
      type: type ?? this.type,
      server: server ?? this.server,
      port: port ?? this.port,
      username: username ?? this.username,
      password: password ?? this.password,
      secret: secret ?? this.secret,
    );
  }

  String get label => switch (type) {
    'webproxy' => 'WEB',
    'http' => 'HTTP',
    'mtproto' => 'MTProto',
    _ => 'SOCKS5',
  };

  Map<String, dynamic> get tdType => switch (type) {
    'webproxy' => {'@type': 'proxyTypeWeb', 'secret': secret},
    'http' => {
      '@type': 'proxyTypeHttp',
      'username': username,
      'password': password,
      'http_only': false,
    },
    'mtproto' => {'@type': 'proxyTypeMtproto', 'secret': secret},
    _ => {
      '@type': 'proxyTypeSocks5',
      'username': username,
      'password': password,
    },
  };

  Map<String, dynamic> get tdProxy => {
    '@type': 'proxy',
    'server': server.trim(),
    'port': port,
    'type': tdType,
  };

  Map<String, dynamic> get addProxyRequest => {
    '@type': 'addProxy',
    'proxy': tdProxy,
    'enable': true,
  };

  Map<String, dynamic> editProxyRequest({
    required int proxyId,
    required bool enable,
  }) => {
    '@type': 'editProxy',
    'proxy_id': proxyId,
    'proxy': tdProxy,
    'enable': enable,
  };

  static Map<String, dynamic> tdProxyDetails(Map<String, dynamic> proxy) {
    return proxy.obj('proxy') ?? proxy;
  }

  /// TDLib type string for [type] (`proxyTypeMtproto` / Http / Socks5).
  static String tdTypeNameFor(String kind) => switch (kind) {
    'webproxy' => 'proxyTypeWeb',
    'http' => 'proxyTypeHttp',
    'mtproto' => 'proxyTypeMtproto',
    _ => 'proxyTypeSocks5',
  };

  /// Light normalize so hex secrets still match after TDLib rewrites case.
  static String normalizeMtprotoSecret(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    final hex = RegExp(r'^[0-9a-fA-F]+$');
    if (hex.hasMatch(s)) return s.toLowerCase();
    return s;
  }

  /// Same host endpoint (server + port + protocol). Ignores secret/credentials
  /// so catalog rows stay matched after TDLib normalizes MTProto secrets.
  bool matchesTdEndpoint(Map<String, dynamic> proxy) {
    final details = tdProxyDetails(proxy);
    final actualServer = (details.str('server') ?? '').trim();
    if ((isWebProxy ? actualServer : actualServer.toLowerCase()) !=
        (isWebProxy ? server.trim() : server.trim().toLowerCase())) {
      return false;
    }
    if ((details.integer('port') ?? 0) != port) return false;
    final tdType = details.obj('type')?.type ?? '';
    return tdType == tdTypeNameFor(type);
  }

  bool matchesTdProxy(Map<String, dynamic> proxy) {
    final details = tdProxyDetails(proxy);
    final actualServer = (details.str('server') ?? '').trim();
    if ((isWebProxy ? actualServer : actualServer.toLowerCase()) !=
        (isWebProxy ? server.trim() : server.trim().toLowerCase())) {
      return false;
    }
    if ((details.integer('port') ?? 0) != port) return false;
    final tdType = details.obj('type');
    return switch (type) {
      'http' =>
        tdType?.type == 'proxyTypeHttp' &&
            (tdType?.str('username') ?? '') == username &&
            (tdType?.str('password') ?? '') == password,
      'webproxy' =>
        tdType?.type == 'proxyTypeWeb' &&
            normalizeMtprotoSecret(tdType?.str('secret') ?? '') ==
                normalizeMtprotoSecret(secret),
      'mtproto' =>
        tdType?.type == 'proxyTypeMtproto' &&
            normalizeMtprotoSecret(tdType?.str('secret') ?? '') ==
                normalizeMtprotoSecret(secret),
      _ =>
        tdType?.type == 'proxyTypeSocks5' &&
            (tdType?.str('username') ?? '') == username &&
            (tdType?.str('password') ?? '') == password,
    };
  }

  static ProxyConfig fromTdProxy(Map<String, dynamic> proxy) {
    final details = tdProxyDetails(proxy);
    final type = details.obj('type');
    final kind = switch (type?.type) {
      'proxyTypeWeb' => 'webproxy',
      'proxyTypeHttp' => 'http',
      'proxyTypeMtproto' => 'mtproto',
      _ => 'socks5',
    };
    return ProxyConfig(
      configured: true,
      enabled: true,
      type: kind,
      server: details.str('server') ?? '',
      port: details.integer('port') ?? 0,
      username: type?.str('username') ?? '',
      password: type?.str('password') ?? '',
      secret: type?.str('secret') ?? '',
    );
  }

  static bool isWebProxyLink(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null) return false;
    if (uri.scheme == 'tg') return uri.host.toLowerCase() == 'webproxy';
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
        const {
          't.me',
          'www.t.me',
          'telegram.me',
          'www.telegram.me',
          'telegram.dog',
          'www.telegram.dog',
        }.contains(uri.host.toLowerCase()) &&
        uri.pathSegments.isNotEmpty &&
        uri.pathSegments.first.toLowerCase() == 'webproxy';
  }

  static ProxyConfig? fromTelegramUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final candidate = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    String? kind;
    if (scheme == 'tg') {
      final tgTarget = host.isNotEmpty ? host : uri.path.toLowerCase();
      kind = switch (tgTarget) {
        'webproxy' => 'webproxy',
        'socks' => 'socks5',
        'proxy' => 'mtproto',
        _ => null,
      };
    } else {
      if (scheme != 'http' && scheme != 'https') return null;
      final isTelegramHost =
          host == 't.me' ||
          host == 'telegram.me' ||
          host == 'telegram.dog' ||
          host == 'www.t.me' ||
          host == 'www.telegram.me' ||
          host == 'www.telegram.dog';
      if (!isTelegramHost) return null;
      final segments = uri.pathSegments
          .where((segment) => segment.trim().isNotEmpty)
          .toList();
      final first = segments.isEmpty ? null : segments.first.toLowerCase();
      kind = switch (first) {
        'webproxy' => 'webproxy',
        'socks' => 'socks5',
        'proxy' => 'mtproto',
        _ => null,
      };
    }
    if (kind == null) return null;
    if (kind == 'webproxy' &&
        (uri.userInfo.isNotEmpty ||
            uri.hasPort ||
            (scheme == 'tg'
                ? (uri.path.isNotEmpty && uri.path != '/')
                : uri.pathSegments.where((s) => s.isNotEmpty).length != 1) ||
            uri.queryParametersAll.entries.any(
              (entry) => entry.value.length != 1,
            ))) {
      return null;
    }

    final params = uri.queryParameters;
    final server = (params['server'] ?? '').trim();
    final port =
        int.tryParse(
          (params['port'] ?? (kind == 'webproxy' ? '443' : '')).trim(),
        ) ??
        0;
    if (server.isEmpty || port <= 0 || port > 65535) return null;

    final secret = (params['secret'] ?? '').trim();
    if (kind == 'mtproto' && secret.isEmpty) return null;
    final webAddress = kind == 'webproxy'
        ? WebProxyAddress.tryParse(server)
        : null;
    if (kind == 'webproxy' &&
        (port != 443 ||
            webAddress == null ||
            WebProxyAddress.secretBytes(secret) == null)) {
      return null;
    }
    final username = (params['user'] ?? params['username'] ?? '').trim();
    final password = (params['pass'] ?? params['password'] ?? '').trim();

    return ProxyConfig(
      configured: true,
      enabled: true,
      type: kind,
      server: webAddress?.server ?? server,
      port: port,
      username: username,
      password: password,
      secret: secret,
    );
  }

  static Future<ProxyConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    final config = ProxyConfig(
      configured: PrefsMigration.containsKey(prefs, _enabledKey),
      enabled: PrefsMigration.getBool(prefs, _enabledKey) ?? false,
      type: PrefsMigration.getString(prefs, _typeKey) ?? 'socks5',
      server: PrefsMigration.getString(prefs, _serverKey) ?? '',
      port: PrefsMigration.getInt(prefs, _portKey) ?? 0,
      username: PrefsMigration.getString(prefs, _usernameKey) ?? '',
      password: PrefsMigration.getString(prefs, _passwordKey) ?? '',
      secret: PrefsMigration.getString(prefs, _secretKey) ?? '',
    );
    _publishUsable(config.isUsable);
    return config;
  }

  static Future<void> save(ProxyConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, config.enabled);
    await prefs.setString(_typeKey, config.type);
    await prefs.setString(_serverKey, config.server.trim());
    await prefs.setInt(_portKey, config.port);
    await prefs.setString(_usernameKey, config.username);
    await prefs.setString(_passwordKey, config.password);
    await prefs.setString(_secretKey, config.secret);
    _publishUsable(config.isUsable);
  }

  static void _publishUsable(bool usable) {
    if (usableListenable.value == usable) return;
    usableListenable.value = usable;
  }

  static Future<void> disable() async {
    final current = await load();
    await save(
      ProxyConfig(
        configured: true,
        enabled: false,
        type: current.type,
        server: current.server,
        port: current.port,
        username: current.username,
        password: current.password,
        secret: current.secret,
      ),
    );
  }

  static Future<bool> loadAutoSwitch() async {
    final prefs = await SharedPreferences.getInstance();
    return PrefsMigration.getBool(prefs, _autoSwitchKey) ?? false;
  }

  static Future<void> saveAutoSwitch(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoSwitchKey, enabled);
  }
}
