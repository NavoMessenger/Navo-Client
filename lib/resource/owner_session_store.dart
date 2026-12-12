import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'resource_api.dart';

/// A verified Telegram credential established through the Navo bot. The
/// historical secure-storage key is retained so existing owner sessions keep
/// working when the same credential is used by member-facing features.
class TelegramIdentitySessionStore {
  static const _storage = FlutterSecureStorage();
  // Developer ID builds lack the data-protection Keychain entitlement. Keep
  // those builds in the local login Keychain without changing App Store storage.
  static const _loginKeychain = MacOsOptions(
    accountName: 'im.navo.app.telegram-identity',
    useDataProtectionKeyChain: false,
  );
  static const _missingEntitlement = -34018;

  static String _key(int tg) => 'navo.resource.owner.session.$tg';

  static bool _protectedKeychainUnavailable(PlatformException error) =>
      Platform.isMacOS && error.details == _missingEntitlement;

  static Future<void> save(
    int tg,
    String token,
    String refresh,
    int expires,
  ) async {
    if (token.isEmpty) return;
    final data = jsonEncode({
      'access_token': token,
      'refresh_token': refresh,
      'expires_at': expires,
    });
    final key = _key(tg);
    try {
      await _storage.write(key: key, value: data);
    } on PlatformException catch (error) {
      if (!_protectedKeychainUnavailable(error)) rethrow;
      await _storage.write(key: key, value: data, mOptions: _loginKeychain);
    }
  }

  static Future<String?> token(int tg) async {
    final key = _key(tg);
    String? raw;
    try {
      raw = await _storage.read(key: key);
    } on PlatformException catch (error) {
      if (!_protectedKeychainUnavailable(error)) rethrow;
    }
    if (raw == null && Platform.isMacOS) {
      raw = await _storage.read(key: key, mOptions: _loginKeychain);
    }
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    if (((data['expires_at'] as num?)?.toInt() ?? 0) <=
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final r = await http
          .post(
            Uri.parse(
              '${ResourceApi.baseUrl}/auth/v1/token?grant_type=refresh_token',
            ),
            headers: {
              'apikey': ResourceApi.anonKey!,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'refresh_token': data['refresh_token']}),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final next = jsonDecode(r.body) as Map<String, dynamic>;
      await save(
        tg,
        next['access_token'] as String,
        next['refresh_token'] as String,
        (next['expires_at'] as num).toInt(),
      );
      return next['access_token'] as String;
    }
    return data['access_token'] as String?;
  }

  static Future<void> remove(int tg) async {
    final key = _key(tg);
    try {
      await _storage.delete(key: key);
    } on PlatformException catch (error) {
      if (!_protectedKeychainUnavailable(error)) rethrow;
    }
    if (Platform.isMacOS) {
      await _storage.delete(key: key, mOptions: _loginKeychain);
    }
  }
}

/// Backwards-compatible name used by Resource Plaza owner flows.
abstract final class OwnerSessionStore {
  static Future<void> save(int tg, String token, String refresh, int expires) =>
      TelegramIdentitySessionStore.save(tg, token, refresh, expires);

  static Future<String?> token(int tg) =>
      TelegramIdentitySessionStore.token(tg);

  static Future<void> remove(int tg) => TelegramIdentitySessionStore.remove(tg);
}
