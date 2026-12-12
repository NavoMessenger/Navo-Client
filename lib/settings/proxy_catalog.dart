//
//  proxy_catalog.dart
//
//  Fetches a public MTProto proxy directory and caches it briefly so the
//  proxy list can merge remote + local entries even when TDLib is offline.
//  Multiple catalog URLs race; the first non-empty 2xx response wins.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/prefs_migration.dart';
import 'proxy_config.dart';
import 'web_proxy/web_proxy_address.dart';

class ProxyCatalogEntry {
  const ProxyCatalogEntry({
    required this.config,
    this.location = '',
    this.status = '',
  });

  final ProxyConfig config;
  final String location;
  final String status;

  Map<String, dynamic> toJson() => {
    'location': location,
    'status': status,
    'type': config.type,
    'server': config.server,
    'port': config.port,
    'secret': config.secret,
    'username': config.username,
    'password': config.password,
  };

  static ProxyCatalogEntry? fromJson(Map<String, dynamic> json) {
    final server = (json['server'] as String?)?.trim() ?? '';
    final type = (json['type'] as String?)?.trim() ?? 'mtproto';
    final port = switch (json['port'] ?? (type == 'webproxy' ? 443 : null)) {
      final int v => v,
      final String v => int.tryParse(v.trim()) ?? 0,
      _ => 0,
    };
    final secret = (json['secret'] as String?)?.trim() ?? '';
    if (type == 'webproxy' &&
        (port != 443 ||
            WebProxyAddress.tryParse(server) == null ||
            WebProxyAddress.secretBytes(secret) == null)) {
      return null;
    }
    if (server.isEmpty || port <= 0 || port > 65535) return null;
    if (type == 'mtproto' && secret.isEmpty) return null;
    return ProxyCatalogEntry(
      location: (json['location'] as String?)?.trim() ?? '',
      status: (json['status'] as String?)?.trim() ?? '',
      config: ProxyConfig(
        configured: true,
        enabled: false,
        type: type,
        server: type == 'webproxy'
            ? WebProxyAddress.tryParse(server)!.server
            : server,
        port: port,
        username: (json['username'] as String?)?.trim() ?? '',
        password: (json['password'] as String?)?.trim() ?? '',
        secret: secret,
      ),
    );
  }
}

class _CatalogRaceWinner {
  const _CatalogRaceWinner({required this.body, required this.entries});

  final String body;
  final List<ProxyCatalogEntry> entries;
}

class _CatalogCacheSnapshot {
  const _CatalogCacheSnapshot({required this.entries, required this.fetchedAt});

  final List<ProxyCatalogEntry> entries;
  final DateTime fetchedAt;
}

class ProxyCatalog {
  ProxyCatalog._();

  /// Add more catalog endpoints here; the first valid response wins.
  static const catalogUrls = <String>[
    'https://www.mtproto.shop/navoproxies.json',
    'https://www.navo.im/navoproxies.json',
    'https://raw.githubusercontent.com/NavoMessenger/Navo/refs/heads/main/docs/navoproxies.json',
  ];

  /// Back-compat alias for the first catalog URL.
  // static const catalogUrl = 'https://www.mtproto.shop/navoproxies.json';

  static const _cacheKey = 'navo.proxy.catalog.json';
  static const _cacheAtKey = 'navo.proxy.catalog.at';
  static const _ttl = Duration(hours: 1);
  static const _timeout = Duration(seconds: 12);

  static List<ProxyCatalogEntry>? _memory;
  static DateTime? _memoryAt;
  static Future<List<ProxyCatalogEntry>>? _inFlight;

  /// Returns the directory from memory, then a still-fresh persisted cache.
  /// Only an expired/missing cache or an explicit [force] refresh reaches the
  /// network. Concurrent network refreshes share one request race.
  static Future<List<ProxyCatalogEntry>> fetch({
    bool force = false,
    @visibleForTesting http.Client? client,
  }) async {
    final now = DateTime.now();
    if (!force &&
        _memory != null &&
        _memoryAt != null &&
        now.difference(_memoryAt!) < _ttl) {
      return _memory!;
    }

    if (!force) {
      final cached = await _readCache(allowStale: false);
      if (cached != null) {
        _memory = cached.entries;
        _memoryAt = cached.fetchedAt;
        return cached.entries;
      }
    }

    final active = _inFlight;
    if (active != null) return active;

    final request = _fetchRemote(now, client: client);
    _inFlight = request;
    try {
      return await request;
    } finally {
      if (identical(_inFlight, request)) _inFlight = null;
    }
  }

