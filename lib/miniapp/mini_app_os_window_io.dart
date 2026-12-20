//
//  mini_app_os_window_io.dart
//
//  Controls the Mini App *child* OS window via navo/miniapp_window.
//  Do NOT use package:window_manager here — it targets the main window and
//  would resize/close the whole app.
//

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'mini_app_window_protocol.dart';

const _channel = MethodChannel('navo/miniapp_window');

bool get _supported =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

Future<void> miniAppOsWindowConfigure({
  required double width,
  required double height,
  String title = '',
}) async {
  if (!_supported) return;
  try {
    await _channel.invokeMethod<void>('configure', {
      'width': width,
      'height': height,
      'title': title,
      'center': true,
    });
  } catch (_) {}
}

Future<void> miniAppOsWindowSetExpanded(bool expanded) async {
  if (!_supported) return;
  try {
    if (expanded) {
      await _channel.invokeMethod<void>('maximize');
    } else {
      await _channel.invokeMethod<void>('unmaximize');
      await _channel.invokeMethod<void>('configure', {
        'width': kMiniAppWindowWidth,
        'height': kMiniAppWindowHeight,
        'center': true,
      });
    }
  } catch (_) {}
}

Future<void> miniAppOsWindowClose() async {
  if (!_supported) return;
  try {
    await _channel.invokeMethod<void>('close');
  } catch (_) {}
}

Future<bool> miniAppOsWindowIsMaximized() async {
  if (!_supported) return false;
  try {
    return await _channel.invokeMethod<bool>('isMaximized') ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> miniAppOsFullscreen(bool enabled) => Platform.isWindows
    ? _channel.invokeMethod<void>('miniAppFullscreen', {'enabled': enabled})
    : _channel.invokeMethod<void>(
        enabled ? 'enterFullscreen' : 'exitFullscreen',
      );
