import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Canonical public WEB address. Paths are case-sensitive; hosts are not.
class WebProxyAddress {
  const WebProxyAddress._(this.host, this.path);
  final String host;
  final String path;
  String get server => path.isEmpty ? host : '$host/$path';
  String get origin => 'https://$host';

  static WebProxyAddress? tryParse(String value) {
    var raw = value.trim();
    if (raw.startsWith('https://')) raw = raw.substring(8);
    if (raw.contains(RegExp(r'[^\x21-\x7e]')) ||
        raw.contains(RegExp(r'[:@?#%\\]'))) {
      return null;
    }
    final parts = raw.split('/');
    final host = parts.first.toLowerCase();
    final labels = host.split('.');
    if (host.length > 253 ||
        labels.length < 2 ||
        labels.any(
          (v) => !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(v),
        )) {
      return null;
    }
    // Reject numeric/WHATWG IPv4 shorthand hosts as well as dotted IPs.
    if (RegExp(r'^(?:[0-9]+|0x[0-9a-f]+)$').hasMatch(labels.last)) return null;
    final path = parts.skip(1).join('/');
    if (parts.length > 1 &&
        (path.length > 128 ||
            parts
                .skip(1)
                .any(
                  (v) => !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(v),
                ))) {
      return null;
    }
    return WebProxyAddress._(host, path);
  }

  static Uint8List? secretBytes(String value) {
    final raw = value.trim();
    List<int> bytes;
    if (RegExp(r'^(?:[0-9a-fA-F]{32}|[dD]{2}[0-9a-fA-F]{32})$').hasMatch(raw)) {
      bytes = [
        for (var i = 0; i < raw.length; i += 2)
          int.parse(raw.substring(i, i + 2), radix: 16),
      ];
    } else {
      try {
        bytes = base64Url.decode(base64Url.normalize(raw));
      } catch (_) {
        return null;
      }
    }
    if (bytes.length != 16 && !(bytes.length == 17 && bytes.first == 0xdd)) {
      return null;
    }
    return Uint8List.fromList(bytes);
  }

  String capability(String secret) {
    final bytes = secretBytes(secret);
    if (bytes == null) throw const FormatException('Invalid WEB secret');
    final context = path.isEmpty
        ? 'tdesktop-web-proxy-bridge-v1\n$host'
        : 'tdesktop-web-proxy-bridge-v2\n$host\n$path';
    return base64Url
        .encode(Hmac(sha256, bytes).convert(utf8.encode(context)).bytes)
        .replaceAll('=', '');
  }

  String bridgeUrl(String secret, String nonce) => Uri.https(
    host,
    path.isEmpty ? '/' : '/$path/',
    {'bridge': capability(secret)},
  ).replace(fragment: 'android=$nonce').toString();
}
