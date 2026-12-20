//
//  mini_app_webview_flutter.dart
//
//  Android / iOS / macOS Mini App WebView via webview_flutter.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'mini_app_bridge.dart';
import 'mini_app_upload.dart';
import 'mini_app_webview_host.dart';

class MiniAppFlutterWebViewSession implements MiniAppWebViewSession {
  WebViewController? _controller;
  bool _closed = false;
  late final MiniAppChannel _bridge;
  final _upload = MiniAppUpload();

  Future<void> _installProxy() async {
    try {
      await runJavaScript(_bridge.script(kMiniAppBridgeChannel));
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
    _bridge = MiniAppChannel(url);
    final controller = _controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (_closed) return;
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      await platform.setOnShowFileSelector(_upload.choose);
    } else if (Platform.isMacOS && platform is WebKitWebViewController) {
      try {
        await miniAppUploadChannel.invokeMethod<void>(
          'install',
          platform.webViewIdentifier,
        );
      } on PlatformException catch (error) {
        debugPrint('Mini App upload panel unavailable: ${error.code}');
      } on MissingPluginException {
        debugPrint('Mini App upload panel unavailable on this engine');
      }
    }
    // webview_flutter_wkwebview: setBackgroundColor → setOpaque is
    // unimplemented on macOS and throws UnimplementedError.
    if (_closed) return;
    if (!Platform.isMacOS) {
      await controller.setBackgroundColor(Colors.transparent);
    }
    if (_closed) return;
    await controller.addJavaScriptChannel(
      kMiniAppBridgeChannel,
      onMessageReceived: (msg) => _bridge.receive(msg.message, onBridgeMessage),
    );
    if (_closed) return;
    // The SDK posts button and theme requests while parsing the first script.
    // A page-finished injection alone misses these initial events.
    final id = switch (platform) {
      final AndroidWebViewController c => c.webViewIdentifier,
      final WebKitWebViewController c => c.webViewIdentifier,
      _ => null,
    };
    if (id != null) {
      try {
        await const MethodChannel('navo/mini_app_bridge').invokeMethod<void>(
          'install',
          {'id': id, 'source': _bridge.script(kMiniAppBridgeChannel)},
        );
      } on Exception {
        // Older engines still get the navigation callbacks below.
      }
    }
    if (_closed) return;
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (pageUrl) {
          _upload.invalidate();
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
    if (controller != null) {
      await controller.runJavaScript(
        "if (location.origin === ${jsonEncode(_bridge.origin)}) { $script }",
      );
    }
  }

  @override
  Future<void> reload() async {
    final controller = _controller;
    if (controller != null) await controller.reload();
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    _upload.close();
    _controller = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}
