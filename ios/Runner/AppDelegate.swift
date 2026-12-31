import Vision
import Photos
import WebKit
import webview_flutter_wkwebview
import AVFoundation
import AVKit
import Darwin
import AuthenticationServices
import CryptoKit
import Flutter
import LocalAuthentication
import Security
import SwiftUI
import Translation
import UIKit
import ObjectiveC
import UniformTypeIdentifiers
import UserNotifications
import flutter_local_notifications

/// Flutter's iOS text input only pastes strings. Route image paste actions to
/// the focused composer while preserving the engine implementation elsewhere.
private enum NavoKeyboardPasteBridge {
  static var enabled = false
  static var textEnabled = false
  static var installed = false
  static var channel: FlutterMethodChannel?

  static func install(channel: FlutterMethodChannel) -> Bool {
    self.channel = channel
    if installed { return true }
    guard let textInputClass = NSClassFromString("FlutterTextInputView"),
      let paste = class_getInstanceMethod(textInputClass, NSSelectorFromString("paste:")),
      let canPaste = class_getInstanceMethod(textInputClass,
        NSSelectorFromString("canPerformAction:withSender:")) else { return false }
    let pasteSelector = NSSelectorFromString("paste:")
    typealias Paste = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    typealias CanPaste = @convention(c) (AnyObject, Selector, Selector, AnyObject?) -> Bool
    let originalPaste = unsafeBitCast(method_getImplementation(paste), to: Paste.self)
    let originalCanPaste = unsafeBitCast(method_getImplementation(canPaste), to: CanPaste.self)
    func handlesImage(_ receiver: AnyObject) -> Bool {
      enabled && (receiver as? UIResponder)?.isFirstResponder == true &&
        UIPasteboard.general.hasImages
    }
    let pasteBlock: @convention(block) (AnyObject, AnyObject?) -> Void = { receiver, sender in
      if handlesImage(receiver) {
        self.channel?.invokeMethod("keyboardPaste", arguments: nil)
      } else if textEnabled && (receiver as? UIResponder)?.isFirstResponder == true &&
          UIPasteboard.general.hasStrings {
        self.channel?.invokeMethod("keyboardTextPaste", arguments: nil)
      } else {
        originalPaste(receiver, pasteSelector, sender)
      }
    }
    let canPasteSelector = NSSelectorFromString("canPerformAction:withSender:")
    let canPasteBlock: @convention(block) (AnyObject, Selector, AnyObject?) -> Bool = {
      receiver, action, sender in
      if action == pasteSelector && handlesImage(receiver) { return true }
      return originalCanPaste(receiver, canPasteSelector, action, sender)
    }
    method_setImplementation(paste, imp_implementationWithBlock(pasteBlock))
    method_setImplementation(canPaste, imp_implementationWithBlock(canPasteBlock))
    installed = true
    return true
  }
}

/// Uses one mask for UIKit validation and scene geometry requests. Flutter's
/// platform-channel acknowledgement does not acknowledge a scene rotation.
@MainActor
@objc(NavoFlutterViewController)
class NavoFlutterViewController: FlutterViewController {
  private static weak var current: NavoFlutterViewController?
  private var requestedMask: UIInterfaceOrientationMask = .all
  private static var requestVersion = 0

  override func viewDidLoad() {
    super.viewDidLoad()
    Self.current = self
  }

  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { requestedMask }
  override var shouldAutorotate: Bool { true }

  static func applyOrientations(_ values: [String], result: @escaping FlutterResult) {
    var mask: UIInterfaceOrientationMask = []
    for value in values {
      switch value {
      case "portraitUp": mask.insert(.portrait)
      case "portraitDown": mask.insert(.portraitUpsideDown)
      case "landscapeLeft": mask.insert(.landscapeLeft)
      case "landscapeRight": mask.insert(.landscapeRight)
      default: break
      }
    }
    guard !mask.isEmpty else {
      result(FlutterError(code: "invalid_orientation", message: "Empty orientation mask", details: nil))
      return
    }
    requestVersion += 1
    let version = requestVersion
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    var finished = false
    func finish(_ value: Any?) {
      guard !finished else { return }
      finished = true
      result(value)
    }
    func verify(_ scene: UIWindowScene) {
      guard !finished else { return }
      guard version == requestVersion else {
        finish(FlutterError(code: "cancelled", message: "Superseded orientation", details: nil))
        return
      }
      let actual = UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue)
      if scene.interfaceOrientation != .unknown && !mask.intersection(actual).isEmpty {
        finish(true)
      } else if ProcessInfo.processInfo.systemUptime >= deadline {
        finish(FlutterError(code: "orientation_timeout", message: "Scene did not rotate", details: nil))
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { verify(scene) }
      }
    }
    func begin() {
      guard !finished else { return }
      guard version == requestVersion else {
        finish(FlutterError(code: "cancelled", message: "Superseded orientation", details: nil))
        return
      }
      guard let controller = current, let scene = controller.viewIfLoaded?.window?.windowScene else {
        if ProcessInfo.processInfo.systemUptime < deadline {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { begin() }
        } else {
          finish(FlutterError(code: "scene_unavailable", message: "No attached Flutter scene", details: nil))
        }
        return
      }
      controller.requestedMask = mask
      if #available(iOS 16.0, *) {
        // Invalidate UIKit's supported mask BEFORE requesting geometry. Only
        // this Flutter controller's scene participates, never all app scenes.
        controller.setNeedsUpdateOfSupportedInterfaceOrientations()
        controller.navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        DispatchQueue.main.async {
          guard version == requestVersion, !finished else {
            finish(FlutterError(code: "cancelled", message: "Superseded orientation", details: nil))
            return
          }
          scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            finish(FlutterError(code: "orientation_rejected", message: error.localizedDescription,
              details: (error as NSError).code))
          }
          DispatchQueue.main.async { verify(scene) }
        }
      } else {
        // Match Flutter's legacy (< iOS 16) forced-rotation path.
        let preferred: UIInterfaceOrientation = mask.contains(.portrait) ? .portrait
          : (mask.contains(.landscapeLeft) ? .landscapeLeft : .portraitUpsideDown)
        let actual = UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue)
        if mask.intersection(actual).isEmpty {
          UIDevice.current.setValue(preferred.rawValue, forKey: "orientation")
        }
        UIViewController.attemptRotationToDeviceOrientation()
        verify(scene)
      }
    }
    begin()
  }
}

