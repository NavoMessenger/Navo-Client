import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('navo/miniapp_window');

Future<void> registerDesktopAuxNativeCloseHandler(
  Future<void> Function()? handler,
) async {
  _channel.setMethodCallHandler(
    handler == null
        ? null
        : (call) async {
            if (call.method == 'nativeCloseRequested') {
              await handler();
            }
          },
  );
}

bool get _supported =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

Future<void> configureDesktopAuxWindow({
  required double width,
  required double height,
  required String title,
}) async {
  if (!_supported) return;
  await _safe('configure', {
    'width': width,
    'height': height,
    'title': title,
    'center': true,
  });
}

Future<void> setDesktopAuxWindowFullscreen(bool value) =>
    _safe(value ? 'enterFullscreen' : 'exitFullscreen');

Future<void> setDesktopAuxWindowAlwaysOnTop(bool value) =>
    _safe('setAlwaysOnTop', {'value': value});

Future<void> hideDesktopAuxWindow() => _safe('hide');

/// Exits a native fullscreen/maximized state and hides the child window.
///
/// Unlike cosmetic window operations this is deliberately strict: releasing
/// the last Flutter texture after a failed fullscreen transition can strand a
/// texture-less black fullscreen Space. The caller must not tear media down
/// until native confirms this barrier.
Future<void> prepareDesktopAuxWindowForHide() =>
    _channel.invokeMethod<void>('prepareForHide');

Future<void> closeDesktopAuxWindow() => _safe('close');

Future<void> _safe(String method, [Object? arguments]) async {
  if (!_supported) return;
  try {
    await _channel.invokeMethod<void>(method, arguments);
  } catch (_) {}
}
