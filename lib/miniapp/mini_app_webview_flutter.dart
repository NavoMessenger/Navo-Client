//
//  mini_app_webview_flutter.dart
//
//  Android / iOS / macOS Mini App WebView via webview_flutter.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'mini_app_bridge.dart';
import 'mini_app_webview_host.dart';

class MiniAppFlutterWebViewSession implements MiniAppWebViewSession {
  WebViewController? _controller;
  bool _closed = false;

  Future<void> _installProxy() async {
    try {
      await runJavaScript(
        miniAppProxyInjectionScript(channelName: kMiniAppBridgeChannel),
      );
    } on Exception {
      // Navigation can replace the document while injection is in flight.
    }
  }

  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) async {
    final controller = _controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    // webview_flutter_wkwebview: setBackgroundColor → setOpaque is
    // unimplemented on macOS and throws UnimplementedError.
    if (_closed) return;
    if (!Platform.isMacOS) {
      await controller.setBackgroundColor(Colors.transparent);
    }
    if (_closed) return;
    await controller.addJavaScriptChannel(
      kMiniAppBridgeChannel,
      onMessageReceived: (msg) => onBridgeMessage(msg.message),
    );
    if (_closed) return;
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (pageUrl) {
          onPageStarted?.call(pageUrl);
          unawaited(_installProxy());
        },
        onPageFinished: (pageUrl) {
          onPageFinished?.call(pageUrl);
          unawaited(_installProxy());
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true) {
            onLoadError?.call(error.description);
          }
        },
      ),
    );
    if (!_closed) await controller.loadRequest(Uri.parse(url));
  }

  @override
  Future<void> runJavaScript(String script) async {
    final controller = _controller;
    if (controller != null) await controller.runJavaScript(script);
  }

  @override
  Future<void> reload() async {
    final controller = _controller;
    if (controller != null) await controller.reload();
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    _controller = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}
