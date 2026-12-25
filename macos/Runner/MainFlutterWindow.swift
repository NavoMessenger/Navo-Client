import Cocoa
import WebKit
import Darwin
import AppTrackingTransparency
import FlutterMacOS
import desktop_multi_window
import fvp
import webview_flutter_wkwebview
import mobile_scanner

/// Finder launches inherit a much smaller descriptor budget than developer
/// shells. Each TDLib account needs SQLite/WAL, binlog and socket descriptors.
enum NavoFileDescriptorBudget {
  @discardableResult
  static func prepare() -> Bool {
    var limits = rlimit()
    guard getrlimit(RLIMIT_NOFILE, &limits) == 0 else {
      NSLog("[startup] cannot read file descriptor limit: errno=%d", errno)
      return false
    }
    let target = min(rlim_t(4096), limits.rlim_max)
    guard limits.rlim_cur < target else { return true }
    // Raise only this process's soft limit; never change the system limit or
    // lower a larger budget inherited from the launching environment.
    limits.rlim_cur = target
    guard setrlimit(RLIMIT_NOFILE, &limits) == 0 else {
      NSLog("[startup] cannot raise file descriptor limit: errno=%d", errno)
      return false
    }
    NSLog("[startup] file descriptor soft limit=%llu", limits.rlim_cur)
    return true
  }
}

/// Process-lifetime ownership for the account database and child-window host.
/// Debug and installed bundles intentionally share the same application data,
/// so the bundle identifier (rather than the executable path) is the identity.
enum NavoPrimaryInstance {
  private static var lockDescriptor: Int32 = -1
  private static var activationObserver: NSObjectProtocol?
  private(set) static var isDuplicateLaunch = false
  private static let activationNotification = Notification.Name(
    "im.navo.app.activate-primary"
  )

  static func acquireOrActivateExisting() -> Bool {
    // Explicit developer-only escape hatch for isolated profile/stress entry
    // points. Normal app launches never set this process environment value.
    if ProcessInfo.processInfo.environment["NAVO_ALLOW_DUPLICATE_INSTANCE"] == "1" {
      return true
    }
    if lockDescriptor >= 0 { return true }
    let fileManager = FileManager.default
    guard let applicationSupport = fileManager.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first else {
      return true
    }
    let bundleId = Bundle.main.bundleIdentifier ?? "im.navo.app"
    let directory = applicationSupport.appendingPathComponent(
      bundleId,
      isDirectory: true
    )
    do {
      try fileManager.createDirectory(
        at: directory,
        withIntermediateDirectories: true
      )
    } catch {
      NSLog("[instance] lock directory unavailable")
      return true
    }
    let path = directory.appendingPathComponent("navo.instance.lock").path
    let descriptor = Darwin.open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
      NSLog("[instance] lock file unavailable")
      return true
    }
    if Darwin.lockf(descriptor, F_TLOCK, 0) == 0 {
      lockDescriptor = descriptor
      installActivationObserver()
      return true
    }

    Darwin.close(descriptor)
    isDuplicateLaunch = true
    let currentPid = ProcessInfo.processInfo.processIdentifier
    let existing = NSRunningApplication
      .runningApplications(withBundleIdentifier: bundleId)
      .first { $0.processIdentifier != currentPid && !$0.isTerminated }
    DistributedNotificationCenter.default().postNotificationName(
      activationNotification,
      object: nil,
      deliverImmediately: true
    )
    existing?.activate(options: [.activateAllWindows])
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
      as? String ?? "unknown"
    NSLog(
      "[independent-window] platform=macos build=%@ stage=duplicateInstance",
      build
    )
    return false
  }

  private static func installActivationObserver() {
    guard activationObserver == nil else { return }
    activationObserver = DistributedNotificationCenter.default().addObserver(
      forName: activationNotification,
      object: nil,
      queue: .main
    ) { _ in
      NSApp.activate(ignoringOtherApps: true)
      DesktopStatusTray.activateMainWindow()
    }
  }
}

class MainFlutterWindow: NSWindow {
  /// Soft floor so dual-pane still works; keep small enough to shrink freely.
  private static let minWindowSize = NSSize(width: 720, height: 480)

  /// Close while fullscreen must exit the Space first; otherwise `orderOut`
  /// leaves a black fullscreen desktop (macOS Spaces / compositor glitch).
  private var hideAfterExitingFullScreen = false

