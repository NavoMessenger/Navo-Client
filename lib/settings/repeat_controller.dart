//
//  repeat_controller.dart
//
//  Master repeat toggle: when enabled, eligible group/private chat messages
//  offer Repeat in their action menu (forwardMessages with send_copy).
//  Default off.
//

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RepeatController extends ChangeNotifier {
  RepeatController._();
  static final RepeatController shared = RepeatController._();

  static const _enabledKey = 'repeatPlusOneEnabled';

  SharedPreferences? _prefs;
  bool _enabled = false;

  bool get enabled => _enabled;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _enabled = prefs.getBool(_enabledKey) ?? false;
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    await _prefs?.setBool(_enabledKey, value);
    notifyListeners();
  }
}
