import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';

import 'desktop_aux_window_main.dart';
import 'desktop_aux_window_protocol.dart';

Future<bool> tryRunDesktopAuxWindow() async {
  if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) return false;
  late final WindowController controller;
  try {
    controller = await WindowController.fromCurrentEngine();
  } catch (_) {
    // This is the main engine (or the multi-window plugin is unavailable).
    return false;
  }

  final args = DesktopAuxWindowArgs.tryParse(controller.arguments);
  if (args == null) return false;

  // Once the native arguments identify this engine as an auxiliary window it
  // must never fall through to the main application bootstrap. In particular,
  // a transient ready/IPC failure used to start SharedPreferences, lifecycle,
  // TDLib and the root widget tree inside the media engine. Besides the noisy
  // MissingPluginExceptions, that second bootstrap could replace or corrupt
  // the active video controller while a playback-rate command was in flight.
  try {
    await runDesktopAuxWindow(controller, args);
  } catch (error, stackTrace) {
    if (kDebugMode) {
      debugPrint(
        '[desktop-aux] claimed child bootstrap failed: $error\n$stackTrace',
      );
    }
  }
  return true;
}
