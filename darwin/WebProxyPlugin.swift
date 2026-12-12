import Foundation
import WebKit
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// Private carrier only. Never changes Mini App cookies, process pools or policy.
final class NavoWebProxyPlugin: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  private let channel: FlutterMethodChannel
  private let messenger: FlutterBinaryMessenger
  private let isProbe: Bool
  private var probes: [String:NavoWebProxyPlugin] = [:]
  private var view: WKWebView?
  private var generation = 0
  private var origin = ""
  private var initialURL = ""
  private var nonce = ""
  private var handlers: WKUserContentController?
  private static var owner: NavoWebProxyPlugin?

  static func install(messenger: FlutterBinaryMessenger) {
    owner?.dispose()
    owner = NavoWebProxyPlugin(messenger: messenger)
  }
  private init(messenger: FlutterBinaryMessenger, channelName: String = "navo/web_proxy") {
    self.messenger = messenger
    isProbe = channelName != "navo/web_proxy"
    channel = FlutterMethodChannel(name:channelName,binaryMessenger:messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call,result:result) }
  }
  private func dispose() {
    for probe in probes.values { probe.dispose() }
    probes.removeAll()
    stop()
    channel.setMethodCallHandler(nil)
  }
  private func stop() {
    handlers?.removeScriptMessageHandler(forName: "navoWebProxy")
    handlers?.removeAllUserScripts()
    view?.stopLoading()
    view?.navigationDelegate = nil
    view?.uiDelegate = nil
    view = nil
    handlers = nil
  }
  private func fail() {
    let value = generation
    stop()
    channel.invokeMethod("event", arguments: ["generation":value, "kind":"failed"])
  }
  private func allowedOrigin(_ url: URL?) -> Bool {
    guard let url = url, url.scheme == "https", url.user == nil, url.password == nil,
      url.port == nil || url.port == 443, let host = url.host else { return false }
    return "https://\(host.lowercased())" == origin
  }
  private func allowedDocument(_ url: URL?) -> Bool {
    guard allowedOrigin(url), let url = url, let initial = URL(string:initialURL), url.path == initial.path else { return false }
    return (url.query == nil || url.query == initial.query) &&
      (url.fragment == nil || url.fragment == initial.fragment)
  }
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "stop" { stop(); result(nil); return }
    guard let args = call.arguments as? [String:Any] else {
      result(FlutterError(code:"arguments",message:"Invalid WEB arguments",details:nil)); return
    }
    if call.method == "createProbe" {
      guard !isProbe, let id = args["id"] as? String,
        id.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil,
        probes[id] == nil, probes.count < 2 else {
        result(FlutterError(code:"web_proxy_probe_busy",message:"WEB probe unavailable",details:nil)); return
      }
      probes[id] = NavoWebProxyPlugin(messenger:messenger,channelName:"navo/web_proxy/probe/\(id)")
      result(nil)
    } else if call.method == "disposeProbe" {
      if !isProbe, let id = args["id"] as? String { probes.removeValue(forKey:id)?.dispose() }
      result(nil)
    } else if call.method == "start" {
      stop()
      guard let g = args["generation"] as? Int, let o = args["origin"] as? String,
        let u = args["url"] as? String, let n = args["nonce"] as? String,
        let script = args["script"] as? String, let url = URL(string:u) else {
        result(FlutterError(code:"arguments",message:"Invalid WEB configuration",details:nil)); return
      }
      generation = g; origin = o; initialURL = u; nonce = n
      guard allowedOrigin(url) else {
        result(FlutterError(code:"origin",message:"Invalid WEB origin",details:nil)); return
      }
      let config = WKWebViewConfiguration()
      config.websiteDataStore = .nonPersistent()
      config.preferences.javaScriptCanOpenWindowsAutomatically = false
      #if os(iOS)
      config.allowsInlineMediaPlayback = false
      config.allowsAirPlayForMediaPlayback = false
      config.allowsPictureInPictureMediaPlayback = false
      config.mediaTypesRequiringUserActionForPlayback = .all
      #else
      config.mediaTypesRequiringUserActionForPlayback = .all
      #endif
      let controller = WKUserContentController()
      controller.add(self, name:"navoWebProxy")
      controller.addUserScript(WKUserScript(source:script, injectionTime:.atDocumentStart, forMainFrameOnly:true))
      config.userContentController = controller
      handlers = controller
      let webView = WKWebView(frame:.zero, configuration:config)
      #if os(iOS)
      webView.isUserInteractionEnabled = false
      #endif
      webView.navigationDelegate = self; webView.uiDelegate = self
      view = webView
      webView.load(URLRequest(url:url, cachePolicy:.reloadIgnoringLocalCacheData))
      result(nil)
    } else if call.method == "send" {
      guard let g = args["generation"] as? Int, g == generation,
        let message = args["message"] as? String, message.utf8.count <= 1_400_000,
        let webView = view else { result(nil); return }
      // Message is a Dart JSON object, never a URL or executable caller script.
      guard let data = message.data(using:.utf8), let object = try? JSONSerialization.jsonObject(with:data),
        let canonical = try? JSONSerialization.data(withJSONObject:object),
        let json = String(data:canonical,encoding:.utf8) else {
        result(FlutterError(code:"message",message:"Invalid WEB message",details:nil)); return
      }
      webView.evaluateJavaScript("window.__navoWebProxyReceive(\(json));") { [weak self] _, error in
        if error != nil, self?.generation == g { self?.fail() }
      }
      result(nil)
    } else { result(FlutterMethodNotImplemented) }
  }
  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard userContentController === handlers, message.webView === view, message.frameInfo.isMainFrame,
      message.frameInfo.securityOrigin.protocol == "https",
      "https://\(message.frameInfo.securityOrigin.host.lowercased())" == origin,
      [0,443].contains(message.frameInfo.securityOrigin.port), allowedDocument(view?.url),
      let raw = message.body as? String, raw.utf8.count <= 1_400_000,
      let data = raw.data(using:.utf8), let value = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
      value["n"] as? String == nonce else { return }
    channel.invokeMethod("event", arguments:["generation":generation,"kind":"message","message":raw])
  }
  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
    guard webView === view, navigationAction.targetFrame?.isMainFrame == true,
      allowedOrigin(navigationAction.request.url), navigationAction.request.url?.absoluteString == initialURL else {
      decisionHandler(.cancel); return
    }
    decisionHandler(.allow)
  }
  func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { if webView === view { fail() } }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    if webView === view && (error as NSError).code != NSURLErrorCancelled { fail() }
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if webView === view { fail() } }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if webView === view { fail() } }
  func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
               completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?)->Void) {
    if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
      completionHandler(.performDefaultHandling,nil)
    } else { completionHandler(.cancelAuthenticationChallenge,nil) }
  }
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
               for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures)->WKWebView? { nil }
  @available(iOS 15.0, macOS 12.0, *)
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
               initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
               decisionHandler: @escaping (WKPermissionDecision)->Void) { decisionHandler(.deny) }
  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ()->Void) { completionHandler() }
  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool)->Void) { completionHandler(false) }
  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?)->Void) { completionHandler(nil) }
}
