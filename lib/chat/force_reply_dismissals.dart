import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local fallback when a cached chat still advertises a dismissed prompt.
/// Only opaque identifiers are stored, never message or draft contents.
class ForceReplyDismissals {
  const ForceReplyDismissals(this._prefs);

  final SharedPreferences _prefs;
  static const _limit = 256;

  String _digest(String value) => sha256.convert(utf8.encode(value)).toString();
  String _key(int account) => 'forceReply.v1.${_digest('$account')}';
  String _token(int account, int chat, int topic, int message) =>
      _digest('$account/$chat/$topic/$message');

  bool contains(int account, int chat, int topic, int message) =>
      _prefs
          .getStringList(_key(account))
          ?.contains(_token(account, chat, topic, message)) ??
      false;

  Future<void> remember(int account, int chat, int topic, int message) async {
    final key = _key(account);
    final token = _token(account, chat, topic, message);
    final previous = _prefs.getStringList(key) ?? const <String>[];
    try {
      // SharedPreferences updates its in-process cache before the disk write.
      await _prefs.setStringList(key, [
        token,
        ...previous.where((item) => item != token).take(_limit - 1),
      ]);
    } catch (_) {
      // Storage failure must not block TDLib's deleteChatReplyMarkup.
    }
  }
}
