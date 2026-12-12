import 'package:shared_preferences/shared_preferences.dart';

/// Migrates SharedPreferences keys from the legacy `mithka.` prefix to `navo.`.
///
/// On read: prefer the new key; if missing, copy from the old key (when present)
/// into the new key and return the migrated value.
class PrefsMigration {
  PrefsMigration._();

  static const legacyPrefix = 'mithka.';
  static const currentPrefix = 'navo.';

  /// Maps a current `navo.*` key to its legacy `mithka.*` equivalent.
  static String legacyKey(String currentKey) {
    if (currentKey.startsWith(currentPrefix)) {
      return '$legacyPrefix${currentKey.substring(currentPrefix.length)}';
    }
    if (currentKey.startsWith(legacyPrefix)) {
      return currentKey;
    }
    return '$legacyPrefix$currentKey';
  }

  static bool containsKey(SharedPreferences prefs, String key) {
    if (prefs.containsKey(key)) return true;
    return prefs.containsKey(legacyKey(key));
  }

  static bool? getBool(SharedPreferences prefs, String key) {
    if (prefs.containsKey(key)) return prefs.getBool(key);
    final oldKey = legacyKey(key);
    if (!prefs.containsKey(oldKey)) return null;
    final value = prefs.getBool(oldKey);
    if (value != null) {
      prefs.setBool(key, value);
    }
    return value;
  }

  static String? getString(SharedPreferences prefs, String key) {
    if (prefs.containsKey(key)) return prefs.getString(key);
    final oldKey = legacyKey(key);
    if (!prefs.containsKey(oldKey)) return null;
    final value = prefs.getString(oldKey);
    if (value != null) {
      prefs.setString(key, value);
    }
    return value;
  }

  static int? getInt(SharedPreferences prefs, String key) {
    if (prefs.containsKey(key)) return prefs.getInt(key);
    final oldKey = legacyKey(key);
    if (!prefs.containsKey(oldKey)) return null;
    final value = prefs.getInt(oldKey);
    if (value != null) {
      prefs.setInt(key, value);
    }
    return value;
  }

  static double? getDouble(SharedPreferences prefs, String key) {
    if (prefs.containsKey(key)) return prefs.getDouble(key);
    final oldKey = legacyKey(key);
    if (!prefs.containsKey(oldKey)) return null;
    final value = prefs.getDouble(oldKey);
    if (value != null) {
      prefs.setDouble(key, value);
    }
    return value;
  }

  /// Migrates any keys under [prefix] that still use the legacy prefix.
  /// [prefix] should be a current prefix like `navo.video.resume.`.
  static Future<void> migratePrefixedKeys(
    SharedPreferences prefs,
    String prefix,
  ) async {
    final legacy = legacyKey(prefix);
    final keys = prefs.getKeys().where((k) => k.startsWith(legacy)).toList();
    for (final oldKey in keys) {
      final suffix = oldKey.substring(legacy.length);
      final newKey = '$prefix$suffix';
      if (prefs.containsKey(newKey)) continue;
      final value = prefs.get(oldKey);
      if (value is bool) {
        await prefs.setBool(newKey, value);
      } else if (value is int) {
        await prefs.setInt(newKey, value);
      } else if (value is double) {
        await prefs.setDouble(newKey, value);
      } else if (value is String) {
        await prefs.setString(newKey, value);
      } else if (value is List<String>) {
        await prefs.setStringList(newKey, value);
      }
    }
  }
}