  /// Cancel a pending close-to-tray if the user reopens during the exit
  /// fullscreen animation (e.g. tray "Open").
  func cancelPendingHideAfterFullScreen() {
    hideAfterExitingFullScreen = false
  }

  private static func registerRefreshRate(_ controller: FlutterViewController) -> () -> Void {
    let channel = FlutterMethodChannel(name: "navo/refresh_rate",
      binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak controller] call, result in
      guard call.method == "snapshot" || call.method == "setInteraction" else {
        result(FlutterMethodNotImplemented); return
      }
      var value: [String: Any] = ["source": "macos_nominal_mode",
        "thermalStatus": ProcessInfo.processInfo.thermalState.rawValue]
      if let screen = controller?.view.window?.screen,
         let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
        let id = CGDirectDisplayID(number.uint32Value)
        value["displayToken"] = number
        if let mode = CGDisplayCopyDisplayMode(id), mode.refreshRate > 1 {
          value["systemHz"] = mode.refreshRate
        }
        if #available(macOS 12.0, *) { value["maximumHz"] = screen.maximumFramesPerSecond }
      }
      if #available(macOS 12.0, *) {
        value["powerSave"] = ProcessInfo.processInfo.isLowPowerModeEnabled
      }
      result(value)
    }
    return { channel.setMethodCallHandler(nil) }
  }

  private static func registerSystemAppearance(_ controller: FlutterViewController) -> () -> Void {
    let channel = FlutterMethodChannel(name: "navo/system_appearance",
      binaryMessenger: controller.engine.binaryMessenger)
    func snapshot() -> [String: Bool] {
      let workspace = NSWorkspace.shared
      return [
        "reduceTransparency": workspace.accessibilityDisplayShouldReduceTransparency,
        "reduceMotion": workspace.accessibilityDisplayShouldReduceMotion,
        "highContrast": workspace.accessibilityDisplayShouldIncreaseContrast,
      ]
    }
    channel.setMethodCallHandler { call, result in
      if call.method == "read" { result(snapshot()) }
      else { result(FlutterMethodNotImplemented) }
    }
    let center = NSWorkspace.shared.notificationCenter
    let observer = center.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil, queue: .main
    ) { _ in channel.invokeMethod("changed", arguments: snapshot()) }
    return {
      center.removeObserver(observer)
      channel.setMethodCallHandler(nil)
    }
  }

  private static func registerTrackingAuthorization(
    _ controller: FlutterViewController
  ) {
    let channel = FlutterMethodChannel(
      name: "navo/tracking_authorization",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard #available(macOS 11.0, *) else {
        result("restricted")
        return
      }
      switch call.method {
      case "status":
        result(trackingAuthorizationStatusName(
          ATTrackingManager.trackingAuthorizationStatus
        ))
      case "request":
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else {
          result(trackingAuthorizationStatusName(
            ATTrackingManager.trackingAuthorizationStatus
          ))
          return
        }
        ATTrackingManager.requestTrackingAuthorization { status in
          DispatchQueue.main.async {
            result(trackingAuthorizationStatusName(status))
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @available(macOS 11.0, *)
  private static func trackingAuthorizationStatusName(
    _ status: ATTrackingManager.AuthorizationStatus
  ) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .authorized: return "authorized"
    @unknown default: return "restricted"
    }
  }

  private var chatFindChannel: FlutterMethodChannel?
  private var chatFindEnabled = false

  private func registerChatFind(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(name: "navo/chat_find",
      binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "enable" else { result(FlutterMethodNotImplemented); return }
      self?.chatFindEnabled = call.arguments as? Bool == true
      result(nil)
    }
    chatFindChannel = channel
  }

  // Flutter's text input plugin can forward F without the Command modifier.
  // Limit this to the Flutter responder, leaving native editors and WebKit alone.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard chatFindEnabled, event.type == .keyDown,
          event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
          event.charactersIgnoringModifiers == "f",
          let controller = contentViewController as? FlutterViewController,
          let responder = firstResponder,
          responder === controller.view || responder === controller ||
            NSStringFromClass(type(of: responder)) == "FlutterTextInputPlugin" else {
      return super.performKeyEquivalent(with: event)
    }
    if !event.isARepeat { chatFindChannel?.invokeMethod("find", arguments: nil) }
    return true
  }

  override func awakeFromNib() {
    NavoFileDescriptorBudget.prepare()
    guard NavoPrimaryInstance.acquireOrActivateExisting() else {
      orderOut(nil)
      super.awakeFromNib()
      DispatchQueue.main.async { NSApp.terminate(nil) }
      return
    }
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Bind desktop_multi_window directly to this controller before generated
    // registration runs. During awakeFromNib the AppDelegate outlet can still
    // be nil, and asking the engine for the generated plugin's registrar a
    // second time is not a reliable way to recover that failed registration.
    // A runner-owned registrar gives the main engine one deterministic owner
    // for both desktop_multi_window channels.
    FlutterMultiWindowPlugin.attachMainWindow(
      self,
      registrar: flutterViewController.registrar(
        forPlugin: "NavoDesktopMultiWindowMain"
      )
    )

    registerChatFind(flutterViewController)
    RegisterGeneratedPlugins(registry: flutterViewController)
    TelegramWidgetPlugin.register(with: flutterViewController.registrar(forPlugin: "NavoTelegramWidget"))
    NavoWebProxyPlugin.install(messenger: flutterViewController.engine.binaryMessenger)
    _ = MiniAppUploadDelegate.register(flutterViewController)
    _ = Self.registerSystemAppearance(flutterViewController)
    _ = Self.registerRefreshRate(flutterViewController)
    Self.registerTrackingAuthorization(flutterViewController)

    FlutterMultiWindowPlugin.setOnWindowCreatedCallbackWithCleanup { controller, arguments in
      let descriptor = Self.childDescriptor(arguments)
      var featureCleanup: (() -> Void)?
      if descriptor.businessId == "miniapp" {
        WebViewFlutterPlugin.register(
          with: controller.registrar(forPlugin: "WebViewFlutterPlugin")
        )
        MobileScannerPlugin.register(with: controller.registrar(forPlugin: "MobileScannerPlugin"))
        featureCleanup = MiniAppUploadDelegate.register(controller)
      } else if descriptor.businessId == "desktopAux" && descriptor.kind == "media" {
        FvpPlugin.register(with: controller.registrar(forPlugin: "FvpPlugin"))
      } else if descriptor.businessId == "desktopAux" && descriptor.kind == "call" {
        featureCleanup = CallMediaPlugin.registerViewAttachment(
          with: controller.registrar(forPlugin: "NavoCallMediaView")
        )
      }
      let appearanceCleanup = Self.registerSystemAppearance(controller)
      let refreshCleanup = Self.registerRefreshRate(controller)
      let windowCleanup = NavoMiniAppWindow.register(with: controller)
      return {
        featureCleanup?()
        appearanceCleanup()
        refreshCleanup()
        windowCleanup()
      }
    }

    if let appDelegate = NSApp.delegate as? AppDelegate {
      NavoChannels.register(
        with: flutterViewController.registrar(forPlugin: "NavoChannels"),
        appDelegate: appDelegate
      )
    }

    // Assign the full mask explicitly — insert-only can miss bits if the
    // restored / template mask was altered.
    styleMask = [
      .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
    ]
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    isOpaque = false
    backgroundColor = .clear
    flutterViewController.backgroundColor = .clear

    minSize = Self.minWindowSize
    maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude
    )
    resizeIncrements = NSSize(width: 1, height: 1)
    preservesContentDuringLiveResize = true

    // Restore last frame. Must run before we clear zoomed state.
    setFrameAutosaveName("NavoMainWindow")

    if frame.width < Self.minWindowSize.width ||
        frame.height < Self.minWindowSize.height {
      var enlarged = frame
      enlarged.size.width = max(enlarged.width, Self.minWindowSize.width)
      enlarged.size.height = max(enlarged.height, Self.minWindowSize.height)
      setFrame(enlarged, display: true)
    }

    // Zoomed / "fill" windows ignore edge-drag resize on macOS. Leave the
    // visual size alone but exit zoom so borders work again.
    leaveZoomedStatePreservingFrame()

    self.delegate = self
    super.awakeFromNib()
  }

  private static func childDescriptor(_ arguments: String) -> (businessId: String, kind: String) {
    guard let data = arguments.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return ("", "") }
    return (json["businessId"] as? String ?? "", json["kind"] as? String ?? "")
  }

  /// If the window was restored as zoomed, toggle zoom off while keeping size.
  private func leaveZoomedStatePreservingFrame() {
    guard isZoomed else { return }
    let kept = frame
    zoom(nil) // toggles zoom off
    if isZoomed {
      // Still zoomed (rare) — force a non-zoom frame set.
      setFrame(kept, display: true)
    } else {
      setFrame(kept, display: true)
    }
  }
}

