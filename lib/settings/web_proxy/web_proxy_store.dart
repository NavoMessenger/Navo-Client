import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../proxy_config.dart';
import 'web_proxy_address.dart';

/// WEB entries belong to the app. Native loopback records are disposable.
class WebProxyStore {
  static const _key = 'navo.proxy.web.entries.v1';
  static const _runtimeKey = 'navo.proxy.web.runtime.identities.v1';
  static final Set<String> _runtimeIds = {};
  static Future<void> rememberRuntime(ProxyConfig config) => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    _runtimeIds.addAll(prefs.getStringList(_runtimeKey) ?? []);
    _runtimeIds.add(config.pingIdentity);
    await prefs.setStringList(_runtimeKey, _runtimeIds.toList());
  });

  static Future<void> _tail = Future.value();

  static Future<List<Map<String, dynamic>>> load() async {
    final prefs = await SharedPreferences.getInstance();
    _runtimeIds.addAll(prefs.getStringList(_runtimeKey) ?? []);
    try {
      final values = jsonDecode(prefs.getString(_key) ?? '[]') as List;
      return [
        for (final value in values)
          if (value is Map &&
              value['id'] is int &&
              (value['id'] as int) < 0 &&
              ProxyConfig.fromTdProxy(
                Map<String, dynamic>.from(value),
              ).isWebProxy &&
              ProxyConfig.fromTdProxy(
                Map<String, dynamic>.from(value),
              ).isUsable)
            Map<String, dynamic>.from(value),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<void> save(ProxyConfig config, {int? replaceId}) =>
      _serial(() async {
        final address = WebProxyAddress.tryParse(config.server);
        if (!config.isWebProxy ||
            address == null ||
            config.port != 443 ||
            WebProxyAddress.secretBytes(config.secret) == null) {
          throw const FormatException('Invalid WEB configuration');
        }
        final canonical = config.copy(server: address.server);
        final entries = await load();
        final match = entries.indexWhere(
          (e) =>
              ProxyConfig.fromTdProxy(e).pingIdentity == canonical.pingIdentity,
        );
        final existing = match < 0 ? null : entries[match]['id'] as int;
        final id =
            existing ??
            replaceId ??
            entries.fold<int>(
                  0,
                  (v, e) => (e['id'] as int) < v ? e['id'] as int : v,
                ) -
                1;
        entries.removeWhere((e) => e['id'] == replaceId || e['id'] == id);
        entries.add({
          '@type': 'addedProxy',
          'id': id,
          'is_enabled': false,
          'proxy': canonical.tdProxy,
        });
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_key, jsonEncode(entries));
      });

  static Future<void> remove(int id) => _serial(() async {
    final entries = await load();
    entries.removeWhere((e) => e['id'] == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(entries));
  });

  static bool isRuntimeRecord(Map<String, dynamic> proxy) {
    final config = ProxyConfig.fromTdProxy(proxy);
    return config.type == 'mtproto' &&
        config.server == '127.0.0.1' &&
        _runtimeIds.contains(config.pingIdentity);
  }
}
