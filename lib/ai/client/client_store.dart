import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/navo/access.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The account store allocates monotonically increasing slots. Keep credentials
/// outside both the TDLib backup and the database tree exported by Kelivo.
class AccountAiVault implements ClientSecrets {
  AccountAiVault(this.base, this.slot, {FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const personal = 'Navo personal';
  final Directory base;
  final int slot;
  final FlutterSecureStorage storage;
  final _cipher = AesGcm.with256bits();
  String get namespace => 'navo.ai.v1.$slot';
  String get keyName => '$namespace.key';
  Directory get directory => Directory('${base.path}/navo-ai-v1/$slot');
  Directory get data => Directory('${directory.path}/data');
  File get _file => File('${directory.path}/services.bin');

  Future<SecretKey> _key({required bool create}) async {
    final encoded = await storage.read(key: keyName);
    if (encoded != null) return SecretKey(base64Decode(encoded));
    if (!create) throw StateError('ai_key_unavailable');
    final key = await _cipher.newSecretKey();
    final value = base64Encode(await key.extractBytes());
    await storage.write(key: keyName, value: value);
    if (await storage.read(key: keyName) != value) {
      throw StateError('ai_key_unavailable');
    }
    return key;
  }

  @override
  Future<Map<String, Object>> read() async {
    if (!await _file.exists()) return {};
    final box = SecretBox.fromConcatenation(
      await _file.readAsBytes(),
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final bytes = await _cipher.decrypt(
      box,
      secretKey: await _key(create: false),
      aad: utf8.encode(namespace),
    );
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    return {
      for (final e in data.entries)
        if (ClientSecrets.protects(e.key)) e.key: e.value as Object,
    };
  }

  @override
  Future<void> write(Map<String, Object> values) async {
    if (!values.keys.every(ClientSecrets.protects)) {
      throw ArgumentError('Unexpected private configuration');
    }
    final safe = Map<String, Object>.of(values);
    final configs = safe['provider_configs_v1'];
    if (configs is String) {
      final map = jsonDecode(configs) as Map<String, dynamic>;
      map.remove(personal);
      safe['provider_configs_v1'] = jsonEncode(map);
    }
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(safe)),
      secretKey: await _key(create: !await _file.exists()),
      aad: utf8.encode(namespace),
    );
    await directory.create(recursive: true);
    final stage = File('${_file.path}.new');
    await stage.writeAsBytes(box.concatenation(), flush: true);
    await stage.rename(_file.path);
  }

  static Future<void> Function(int slot)? beforeDelete;
  static final _deleting = <int>{};
  static bool isDeleting(int slot) => _deleting.contains(slot);

  static const _cleanupPrefix = 'navo.ai.cleanup.';
  static Future<void> removeSlot(int slot, SharedPreferences prefs) async {
    final marker = '$_cleanupPrefix$slot';
    if (!_deleting.add(slot)) return;
    try {
      await beforeDelete?.call(slot);
      await prefs.setBool(marker, true);
      for (final suffix in [
        'desktop_hotkeys_enabled_v1',
        'desktop_hotkeys_commands_v1',
      ]) {
        await prefs.remove('navo.ai.v1.$slot.$suffix');
      }
      final vault = AccountAiVault(
        await getApplicationSupportDirectory(),
        slot,
      );
      if (await vault.directory.exists()) {
        await vault.directory.delete(recursive: true);
      }
      await vault.storage.delete(key: vault.keyName);
      await vault.storage.delete(
        key: 'kelivo.backup.encryption_password.${vault.namespace}',
      );
      if (Platform.isIOS || Platform.isAndroid) {
        await const MethodChannel(
          'app.scheduled_notifications',
        ).invokeMethod<void>('purgeAccount', slot);
      }
      await prefs.remove(marker);
    } catch (_) {
      // Retry after the secure store is unlocked.
      await prefs.setBool(marker, true);
    } finally {
      _deleting.remove(slot);
    }
  }

  static Future<void> retryCleanup(SharedPreferences prefs) async {
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_cleanupPrefix),
    )) {
      final slot = int.tryParse(key.substring(_cleanupPrefix.length));
      if (slot != null && prefs.getBool(key) == true) {
        await removeSlot(slot, prefs);
      }
    }
  }
}