extension MainFlutterWindow: NSWindowDelegate {
  func windowDidBecomeKey(_ notification: Notification) {
    MacSystemLifecycleBridge.emit("mainWindowBecameKey")
    // Re-assert after Flutter / system chrome may have mutated the mask.
    styleMask.insert(.resizable)
    maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude
    )
  }

  func windowDidResignKey(_ notification: Notification) {
    MacSystemLifecycleBridge.emit("mainWindowResignedKey")
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    // Title-bar close hides the window; process stays in the menu bar tray.
    // Real quit is Navo → Quit / Cmd+Q / tray Quit.
    if sender.styleMask.contains(.fullScreen) {
      hideAfterExitingFullScreen = true
      sender.toggleFullScreen(nil)
      return false
    }
    hideAfterExitingFullScreen = false
    sender.orderOut(nil)
    MacSystemLifecycleBridge.emit("mainWindowHidden")
    return false
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    guard hideAfterExitingFullScreen else { return }
    hideAfterExitingFullScreen = false
    orderOut(nil)
    MacSystemLifecycleBridge.emit("mainWindowHidden")
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    // A new fullscreen session cancels any pending hide-from-close.
    hideAfterExitingFullScreen = false
  }
}


/// Preserve the Flutter plugin's JavaScript dialogs and other WKUIDelegate
/// callbacks, adding only the file input panel for Mini App web views.
private final class MiniAppUploadDelegate: NSObject, WKUIDelegate {
  private static var association: UInt8 = 0
  private let original: WKUIDelegate?
  private weak var activePanel: NSOpenPanel?

