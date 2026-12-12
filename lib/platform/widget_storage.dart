import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';

/// Storage ownership is the Telegram account, chat and message, never a slot
/// number that a different signed-in account could later reuse.
abstract final class WidgetStorageControl {
  static const _channel = MethodChannel('navo/widgets');
  static final _sessions = <String, Map<String, String>>{};
  static const _prefix = 'telegram_widget/';
  static Future<void> _writes = Future.value();
  static Future<void> _write(Future<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.catchError((Object _) {});
    return next;
  }

  static Future<Map<String, Object>> loadWindows(String key) async {
    await _writes;
    final prefs = await SharedPreferences.getInstance();
    Map<String, String> local = {};
    try {
      final value = prefs.getString('$_prefix$key');
      if (value != null) {
        local = Map<String, String>.from(jsonDecode(value) as Map);
      }
    } catch (_) {}
    return {'local': local, 'session': _sessions[key] ?? <String, String>{}};
  }

  static Future<void> saveWindows(
    String key,
    String area,
    Map<String, String> values,
  ) => _write(() async {
    if (area == 'session') {
      _sessions[key] = values;
    } else if (area == 'local') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix$key', jsonEncode(values));
    }
  });
  static Future<void> _clearWindows({int? owner, List<String>? keys}) =>
      _write(() async {
        final prefs = await SharedPreferences.getInstance();
        final selected =
            keys ??
            {
              ...prefs
                  .getKeys()
                  .where((k) => k.startsWith('$_prefix$owner/'))
                  .map((k) => k.substring(_prefix.length)),
              ..._sessions.keys.where((k) => k.startsWith('$owner/')),
            }.toList();
        for (final key in selected) {
          _sessions.remove(key);
          await prefs.remove('$_prefix$key');
        }
      });
  static final _owners = <int, int>{};

  static void registerOwner(int clientId, int userId) {
    if (userId <= 0) return;
    _owners[clientId] = userId;
    while (_owners.length > 32) {
      _owners.remove(_owners.keys.first);
    }
  }

  static Future<void> clearOwner(int userId) async {
    if (!(Platform.isAndroid ||
            Platform.isIOS ||
            Platform.isMacOS ||
            Platform.isWindows) ||
        userId <= 0) {
      return;
    }
    try {
      if (Platform.isWindows) {
        await _clearWindows(owner: userId);
        return;
      }
      await _channel.invokeMethod<void>('clearStorage', {'owner': userId});
    } catch (_) {}
  }

  static void consumeUpdate(int clientId, Map<String, dynamic> update) {
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows)) {
      return;
    }
    final owner = _owners[clientId];
    if (owner == null) return;
    if (update.type == 'updateDeleteMessages' &&
        update.boolean('is_permanent') == true) {
      unawaited(
        _delete(
          owner,
          update.int64('chat_id') ?? 0,
          update.int64Array('message_ids') ?? const [],
        ),
      );
    } else if (update.type == 'updateAuthorizationState' &&
        update.obj('authorization_state')?.type ==
            'authorizationStateLoggingOut') {
      unawaited(clearOwner(owner));
      _owners.remove(clientId);
    }
  }

  static Future<void> _delete(int owner, int chatId, List<int> ids) async {
    try {
      if (Platform.isWindows) {
        await _clearWindows(keys: [for (final id in ids) '$owner/$chatId/$id']);
        return;
      }
      await _channel.invokeMethod<void>('deleteMessages', {
        'keys': [for (final id in ids) '$owner/$chatId/$id'],
      });
    } catch (_) {}
  }
}
