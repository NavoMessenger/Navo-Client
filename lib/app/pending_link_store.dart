import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef PendingLink = ({int slot, int received, String url});

/// URLs (including private invite parameters) live only in platform secure
/// storage. A random installation marker prevents Keychain replay on reinstall.
class PendingLinkStore {
  PendingLinkStore(this.prefs);

  final SharedPreferences prefs;
  static const _key = 'navo.pendingLinks.v1';
  static const _marker = 'navo.linkInstallation.v1';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static const _loginKeychain = MacOsOptions(
    accountName: 'im.navo.app.pending-links',
    useDataProtectionKeyChain: false,
    accessibility: KeychainAccessibility.unlocked_this_device,
  );

  MacOsOptions? get _options => Platform.isMacOS ? _loginKeychain : null;

  Future<List<PendingLink>> load() async {
    final raw = await _storage.read(key: _key, mOptions: _options);
    if (raw == null) return [];
    final marker = prefs.getString(_marker);
    try {
      final data = jsonDecode(raw);
      if (marker != null &&
          data is Map &&
          data['installation'] == marker &&
          data['links'] is List) {
        return [
          for (final item in data['links'] as List)
            if (item case [
              final int slot,
              final int received,
              final String url,
            ])
              (slot: slot, received: received, url: url),
        ];
      }
    } on FormatException {
      // Never log a malformed record: it may contain a private URL.
    }
    await save([]);
    return [];
  }

  Future<void> invalidate() async {
    await prefs.remove(_marker);
  }

  Future<void> save(List<PendingLink> links) async {
    if (links.isEmpty) {
      await _storage.delete(key: _key, mOptions: _options);
      return;
    }
    var marker = prefs.getString(_marker);
    if (marker == null) {
      final random = Random.secure();
      marker = base64Url.encode(List.generate(16, (_) => random.nextInt(256)));
      if (!await prefs.setString(_marker, marker)) {
        throw StateError('Unable to persist installation marker');
      }
    }
    await _storage.write(
      key: _key,
      mOptions: _options,
      value: jsonEncode({
        'installation': marker,
        'links': [
          for (final link in links) [link.slot, link.received, link.url],
        ],
      }),
    );
  }
}