  private init(original: WKUIDelegate?) {
    self.original = original
    super.init()
  }

  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || original?.responds(to: selector) == true
  }

  override func forwardingTarget(for selector: Selector!) -> Any? {
    if original?.responds(to: selector) == true { return original }
    return super.forwardingTarget(for: selector)
  }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
               initiatedByFrame frame: WKFrameInfo,
               completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
    guard let window = webView.window, activePanel == nil else {
      completionHandler(nil)
      return
    }
    let panel = NSOpenPanel()
    activePanel = panel
    panel.canChooseFiles = true
    panel.canChooseDirectories = parameters.allowsDirectories
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    let document = webView.url
    panel.beginSheetModal(for: window) { [weak self, weak webView, weak window] response in
      self?.activePanel = nil
      guard response == .OK, let webView, let window, webView.window === window,
            webView.url == document else {
        completionHandler(nil)
        return
      }
      completionHandler(panel.urls)
    }
  }

  static func register(_ controller: FlutterViewController) -> () -> Void {
    let bridge = FlutterMethodChannel(name: "navo/mini_app_bridge",
      binaryMessenger: controller.engine.binaryMessenger)
    bridge.setMethodCallHandler { [weak controller] call, result in
      guard call.method == "install", let controller,
            let args = call.arguments as? [String: Any], let id = args["id"] as? NSNumber,
            let source = args["source"] as? String,
            let view = FWFWebViewFlutterWKWebViewExternalAPI.webView(
              forIdentifier: id.int64Value, withPluginRegistry: controller) else {
        result(FlutterMethodNotImplemented)
        return
      }
      view.configuration.userContentController.addUserScript(
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
      result(nil)
    }
    let channel = FlutterMethodChannel(name: "navo/mini_app_upload",
      binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak controller] call, result in
      guard call.method == "install" else { result(FlutterMethodNotImplemented); return }
      guard let controller, let id = call.arguments as? NSNumber,
            let webView = FWFWebViewFlutterWKWebViewExternalAPI.webView(
              forIdentifier: id.int64Value, withPluginRegistry: controller) else {
        result(FlutterError(code: "missing_webview", message: nil, details: nil))
        return
      }
      if !(webView.uiDelegate is MiniAppUploadDelegate) {
        let delegate = MiniAppUploadDelegate(original: webView.uiDelegate)
        objc_setAssociatedObject(webView, &association, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        webView.uiDelegate = delegate
      }
      result(nil)
    }
    return {
      channel.setMethodCallHandler(nil)
      bridge.setMethodCallHandler(nil)
    }
  }
}