@main
@MainActor
@objc class AppDelegate: FlutterAppDelegate, @preconcurrency FlutterImplicitEngineDelegate,
  UIDocumentPickerDelegate {
  private var nativeTranslationBridge: AnyObject?
  private var pushChannel: FlutterMethodChannel?
  private var apnsDeviceToken: String?
  private var aiWorkspace: WorkspacePlugin?
  private let aiOAuth = IosOAuthHandler()
  private let aiNotifications = ScheduledTaskNotifications()
  private var didRegisterFlutterPlugins = false
  private var systemPictureInPictureBridge: SystemPictureInPictureBridge?
  private var documentExportResult: FlutterResult?
  private var documentExportTemporaryDirectory: URL?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories(Self.messageActionCategories())
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // A visible launch payload also accompanies inline actions. Only the
    // notification center response identifies an actual tap.
    if let payload = launchOptions?[.remoteNotification] as? [AnyHashable: Any],
       !Self.hasVisiblePushAlert(payload),
       let encoded = Self.encodePushPayload(payload) {
      Self.debugLogPushPayload(stage: "launch_received", payload: encoded)
      enqueueNotificationEvent("pushPayload", payload: encoded, presented: false)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // APNs may arrive before the first Flutter frame. The plugin registers the
  // same identifiers again with the selected in-app language after startup.
  private static func messageActionCategories() -> Set<UNNotificationCategory> {
    let reply = UNTextInputNotificationAction(
      identifier: "navo.reply",
      title: NSLocalizedString("NAVO_REPLY", comment: "Reply to message"),
      options: [.authenticationRequired],
      textInputButtonTitle: NSLocalizedString("NAVO_SEND", comment: "Send reply"),
      textInputPlaceholder: NSLocalizedString("NAVO_MESSAGE", comment: "Reply placeholder"))
    let read = UNNotificationAction(
      identifier: "navo.read",
      title: NSLocalizedString("NAVO_MARK_READ", comment: "Mark as read"),
      options: [.authenticationRequired])
    let flags = UserDefaults.standard.dictionary(forKey: "navo.notificationActions") as? [String: Bool]
    func category(_ id: String, _ actions: [UNNotificationAction]) -> UNNotificationCategory {
      let allowed = actions.filter { flags?[$0.identifier == "navo.reply" ? "reply" : "read"] != false }
      return UNNotificationCategory(identifier: id, actions: allowed,
                             intentIdentifiers: [], options: [.customDismissAction])
    }
    var categories: Set<UNNotificationCategory> = [category("navo.message", [])]
    categories.insert(category("navo.message.replyOnly", [reply]))
    for id in ["navo.message.read", "c"] {
      categories.insert(category(id, [read]))
    }
    for id in ["navo.message.reply", "r", "m", "gr", "gm"] {
      categories.insert(category(id, [reply, read]))
    }
    return categories
  }

  private static func nativeIconName(_ name: String) -> String? {
    switch name {
    case "white": return "NavoWhite"
    case "blue": return "NavoBlue"
    case "purple": return "NavoPurple"
    case "pixel": return "NavoPixel"
    default: return nil
    }
  }

  private static func flutterIconName(_ name: String?) -> String {
    switch name {
    case "NavoWhite": return "white"
    case "NavoBlue": return "blue"
    case "NavoPurple": return "purple"
    case "NavoPixel": return "pixel"
    default: return "default"
    }
  }

  private static func setApplicationBadge(_ count: Int) {
    let value = max(0, count)
    if #available(iOS 16.0, *) {
      UNUserNotificationCenter.current().setBadgeCount(value) { _ in }
    } else {
      UIApplication.shared.applicationIconBadgeNumber = value
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Flutter creates the implicit engine before FlutterViewController runs it.
    // Some plugins send an initial platform message during registration, so
    // register after the engine has had a chance to launch on the main loop.
    DispatchQueue.main.async { [weak self] in
      self?.registerFlutterPluginsAndChannels(engineBridge)
    }
  }

  private func registerFlutterPluginsAndChannels(_ engineBridge: FlutterImplicitEngineBridge) {
    FlutterMethodChannel(name: "navo/badge_subject", binaryMessenger: engineBridge.applicationRegistrar.messenger())
      .setMethodCallHandler { call, reply in
        guard call.method == "mask", let data = call.arguments as? FlutterStandardTypedData,
              data.data.count == 320 * 320 * 4 else { reply(FlutterMethodNotImplemented); return }
        guard #available(iOS 17, *) else { reply(nil); return }
        let pixels = data.data
        DispatchQueue.global(qos: .userInitiated).async {
          let alpha = try? NavoBadgeSubject.mask(pixels)
          DispatchQueue.main.async { reply(alpha.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      }
    guard !didRegisterFlutterPlugins else { return }
    didRegisterFlutterPlugins = true
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NavoMiniAppBridge") {
      FlutterMethodChannel(name: "navo/mini_app_bridge", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "install", let args = call.arguments as? [String: Any],
                let id = args["id"] as? NSNumber, let source = args["source"] as? String,
                let view = FWFWebViewFlutterWKWebViewExternalAPI.webView(
                  forIdentifier: id.int64Value, withPluginRegistrar: registrar) else {
            result(FlutterMethodNotImplemented)
            return
          }
          view.configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
          result(nil)
        }
    }
    if let widgetRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "NavoTelegramWidget") {
      TelegramWidgetPlugin.register(with: widgetRegistrar)
    }
    NavoWebProxyPlugin.install(messenger: engineBridge.applicationRegistrar.messenger())
    let exportChannel = FlutterMethodChannel(
      name: "navo/export_local_file",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    exportChannel.setMethodCallHandler { [weak self] call, result in
      guard (call.method == "save" || call.method == "saveGallery"),
            let arguments = call.arguments as? [String: Any],
            let path = arguments["path"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      if call.method == "saveGallery" {
        self?.saveNamedGalleryResource(path: path, arguments: arguments, result: result)
        return
      }
      self?.presentDocumentExporter(
        path: path,
        fileName: arguments["fileName"] as? String,
        result: result
      )
    }
    let downloadStorageChannel = FlutterMethodChannel(
      name: "navo/download_storage",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    downloadStorageChannel.setMethodCallHandler { call, result in
      if call.method == "excludeFromBackup" {
        guard let path = (call.arguments as? [String: Any])?["path"] as? String else {
          result(FlutterError(code: "invalid_path", message: nil, details: nil))
          return
        }
        var url = URL(fileURLWithPath: path)
        do {
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try url.setResourceValues(values)
          result(nil)
        } catch {
          result(FlutterError(
            code: "backup_exclusion_failed",
            message: error.localizedDescription,
            details: nil
          ))
        }
        return
      }
      guard call.method == "availableBytes" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let requested = (call.arguments as? [String: Any])?["path"] as? String
      let url = URL(fileURLWithPath: requested ?? NSHomeDirectory())
      do {
        let values = try url.resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey,
          .volumeAvailableCapacityKey,
        ])
        if let capacity = values.volumeAvailableCapacityForImportantUsage {
          result(capacity)
        } else if let capacity = values.volumeAvailableCapacity {
          result(Int64(capacity))
        } else {
          result(nil)
        }
      } catch {
        result(FlutterError(
          code: "storage_unavailable",
          message: error.localizedDescription,
          details: nil
        ))
      }
    }
    let refreshChannel = FlutterMethodChannel(name: "navo/refresh_rate",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    refreshChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "snapshot" || call.method == "setInteraction" else {
        result(FlutterMethodNotImplemented); return
      }
      // maximumFramesPerSecond is a capability, never a measurement of the
      // current ProMotion rate. Flutter owns its display link.
      var value: [String: Any] = ["source": "ios_capability",
        "thermalStatus": ProcessInfo.processInfo.thermalState.rawValue,
        "powerSave": ProcessInfo.processInfo.isLowPowerModeEnabled,
        "promotionEnabled": Bundle.main.object(forInfoDictionaryKey:
          "CADisableMinimumFrameDurationOnPhone") as? Bool ?? false]
      let scene = self?.window?.windowScene ?? UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
      if let screen = scene?.screen {
        value["maximumHz"] = screen.maximumFramesPerSecond
      }
      result(value)
    }

    let thermalChannel = FlutterMethodChannel(name: "navo/thermal",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    thermalChannel.setMethodCallHandler { call, result in
      guard call.method == "snapshot" else { result(FlutterMethodNotImplemented); return }
      let status: String
      switch ProcessInfo.processInfo.thermalState {
      case .nominal: status = "nominal"
      case .fair: status = "fair"
      case .serious: status = "serious"
      case .critical: status = "critical"
      @unknown default: status = "unknown"
      }
      var systemInfo = utsname()
      uname(&systemInfo)
      let model = withUnsafePointer(to: &systemInfo.machine) {
        $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
      }
      result(["supported": true, "status": status,
              "device_model": model, "os_version": UIDevice.current.systemVersion])
    }

    let storeEnvironmentChannel = FlutterMethodChannel(
      name: "navo/store_environment",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    storeEnvironmentChannel.setMethodCallHandler { call, result in
      if call.method == "updateEvidence" {
        // Reading local evidence must never trigger a StoreKit login or receipt refresh.
        let bundle = Bundle.main
        let url = bundle.appStoreReceiptURL
        let embedded = bundle.url(forResource: "embedded", withExtension: "mobileprovision") != nil
        #if DEBUG || targetEnvironment(simulator)
        let development = true
        #else
        let development = false
        #endif
        result([
          "receipt": Self.storeEnvironment(),
          "exists": url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
          "profile": embedded,
          "development": development,
        ] as [String: Any])
        return
      }
      guard call.method == "current" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(Self.storeEnvironment())
    }

    let appearanceChannel = FlutterMethodChannel(
      name: "navo/system_appearance",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    func appearanceSnapshot() -> [String: Bool] {
      return [
        "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
        "reduceMotion": UIAccessibility.isReduceMotionEnabled,
        "highContrast": UIAccessibility.isDarkerSystemColorsEnabled,
      ]
    }
    appearanceChannel.setMethodCallHandler { call, result in
      if call.method == "read" { result(appearanceSnapshot()) }
      else { result(FlutterMethodNotImplemented) }
    }
    for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                 UIAccessibility.reduceMotionStatusDidChangeNotification,
                 UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
      // The application engine and these observers have process lifetime.
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
        appearanceChannel.invokeMethod("changed", arguments: appearanceSnapshot())
      }
    }
    let orientationChannel = FlutterMethodChannel(
      name: "navo/video_orientation",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    orientationChannel.setMethodCallHandler { call, result in
      guard call.method == "apply", let values = call.arguments as? [String] else {
        result(FlutterMethodNotImplemented)
        return
      }
      NavoFlutterViewController.applyOrientations(values, result: result)
    }
    // FlutterApplicationRegistrar 只提供应用级服务，插件注册需要
    // FlutterPluginRegistrar（从 registry 按插件 key 获取）。
    if let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "CallMediaPlugin"
    ) {
      CallMediaPlugin.register(with: registrar)
    }
    IosIncomingShareHandler().register(messenger: engineBridge.applicationRegistrar.messenger())
    aiWorkspace = WorkspacePlugin.register(
      messenger: engineBridge.applicationRegistrar.messenger(), presenter: window?.rootViewController)
    FlutterMethodChannel(name: "app.oauth", binaryMessenger: engineBridge.applicationRegistrar.messenger())
      .setMethodCallHandler { [aiOAuth] call, result in
        aiOAuth.handle(call: call, result: result)
      }
    aiNotifications.configure(messenger: engineBridge.applicationRegistrar.messenger())
    let aiDeviceTools = DeviceLocalToolsHandler()
    let aiChannel = FlutterMethodChannel(
      name: "app.device_tools",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    aiChannel.setMethodCallHandler { call, result in
      aiDeviceTools.handle(call: call, result: result)
    }
    let calendarChannel = FlutterMethodChannel(
      name: "navo/calendar",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    calendarChannel.setMethodCallHandler { call, result in
      CalendarChannel.handle(call: call, result: result)
    }
    let clipboardChannel = FlutterMethodChannel(
      name: "navo/clipboard",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    clipboardChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "setKeyboardPasteEnabled":
        let installed = NavoKeyboardPasteBridge.install(channel: clipboardChannel)
        let args = call.arguments as? [String: Any]
        NavoKeyboardPasteBridge.enabled = installed && (args?["enabled"] as? Bool == true)
        NavoKeyboardPasteBridge.textEnabled = NavoKeyboardPasteBridge.enabled && (args?["textEnabled"] as? Bool == true)
        result(installed)
      case "readImage":
        NavoClipboardImages.read { data, mime in
          if let data, let mime {
            result(["mimeType": mime, "data": FlutterStandardTypedData(bytes: data)])
          } else { result(nil) }
        }
      case "readText":
        NavoClipboardText.read { result($0) }
      case "readFiles":
        NavoClipboardFiles.read(completion: { result($0) }, failure: { _ in result(FlutterError(code: "clipboard_read_failed", message: "Unable to read selected clipboard files", details: nil)) })
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let fontsChannel = FlutterMethodChannel(
      name: "navo/fonts",
      binaryMessenger: engineBridge.applicationRegistrar.messenger(),
      codec: FlutterStandardMethodCodec.sharedInstance(),
      taskQueue: engineBridge.applicationRegistrar.messenger().makeBackgroundTaskQueue?()
    )
    fontsChannel.setMethodCallHandler { call, result in
      if call.method == "normalizeFontFamilies" {
        let values = call.arguments as? [String] ?? []
        result(values.map { value in
          if let font = UIFont(name: value, size: UIFont.systemFontSize) {
            return font.familyName
          }
          return value
        })
        return
      }
      guard call.method == "listFonts" else {
        result(FlutterMethodNotImplemented)
        return
      }
      var names = Set<String>()
      UIFont.familyNames.forEach { family in
        names.insert(family)
      }
      result(Array(names).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    let appIconChannel = FlutterMethodChannel(
      name: "navo/app_icon",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    appIconChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        result(UIApplication.shared.supportsAlternateIcons)
      case "currentIcon":
        result(Self.flutterIconName(UIApplication.shared.alternateIconName))
      case "setIcon":
        guard UIApplication.shared.supportsAlternateIcons else {
          result(
            FlutterError(
              code: "unsupported_platform",
              message: "Alternate app icons are not supported on this device",
              details: nil
            )
          )
          return
        }
        let args = call.arguments as? [String: Any]
        let requested = args?["name"] as? String ?? "default"
        let nativeName = Self.nativeIconName(requested)
        UIApplication.shared.setAlternateIconName(nativeName) { error in
          if let error {
            result(
              FlutterError(
                code: "app_icon_failed",
                message: error.localizedDescription,
                details: nil
              )
            )
            return
          }
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let appBadgeChannel = FlutterMethodChannel(
      name: "navo/app_badge",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    appBadgeChannel.setMethodCallHandler { call, result in
      guard call.method == "setBadge" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      let count: Int
      if let value = args?["count"] as? Int {
        count = max(0, value)
      } else if let value = args?["count"] as? NSNumber {
        count = max(0, value.intValue)
      } else {
        count = 0
      }
      Self.setApplicationBadge(count)
      result(nil)
    }

    let accountBackupChannel = FlutterMethodChannel(
      name: "navo/account_backup",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    // Keychain/iCloud queries can wait on securityd. Serialize them away from
    // the platform UI thread and send replies back on the main queue.
    let accountBackupQueue = DispatchQueue(label: "im.navo.account-backup", qos: .utility)
    let accountBackup = AccountSessionBackupKeychain()
    accountBackupChannel.setMethodCallHandler { call, result in
      accountBackupQueue.async {
        accountBackup.handle(call: call) { value in
          DispatchQueue.main.async { result(value) }
        }
      }
    }

    let iCloudBackupChannel = FlutterMethodChannel(
      name: "navo/icloud_backup",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    let iCloudBackup = ICloudSessionBackupKeychain()
    iCloudBackupChannel.setMethodCallHandler { call, result in
      accountBackupQueue.async {
        iCloudBackup.handle(call: call) { value in
          DispatchQueue.main.async { result(value) }
        }
      }
    }

    let pushChannel = FlutterMethodChannel(
      name: "navo/push",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    self.pushChannel = pushChannel
    pushChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "openNotificationSettings" {
        let settings: String
        if #available(iOS 16.0, *) {
          settings = UIApplication.openNotificationSettingsURLString
        } else {
          settings = UIApplication.openSettingsURLString
        }
        guard let url = URL(string: settings) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { result($0) }
        return
      }
      if call.method == "deliveredNotifications" {
        self?.deliveredPushNotifications(result: result)
        return
      }
      if call.method == "removeDeliveredNotification" {
        self?.removeDeliveredPushNotification(call.arguments, result: result)
        return
      }
      if call.method == "notificationPresentationSettings" {
        let group = "group.im.navo.app.notifications"
        guard let flags = call.arguments as? [String: Bool] else {
          result(false)
          return
        }
        UserDefaults.standard.set(flags, forKey: "navo.notificationActions")
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil else {
          result(false)
          return
        }
        UserDefaults(suiteName: group)?.set(flags, forKey: "presentation")
        result(true)
        return
      }
      if call.method == "notificationBridgeReady" {
        self?.notificationBridgeReady = true
        self?.flushNotificationActions()
        self?.flushNotificationEvents()
        result(true)
        return
      }
      if call.method == "setRemoteNotificationsEnabled" {
        let enabled = call.arguments as? Bool ?? false
        if enabled {
          UIApplication.shared.registerForRemoteNotifications()
        } else {
          UIApplication.shared.unregisterForRemoteNotifications()
          self?.apnsDeviceToken = nil
        }
        result(true)
        return
      }
      guard call.method == "registerForRemoteNotifications" else {
        result(FlutterMethodNotImplemented)
        return
      }
      UIApplication.shared.registerForRemoteNotifications()
      self?.pushRegistrationInfo(result: result)
      self?.flushPendingPushPayloads()
    }

    let systemPiPBridge = SystemPictureInPictureBridge(
      messenger: engineBridge.applicationRegistrar.messenger()
    )
    systemPictureInPictureBridge = systemPiPBridge

    let nativeTranslationChannel = FlutterMethodChannel(
      name: "navo/native_translation",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    if #available(iOS 18.0, *) {
      let bridge = NativeTranslationBridge()
      nativeTranslationBridge = bridge
      bridge.attachHostIfNeeded()
      nativeTranslationChannel.setMethodCallHandler { call, result in
        if call.method == "capabilities" {
          result(["ios_system"])
          return
        }
        bridge.handle(call: call, result: result)
      }
    } else {
      nativeTranslationChannel.setMethodCallHandler { call, result in
        if call.method == "capabilities" {
          result([])
          return
        }
        guard call.method == "translate" else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(
          FlutterError(
            code: "unsupported_platform",
            message: "本机翻译需要 iOS 18 或更高版本",
            details: nil
          )
        )
      }
    }
  }

  private func saveNamedGalleryResource(
    path: String, arguments: [String: Any], result: @escaping FlutterResult
  ) {
    // Authorization was requested by Dart with the existing add-only policy.
    let options = PHAssetResourceCreationOptions()
    options.originalFilename = arguments["fileName"] as? String
    let video = arguments["video"] as? Bool ?? false
    var identifier: String?
    PHPhotoLibrary.shared().performChanges({
      let creation = PHAssetCreationRequest.forAsset()
      identifier = creation.placeholderForCreatedAsset?.localIdentifier
      creation.addResource(with: video ? .video : .photo,
        fileURL: URL(fileURLWithPath: path), options: options)
    }) { success, error in
      DispatchQueue.main.async {
        if success {
          result(["location": identifier.map { "photos://\($0)" } ?? "photos://recents",
                  "fileName": options.originalFilename ?? URL(fileURLWithPath: path).lastPathComponent])
        }
        else { result(FlutterError(code: "gallery_save_failed",
          message: error?.localizedDescription, details: nil)) }
      }
    }
  }

  private func presentDocumentExporter(
    path: String,
    fileName: String?,
    result: @escaping FlutterResult
  ) {
    guard documentExportResult == nil else {
      result(FlutterError(code: "export_in_progress", message: nil, details: nil))
      return
    }
    let original = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: original.path),
          let presenter = window?.rootViewController else {
      result(FlutterError(code: "missing", message: "Source file is missing", details: nil))
      return
    }
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("navo-export-\(UUID().uuidString)", isDirectory: true)
    documentExportTemporaryDirectory = directory
    documentExportResult = result
    let exportName = (fileName?.isEmpty == false ? fileName! : original.lastPathComponent)
    let source = directory.appendingPathComponent(exportName)
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: original, to: source)
        DispatchQueue.main.async {
          self.presentPreparedDocumentExporter(source: source, presenter: presenter)
        }
      } catch {
        DispatchQueue.main.async {
          self.finishDocumentExport(FlutterError(code: "prepare_failed",
            message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func presentPreparedDocumentExporter(source: URL, presenter: UIViewController) {
      let picker = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
      picker.delegate = self
      if UIDevice.current.userInterfaceIdiom == .pad {
        picker.modalPresentationStyle = .popover
        if let popover = picker.popoverPresentationController {
          popover.sourceView = presenter.view
          popover.sourceRect = CGRect(
            x: presenter.view.bounds.midX,
            y: presenter.view.bounds.midY,
            width: 1,
            height: 1
          )
        }
      } else {
        picker.modalPresentationStyle = .formSheet
      }
      presenter.present(picker, animated: true)
  }

  private func finishDocumentExport(_ value: Any?) {
    let result = documentExportResult
    documentExportResult = nil
    if let directory = documentExportTemporaryDirectory {
      try? FileManager.default.removeItem(at: directory)
    }
    documentExportTemporaryDirectory = nil
    result?(value)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let url = urls.first else { finishDocumentExport(nil); return }
    finishDocumentExport(["location": url.absoluteString, "fileName": url.lastPathComponent])
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishDocumentExport(nil)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    apnsDeviceToken = token
    publishPushRegistration()
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    pushChannel?.invokeMethod("registrationError", arguments: [
      "code": (error as NSError).code,
      "domain": (error as NSError).domain,
    ])
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard let payload = Self.encodePushPayload(userInfo) else {
      completionHandler(.failed)
      return
    }
    Self.debugLogPushPayload(stage: "background_received", payload: payload)
    deliverPushPayload(payload, background: application.applicationState != .active,
      completionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let userInfo = notification.request.content.userInfo
    guard userInfo["aps"] != nil,
          let payload = Self.encodePushPayload(userInfo) else {
      super.userNotificationCenter(
        center,
        willPresent: notification,
        withCompletionHandler: completionHandler
      )
      return
    }
    Self.debugLogPushPayload(stage: "foreground_received", payload: payload)
    enqueueNotificationEvent("pushPayload", payload: payload,
      presented: false, requestId: notification.request.identifier)
    // TDLib and the shared visible-chat policy own foreground presentation.
    completionHandler([])
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    let action = response.actionIdentifier
    if action == "navo.reply" || action == "navo.read" {
      let local = userInfo["aps"] == nil
      let encoded = local ? userInfo["payload"] as? String : Self.encodePushPayload(userInfo)
      guard let payload = encoded else {
        completionHandler()
        return
      }
      var args: [String: Any] = [
        "action": action, "payload": payload, "local": local,
        "payloadDigest": Self.pushPayloadDigest(payload),
        "requestIdentifier": response.notification.request.identifier
      ]
      if let reply = response as? UNTextInputNotificationResponse {
        args["input"] = reply.userText
      }
      dispatchNotificationAction(args, completion: completionHandler)
      return
    }
    guard action == UNNotificationDefaultActionIdentifier ||
          action == UNNotificationDismissActionIdentifier else {
      completionHandler()
      return
    }
    guard userInfo["aps"] != nil,
          let payload = Self.encodePushPayload(userInfo) else {
      super.userNotificationCenter(
        center,
        didReceive: response,
        withCompletionHandler: completionHandler
      )
      return
    }
    // A dismissal is a notification lifecycle acknowledgement, never a
    // navigation request. Treating it as an open made swiping an APNs banner
    // unexpectedly bring Navo to the foreground on iOS.
    let method = response.actionIdentifier == UNNotificationDismissActionIdentifier
      ? "pushDismissed"
      : "pushOpened"
    Self.debugLogPushPayload(
      stage: method == "pushOpened" ? "opened" : "dismissed",
      payload: payload
    )
    enqueueNotificationEvent(method, payload: payload,
      presented: true, requestId: response.notification.request.identifier)
    completionHandler()
  }

  // Inline text stays in memory, separate from the persistent tap queue.
  // Keep iOS's background execution window open during a cold Flutter start.
  private var pendingNotificationActions = [UUID: (FlutterMethodChannel) -> Void]()

  private func dispatchNotificationAction(_ args: [String: Any], completion: @escaping () -> Void) {
    DispatchQueue.main.async {
      let id = UUID()
      var completed = false
      let finish = { [weak self] in
        guard !completed else { return }
        completed = true
        self?.pendingNotificationActions.removeValue(forKey: id)
        completion()
      }
      self.pendingNotificationActions[id] = { channel in
        channel.invokeMethod("notificationAction", arguments: args) { _ in finish() }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 22, execute: finish)
      self.flushNotificationActions()
    }
  }

  private func flushNotificationActions() {
    guard notificationBridgeReady, let pushChannel else { return }
    let pending = pendingNotificationActions
    pendingNotificationActions.removeAll()
    for send in pending.values { send(pushChannel) }
  }

  private var notificationBridgeReady = false
  private var sendingNotificationEvents = Set<String>()
  private var scanningNotificationEvents = false
  private let notificationReadQueue = DispatchQueue(label: "im.navo.notification-replay", qos: .utility)

  private func enqueueNotificationEvent(_ method: String, payload: String,
                                       presented: Bool? = nil, requestId: String? = nil) {
    let id = method + "-" + Self.pushPayloadDigest(payload)
    var arguments: [String: Any] = ["payload": payload,
      "payloadDigest": Self.pushPayloadDigest(payload)]
    if let presented { arguments["systemPresented"] = presented }
    if let requestId { arguments["requestIdentifier"] = requestId }
    do {
      let directory = try notificationEventDirectory()
      let file = directory.appendingPathComponent(id + ".json")
      if !FileManager.default.fileExists(atPath: file.path) {
        let data = try JSONSerialization.data(withJSONObject: ["method": method, "arguments": arguments])
        try data.write(to: file, options: .atomic)
      }
      flushNotificationEvents()
    } catch {
      NSLog("Navo notification ingress persistence failed")
    }
  }

  private func notificationEventDirectory() throws -> URL {
    let root = try FileManager.default.url(for: .applicationSupportDirectory,
      in: .userDomainMask, appropriateFor: nil, create: true)
    let directory = root.appendingPathComponent("navo-notification-native-events", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  private func flushNotificationEvents() {
    guard notificationBridgeReady, let pushChannel else { return }
    // Repeated ingress while scanning is coalesced into one subsequent scan.
    if scanningNotificationEvents {
      notificationRescanNeeded = true
      return
    }
    scanningNotificationEvents = true
    let excluded = sendingNotificationEvents
    notificationReadQueue.async {
      var events: [(URL, [String: Any])] = []
      if let directory = try? self.notificationEventDirectory(),
         let files = try? FileManager.default.contentsOfDirectory(at: directory,
           includingPropertiesForKeys: [.creationDateKey]) {
        // Fetch each date once, rather than stat-ing both sides of every sort
        // comparison on the platform thread.
        let dated = files.filter { $0.pathExtension == "json" }.map {
          ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        for (file, _) in dated {
          guard !excluded.contains(file.lastPathComponent), let data = try? Data(contentsOf: file),
                let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                event["method"] is String else { continue }
          events.append((file, event))
        }
      }
      DispatchQueue.main.async {
        self.scanningNotificationEvents = false
        for (file, event) in events {
          let id = file.lastPathComponent
          guard !self.sendingNotificationEvents.contains(id),
                let method = event["method"] as? String else { continue }
          self.sendingNotificationEvents.insert(id)
          pushChannel.invokeMethod(method, arguments: event["arguments"]) { [weak self] response in
            guard let self else { return }
            // Keep the in-flight ID until deletion finishes, so a concurrent
            // replay scan cannot deliver an acknowledged file a second time.
            self.notificationReadQueue.async {
              if response as? Bool == true { try? FileManager.default.removeItem(at: file) }
              DispatchQueue.main.async { self.sendingNotificationEvents.remove(id) }
            }
          }
        }
        if self.notificationRescanNeeded {
          self.notificationRescanNeeded = false
          self.flushNotificationEvents()
        }
      }
    }
  }

  private var notificationRescanNeeded = false

  private func pushRegistrationInfo(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        result(self?.pushRegistrationInfo(authorizationStatus: settings.authorizationStatus))
      }
    }
  }

  private func publishPushRegistration() {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self else { return }
        self.pushChannel?.invokeMethod(
          "registration",
          arguments: self.pushRegistrationInfo(authorizationStatus: settings.authorizationStatus)
        )
      }
    }
  }

  private func pushRegistrationInfo(
    authorizationStatus: UNAuthorizationStatus
  ) -> [String: Any] {
    let environment = Self.pushEnvironment()
    return [
      "deviceToken": apnsDeviceToken ?? NSNull(),
      "environment": environment,
      "entitlementPresent": environment != "unavailable",
      "bundleId": Bundle.main.bundleIdentifier ?? "",
      "authorizationStatus": Self.authorizationStatusName(authorizationStatus),
    ]
  }

  private static func pushEnvironment() -> String { cachedPushEnvironment }

  private static let cachedPushEnvironment: String = {
    // iOS doesn't expose a public SecTask entitlement API. The embedded
    // provisioning profile is the signing authority for development, Ad Hoc
    // and enterprise installs, so use its aps-environment instead of guessing
    // from Flutter's Debug/Release configuration.
    if let profileURL = Bundle.main.url(
      forResource: "embedded",
      withExtension: "mobileprovision"
    ), let data = try? Data(contentsOf: profileURL),
       let xmlStart = data.range(of: Data("<?xml".utf8))?.lowerBound,
       let plistEndRange = data.range(of: Data("</plist>".utf8)),
       xmlStart < plistEndRange.upperBound {
      let plistData = data.subdata(in: xmlStart..<plistEndRange.upperBound)
      if let decoded = try? PropertyListSerialization.propertyList(
        from: plistData,
        options: [],
        format: nil
      ),
         let profile = decoded as? [String: Any],
         let entitlements = profile["Entitlements"] as? [String: Any],
         let value = entitlements["aps-environment"] as? String {
        return value == "development" ? "sandbox" : value
      }
    }

    // App Store and TestFlight distributions are signed for production APNs
    // and don't retain an embedded provisioning profile in the installed app.
    if let receiptURL = Bundle.main.appStoreReceiptURL,
       FileManager.default.fileExists(atPath: receiptURL.path) {
      return "production"
    }
    return "unavailable"
  }()

  private static func storeEnvironment() -> String {
    // TestFlight and StoreKit sandbox receipts use `sandboxReceipt`; App Store
    // receipts use `receipt`. The receipt location is determined at runtime,
    // which also covers a TestFlight binary promoted unchanged to production.
    guard let receiptURL = Bundle.main.appStoreReceiptURL else {
      return "unknown"
    }
    switch receiptURL.lastPathComponent {
    case "sandboxReceipt": return "sandbox"
    case "receipt": return "production"
    default: return "unknown"
    }
  }

  private static func authorizationStatusName(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .denied: return "denied"
    case .authorized: return "authorized"
    case .provisional: return "provisional"
    case .ephemeral: return "ephemeral"
    @unknown default: return "unknown"
    }
  }

  private static func encodePushPayload(_ userInfo: [AnyHashable: Any]) -> String? {
    let normalized = Dictionary(uniqueKeysWithValues: userInfo.map {
      (String(describing: $0.key), $0.value)
    })
    guard JSONSerialization.isValidJSONObject(normalized),
          let data = try? JSONSerialization.data(withJSONObject: normalized, options: [.sortedKeys]),
          let payload = String(data: data, encoding: .utf8) else {
      return nil
    }
    return payload
  }

  private static func hasVisiblePushAlert(_ userInfo: [AnyHashable: Any]) -> Bool {
    guard let aps = userInfo["aps"] as? [String: Any] else { return false }
    return aps["alert"] != nil
  }

  private static func debugLogPushPayload(stage: String, payload: String) {
    #if DEBUG
    NSLog("[push_raw] platform=ios stage=%@ payload_json=%@", stage, payload)
    #endif
  }

  private func removeDeliveredPushNotification(
    _ arguments: Any?,
    result: @escaping FlutterResult
  ) {
    guard let arguments = arguments as? [String: Any] else {
      result(false)
      return
    }
    let explicitIdentifiers = Set(arguments["requestIdentifiers"] as? [String] ?? [])
    UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
      let identifiers = notifications.compactMap { notification -> String? in
        if explicitIdentifiers.contains(notification.request.identifier) {
          return notification.request.identifier
        }
        return nil
      }
      if !identifiers.isEmpty {
        UNUserNotificationCenter.current()
          .removeDeliveredNotifications(withIdentifiers: identifiers)
      }
      DispatchQueue.main.async { result(identifiers.count) }
    }
  }

  private func deliveredPushNotifications(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
      let values = notifications.compactMap { notification -> [String: Any]? in
        guard notification.request.content.userInfo["aps"] != nil,
              let payload = Self.encodePushPayload(
                notification.request.content.userInfo
              ) else { return nil }
        return [
          "payload": payload,
          "payloadDigest": Self.pushPayloadDigest(payload),
          "systemPresented": true,
          "requestIdentifier": notification.request.identifier,
        ]
      }
      DispatchQueue.main.async { result(values) }
    }
  }

  private static func pushPayloadDigest(_ payload: String) -> String {
    SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
  }


  private func flushPendingPushPayloads() { flushNotificationEvents() }

  private func deliverPushPayload(_ payload: String, background: Bool,
    completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
    UNUserNotificationCenter.current().getDeliveredNotifications { [weak self] notifications in
      let identifier = notifications.first { notification in
        let info = notification.request.content.userInfo
        return info["aps"] != nil && Self.encodePushPayload(info) == payload
      }?.request.identifier
      DispatchQueue.main.async {
        guard let self else {
          completionHandler(.noData)
          return
        }
        // A background fetch can precede insertion into Notification Center.
        // Unknown lets Dart defer alert payloads to APNs and render data-only
        // pushes locally. Foreground suppression is explicit in willPresent.
        let presented: Bool? = identifier != nil ? true : (background ? nil : false)
        self.enqueueNotificationEvent("pushPayload", payload: payload,
          presented: presented, requestId: identifier)
        completionHandler(.newData)
      }
    }
  }

}

@MainActor
private final class SystemPictureInPictureBridge: NSObject, AVPictureInPictureControllerDelegate {
  private let channel: FlutterMethodChannel
  private var player: AVPlayer?
  private var playerLayer: AVPlayerLayer?
  private var pictureInPictureController: AVPictureInPictureController?
  private var hostView: UIView?
  private var activeId: String?
  private var pendingStartResult: FlutterResult?
  private var startTimeout: DispatchWorkItem?
  private var possibleObservation: NSKeyValueObservation?
  private var statusObservation: NSKeyValueObservation?
  private var preferredRate: Float = 1.0
  private var callFrameObserver: NSObjectProtocol?
  private var callContentViewController: UIViewController?
  private var callDisplayLayer: AVSampleBufferDisplayLayer?
  private var operationGeneration: UInt = 0
  private var pendingActivationId: String?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "navo/system_picture_in_picture",
      binaryMessenger: messenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in
        await self?.handle(call: call, result: result)
      }
    }
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) async {
    switch call.method {
    case "isSupported":
      result(AVPictureInPictureController.isPictureInPictureSupported())
    case "prepare":
      result(await prepare(call: call))
    case "startPrepared":
      startPrepared(call: call, result: result)
    case "update":
      update(call: call)
      result(nil)
    case "cancel":
      let args = call.arguments as? [String: Any]
      let id = args?["id"] as? String
      if id == nil || id == activeId || id == pendingActivationId {
        stop(notifyFlutter: false)
      }
      result(nil)
    case "start":
      await start(call: call, result: result)
    case "enterCall":
      await enterCall(call: call, result: result)
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func enterCall(call: FlutterMethodCall, result: @escaping FlutterResult) async {
    guard #available(iOS 15.0, *),
      AVPictureInPictureController.isPictureInPictureSupported(),
      let root = Self.rootViewController()
    else {
      result(false)
      return
    }

    operationGeneration &+= 1
    let generation = operationGeneration
    pendingActivationId = "videoCall"
    stop(notifyFlutter: false, invalidatePending: false)
    await Self.activateAudioSession(forVideoCall: true)
    guard generation == operationGeneration else {
      result(false)
      return
    }
    pendingActivationId = nil

    let content = CallPictureInPictureViewController()
    let source = AVPictureInPictureController.ContentSource(
      activeVideoCallSourceView: root.view,
      contentViewController: content
    )
    let controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
    controller.canStartPictureInPictureAutomaticallyFromInline = false

    activeId = "videoCall"
    pictureInPictureController = controller
    callContentViewController = content
    callDisplayLayer = content.displayLayer
    callFrameObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name("NavoRemoteCallVideoFrame"),
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard let texture = notification.object as? CallVideoTexture,
        let retainedPixelBuffer = texture.copyPixelBuffer()
      else { return }
      let pixelBuffer = retainedPixelBuffer.takeRetainedValue()
      self?.enqueueCallFrame(pixelBuffer)
    }

    beginCallPictureInPictureStart(controller: controller, result: result)
  }

  private func beginCallPictureInPictureStart(
    controller: AVPictureInPictureController,
    result: @escaping FlutterResult
  ) {
    startTimeout?.cancel()
    possibleObservation?.invalidate()
    statusObservation?.invalidate()
    pendingStartResult = result
    let timeout = DispatchWorkItem { [weak self] in
      guard let self, self.pendingStartResult != nil else { return }
      self.pendingStartResult?(false)
      self.pendingStartResult = nil
      self.stop(notifyFlutter: false)
    }
    startTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: timeout)
    possibleObservation = controller.observe(
      \.isPictureInPicturePossible,
      options: [.initial, .new]
    ) { [weak self, weak controller] _, _ in
      Task { @MainActor in
        guard let self, let controller else { return }
        self.startPictureInPictureIfPossible(controller)
      }
    }
  }

  private func enqueueCallFrame(_ pixelBuffer: CVPixelBuffer) {
    guard let layer = callDisplayLayer else { return }
    if layer.status == .failed {
      layer.flush()
    }
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pixelBuffer,
      formatDescriptionOut: &format
    ) == noErr, let format else { return }
    var timing = CMSampleTimingInfo(
      duration: .invalid,
      presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
      decodeTimeStamp: .invalid
    )
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pixelBuffer,
      formatDescription: format,
      sampleTiming: &timing,
      sampleBufferOut: &sample
    ) == noErr, let sample else { return }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(
      sample,
      createIfNecessary: true
    ) as? [[CFString: Any]], let first = attachments.first {
      (first as NSDictionary).setValue(true, forKey: kCMSampleAttachmentKey_DisplayImmediately as String)
    }
    layer.enqueue(sample)
  }

  private func start(call: FlutterMethodCall, result: @escaping FlutterResult) async {
    guard await prepare(call: call) else {
      result(false)
      return
    }
    startPrepared(call: call, result: result)
  }

  private func prepare(call: FlutterMethodCall) async -> Bool {
    guard AVPictureInPictureController.isPictureInPictureSupported() else {
      return false
    }
    guard
      let args = call.arguments as? [String: Any],
      let id = args["id"] as? String,
      let rawURL = args["url"] as? String,
      let url = URL(string: rawURL)
    else {
      return false
    }

    operationGeneration &+= 1
    let generation = operationGeneration
    pendingActivationId = id
    stop(notifyFlutter: false, invalidatePending: false)
    await Self.activateAudioSession(forVideoCall: false)
    guard generation == operationGeneration else { return false }
    pendingActivationId = nil

    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    applyPlaybackArguments(args, to: player, shouldSeek: true)

    guard let (layer, pipController, hostView) = attach(player: player) else {
      return false
    }

    self.activeId = id
    self.player = player
    self.playerLayer = layer
    self.pictureInPictureController = pipController
    self.hostView = hostView
    return true
  }

  /// AVAudioSession activation can perform substantial route discovery and
  /// filesystem I/O. Running it on the main actor produced 250-390ms UIKit
  /// run-loop hangs on a physical iPhone. Keep activation ordered before PiP
  /// construction while allowing the main run loop to continue rendering.
  private nonisolated static let audioSessionQueue = DispatchQueue(
    label: "im.navo.app.pip-audio-session",
    qos: .userInitiated
  )

  private nonisolated static func activateAudioSession(forVideoCall: Bool) async {
    await withCheckedContinuation { continuation in
      audioSessionQueue.async {
        do {
          let audioSession = AVAudioSession.sharedInstance()
          if forVideoCall {
            try audioSession.setCategory(
              .playAndRecord,
              mode: .videoChat,
              options: [.allowBluetooth]
            )
          } else {
            try audioSession.setCategory(.playback, mode: .moviePlayback)
          }
          try audioSession.setActive(true)
        } catch {
          // PiP can still work when another owner already configured a
          // compatible active audio session.
        }
        continuation.resume()
      }
    }
  }

  private func startPrepared(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let args = call.arguments as? [String: Any],
      let id = args["id"] as? String,
      id == activeId,
      let player,
      let pipController = pictureInPictureController
    else {
      result(false)
      return
    }

    applyPlaybackArguments(args, to: player, shouldSeek: true)
    beginPictureInPictureStart(player: player, pipController: pipController, result: result)
  }

  private func update(call: FlutterMethodCall) {
    guard
      let args = call.arguments as? [String: Any],
      let id = args["id"] as? String,
      id == activeId,
      let player
    else {
      return
    }
    applyPlaybackArguments(args, to: player, shouldSeek: true)
  }

  private func applyPlaybackArguments(
    _ args: [String: Any],
    to player: AVPlayer,
    shouldSeek: Bool
  ) {
    player.isMuted = args["muted"] as? Bool ?? false
    preferredRate = (args["speed"] as? NSNumber)?.floatValue ?? 1.0
    if shouldSeek {
      let positionMs = (args["positionMs"] as? NSNumber)?.doubleValue ?? 0
      if positionMs > 0 {
        let currentMs = player.currentTime().seconds * 1000
        if currentMs.isNaN || abs(currentMs - positionMs) > 750 {
          player.seek(
            to: CMTime(seconds: positionMs / 1000.0, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
          )
        }
      }
    }
  }

  private func beginPictureInPictureStart(
    player: AVPlayer,
    pipController: AVPictureInPictureController,
    result: @escaping FlutterResult
  ) {
    startTimeout?.cancel()
    startTimeout = nil
    possibleObservation?.invalidate()
    possibleObservation = nil
    statusObservation?.invalidate()
    statusObservation = nil
    self.pendingStartResult = result

    player.play()
    let speed = preferredRate
    if speed > 0, speed != 1.0 {
      player.rate = speed
    }

    let timeout = DispatchWorkItem { [weak self] in
      guard let self, self.pendingStartResult != nil else { return }
      self.pendingStartResult?(false)
      self.pendingStartResult = nil
      self.possibleObservation?.invalidate()
      self.possibleObservation = nil
      self.statusObservation?.invalidate()
      self.statusObservation = nil
      self.stop(notifyFlutter: false)
    }
    startTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: timeout)

    possibleObservation = pipController.observe(
      \.isPictureInPicturePossible,
      options: [.initial, .new]
    ) { [weak self, weak pipController] _, _ in
      Task { @MainActor in
        guard let self, let pipController else { return }
        self.startPictureInPictureIfPossible(pipController)
      }
    }

    statusObservation = player.currentItem?.observe(
      \.status,
      options: [.initial, .new]
    ) { [weak self] item, _ in
      Task { @MainActor in
        if item.status == .failed {
          self?.pendingStartResult?(false)
          self?.pendingStartResult = nil
          self?.stop(notifyFlutter: false)
        }
      }
    }
  }

  private func startPictureInPictureIfPossible(_ pipController: AVPictureInPictureController) {
    guard
      pendingStartResult != nil,
      pictureInPictureController === pipController,
      pipController.isPictureInPicturePossible
    else {
      return
    }
    possibleObservation?.invalidate()
    possibleObservation = nil
    statusObservation?.invalidate()
    statusObservation = nil
    pipController.startPictureInPicture()
  }

  private func attach(player: AVPlayer) -> (AVPlayerLayer, AVPictureInPictureController, UIView)? {
    guard let root = Self.rootViewController() else { return nil }
    let hostSize: CGFloat = 2
    let hostView = UIView(
      frame: CGRect(
        x: max(0, root.view.bounds.maxX - hostSize),
        y: max(0, root.view.bounds.maxY - hostSize),
        width: hostSize,
        height: hostSize
      )
    )
    hostView.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
    hostView.alpha = 0.02
    hostView.backgroundColor = .clear
    hostView.clipsToBounds = true
    hostView.isUserInteractionEnabled = false
    let layer = AVPlayerLayer(player: player)
    layer.frame = hostView.bounds
    layer.videoGravity = .resizeAspect
    hostView.layer.addSublayer(layer)
    root.view.addSubview(hostView)

    guard let pipController = AVPictureInPictureController(playerLayer: layer) else {
      hostView.removeFromSuperview()
      return nil
    }
    pipController.delegate = self
    if #available(iOS 14.2, *) {
      pipController.canStartPictureInPictureAutomaticallyFromInline = false
    }
    return (layer, pipController, hostView)
  }

  private func stop(
    notifyFlutter: Bool = true,
    invalidatePending: Bool = true
  ) {
    if invalidatePending {
      operationGeneration &+= 1
      pendingActivationId = nil
    }
    startTimeout?.cancel()
    startTimeout = nil
    possibleObservation?.invalidate()
    possibleObservation = nil
    statusObservation?.invalidate()
    statusObservation = nil
    pendingStartResult?(false)
    pendingStartResult = nil

    let stoppedId = activeId
    player?.pause()
    if pictureInPictureController?.isPictureInPictureActive == true {
      pictureInPictureController?.stopPictureInPicture()
    }
    pictureInPictureController?.delegate = nil
    pictureInPictureController = nil
    playerLayer?.player = nil
    playerLayer?.removeFromSuperlayer()
    playerLayer = nil
    hostView?.removeFromSuperview()
    hostView = nil
    player = nil
    if let callFrameObserver {
      NotificationCenter.default.removeObserver(callFrameObserver)
    }
    callFrameObserver = nil
    callDisplayLayer?.flushAndRemoveImage()
    callDisplayLayer = nil
    callContentViewController = nil
    activeId = nil
    preferredRate = 1.0

    if notifyFlutter, let stoppedId {
      channel.invokeMethod("didStop", arguments: ["id": stoppedId])
    }
  }

  nonisolated func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor in
      startTimeout?.cancel()
      startTimeout = nil
      pendingStartResult?(true)
      pendingStartResult = nil
    }
  }

  nonisolated func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    Task { @MainActor in
      pendingStartResult?(false)
      pendingStartResult = nil
      stop(notifyFlutter: false)
    }
  }

  nonisolated func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor in
      stop()
    }
  }

  nonisolated func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    // 点 PiP 窗口恢复：通知 Flutter 重新打开全屏播放器，再结束 PiP。
    Task { @MainActor in
      let id = activeId ?? ""
      if !id.isEmpty {
        channel.invokeMethod("didRequestRestore", arguments: ["id": id])
      }
      completionHandler(true)
    }
  }

  private static func rootViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    let root = activeScene?.windows.first { $0.isKeyWindow }?.rootViewController
    return topViewController(from: root)
  }

  private static func topViewController(from root: UIViewController?) -> UIViewController? {
    if let nav = root as? UINavigationController {
      return topViewController(from: nav.visibleViewController)
    }
    if let tab = root as? UITabBarController {
      return topViewController(from: tab.selectedViewController)
    }
    if let presented = root?.presentedViewController {
      return topViewController(from: presented)
    }
    return root
  }
}

