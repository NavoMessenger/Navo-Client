//
//  mini_app_webview_host.dart
//
//  Shared types / session contract for Mini App WebView backends.
//

import 'package:flutter/material.dart';

const kMiniAppBridgeChannel = 'NavoMiniAppBridge';

typedef MiniAppBridgeMessageCallback = void Function(String rawMessage);

/// Platform WebView session used by [MiniAppWebView].
abstract class MiniAppWebViewSession {
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  });

  Future<void> runJavaScript(String script);

  Future<void> reload();

  Future<void> dispose();

  Widget build(BuildContext context);
}
