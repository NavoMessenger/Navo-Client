import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_share.dart';

const labels = (server: '服务器', port: '端口', username: '用户名', password: '密码');
const config = ProxyConfig(
  configured: true,
  enabled: false,
  type: 'socks5',
  server: 'example.invalid',
  port: 1080,
);

void main() {
  test('disabled SOCKS5 can be shared without authentication', () {
    expect(
      proxyShareText(config, labels: labels),
      'https://t.me/socks?server=example.invalid&port=1080',
    );
  });

  test('SOCKS5 encodes credentials and IPv6 without losing characters', () {
    final proxy = config.copy(
      server: ' 2001:db8::1 ',
      username: '用户 +&=?#',
      password: ' p@ss&=+#% 密码 ',
    );
    final uri = Uri.parse(proxyShareText(proxy, labels: labels));
    expect(uri.host, 't.me');
    expect(uri.path, '/socks');
    expect(uri.queryParameters, {
      'server': '2001:db8::1',
      'port': '1080',
      'user': proxy.username,
      'pass': proxy.password,
    });
  });

  test('SOCKS5 supports password-only and username-only authentication', () {
    for (final proxy in [
      config.copy(password: 'password'),
      config.copy(username: 'username'),
    ]) {
      final uri = Uri.parse(proxyShareText(proxy, labels: labels));
      expect(uri.queryParameters['user'], proxy.username);
      expect(uri.queryParameters['pass'], proxy.password);
    }
  });

  test('MTProto preserves ordinary, FakeTLS and encoded secrets', () {
    for (final secret in [
      '0123456789ABCDEF0123456789ABCDEF',
      'ee0123456789ABCDEF0123456789ABCDEF6578616d706c652e636f6d',
      '7gExample_Base64-Secret+=/',
    ]) {
      final uri = Uri.parse(
        proxyShareText(
          config.copy(type: 'mtproto', secret: secret),
          labels: labels,
        ),
      );
      expect(uri.path, '/proxy');
      expect(uri.queryParameters, {
        'server': config.server,
        'port': '${config.port}',
        'secret': secret,
      });
    }
  });

  test('HTTP shares localized configuration with exact credentials', () {
    expect(
      proxyShareText(
        config.copy(type: 'http', username: ' 用户 ', password: ' p&ss '),
        labels: labels,
      ),
      'HTTP\n服务器: example.invalid\n端口: 1080\n用户名:  用户 \n密码:  p&ss ',
    );
  });

  test('HTTP omits empty credentials', () {
    expect(
      proxyShareText(config.copy(type: 'http'), labels: labels),
      'HTTP\n服务器: example.invalid\n端口: 1080',
    );
    expect(
      proxyShareText(
        config.copy(type: 'http', password: 'only'),
        labels: labels,
      ),
      'HTTP\n服务器: example.invalid\n端口: 1080\n密码: only',
    );
  });
}