@available(iOS 15.0, *)
private final class CallPictureInPictureViewController:
  AVPictureInPictureVideoCallViewController
{
  let displayLayer = AVSampleBufferDisplayLayer()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    displayLayer.videoGravity = .resizeAspect
    view.layer.addSublayer(displayLayer)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    displayLayer.frame = view.bounds
  }
}

private final class AccountSessionBackupKeychain {
  private let service: String

  init() {
    let bundleId = Bundle.main.bundleIdentifier ?? "im.navo.app"
    self.service = "\(bundleId).sessionsbackup"
  }

  func handle(call: FlutterMethodCall, result: FlutterResult) {
    do {
      switch call.method {
      case "isSupported":
        result(true)
      case "saveSession":
        guard
          let args = call.arguments as? [String: Any],
          let id = args["id"] as? String,
          !id.isEmpty,
          let data = args["data"] as? FlutterStandardTypedData
        else {
          throw AccountSessionBackupError.invalidArguments
        }
        try saveSession(id: id, data: data.data)
        result(nil)
      case "getAllSessions":
        result(try getAllSessions().map { FlutterStandardTypedData(bytes: $0) })
      case "deleteSession":
        guard
          let args = call.arguments as? [String: Any],
          let id = args["id"] as? String,
          !id.isEmpty
        else {
          throw AccountSessionBackupError.invalidArguments
        }
        try deleteSession(id: id)
        result(nil)
      case "deleteAllSessions":
        try deleteAllSessions()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(
        FlutterError(
          code: "account_backup_failed",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }

  private func saveSession(id: String, data: Data) throws {
    try saveSession(id: id, data: data, synchronizable: false)
  }

  private func saveSession(id: String, data: Data, synchronizable: Bool) throws {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
    ]
    if synchronizable {
      query[kSecAttrSynchronizable as String] = true
    }

    let status = SecItemAdd(query as CFDictionary, nil)
    if status == errSecDuplicateItem {
      var updateQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: id
      ]
      if synchronizable {
        updateQuery[kSecAttrSynchronizable as String] = true
      }
      let updateStatus = SecItemUpdate(
        updateQuery as CFDictionary,
        [
          kSecValueData as String: data,
          kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
        ] as CFDictionary
      )
      guard updateStatus == errSecSuccess else {
        throw AccountSessionBackupError.keychain(updateStatus)
      }
    } else if status != errSecSuccess {
      throw AccountSessionBackupError.keychain(status)
    }
  }

  private func getAllSessions() throws -> [Data] {
    try getAllSessions(synchronizable: false)
  }

  private func getAllSessions(synchronizable: Bool?) throws -> [Data] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll
    ]
    if let synchronizable {
      query[kSecAttrSynchronizable as String] = synchronizable
    }
    var result: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound {
      return []
    }
    guard status == errSecSuccess else {
      throw AccountSessionBackupError.keychain(status)
    }
    return result as? [Data] ?? []
  }

