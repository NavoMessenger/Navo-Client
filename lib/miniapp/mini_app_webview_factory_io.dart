//
//  mini_app_webview_factory_io.dart
//
//  IO targets: Android / iOS / macOS (webview_flutter) + Windows (WebView2).
//

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'mini_app_webview_flutter.dart';
import 'mini_app_webview_host.dart';
import 'mini_app_webview_windows.dart';

/// Whether this platform can host an in-app Mini App WebView in principle.
bool get supportsMiniAppWebView {
  if (kIsWeb) return false;
  return Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;
}

/// Runtime readiness (e.g. WebView2 installed on Windows).
Future<bool> canHostMiniAppWebView() async {
  if (!supportsMiniAppWebView) return false;
  if (Platform.isWindows) return isWindowsWebView2Available();
  return true;
}

MiniAppWebViewSession? createMiniAppWebViewSession() {
  if (Platform.isWindows) return MiniAppWindowsWebViewSession();
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    return MiniAppFlutterWebViewSession();
  }
  return null;
}
