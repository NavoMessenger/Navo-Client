import Foundation
import WidgetSandbox
#if os(iOS)
import UIKit
import Flutter
#else
import AppKit
import FlutterMacOS
#endif

/// Only validated render operations reach WebKit. The bot's scripts run in
/// QuickJS, with the official SDK's strict quotas and network policy.
final class TelegramWidgetPlugin {
  private static let store = UserDefaults(suiteName: "im.navo.widget-storage")!
  private static var session: [String: [String: String]] = [:]

  static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #else
    let messenger = registrar.messenger
    #endif
    registrar.register(WidgetFactory(messenger), withId: "navo/telegram_widget")
    let channel = FlutterMethodChannel(name: "navo/widgets", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let keys: [String]
      switch call.method {
      case "clearStorage":
        guard let owner = args["owner"] as? NSNumber else { result(nil); return }
        let prefix = "\(owner.stringValue)/"
        keys = Set(store.dictionaryRepresentation().keys).union(session.keys).filter { $0.hasPrefix(prefix) }
      case "deleteMessages": keys = args["keys"] as? [String] ?? []
      default: result(FlutterMethodNotImplemented); return
      }
      for key in keys { store.removeObject(forKey: key); session.removeValue(forKey: key) }
      result(nil)
    }
  }

  private final class WidgetFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    #if os(iOS)
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    #else
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
    #endif
    #if os(iOS)
    func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
      if #available(iOS 16.0, *) { return WidgetView(frame: frame, id: id, args: args, messenger: messenger) }
      return UnavailableWidget(frame: frame, label: (args as? [String: Any])?["unsupportedLabel"] as? String ?? "")
    }
    #else
    func create(withViewIdentifier id: Int64, arguments args: Any?) -> NSView {
      WidgetView(frame: .zero, id: id, args: args, messenger: messenger)
    }
    #endif
  }

  #if os(iOS)
  private final class UnavailableWidget: NSObject, FlutterPlatformView {
    let label: UILabel
    init(frame: CGRect, label text: String) { label = UILabel(frame: frame); label.text = text; super.init() }
    func view() -> UIView { label }
  }
  #endif

  @available(iOS 16.0, *)
  fileprivate final class WidgetView: PlatformView {
    private var host: WidgetHost?
    private let channel: FlutterMethodChannel
    private var lastChange: String?
    init(frame: CGRect, id: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
      channel = FlutterMethodChannel(name: "navo/telegram_widget/\(id)", binaryMessenger: messenger)
      super.init(frame: frame)
      let p = args as? [String: Any] ?? [:]
      let key = p["storageKey"] as? String ?? ""
      var options = WidgetHost.Options()
      options.sharedWebKit = true
      options.sharedValidatorThread = true
      options.pools = true
      options.features = ["webAnimations"]
      options.locale = p["locale"] as? String ?? "en-US"
      options.storage = WidgetStorage(local: store.dictionary(forKey: key) as? [String: String] ?? [:], session: session[key] ?? [:])
      options.data = Self.data(p)
      let v = p["viewer"] as? [String: Any] ?? [:]
      options.context = WidgetContext(
        isCopy: p["isCopy"] as? Bool ?? false, canQuery: p["canQuery"] as? Bool ?? false,
        backgroundQuery: p["backgroundQuery"] as? Bool ?? false,
        chatType: WidgetChatType(rawValue: p["chatType"] as? String ?? "private"),
        viewer: WidgetViewer(id: (v["id"] as? NSNumber)?.int64Value ?? 0,
          firstName: v["firstName"] as? String, lastName: v["lastName"] as? String,
          isPremium: v["isPremium"] as? Bool ?? false))
      do {
        let h = try WidgetHost(html: p["html"] as? String ?? "", theme: Self.theme(p),
          width: CGFloat((p["width"] as? NSNumber)?.doubleValue ?? 300), options: options)
        host = h
        h.stoppedLabel = p["failedLabel"] as? String ?? ""
        h.view.frame = bounds
        #if os(iOS)
        h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #else
        h.view.autoresizingMask = [.width, .height]
        #endif
        addSubview(h.view)
        h.onChange = { [weak self] state in
          guard let self else { return }
          let signature = "\(state.height)/\(state.loaded)/\(state.dead ?? "")/\(state.watchesPublicData)/\(state.resizeAnchor.rawValue)"
          guard signature != self.lastChange else { return }
          self.lastChange = signature
          self.channel.invokeMethod("change", arguments: ["height": Double(state.height), "loaded": state.loaded,
            "dead": state.dead as Any? ?? NSNull(), "watch": state.watchesPublicData, "anchor": state.resizeAnchor.rawValue])
        }
        h.onAction = { [weak self] action in
          switch action {
          case .openLink(let url): self?.channel.invokeMethod("openLink", arguments: url.absoluteString)
          case .openTelegramLink(let url): self?.channel.invokeMethod("openTelegramLink", arguments: url.absoluteString)
          case .haptic: self?.channel.invokeMethod("haptic", arguments: nil)
          case .ready: break
          }
        }
        h.onCopyText = { [weak self] text in self?.channel.invokeMethod("copyText", arguments: text) }
        h.onStorageCommit = { area, values in
          if area == .local { store.set(values, forKey: key) } else { session[key] = values }
        }
        h.onRequest = { [weak self] request, respond in
          guard let self else { respond(.failure(.failed)); return }
          self.channel.invokeMethod("request", arguments: ["data": request.data, "wallet": false]) { answer in
            guard let map = answer as? [String: Any] else { respond(.failure(.failed)); return }
            respond(.success(WidgetRequestAnswer(result: map["result"] as? String)))
          }
        }
      } catch {
        #if os(iOS)
        let label = UILabel(frame: bounds); label.text = p["failedLabel"] as? String
        #else
        let label = NSTextField(labelWithString: p["failedLabel"] as? String ?? ""); label.frame = bounds
        #endif
        addSubview(label)
      }
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(nil); return }
        switch call.method {
        case "visible": self.host?.setVisible(call.arguments as? Bool ?? false)
        case "data": self.host?.setData(Self.data(call.arguments as? [String: Any] ?? [:]))
        case "theme": self.host?.setTheme(Self.theme(call.arguments as? [String: Any] ?? [:]))
        default: result(FlutterMethodNotImplemented); return
        }
        result(nil)
      }
    }
    private static func data(_ p: [String: Any]) -> WidgetData {
      WidgetData(chatData: p["chatData"] as? String, publicData: p["publicData"] as? String)
    }
    private static func theme(_ p: [String: Any]) -> WidgetTheme {
      WidgetTheme(colorScheme: p["colorScheme"] as? String == "dark" ? .dark : .light,
        params: p["theme"] as? [String: String] ?? [:], text: WidgetTextTokens(fontSize: (p["fontSize"] as? NSNumber)?.doubleValue))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { channel.setMethodCallHandler(nil); host?.destroy() }
  }
}
#if os(iOS)
@available(iOS 16.0, *)
extension TelegramWidgetPlugin.WidgetView: FlutterPlatformView {
  func view() -> UIView { self }
}
#endif