  private func deleteSession(id: String) throws {
    try deleteSession(id: id, synchronizable: false)
  }

  private func deleteSession(id: String, synchronizable: Bool?) throws {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id
    ]
    if let synchronizable {
      query[kSecAttrSynchronizable as String] = synchronizable
    }
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountSessionBackupError.keychain(status)
    }
  }

  private func deleteAllSessions() throws {
    try deleteAllSessions(synchronizable: false)
  }

  private func deleteAllSessions(synchronizable: Bool?) throws {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service
    ]
    if let synchronizable {
      query[kSecAttrSynchronizable as String] = synchronizable
    }
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountSessionBackupError.keychain(status)
    }
  }

}

// Separate from the local store: a failed iCloud write must never silently
// fall back to device storage while the UI claims the backup is remote.
private final class ICloudSessionBackupKeychain {
  private let service = "im.navo.app.icloud.sessions.v1"
  private let legacyService = "\(Bundle.main.bundleIdentifier ?? "im.navo.app").sessionsbackup"

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(true)
    case "saveSession":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String, !id.isEmpty,
        let data = (args["data"] as? FlutterStandardTypedData)?.data
      else { fail(result, "Invalid iCloud backup arguments"); return }
      do {
        let metadata: [String: Any] = [
          "format": "navo.icloud.recovery.v4",
          "storageId": id,
          "accountId": args["accountId"] as? String ?? id,
          "state": args["state"] as? String ?? "canonical",
          "credentialState": args["credentialState"] as? String ?? "legacy",
          "formatVersion": args["formatVersion"] as? Int ?? 4,
          "serverSessionId": args["serverSessionId"] ?? NSNull(),
          "serverLoginDate": args["serverLoginDate"] ?? NSNull(),
          "transactionId": args["transactionId"] ?? NSNull(),
          "createdAt": args["createdAt"] as? String ?? ISO8601DateFormatter().string(from: Date()),
        ]
        let verification = try save(
          id: id,
          data: data,
          marker: (args["kind"] as? String) == "icloudRecovery"
            ? JSONSerialization.data(withJSONObject: metadata)
            : Data("navo.icloud.legacy.v1".utf8)
        )
        NSLog(
          "[Navo][iCloudBackup] save verified bytes=%d synchronizable=%@",
          data.count,
          String(describing: verification["synchronizable"] ?? false)
        )
        result(verification)
      } catch { fail(result, error.localizedDescription) }
    case "hasSession", "hasRecoverySession":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String, !id.isEmpty
      else { fail(result, "Invalid iCloud backup arguments"); return }
      do {
        result(
          call.method == "hasSession"
            ? try hasSession(id: id)
            : try hasRecoverySession(id: id)
        )
      }
      catch { fail(result, error.localizedDescription) }
    case "getRecoveryMetadata":
      do { result(try recoveryMetadata()) }
      catch { fail(result, error.localizedDescription) }
    case "readRecoverySessionForMaintenance":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String
      else { fail(result, "Invalid iCloud recovery record"); return }
      do { result(FlutterStandardTypedData(bytes: try read(id))) }
      catch { fail(result, error.localizedDescription) }
    case "promoteRecoverySession":
      guard let args = call.arguments as? [String: Any],
        let sourceId = args["sourceId"] as? String,
        let id = args["id"] as? String,
        let data = try? read(sourceId)
      else { fail(result, "Invalid iCloud recovery promotion"); return }
      do {
        var metadata = args
        metadata["format"] = "navo.icloud.recovery.v4"
        metadata["storageId"] = id
        metadata["state"] = "canonical"
        let marker = try JSONSerialization.data(withJSONObject: metadata)
        result(try save(id: id, data: data, marker: marker))
      } catch { fail(result, error.localizedDescription) }
    case "markRecoveryInvalid":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String
      else { fail(result, "Invalid iCloud recovery record"); return }
      do {
        try updateMetadata(id: id, changes: [
          "format": "navo.icloud.recovery.v4",
          "formatVersion": 4,
          "credentialState": "invalid",
          "invalidReason": args["reason"] as? String ?? "REAUTHORIZATION_REQUIRED",
          "invalidatedAt": args["invalidatedAt"] as? String ?? ISO8601DateFormatter().string(from: Date()),
        ])
        result(nil)
      } catch { fail(result, error.localizedDescription) }
    case "deleteRecoveryRecord":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String
      else { fail(result, "Invalid iCloud recovery record"); return }
      do { try delete(id: id); result(nil) }
      catch { fail(result, error.localizedDescription) }
    case "saveRecoveryTombstone":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? String,
        let accountId = args["accountId"] as? String
      else { fail(result, "Invalid iCloud recovery tombstone"); return }
      do {
        let metadata: [String: Any] = [
          "format": "navo.icloud.recovery.v4", "storageId": id,
          "accountId": accountId, "state": "tombstone",
          "transactionId": args["transactionId"] ?? NSNull(),
          "createdAt": args["createdAt"] as? String ?? ISO8601DateFormatter().string(from: Date()),
        ]
        result(try save(id: id, data: Data(), marker: JSONSerialization.data(withJSONObject: metadata)))
      } catch { fail(result, error.localizedDescription) }
    case "getAllSessions", "deleteSession":
      let args = call.arguments as? [String: Any]
      let reason = args?["reason"] as? String ?? "Unlock iCloud account backups"
      authenticate(reason: reason, result: result) { [self] in
        if call.method == "getAllSessions" {
          return try list().map { FlutterStandardTypedData(bytes: $0) }
        }
        guard let id = args?["id"] as? String, !id.isEmpty else {
          throw AccountSessionBackupError.invalidArguments
        }
        try delete(id: id)
        return nil
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func authenticate(
    reason: String,
    result: @escaping FlutterResult,
    operation: @escaping () throws -> Any?
  ) {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
      fail(result, error?.localizedDescription ?? "Set up device authentication first")
      return
    }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [self] ok, error in
      DispatchQueue.main.async {
        guard ok else {
          self.fail(result, error?.localizedDescription ?? "Authentication cancelled")
          return
        }
        do { result(try operation()) }
        catch { self.fail(result, error.localizedDescription) }
      }
    }
  }

  private func base(id: String? = nil) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrSynchronizable as String: true,
    ]
    if let id { query[kSecAttrAccount as String] = id }
    return query
  }

  private func save(id: String, data: Data, marker: Data) throws -> [String: Any] {
    var query = base(id: id)
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
    query[kSecAttrGeneric as String] = marker
    let status = SecItemAdd(query as CFDictionary, nil)
    if status == errSecDuplicateItem {
      let updated = SecItemUpdate(
        base(id: id) as CFDictionary,
        [
          kSecValueData as String: data,
          kSecAttrGeneric as String: marker
        ] as CFDictionary
      )
      guard updated == errSecSuccess else { throw AccountSessionBackupError.keychain(updated) }
    } else if status != errSecSuccess {
      throw AccountSessionBackupError.keychain(status)
    }
    return try verify(id: id, expected: data)
  }

  private func hasRecoverySession(id: String) throws -> Bool {
    var query = base(id: id)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return false }
    guard status == errSecSuccess else { throw AccountSessionBackupError.keychain(status) }
    guard let item = found as? [String: Any],
      let marker = item[kSecAttrGeneric as String] as? Data
    else { return false }
    if String(data: marker, encoding: .utf8) == "navo.icloud.recovery.v2" { return true }
    guard let json = try? JSONSerialization.jsonObject(with: marker) as? [String: Any] else {
      return false
    }
    let format = json["format"] as? String
    return format == "navo.icloud.recovery.v3" || format == "navo.icloud.recovery.v4"
  }

  private func read(_ id: String) throws -> Data {
    var query = base(id: id)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    guard status == errSecSuccess, let data = found as? Data else {
      throw AccountSessionBackupError.keychain(status)
    }
    return data
  }

  private func recoveryMetadata() throws -> [[String: Any]] {
    var query = base()
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess else { throw AccountSessionBackupError.keychain(status) }
    let items: [[String: Any]]
    if let many = found as? [[String: Any]] { items = many }
    else if let one = found as? [String: Any] { items = [one] }
    else { return [] }
    return items.compactMap { item in
      guard let storageId = item[kSecAttrAccount as String] as? String,
        let marker = item[kSecAttrGeneric as String] as? Data
      else { return nil }
      if String(data: marker, encoding: .utf8) == "navo.icloud.recovery.v2" {
        return [
          "storageId": storageId, "accountId": storageId,
          "state": "legacy", "createdAt": "1970-01-01T00:00:00Z",
        ]
      }
      guard var json = try? JSONSerialization.jsonObject(with: marker) as? [String: Any],
        ["navo.icloud.recovery.v3", "navo.icloud.recovery.v4"].contains(json["format"] as? String ?? "")
      else { return nil }
      json["storageId"] = storageId
      return json
    }
  }

  private func hasSession(id: String) throws -> Bool {
    var query = base(id: id)
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    let status = SecItemCopyMatching(query as CFDictionary, nil)
    if status == errSecItemNotFound { return false }
    guard status == errSecSuccess else { throw AccountSessionBackupError.keychain(status) }
    return true
  }

  private func updateMetadata(id: String, changes: [String: Any]) throws {
    var query = base(id: id)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    guard status == errSecSuccess,
      let item = found as? [String: Any],
      let marker = item[kSecAttrGeneric as String] as? Data,
      var json = try? JSONSerialization.jsonObject(with: marker) as? [String: Any]
    else { throw AccountSessionBackupError.keychain(status) }
    for (key, value) in changes { json[key] = value }
    let updated = SecItemUpdate(
      base(id: id) as CFDictionary,
      [kSecAttrGeneric as String: try JSONSerialization.data(withJSONObject: json)] as CFDictionary
    )
    guard updated == errSecSuccess else { throw AccountSessionBackupError.keychain(updated) }
  }

  private func verify(id: String, expected: Data) throws -> [String: Any] {
    var query = base(id: id)
    query[kSecReturnAttributes as String] = true
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    guard status == errSecSuccess else {
      throw AccountSessionBackupError.keychain(status)
    }
    guard let item = found as? [String: Any],
      let stored = item[kSecValueData as String] as? Data,
      stored == expected,
      (item[kSecAttrSynchronizable as String] as? Bool) == true
    else {
      throw AccountSessionBackupError.verificationFailed
    }
    return [
      "verified": true,
      "synchronizable": true,
      "sizeBytes": stored.count,
    ]
  }

  private func list() throws -> [Data] {
    try list(service: service) + list(service: legacyService)
  }

  private func list(service: String) throws -> [Data] {
    var query = base()
    query[kSecAttrService as String] = service
    query[kSecReturnData as String] = true
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var found: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess else { throw AccountSessionBackupError.keychain(status) }
    let items: [[String: Any]]
    if let many = found as? [[String: Any]] { items = many }
    else if let one = found as? [String: Any] { items = [one] }
    else { return [] }
    return items.compactMap { item in
      guard let data = item[kSecValueData as String] as? Data else { return nil }
      if service == legacyService { return data }
      guard let marker = item[kSecAttrGeneric as String] as? Data else { return data }
      if String(data: marker, encoding: .utf8) == "navo.icloud.recovery.v2" { return data }
      guard let json = try? JSONSerialization.jsonObject(with: marker) as? [String: Any]
      else { return data }
      return json["state"] as? String == "canonical" ? data : nil
    }
  }

  private func delete(id: String) throws {
    for service in [service, legacyService] {
      var query = base(id: id)
      query[kSecAttrService as String] = service
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw AccountSessionBackupError.keychain(status)
      }
    }
  }

  private func fail(_ result: FlutterResult, _ message: String) {
    NSLog("[Navo][iCloudBackup] operation failed: %@", message)
    result(FlutterError(code: "icloud_backup_failed", message: message, details: nil))
  }
}

