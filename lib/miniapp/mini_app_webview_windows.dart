//
//  mini_app_webview_windows.dart
//
//  Windows Mini App WebView via webview_windows (WebView2).
//  Only this file imports package:webview_windows.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart' as win;

import 'mini_app_webview_host.dart';

/// Whether the WebView2 runtime is present on this machine.
Future<bool> isWindowsWebView2Available() async {
  final version = await win.WebviewController.getWebViewVersion();
  return version != null;
}

class MiniAppWindowsWebViewSession implements MiniAppWebViewSession {
  win.WebviewController? _controller;
  StreamSubscription<dynamic>? _messageSub;
  bool _closed = false;

  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) async {
    final available = await isWindowsWebView2Available();
    if (_closed) return;
    if (!available) {
      throw StateError('WebView2 Runtime is not installed');
    }
    final controller = win.WebviewController();
    await controller.initialize();
    if (_closed) {
      await controller.dispose();
      return;
    }
    _controller = controller;
    await controller.setBackgroundColor(Colors.transparent);
    if (_closed) return;
    await controller.addScriptToExecuteOnDocumentCreated('''
(function() {
  window.TelegramWebviewProxy = {
    postEvent: function(eventType, eventData) {
      try {
        var payload = JSON.stringify({
          eventType: String(eventType || ''),
          eventData: (eventData === undefined || eventData === null)
              ? ''
              : String(eventData)
        });
        if (window.chrome && window.chrome.webview &&
            window.chrome.webview.postMessage) {
          window.chrome.webview.postMessage(payload);
        }
      } catch (e) {}
    }
  };
})();
''');
    if (_closed) return;
    _messageSub = controller.webMessage.listen((message) {
      if (message is String) {
        onBridgeMessage(message);
      } else {
        try {
          onBridgeMessage(jsonEncode(message));
        } catch (_) {
          onBridgeMessage(message.toString());
        }
      }
    });
    onPageStarted?.call(url);
    await controller.loadUrl(url);
    if (!_closed) onPageFinished?.call(url);
  }

  @override
  Future<void> runJavaScript(String script) async {
    final controller = _controller;
    if (controller != null) await controller.executeScript(script);
  }

  @override
  Future<void> reload() async {
    final controller = _controller;
    if (controller != null) await controller.reload();
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    final controller = _controller;
    _controller = null;
    try {
      await _messageSub?.cancel();
    } finally {
      _messageSub = null;
      await controller?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return win.Webview(controller);
  }
}