  static Future<List<ProxyCatalogEntry>> _fetchRemote(
    DateTime now, {
    http.Client? client,
  }) async {
    try {
      final winner = await _raceFetch(client: client);
      _memory = winner.entries;
      _memoryAt = now;
      await _writeCache(winner.body, now);
      return winner.entries;
    } catch (error) {
      debugPrint('🌐 [Navo] proxy catalog fetch failed: $error');
      final cached = await _readCache(allowStale: true);
      if (cached != null) {
        _memory = cached.entries;
        // Avoid retrying every page open while offline. A stale snapshot gets
        // one normal TTL in memory; explicit refresh still bypasses it.
        _memoryAt = now;
        return cached.entries;
      }
      return _memory ?? const [];
    }
  }

  /// Concurrent GET against [catalogUrls]; first non-empty parse wins.
  static Future<_CatalogRaceWinner> _raceFetch({http.Client? client}) async {
    final urls = catalogUrls.where((u) => u.trim().isNotEmpty).toList();
    if (urls.isEmpty) {
      throw StateError('No catalog URLs configured');
    }

    final completer = Completer<_CatalogRaceWinner>();
    var pending = urls.length;
    Object? lastError;

    for (final url in urls) {
      unawaited(() async {
        try {
          final uri = Uri.parse(url);
          const headers = {
            'Accept': 'application/json',
            'User-Agent': 'Navo/1.0',
          };
          final response =
              await (client?.get(uri, headers: headers) ??
                      http.get(uri, headers: headers))
                  .timeout(_timeout);
          if (response.statusCode < 200 || response.statusCode >= 300) {
            throw StateError('HTTP ${response.statusCode} from $url');
          }
          final entries = parseBody(response.body);
          if (entries.isEmpty) {
            throw StateError('Empty catalog from $url');
          }
          if (!completer.isCompleted) {
            debugPrint('🌐 [Navo] proxy catalog raced win: $url');
            completer.complete(
              _CatalogRaceWinner(body: response.body, entries: entries),
            );
          }
        } catch (error) {
          lastError = error;
          debugPrint('🌐 [Navo] proxy catalog race miss ($url): $error');
          pending -= 1;
          if (pending <= 0 && !completer.isCompleted) {
            completer.completeError(
              lastError ?? StateError('All catalog URLs failed'),
            );
          }
        }
      }());
    }

    return completer.future;
  }

  /// Parses a catalog JSON body into entries.
  static List<ProxyCatalogEntry> parseBody(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final list = decoded['proxies'];
    if (list is! List) return const [];

    final out = <ProxyCatalogEntry>[];
    final seen = <String>{};
    for (final raw in list) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final status = (map['status'] as String?)?.trim().toLowerCase() ?? '';
      if (status == 'offline') continue;

      ProxyConfig? config;
      final link = (map['link'] as String?)?.trim() ?? '';
      if (link.isNotEmpty) {
        config = ProxyConfig.fromTelegramUrl(link);
      }
      config ??= _configFromFields(map);
      if (config == null) continue;

      final key = config.pingIdentity;
      if (!seen.add(key)) continue;

      out.add(
        ProxyCatalogEntry(
          config: config.copy(enabled: false),
          location: (map['location'] as String?)?.trim() ?? '',
          status: (map['status'] as String?)?.trim() ?? '',
        ),
      );
    }
    return out;
  }

  static ProxyConfig? _configFromFields(Map<String, dynamic> map) {
    final server =
        (map['server'] as String?)?.trim() ??
        (map['domain'] as String?)?.trim() ??
        '';
    if (map['type'] == 'webproxy') {
      return ProxyCatalogEntry.fromJson({...map, 'server': server})?.config;
    }
    final portRaw = map['port'];
    final port = switch (portRaw) {
      final int v => v,
      final String v => int.tryParse(v.trim()) ?? 0,
      _ => 0,
    };
    final secret = (map['secret'] as String?)?.trim() ?? '';
    if (server.isEmpty || port <= 0 || port > 65535 || secret.isEmpty) {
      return null;
    }
    return ProxyConfig(
      configured: true,
      enabled: false,
      type: 'mtproto',
      server: server,
      port: port,
      secret: secret,
    );
  }

  static Future<void> _writeCache(String body, DateTime at) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, body);
      await prefs.setString(_cacheAtKey, at.toIso8601String());
    } catch (_) {}
  }

  static Future<_CatalogCacheSnapshot?> _readCache({
    required bool allowStale,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final body = PrefsMigration.getString(prefs, _cacheKey);
      if (body == null || body.isEmpty) return null;
      final atRaw = PrefsMigration.getString(prefs, _cacheAtKey);
      final at = atRaw == null ? null : DateTime.tryParse(atRaw);
      if (at == null) return null;
      if (!allowStale && DateTime.now().difference(at) > _ttl) {
        return null;
      }
      final entries = parseBody(body);
      if (entries.isEmpty) return null;
      return _CatalogCacheSnapshot(entries: entries, fetchedAt: at);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _memory = null;
    _memoryAt = null;
    _inFlight = null;
  }
}