private enum AccountSessionBackupError: LocalizedError {
  case invalidArguments
  case keychain(OSStatus)
  case verificationFailed

  var errorDescription: String? {
    switch self {
    case .invalidArguments:
      return "Invalid account backup arguments"
    case let .keychain(status):
      let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
      return "Keychain error \(status): \(detail)"
    case .verificationFailed:
      return "iCloud Keychain write could not be verified"
    }
  }
}

@available(iOS 18.0, *)
@MainActor
private final class NativeTranslationBridge {
  private let coordinator = NativeTranslationCoordinator()
  private var hostController: UIHostingController<NativeTranslationHostView>?

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "translate" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard
      let args = call.arguments as? [String: Any],
      let text = args["text"] as? String,
      let targetLanguageCode = args["targetLanguageCode"] as? String,
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !targetLanguageCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      result(
        FlutterError(
          code: "invalid_arguments",
          message: "缺少翻译文本或目标语言",
          details: nil
        )
      )
      return
    }

    attachHostIfNeeded()
    guard hostController != nil else {
      result(
        FlutterError(
          code: "translator_unavailable",
          message: "本机翻译暂不可用",
          details: nil
        )
      )
      return
    }

    coordinator.enqueue(
      text: text,
      sourceLanguageCode: args["sourceLanguageCode"] as? String,
      targetLanguageCode: targetLanguageCode,
      result: result
    )
  }

  func attachHostIfNeeded() {
    guard hostController == nil else { return }
    guard let root = Self.rootViewController() else { return }
    let host = UIHostingController(
      rootView: NativeTranslationHostView(coordinator: coordinator)
    )
    host.view.isHidden = true
    host.view.backgroundColor = .clear
    host.view.isUserInteractionEnabled = false
    root.addChild(host)
    root.view.addSubview(host.view)
    host.view.frame = .zero
    host.didMove(toParent: root)
    hostController = host
  }

  private static func rootViewController() -> UIViewController? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first { $0.isKeyWindow }?
      .rootViewController
  }
}

