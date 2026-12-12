import 'dart:io';

import 'package:flutter/services.dart';

enum TelegramProtocolHandlerStatus {
  defaultHandler,
  otherHandler,
  systemManaged,
  unsupported,
}

abstract final class TelegramProtocolHandler {
  static const _channel = MethodChannel('navo/telegram_protocol_handler');

  static Future<TelegramProtocolHandlerStatus> status() async {
    if (Platform.isIOS) return TelegramProtocolHandlerStatus.systemManaged;
    if (!Platform.isAndroid && !Platform.isMacOS && !Platform.isWindows) {
      return TelegramProtocolHandlerStatus.unsupported;
    }
    try {
      final raw = await _channel.invokeMethod<String>('status');
      return switch (raw) {
        'default' => TelegramProtocolHandlerStatus.defaultHandler,
        'other' => TelegramProtocolHandlerStatus.otherHandler,
        'systemManaged' => TelegramProtocolHandlerStatus.systemManaged,
        _ => TelegramProtocolHandlerStatus.unsupported,
      };
    } catch (_) {
      return TelegramProtocolHandlerStatus.unsupported;
    }
  }

  /// Performs only a user-initiated action. macOS can set the handler directly;
  /// Android and Windows open their system-owned default-app settings UI.
  static Future<bool> requestDefaultHandler() async {
    if (Platform.isIOS) return false;
    try {
      return await _channel.invokeMethod<bool>('requestDefault') ?? false;
    } catch (_) {
      return false;
    }
  }
}
