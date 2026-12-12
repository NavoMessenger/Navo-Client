import 'proxy_config.dart';

typedef ProxyShareLabels = ({
  String server,
  String port,
  String username,
  String password,
});

/// Builds share content without registering, enabling or contacting the proxy.
String proxyShareText(ProxyConfig config, {required ProxyShareLabels labels}) {
  if (config.type == 'http') {
    return [
      'HTTP',
      '${labels.server}: ${config.server.trim()}',
      '${labels.port}: ${config.port}',
      if (config.username.isNotEmpty) '${labels.username}: ${config.username}',
      if (config.password.isNotEmpty) '${labels.password}: ${config.password}',
    ].join('\n');
  }

  final mtproto = config.type == 'mtproto';
  return Uri.https(
    't.me',
    config.isWebProxy
        ? '/webproxy'
        : mtproto
        ? '/proxy'
        : '/socks',
    {
      'server': config.server.trim(),
      if (!config.isWebProxy) 'port': '${config.port}',
      if (mtproto || config.isWebProxy) 'secret': config.secret,
      if (!mtproto &&
          !config.isWebProxy &&
          (config.username.isNotEmpty || config.password.isNotEmpty)) ...{
        'user': config.username,
        'pass': config.password,
      },
    },
  ).toString();
}