@available(iOS 18.0, *)
private struct NativeTranslationHostView: View {
  @ObservedObject var coordinator: NativeTranslationCoordinator

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .translationTask(coordinator.configuration) { session in
        await coordinator.perform(session: session)
      }
  }
}

@available(iOS 18.0, *)
@MainActor
private final class NativeTranslationCoordinator: ObservableObject {
  @Published var configuration: TranslationSession.Configuration?

  private var queue: [NativeTranslationRequest] = []
  private var activeRequestId: UUID?
  private var configurationSourceKey: String?
  private var configurationTargetKey: String?
  private var timeoutTask: Task<Void, Never>?

  func enqueue(
    text: String,
    sourceLanguageCode: String?,
    targetLanguageCode: String,
    result: @escaping FlutterResult
  ) {
    queue.append(
      NativeTranslationRequest(
        text: text,
        sourceLanguageCode: sourceLanguageCode,
        targetLanguageCode: targetLanguageCode,
        result: result
      )
    )
    startNextIfNeeded()
  }

  func perform(session: TranslationSession) async {
    guard
      let activeRequestId,
      let request = queue.first(where: { $0.id == activeRequestId })
    else { return }

    do {
      let response = try await session.translate(request.text)
      guard self.activeRequestId == activeRequestId else { return }
      request.result(response.targetText)
    } catch {
      guard self.activeRequestId == activeRequestId else { return }
      request.result(
        FlutterError(
          code: "translation_failed",
          message: error.localizedDescription,
          details: nil
        )
      )
    }

    finishActiveRequest(activeRequestId)
  }

