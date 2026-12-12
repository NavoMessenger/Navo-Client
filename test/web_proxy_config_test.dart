import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_catalog.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_share.dart';
import 'package:navo/settings/web_proxy/web_proxy_address.dart';
import 'package:navo/settings/web_proxy/web_proxy_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const secret = '000102030405060708090a0b0c0d0e0f';
const config = ProxyConfig(
  configured: true,
  enabled: true,
  type: 'webproxy',
  server: 'proxy.example.com/My-App',
  port: 443,
  secret: secret,
);
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('canonical address preserves path case and accepts ACE hosts', () {
    expect(
      WebProxyAddress.tryParse('https://Proxy.Example.COM/My-App')?.server,
      'proxy.example.com/My-App',
    );
    expect(
      WebProxyAddress.tryParse('xn--bcher-kva.example')?.host,
      'xn--bcher-kva.example',
    );
    for (final invalid in [
      'localhost',
      '127.0.0.1',
      '127.1',
      '0x7f.1',
      '[::1]',
      'host.example:444',
      'host.example:443',
      'user@host.example',
      'host.example/a//b',
      'host.example/..',
      'host.example/a%2fb',
      'host.example/中文',
      'host.example/?x=1',
      'host.example/',
    ]) {
      expect(WebProxyAddress.tryParse(invalid), isNull, reason: invalid);
    }
  });
  test('bridge capabilities match public root and base-path vectors', () {
    final root = WebProxyAddress.tryParse('proxy.example.com')!;
    final path = WebProxyAddress.tryParse(
      'proxy.example.com/dobry-cola-super-app',
    )!;
    expect(
      root.capability(secret),
      'MHLEY5PmW1GWqJkSrlmJpvJUiLhBH_QKy6yKg8a0JPk',
    );
    expect(
      root.capability('dd$secret'),
      'IpJrt3e7sKtzPyoXy6w-Zj6GGEvsvclN66JzQEfPYLA',
    );
    expect(
      path.capability(secret),
      'hHz99Xs93EN1j91G9gpNepXwGNNt5YdAFkEVk_LlqdQ',
    );
    expect(
      path.capability('dd$secret'),
      'TGUkZaevsavLbHvlNWipnRoYxgzZ51ioWvbxgGT3wHo',
    );
    expect(WebProxyAddress.secretBytes('ee$secret'), isNull);
    expect(
      WebProxyAddress.secretBytes(
        base64Url.encode(List.generate(16, (i) => i)),
      ),
      isNotNull,
    );
  });
  test('links round trip WEB without changing other proxy parsing', () {
    const labels = (
      server: 'Server',
      port: 'Port',
      username: 'User',
      password: 'Password',
    );
    final link = proxyShareText(config, labels: labels);
    expect(Uri.parse(link).path, '/webproxy');
    expect(
      ProxyConfig.fromTelegramUrl(link)?.pingIdentity,
      config.pingIdentity,
    );
    const tg = 'tg://webproxy?server=PROXY.example.com/My-App&secret=$secret';
    expect(ProxyConfig.fromTelegramUrl(tg)?.server, config.server);
    expect(ProxyConfig.fromTelegramUrl('$tg&port=444'), isNull);
    expect(
      ProxyConfig.fromTelegramUrl(
        'tg://webproxy?server=127.0.0.1&secret=$secret',
      ),
      isNull,
    );
    expect(
      config.copy(server: 'proxy.example.com/my-app').pingIdentity,
      isNot(config.pingIdentity),
    );
  });
  test('WEB catalog defaults to 443 and deduplicates links and fields', () {
    final entries = ProxyCatalog.parseBody(
      jsonEncode({
        'proxies': [
          {'type': 'webproxy', 'server': config.server, 'secret': secret},
          {'link': 'tg://webproxy?server=${config.server}&secret=$secret'},
          {
            'type': 'webproxy',
            'server': 'proxy.example.com',
            'secret': 'ee$secret',
          },
        ],
      }),
    );
    expect(entries, hasLength(1));
    expect(entries.single.config.port, 443);
    expect(entries.single.config.isWebProxy, isTrue);
    expect(
      ProxyCatalog.parseBody(
        jsonEncode({
          'proxies': [
            {'type': 'webproxy', 'server': config.server, 'secret': secret},
          ],
        }),
      ),
      hasLength(1),
    );
  });
  test('multiple WEB entries edit, deduplicate, persist and delete', () async {
    await WebProxyStore.save(config);
    await WebProxyStore.save(config.copy(server: 'other.example.com'));
    var entries = await WebProxyStore.load();
    expect(entries, hasLength(2));
    final id = entries.first['id'] as int;
    expect(id, isNegative);
    await WebProxyStore.save(
      config.copy(server: 'changed.example.com'),
      replaceId: id,
    );
    await WebProxyStore.save(config.copy(server: 'other.example.com'));
    entries = await WebProxyStore.load();
    expect(entries, hasLength(2));
    expect(ProxyConfig.fromTdProxy(entries.first).label, 'WEB');
    await WebProxyStore.remove(id);
    expect(await WebProxyStore.load(), hasLength(1));
    await ProxyConfig.save(config);
    expect((await ProxyConfig.load()).pingIdentity, config.pingIdentity);
  });
  test('only registered loopback adapter records are hidden', () async {
    final runtime = config.copy(
      type: 'mtproto',
      server: '127.0.0.1',
      port: 12345,
    );
    final record = {'proxy': runtime.tdProxy};
    expect(WebProxyStore.isRuntimeRecord(record), isFalse);
    await WebProxyStore.rememberRuntime(runtime);
    expect(WebProxyStore.isRuntimeRecord(record), isTrue);
    expect(
      WebProxyStore.isRuntimeRecord({
        'proxy': runtime.copy(port: 54321).tdProxy,
      }),
      isFalse,
    );
  });
}
