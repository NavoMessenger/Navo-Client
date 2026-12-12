//
//  mini_app_window_bootstrap_io.dart
//

import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';

import 'mini_app_window_main.dart';
import 'mini_app_window_protocol.dart';

/// Returns true when this engine is a Mini App child window (and has started).
Future<bool> tryRunMiniAppWindow() async {
  if (kIsWeb) return false;
  if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    return false;
  }
  try {
    final windowController = await WindowController.fromCurrentEngine();
    if (!isMiniAppWindowArguments(windowController.arguments)) {
      return false;
    }
    await runMiniAppWindow(windowController);
    return true;
  } catch (_) {
    // Main window / plugin not ready — fall through to normal bootstrap.
    return false;
  }
}