  private func startNextIfNeeded() {
    guard activeRequestId == nil, let request = queue.first else { return }
    let sourceKey = Self.normalizedLanguageKey(for: request.sourceLanguageCode)
    guard
      let targetKey = Self.normalizedLanguageKey(for: request.targetLanguageCode),
      let target = Self.localeLanguage(for: targetKey)
    else {
      request.result(
        FlutterError(
          code: "unsupported_language",
          message: "不支持目标语言 \(request.targetLanguageCode)",
          details: nil
        )
      )
      queue.removeFirst()
      startNextIfNeeded()
      return
    }

    activeRequestId = request.id
    startTimeout(for: request.id)

    if configuration == nil ||
      configurationSourceKey != sourceKey ||
      configurationTargetKey != targetKey
    {
      configuration = TranslationSession.Configuration(
        source: Self.localeLanguage(for: sourceKey),
        target: target
      )
      configurationSourceKey = sourceKey
      configurationTargetKey = targetKey
    } else {
      configuration?.invalidate()
    }
  }

  private func startTimeout(for requestId: UUID) {
    timeoutTask?.cancel()
    timeoutTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 55_000_000_000)
      guard self.activeRequestId == requestId,
        let request = self.queue.first(where: { $0.id == requestId })
      else { return }
      request.result(
        FlutterError(
          code: "translation_timeout",
          message: "本机翻译已取消或超时",
          details: nil
        )
      )
      self.finishActiveRequest(requestId)
    }
  }

  private func finishActiveRequest(_ requestId: UUID) {
    timeoutTask?.cancel()
    timeoutTask = nil
    queue.removeAll { $0.id == requestId }
    if activeRequestId == requestId {
      activeRequestId = nil
    }
    if !queue.isEmpty {
      Task { @MainActor in
        self.startNextIfNeeded()
      }
    }
  }

  private static func localeLanguage(for code: String?) -> Locale.Language? {
    guard let normalized = normalizedLanguageKey(for: code) else { return nil }
    return Locale.Language(identifier: normalized)
  }

  private static func normalizedLanguageKey(for code: String?) -> String? {
    guard
      let code,
      !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    let normalized = code
      .replacingOccurrences(of: "_", with: "-")
      .lowercased()
    if normalized == "auto" || normalized == "autodetect" {
      return nil
    }
    if normalized == "zh" || normalized == "zh-hans" || normalized == "zh-cn" {
      return "zh-Hans"
    }
    if normalized == "zh-hant" || normalized == "zh-tw" || normalized == "zh-hk" {
      return "zh-Hant"
    }
    return normalized.components(separatedBy: "-").first ?? normalized
  }
}

