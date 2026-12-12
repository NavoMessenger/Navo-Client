//
//  app_lock_controller.dart
//
//  App Lock + optional decoy PIN. Persists enabled/pin hashes; locks on
//  background. Decoy unlock shows an empty chat list.
//

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/prefs_migration.dart';

class AppLockController extends ChangeNotifier {
  AppLockController._();
  static final AppLockController shared = AppLockController._();

  static const _enabledKey = 'navo.appLock.enabled';
  static const _pinHashKey = 'navo.appLock.pinHash';
  static const _decoyPinHashKey = 'navo.appLock.decoyPinHash';

  SharedPreferences? _prefs;
  var _enabled = false;
  String? _pinHash;
  String? _decoyPinHash;
  var _locked = false;
  var _decoyMode = false;

  bool get enabled => _enabled;
  bool get locked => _locked;
  bool get decoyMode => _decoyMode;
  bool get hasDecoyPin =>
      _decoyPinHash != null && _decoyPinHash!.isNotEmpty;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _enabled = PrefsMigration.getBool(prefs, _enabledKey) ?? false;
    _pinHash = PrefsMigration.getString(prefs, _pinHashKey);
    _decoyPinHash = PrefsMigration.getString(prefs, _decoyPinHashKey);
    final hasPin = _pinHash != null && _pinHash!.isNotEmpty;
    if (!hasPin) {
      _enabled = false;
    }
    _locked = _enabled && hasPin;
    _decoyMode = false;
  }

  static String hashPin(String pin) =>
      sha256.convert(utf8.encode(pin)).toString();

  static bool isValidPin(String pin) => RegExp(r'^\d{4,}$').hasMatch(pin);

  Future<void> setPin(String pin) async {
    // Decoy session must not alter real lock settings.
    if (_decoyMode || !isValidPin(pin)) return;
    final hash = hashPin(pin);
    _pinHash = hash;
    if (_decoyPinHash == hash) {
      _decoyPinHash = null;
    }
    _enabled = true;
    _locked = false;
    _decoyMode = false;
    notifyListeners();
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, true);
    await prefs.setString(_pinHashKey, hash);
    if (_decoyPinHash == null) {
      await prefs.remove(_decoyPinHashKey);
    }
  }

  Future<bool> setDecoyPin(String? pin) async {
    if (_decoyMode) return false;
    if (pin == null || pin.isEmpty) {
      _decoyPinHash = null;
      notifyListeners();
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      await prefs.remove(_decoyPinHashKey);
      return true;
    }
    if (!isValidPin(pin)) return false;
    final hash = hashPin(pin);
    if (hash == _pinHash) return false;
    _decoyPinHash = hash;
    notifyListeners();
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setString(_decoyPinHashKey, hash);
    return true;
  }

  Future<void> clearPin() async {
    if (_decoyMode) return;
    await disable();
  }

  bool verifyPin(String pin) {
    if (!_enabled || _pinHash == null) return false;
    final hash = hashPin(pin);
    if (_decoyPinHash != null &&
        _decoyPinHash!.isNotEmpty &&
        hash == _decoyPinHash) {
      _decoyMode = true;
      _locked = false;
      notifyListeners();
      return true;
    }
    if (hash == _pinHash) {
      _decoyMode = false;
      _locked = false;
      notifyListeners();
      return true;
    }
    return false;
  }

  void lock() {
    if (!_enabled || _pinHash == null || _pinHash!.isEmpty) return;
    if (_locked && !_decoyMode) return;
    _locked = true;
    _decoyMode = false;
    notifyListeners();
  }

  void onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      lock();
    }
  }

  Future<void> disable() async {
    // Closing app lock from a decoy session would expose the real vault.
    if (_decoyMode) return;
    _enabled = false;
    _pinHash = null;
    _decoyPinHash = null;
    _locked = false;
    _decoyMode = false;
    notifyListeners();
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
    await prefs.remove(_pinHashKey);
    await prefs.remove(_decoyPinHashKey);
  }
}
