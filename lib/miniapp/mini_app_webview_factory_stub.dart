//
//  mini_app_webview_factory_stub.dart
//
//  Web / unsupported targets: no in-app Mini App WebView.
//

import 'mini_app_webview_host.dart';

bool get supportsMiniAppWebView => false;

Future<bool> canHostMiniAppWebView() async => false;

MiniAppWebViewSession? createMiniAppWebViewSession() => null;