private struct NativeTranslationRequest {
  let id = UUID()
  let text: String
  let sourceLanguageCode: String?
  let targetLanguageCode: String
  let result: FlutterResult
}

// Adapted from Kelivo 2c9c19d (AGPL-3.0).
private final class IosOAuthHandler: NSObject, ASWebAuthenticationPresentationContextProviding {
  weak var presentationAnchor: UIWindow?
  private var session: ASWebAuthenticationSession?
  private var sessionId: String?

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "authenticate":
      guard session == nil else {
        result(FlutterError(code: "authorization_in_progress", message: "An authorization session is already in progress.", details: nil))
        return
      }
      let arguments = call.arguments as? [String: Any]
      guard
        let urlString = arguments?["url"] as? String,
        let url = URL(string: urlString),
        let callbackScheme = arguments?["callbackScheme"] as? String,
        callbackScheme == "im.navo.app.oauth",
        url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
        let requestId = arguments?["sessionId"] as? String,
        !requestId.isEmpty
      else {
        result(FlutterError(code: "invalid_arguments", message: "A valid authorization URL and callback scheme are required.", details: nil))
        return
      }

      let authenticationSession = ASWebAuthenticationSession(
        url: url,
        callbackURLScheme: callbackScheme
      ) { [weak self] callbackURL, error in
        if self?.sessionId == requestId {
          self?.session = nil
          self?.sessionId = nil
        }
        if let callbackURL {
          result(callbackURL.absoluteString)
          return
        }
        let nsError = error as NSError?
        let cancelled = nsError?.domain == ASWebAuthenticationSessionErrorDomain && nsError?.code == 1
        result(
          FlutterError(
            code: cancelled ? "authorization_cancelled" : "authorization_failed",
            message: error?.localizedDescription ?? "Authorization did not return a callback URL.",
            details: nil
          )
        )
      }
      authenticationSession.presentationContextProvider = self
      authenticationSession.prefersEphemeralWebBrowserSession = false
      session = authenticationSession
      sessionId = requestId
      if !authenticationSession.start() {
        session = nil
        sessionId = nil
        result(FlutterError(code: "authorization_failed", message: "Could not start the authorization session.", details: nil))
      }
    case "cancel":
      let arguments = call.arguments as? [String: Any]
      if let requestId = arguments?["sessionId"] as? String, requestId == sessionId {
        let previous = session
        session = nil
        sessionId = nil
        previous?.cancel()
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    if let presentationAnchor {
      return presentationAnchor
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      if let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
        return window
      }
    }
    return UIWindow()
  }
}

@available(iOS 17, *)
private enum NavoBadgeSubject {
  // Input is already oriented. Return only the alpha plane to the local editor.
  static func mask(_ rgba: Data) throws -> Data? {
    let side = 320
    guard let provider = CGDataProvider(data: rgba as CFData),
          let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                              bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { return nil }
    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    try handler.perform([request])
    guard let subject = request.results?.first, !subject.allInstances.isEmpty else { return nil }
    let mask = try subject.generateScaledMaskForImage(forInstances: subject.allInstances, from: handler)
    guard CVPixelBufferGetWidth(mask) == side, CVPixelBufferGetHeight(mask) == side,
          CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
    let format = CVPixelBufferGetPixelFormatType(mask)
    var result = Data(capacity: side * side)
    for y in 0..<side {
      let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(mask))
      if format == kCVPixelFormatType_OneComponent8 {
        result.append(row.assumingMemoryBound(to: UInt8.self), count: side)
      } else if format == kCVPixelFormatType_OneComponent32Float {
        let values = row.assumingMemoryBound(to: Float.self)
        for x in 0..<side { result.append(UInt8(min(255, max(0, values[x] * 255)))) }
      } else { return nil }
    }
    return result
  }
}
