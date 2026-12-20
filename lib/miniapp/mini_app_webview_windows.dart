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

import 'mini_app_bridge.dart';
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
  late final MiniAppChannel _bridge;
  StreamSubscription<win.LoadingState>? _loadingSub;
  StreamSubscription<win.WebErrorStatus>? _errorSub;
  StreamSubscription<String>? _urlSub;

  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) async {
    _bridge = MiniAppChannel(url);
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
    await controller.addScriptToExecuteOnDocumentCreated(
      _bridge.script(kMiniAppBridgeChannel),
    );
    if (_closed) return;
    var currentUrl = url;
    _urlSub = controller.url.listen((value) => currentUrl = value);
    _loadingSub = controller.loadingState.listen((state) {
      if (_closed) return;
      if (state == win.LoadingState.loading) onPageStarted?.call(currentUrl);
      if (state == win.LoadingState.navigationCompleted) {
        onPageFinished?.call(currentUrl);
      }
    });
    _errorSub = controller.onLoadError.listen((error) {
      if (!_closed) onLoadError?.call(error.name);
    });
    _messageSub = controller.webMessage.listen((message) {
      _bridge.receive(message, onBridgeMessage);
    });
    await controller.loadUrl(url);
  }

  @override
  Future<void> runJavaScript(String script) async {
    final controller = _controller;
    if (controller != null) {
      await controller.executeScript(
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
    final controller = _controller;
    _controller = null;
    try {
      await Future.wait([
        if (_messageSub != null) _messageSub!.cancel(),
        if (_urlSub != null) _urlSub!.cancel(),
        if (_loadingSub != null) _loadingSub!.cancel(),
        if (_errorSub != null) _errorSub!.cancel(),
      ]);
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
