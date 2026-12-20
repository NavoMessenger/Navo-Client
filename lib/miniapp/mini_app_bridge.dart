//
//  mini_app_bridge.dart
//
//  Minimal TelegramWebviewProxy event handling for Mini Apps.
//

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Events emitted by telegram-web-app.js via TelegramWebviewProxy.postEvent.
typedef MiniAppEventHandler =
    Future<void> Function(String eventType, String eventData);

/// JS injected before/after page load so Mini Apps can talk to the host.
class MiniAppChannel {
  MiniAppChannel(String url) : origin = Uri.parse(url).origin;
  final String origin;
  static final _random = Random.secure();
  final String _prefix = base64Url.encode(
    List.generate(24, (_) => _random.nextInt(256)),
  );
  String script(String name) => miniAppProxyInjectionScript(
    channelName: name,
    prefix: _prefix,
    origin: origin,
  );
  void receive(Object? raw, void Function(String) callback) {
    if (raw is String && raw.startsWith(_prefix)) {
      callback(raw.substring(_prefix.length));
    }
  }
}

String miniAppProxyInjectionScript({
  required String channelName,
  String prefix = '',
  String? origin,
}) =>
    '''
(function() {
  if (window !== window.top || window.TelegramWebviewProxy) return;
  if (${jsonEncode(origin)} && window.location.origin !== ${jsonEncode(origin)}) return;
  window.TelegramWebviewProxy = {
    postEvent: function(eventType, eventData) {
      try {
        var payload = ${jsonEncode(prefix)} + JSON.stringify({
          eventType: String(eventType || ''),
          eventData: (eventData === undefined || eventData === null)
              ? ''
              : (typeof eventData === 'string' ? eventData : JSON.stringify(eventData))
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
({String eventType, String eventData})? parseMiniAppBridgeMessage(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      final type = decoded['eventType']?.toString() ?? '';
      final value = decoded['eventData'];
      final data = value == null
          ? ''
          : value is String
          ? value
          : jsonEncode(value);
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
  Future<void> Function(Map<String, dynamic>)? onHapticFeedback,
  Future<void> Function(Map<String, dynamic>)? onSecondaryButton,
  Future<void> Function(Map<String, dynamic>)? onPopup,
  Future<void> Function(bool)? onClosingBehavior,
  Future<void> Function(String, Map<String, dynamic>)? onColor,
  Future<void> Function(String, Map<String, dynamic>)? onResponse,
  Future<void> Function(String, Map<String, dynamic>)? onOperation,
}) async {
  switch (eventType) {
    case 'web_app_ready':
      await onReady?.call();
    case 'web_app_close':
      await onClose();
    case 'web_app_data_send':
      final payload = _decodeMap(eventData);
      final value = payload == null ? eventData : payload['data'];
      if (value is String &&
          value.isNotEmpty &&
          utf8.encode(value).length <= 4096) {
        await onSendData(value);
      }
    case 'web_app_open_link':
      final url = miniAppLink(eventData);
      if (url != null) await onOpenLink(url);
    case 'web_app_open_tg_link':
      final url = miniAppLink(eventData, telegram: true);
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
      await onHapticFeedback?.call(_decodeMap(eventData) ?? {});
    case 'web_app_setup_secondary_button':
      await onSecondaryButton?.call(_decodeMap(eventData) ?? {});
    case 'web_app_setup_closing_behavior':
      await onClosingBehavior?.call(
        _decodeBool(eventData, 'need_confirmation'),
      );
    case 'web_app_open_popup':
      await onPopup?.call(_decodeMap(eventData) ?? {});
    case 'web_app_set_header_color':
    case 'web_app_set_background_color':
    case 'web_app_set_bottom_bar_color':
      await onColor?.call(eventType, _decodeMap(eventData) ?? {});
    case 'web_app_read_text_from_clipboard':
      // No verified attachment-menu entitlement. Complete the request without data.
      final request = _decodeMap(eventData)?['req_id'];
      if (request is String) {
        await onResponse?.call('clipboard_text_received', {'req_id': request});
      }
    case 'web_app_open_scan_qr_popup':
    case 'web_app_close_scan_qr_popup':
    case 'web_app_open_invoice':
    case 'web_app_request_phone':
    case 'web_app_request_write_access':
    case 'web_app_invoke_custom_method':
    case 'web_app_request_fullscreen':
    case 'web_app_exit_fullscreen':
      await onOperation?.call(eventType, _decodeMap(eventData) ?? {});
    case 'web_app_switch_inline_query':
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

String? miniAppLink(String data, {bool telegram = false}) {
  final map = _decodeMap(data);
  final path = map?['path_full'] ?? map?['path'];
  final value = map?['url'] ?? (telegram ? path : null) ?? data;
  if (value is! String ||
      value.isEmpty ||
      value.contains(RegExp(r'[\x00-\x20\\]'))) {
    return null;
  }
  var uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (telegram && !uri.hasScheme && !uri.hasAuthority) {
    uri = Uri.tryParse(
      'https://t.me/${value.replaceFirst(RegExp(r'^/+'), '')}',
    );
  }
  if (uri == null || uri.userInfo.isNotEmpty || uri.host.isEmpty) return null;
  if (telegram && uri.scheme == 'tg') return uri.toString();
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (telegram &&
      !const {
        'navo.social',
        't.me',
        'telegram.me',
        'www.t.me',
        'www.telegram.me',
      }.contains(uri.host)) {
    return null;
  }
  return uri.toString();
}

typedef MiniAppPopupButton = ({String id, String type, String text});
typedef MiniAppPopup = ({
  String title,
  String message,
  List<MiniAppPopupButton> buttons,
});

MiniAppPopup? parseMiniAppPopup(Map<String, dynamic> data) {
  final title = data['title'] ?? '';
  final message = data['message'];
  final raw = data['buttons'];
  if (title is! String ||
      title.length > 64 ||
      message is! String ||
      message.trim().isEmpty ||
      message.length > 256 ||
      raw is! List ||
      raw.isEmpty ||
      raw.length > 3) {
    return null;
  }
  final buttons = <MiniAppPopupButton>[];
  for (final item in raw) {
    if (item is! Map) return null;
    final id = item['id'] ?? '';
    final type = item['type'] ?? 'default';
    final text = item['text'] ?? '';
    if (id is! String ||
        id.length > 64 ||
        type is! String ||
        !const {
          'default',
          'destructive',
          'ok',
          'close',
          'cancel',
        }.contains(type) ||
        text is! String ||
        text.length > 64) {
      return null;
    }
    if ((type == 'default' || type == 'destructive') && text.trim().isEmpty) {
      return null;
    }
    buttons.add((id: id, type: type, text: text));
  }
  return (title: title, message: message, buttons: buttons);
}

/// Telegram's JS SDK exposes receiveEvent on WebView. Keep legacy fallbacks
/// for third-party wrappers, but dispatch through only one receiver.
String miniAppReceiveEventScript(String eventType, Object data) =>
    '''
(function() {
  try {
    var tg = window.Telegram || {};
    var targets = [tg.WebView, window.TelegramGameProxy, tg.WebApp];
    for (var i = 0; i < targets.length; i++) {
      var target = targets[i];
      if (target && typeof target.receiveEvent === 'function') {
        target.receiveEvent(${jsonEncode(eventType)}, ${jsonEncode(data)});
        return;
      }
    }
    if (typeof window.TelegramGameProxy_receiveEvent === 'function') {
      window.TelegramGameProxy_receiveEvent(${jsonEncode(eventType)}, ${jsonEncode(data)});
    }
  } catch (e) {}
})();
''';
