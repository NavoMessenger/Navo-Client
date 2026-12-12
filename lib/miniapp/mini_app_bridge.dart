//
//  mini_app_bridge.dart
//
//  Minimal TelegramWebviewProxy event handling for Mini Apps.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Events emitted by telegram-web-app.js via TelegramWebviewProxy.postEvent.
typedef MiniAppEventHandler =
    Future<void> Function(String eventType, String eventData);

/// JS injected before/after page load so Mini Apps can talk to the host.
String miniAppProxyInjectionScript({required String channelName}) =>
    '''
(function() {
  if (window.TelegramWebviewProxy) return;
  window.TelegramWebviewProxy = {
    postEvent: function(eventType, eventData) {
      try {
        var payload = JSON.stringify({
          eventType: String(eventType || ''),
          eventData: (eventData === undefined || eventData === null)
              ? ''
              : String(eventData)
        });
        if (window.$channelName && window.$channelName.postMessage) {
          window.$channelName.postMessage(payload);
        } else if (window.chrome && window.chrome.webview &&
                   window.chrome.webview.postMessage) {
          window.chrome.webview.postMessage(payload);
        }
      } catch (e) {}
    }
  };
})();
''';

/// Parse a bridge message into (eventType, eventData).
({String eventType, String eventData})? parseMiniAppBridgeMessage(
  String raw,
) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      final type = decoded['eventType']?.toString() ?? '';
      final data = decoded['eventData']?.toString() ?? '';
      if (type.isEmpty) return null;
      return (eventType: type, eventData: data);
    }
  } catch (_) {
    // Some hosts may deliver "eventType\neventData".
    final parts = raw.split('\n');
    if (parts.isNotEmpty && parts.first.isNotEmpty) {
      return (
        eventType: parts.first,
        eventData: parts.length > 1 ? parts.sublist(1).join('\n') : '',
      );
    }
  }
  return null;
}

/// Dispatch known Mini App events; unknown ones are ignored (logged in debug).
Future<void> handleMiniAppEvent({
  required String eventType,
  required String eventData,
  required Future<void> Function() onClose,
  required Future<void> Function(String data) onSendData,
  required Future<void> Function(String url) onOpenLink,
  required Future<void> Function(String url) onOpenTelegramLink,
  Future<void> Function()? onReady,
  Future<void> Function()? onExpand,
  Future<void> Function(Map<String, dynamic> data)? onSetupMainButton,
  Future<void> Function(bool isVisible)? onSetupBackButton,
  Future<void> Function(bool isVisible)? onSetupSettingsButton,
  Future<void> Function()? onRequestTheme,
  Future<void> Function()? onRequestViewport,
  Future<void> Function()? onRequestSafeArea,
  Future<void> Function()? onHapticFeedback,
}) async {
  switch (eventType) {
    case 'web_app_ready':
      await onReady?.call();
    case 'web_app_close':
      await onClose();
    case 'web_app_data_send':
      await onSendData(eventData);
    case 'web_app_open_link':
      final url = _extractUrl(eventData);
      if (url != null) await onOpenLink(url);
    case 'web_app_open_tg_link':
      final url = _extractUrl(eventData) ?? _extractPathUrl(eventData);
      if (url != null) await onOpenTelegramLink(url);
    case 'web_app_expand':
      await onExpand?.call();
    case 'web_app_setup_main_button':
      final data = _decodeMap(eventData);
      if (data != null) await onSetupMainButton?.call(data);
    case 'web_app_setup_back_button':
      await onSetupBackButton?.call(_decodeBool(eventData, 'is_visible'));
    case 'web_app_setup_settings_button':
      await onSetupSettingsButton?.call(_decodeBool(eventData, 'is_visible'));
    case 'web_app_request_theme':
      await onRequestTheme?.call();
    case 'web_app_request_viewport':
      await onRequestViewport?.call();
    case 'web_app_request_safe_area':
    case 'web_app_request_content_safe_area':
      await onRequestSafeArea?.call();
    case 'web_app_trigger_haptic_feedback':
      await onHapticFeedback?.call();
    case 'web_app_set_header_color':
    case 'web_app_set_background_color':
    case 'web_app_set_bottom_bar_color':
    case 'web_app_switch_inline_query':
    case 'web_app_open_invoice':
    case 'web_app_open_popup':
    case 'web_app_read_text_from_clipboard':
      if (kDebugMode) {
        debugPrint('MiniApp unused event: $eventType');
      }
    default:
      if (kDebugMode) {
        debugPrint('MiniApp unknown event: $eventType');
      }
  }
}

Map<String, dynamic>? _decodeMap(String eventData) {
  if (eventData.isEmpty) return null;
  try {
    final decoded = jsonDecode(eventData);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (_) {}
  return null;
}

bool _decodeBool(String eventData, String key) {
  final map = _decodeMap(eventData);
  final value = map?[key];
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == 'true' || value == '1';
  return false;
}

String? _extractUrl(String eventData) {
  if (eventData.isEmpty) return null;
  try {
    final decoded = jsonDecode(eventData);
    if (decoded is Map) {
      final url = decoded['url']?.toString();
      if (url != null && url.isNotEmpty) return url;
      final path = decoded['path_full']?.toString();
      if (path != null && path.isNotEmpty) {
        return path.startsWith('http') ? path : 'https://t.me$path';
      }
    }
  } catch (_) {}
  if (eventData.startsWith('http') || eventData.startsWith('tg:')) {
    return eventData;
  }
  return null;
}

String? _extractPathUrl(String eventData) {
  try {
    final decoded = jsonDecode(eventData);
    if (decoded is Map) {
      final path = decoded['path_full']?.toString() ??
          decoded['path']?.toString() ??
          '';
      if (path.isEmpty) return null;
      if (path.startsWith('http') || path.startsWith('tg:')) return path;
      final normalized = path.startsWith('/') ? path : '/$path';
      return 'https://t.me$normalized';
    }
  } catch (_) {}
  return null;
}

/// Build a receiveEvent JS call for theme/viewport updates.
String miniAppReceiveEventScript(String eventType, Object data) {
  final json = jsonEncode(data);
  return '''
(function() {
  try {
    if (window.Telegram && window.Telegram.WebApp &&
        typeof window.Telegram.WebApp.receiveEvent === 'function') {
      window.Telegram.WebApp.receiveEvent(${jsonEncode(eventType)}, $json);
    }
  } catch (e) {}
})();
''';
}
