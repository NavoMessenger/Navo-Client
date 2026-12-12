//
//  desktop_window.dart
//
//  Desktop OS window helpers (system fullscreen).
//

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controls the host OS window for macOS / Windows.
class DesktopWindow {
  DesktopWindow._();

  static const _channel = MethodChannel('navo/window');

  static bool get isSupported =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows);

  static Future<bool> isFullScreen() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isFullScreen') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setFullScreen(bool enabled) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('setFullScreen', enabled);
    } catch (_) {}
  }

  /// Brings the app window to the foreground (e.g. OS deep links arriving
  /// while the app is running in the background).
  static Future<void> activateWindow() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('activate');
    } catch (_) {}
  }
}
