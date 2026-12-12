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

  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    // webview_flutter_wkwebview: setBackgroundColor → setOpaque is
    // unimplemented on macOS and throws UnimplementedError.
    if (!Platform.isMacOS) {
      await controller.setBackgroundColor(Colors.transparent);
    }
    await controller.addJavaScriptChannel(
      kMiniAppBridgeChannel,
      onMessageReceived: (msg) => onBridgeMessage(msg.message),
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (pageUrl) {
          onPageStarted?.call(pageUrl);
          unawaited(
            controller.runJavaScript(
              miniAppProxyInjectionScript(channelName: kMiniAppBridgeChannel),
            ),
          );
        },
        onPageFinished: (pageUrl) {
          onPageFinished?.call(pageUrl);
          unawaited(
            controller.runJavaScript(
              miniAppProxyInjectionScript(channelName: kMiniAppBridgeChannel),
            ),
          );
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true) {
            onLoadError?.call(error.description);
          }
        },
      ),
    );
    await controller.loadRequest(Uri.parse(url));
    _controller = controller;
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
    _controller = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}
