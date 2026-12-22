import AppKit
import AVFoundation
import CoreServices
import CoreGraphics
import Darwin
import EventKit
import FlutterMacOS
import LocalAuthentication
import Security
import UniformTypeIdentifiers

/// Registers Navo MethodChannels on the macOS Flutter engine.
enum NavoChannels {
  static func register(
    with registrar: FlutterPluginRegistrar,
    appDelegate: AppDelegate
  ) {
    let messenger = registrar.messenger
    restoreAppIcon()

    let processMemory = FlutterMethodChannel(
      name: "navo/process_memory",
      binaryMessenger: messenger
    )
    processMemory.setMethodCallHandler { call, result in
      guard call.method == "physicalFootprint" || call.method == "memoryLedger" else {
        result(FlutterMethodNotImplemented)
        return
      }
      var info = task_vm_info_data_t()
      var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
      )
      let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
      }
      guard status == KERN_SUCCESS else {
        result(nil)
        return
      }
      if call.method == "physicalFootprint" {
        result(NSNumber(value: info.phys_footprint))
        return
      }
      result([
        "process_graphics_bytes": max(0, info.ledger_tag_graphics_footprint),
        "process_graphics_compressed_bytes": max(0, info.ledger_tag_graphics_footprint_compressed),
        "process_media_bytes": max(0, info.ledger_tag_media_footprint),
        "process_media_compressed_bytes": max(0, info.ledger_tag_media_footprint_compressed),
        "process_visible_windows": Int64(NSApplication.shared.windows.filter {
          $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }.count),
      ])
    }

    let telegramProtocolHandler = FlutterMethodChannel(
      name: "navo/telegram_protocol_handler",
      binaryMessenger: messenger
    )
    telegramProtocolHandler.setMethodCallHandler { call, result in
      let bundleId = Bundle.main.bundleIdentifier ?? "im.navo.app"
      switch call.method {
      case "status":
        let current = LSCopyDefaultHandlerForURLScheme("tg" as CFString)?.takeRetainedValue()
        result((current as String?) == bundleId ? "default" : "other")
      case "requestDefault":
        let status = LSSetDefaultHandlerForURLScheme(
          "tg" as CFString,
          bundleId as CFString
        )
        guard status == noErr else {
          result(false)
          return
        }
        let current = LSCopyDefaultHandlerForURLScheme("tg" as CFString)?.takeRetainedValue()
        result((current as String?) == bundleId)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let downloadStorage = FlutterMethodChannel(
      name: "navo/download_storage",
      binaryMessenger: messenger
    )
    downloadStorage.setMethodCallHandler { call, result in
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

    var downloadActivity: NSObjectProtocol?
    let downloadActivityChannel = FlutterMethodChannel(
      name: "navo/download_activity",
      binaryMessenger: messenger
    )
    downloadActivityChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        if downloadActivity == nil {
          downloadActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated],
            reason: "User-requested file download"
          )
        }
        result(nil)
      case "stop":
        if let activity = downloadActivity {
          ProcessInfo.processInfo.endActivity(activity)
          downloadActivity = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let permissionSettings = FlutterMethodChannel(
      name: "navo/permission_settings",
      binaryMessenger: messenger
    )
    permissionSettings.setMethodCallHandler { call, result in
      if call.method == "status" {
        let name = (call.arguments as? [String: Any])?["permission"] as? String
        if name == "screenRecording" {
          result(CGPreflightScreenCaptureAccess() ? "granted" : "denied")
          return
        }
        let status: AVAuthorizationStatus?
        switch name {
        case "microphone": status = AVCaptureDevice.authorizationStatus(for: .audio)
        case "camera": status = AVCaptureDevice.authorizationStatus(for: .video)
        default: status = nil
        }
        switch status {
        case .authorized: result("granted")
        case .notDetermined: result("notDetermined")
        case .denied, .restricted: result("denied")
        default: result("unknown")
        }
        return
      }
      guard call.method == "open" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let settingsURL = NSWorkspace.shared.urlForApplication(
        withBundleIdentifier: "com.apple.systempreferences"
      ) else {
        result(false)
        return
      }
      result(NSWorkspace.shared.open(settingsURL))
    }

    let systemLifecycle = FlutterEventChannel(
      name: "navo/system_lifecycle",
      binaryMessenger: messenger
    )
    systemLifecycle.setStreamHandler(MacSystemLifecycleStreamHandler())

    let clipboard = FlutterMethodChannel(name: "navo/clipboard", binaryMessenger: messenger)
    clipboard.setMethodCallHandler { call, result in
      switch call.method {
      case "readImage":
        readClipboardImage(result: result)
      case "readFiles":
        readClipboardFiles(result: result)
      case "writeImage":
        result(writeClipboardImage(call.arguments))
      case "writeFiles":
        result(writeClipboardFiles(call.arguments))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let fonts = FlutterMethodChannel(name: "navo/fonts", binaryMessenger: messenger)
    fonts.setMethodCallHandler { call, result in
      switch call.method {
      case "listFonts":
        let names = NSFontManager.shared.availableFontFamilies.sorted {
          $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        result(names)
      case "normalizeFontFamilies":
        let values = call.arguments as? [String] ?? []
        result(values.map { value -> String in
          if let font = NSFont(name: value, size: NSFont.systemFontSize) {
            return font.familyName ?? value
          }
          return value
        })
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let appInfo = FlutterMethodChannel(name: "navo/app_info", binaryMessenger: messenger)
    appInfo.setMethodCallHandler { call, result in
      guard call.method == "info" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let info = Bundle.main.infoDictionary ?? [:]
      result([
        "abis": [machineArchitecture()],
        "version": info["CFBundleShortVersionString"] as? String ?? "",
        "sdkInt": 0,
      ])
    }

    let storeEnvironment = FlutterMethodChannel(
      name: "navo/store_environment",
      binaryMessenger: messenger
    )
    storeEnvironment.setMethodCallHandler { call, result in
      if call.method == "updateEvidence" {
        let bundle = Bundle.main
        let url = bundle.appStoreReceiptURL
        let receipt: String
        switch url?.lastPathComponent {
        case "sandboxReceipt": receipt = "sandbox"
        case "receipt": receipt = "production"
        default: receipt = "unknown"
        }
        #if DEBUG
        let development = true
        #else
        let development = false
        #endif
        let frameworks = bundle.privateFrameworksURL
        let hasSparkle = ["Sparkle.framework/Sparkle", "libNavoSparkle.dylib"].allSatisfy { file in
          guard let path = frameworks?.appendingPathComponent(file).path else { return false }
          return FileManager.default.fileExists(atPath: path)
        }
        result([
          "receipt": receipt,
          "exists": url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
          "profile": FileManager.default.fileExists(
            atPath: bundle.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile").path),
          "development": development,
          "sparkle": hasSparkle,
          "publicKey": bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "",
          "feed": bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "",
        ] as [String: Any])
        return
      }
      guard call.method == "current" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let receiptURL = Bundle.main.appStoreReceiptURL else {
        result("unknown")
        return
      }
      switch receiptURL.lastPathComponent {
      case "sandboxReceipt": result("sandbox")
      case "receipt": result("production")
      default: result("unknown")
      }
    }

    let appIcon = FlutterMethodChannel(name: "navo/app_icon", binaryMessenger: messenger)
    appIcon.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        result(true)
      case "currentIcon":
        result(UserDefaults.standard.string(forKey: "navo.selected_app_icon") ?? "default")
      case "setIcon":
        let args = call.arguments as? [String: Any]
        let name = args?["name"] as? String ?? "default"
        let supported = ["default", "white", "blue", "purple", "pixel"]
        let selected = supported.contains(name) ? name : "default"
        guard let image = Self.appIconImage(named: selected) else {
          result(FlutterError(code: "app_icon_failed", message: "Icon asset is unavailable", details: nil))
          return
        }
        Self.updateFinderAppIcon(
          selected == "default" ? nil : image,
          message: args?["permissionMessage"] as? String
        ) { outcome in
          guard outcome == .applied else {
            result(FlutterError(
              code: outcome == .cancelled ? "app_icon_cancelled" : "app_icon_failed",
              message: "Finder icon update was not completed",
              details: nil
            ))
            return
          }
          NSApp.applicationIconImage = image
          NSApp.dockTile.display()
          UserDefaults.standard.set(selected, forKey: "navo.selected_app_icon")
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let translation = FlutterMethodChannel(
      name: "navo/native_translation",
      binaryMessenger: messenger
    )
    translation.setMethodCallHandler { call, result in
      switch call.method {
      case "capabilities":
        result([])
      case "translate":
        result(
          FlutterError(
            code: "unsupported_platform",
            message: "On-device translation is not available on macOS; use HTTP translation",
            details: nil
          )
        )
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let backup = FlutterMethodChannel(name: "navo/account_backup", binaryMessenger: messenger)
    let accountBackupQueue = DispatchQueue(label: "im.navo.account-backup", qos: .utility)
    let keychain = AccountSessionBackupKeychain()
    backup.setMethodCallHandler { call, result in
      accountBackupQueue.async {
        keychain.handle(call: call) { value in
          DispatchQueue.main.async { result(value) }
        }
      }
    }

    let iCloudBackup = FlutterMethodChannel(name: "navo/icloud_backup", binaryMessenger: messenger)
    let iCloudKeychain = ICloudSessionBackupKeychain()
    iCloudBackup.setMethodCallHandler { call, result in
      accountBackupQueue.async {
        iCloudKeychain.handle(call: call) { value in
          DispatchQueue.main.async { result(value) }
        }
      }
    }

    let push = FlutterMethodChannel(name: "navo/push", binaryMessenger: messenger)
    appDelegate.attachPushChannel(push)
    push.setMethodCallHandler { call, result in
      if call.method == "deliveredNotifications" {
        appDelegate.deliveredPushNotifications(result: result)
        return
      }
      if call.method == "removeDeliveredNotification" {
        appDelegate.removeDeliveredPushNotification(call.arguments, result: result)
        return
      }
      if call.method == "notificationBridgeReady" {
        appDelegate.markNotificationBridgeReady()
        result(true)
        return
      }
      if call.method == "setRemoteNotificationsEnabled" {
        appDelegate.setRemoteNotificationsEnabled(call.arguments as? Bool ?? false)
        result(true)
        return
      }
      guard call.method == "registerForRemoteNotifications" else {
        result(FlutterMethodNotImplemented)
        return
      }
      NSApplication.shared.registerForRemoteNotifications()
      appDelegate.pushRegistrationInfo(result: result)
      appDelegate.flushPendingPushPayloads()
    }
    appDelegate.installNotificationCenterDelegateProxy()

    let pip = FlutterMethodChannel(
      name: "navo/system_picture_in_picture",
      binaryMessenger: messenger
    )
    pip.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let windowChannel = FlutterMethodChannel(
      name: "navo/window",
      binaryMessenger: messenger
    )
    windowChannel.setMethodCallHandler { call, result in
      let window = NSApp.keyWindow ?? NSApp.mainWindow
      switch call.method {
      case "isFullScreen":
        guard let window else {
          result(false)
          return
        }
        result(window.styleMask.contains(.fullScreen))
      case "setFullScreen":
        guard let window else {
          result(nil)
          return
        }
        let enabled = call.arguments as? Bool ?? false
        let isFullScreen = window.styleMask.contains(.fullScreen)
        if enabled != isFullScreen {
          window.toggleFullScreen(nil)
        }
        result(nil)
      case "activate":
        // Bring the main window to front (e.g. tg:// links arriving while the
        // app is running in the background). Reuses the tray's canonical path.
        DispatchQueue.main.async {
          DesktopStatusTray.activateMainWindow()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let voice = FlutterMethodChannel(
      name: "navo/voice_recorder",
      binaryMessenger: messenger
    )
    let voiceRecorder = DesktopVoiceRecorder()
    voice.setMethodCallHandler { call, result in
      voiceRecorder.handle(call: call, result: result)
    }

    CallMediaPlugin.register(with: registrar)
    DesktopComposerCameraPlugin.register(with: registrar)

    let calendar = FlutterMethodChannel(name: "navo/calendar", binaryMessenger: messenger)
    calendar.setMethodCallHandler { call, result in
      CalendarChannel.handle(call: call, result: result)
    }

    let tray = FlutterMethodChannel(
      name: "navo/desktop_tray",
      binaryMessenger: messenger
    )
    DesktopStatusTray.shared.attach(channel: tray)
  }

  static func restoreAppIcon() {
    guard let selected = UserDefaults.standard.string(forKey: "navo.selected_app_icon") else { return }
    if let image = appIconImage(named: selected) {
      // Restore after an app update if access is already available. Never open
      // a permission panel or modify an unrelated application at startup.
      _ = setFinderAppIcon(selected == "default" ? nil : image)
      NSApp.applicationIconImage = image
      NSApp.dockTile.display()
    }
  }

  private enum FinderIconOutcome { case applied, cancelled, failed }
  private static let appIconBookmarkKey = "navo.app_icon_bundle_bookmark"

  private static func setFinderAppIcon(_ image: NSImage?) -> Bool {
    let bundleURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
    if let data = UserDefaults.standard.data(forKey: appIconBookmarkKey) {
      var stale = false
      if let url = try? URL(
        resolvingBookmarkData: data,
        options: [.withSecurityScope, .withoutUI],
        relativeTo: nil,
        bookmarkDataIsStale: &stale
      ), url.resolvingSymlinksInPath().standardizedFileURL == bundleURL {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if NSWorkspace.shared.setIcon(image, forFile: bundleURL.path, options: []) {
          if stale { saveAppIconBookmark(url) }
          return true
        }
      }
    }
    // Non-sandbox distributions can use the same Finder API directly.
    return NSWorkspace.shared.setIcon(image, forFile: bundleURL.path, options: [])
  }

  private static func saveAppIconBookmark(_ url: URL) {
    if let data = try? url.bookmarkData(
      options: .withSecurityScope,
      includingResourceValuesForKeys: nil,
      relativeTo: nil
    ) {
      UserDefaults.standard.set(data, forKey: appIconBookmarkKey)
    }
  }

  private static func updateFinderAppIcon(
    _ image: NSImage?,
    message: String?,
    completion: @escaping (FinderIconOutcome) -> Void
  ) {
    if setFinderAppIcon(image) {
      completion(.applied)
      return
    }
    // The sandbox grants access only to the exact application selected here.
    // Keep sandboxing enabled; do not request access to /Applications as a whole.
    let panel = NSOpenPanel()
    panel.title = "Navo"
    panel.message = message ?? "Select this Navo.app to allow updating its Finder icon."
    panel.directoryURL = Bundle.main.bundleURL.deletingLastPathComponent()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.treatsFilePackagesAsDirectories = false
    panel.allowedContentTypes = [.applicationBundle]
    panel.begin { response in
      guard response == .OK, let url = panel.url else {
        completion(.cancelled)
        return
      }
      let bundleURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
      guard url.resolvingSymlinksInPath().standardizedFileURL == bundleURL else {
        completion(.failed)
        return
      }
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      guard NSWorkspace.shared.setIcon(image, forFile: bundleURL.path, options: []) else {
        completion(.failed)
        return
      }
      saveAppIconBookmark(url)
      completion(.applied)
    }
  }

  private static func appIconImage(named name: String) -> NSImage? {
    guard ["default", "white", "blue", "purple", "pixel"].contains(name) else { return nil }
    let assetPath = "assets/app_icons/\(name).png"
    let candidates = [
      Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/\(assetPath)"),
      Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/App.framework/Resources/flutter_assets/\(assetPath)"),
      Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/Resources/flutter_assets/\(assetPath)"),
    ]
    for url in candidates {
      if let image = NSImage(contentsOf: url) {
        // AppKit does not apply the asset-catalog icon mask to a runtime image.
        // Draw the same rounded, inset silhouette for every alternate icon.
        return NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
          let bounds = NSRect(x: 100, y: 100, width: 824, height: 824)
          NSGraphicsContext.saveGraphicsState()
          NSBezierPath(roundedRect: bounds, xRadius: 184, yRadius: 184).addClip()
          image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
          NSGraphicsContext.restoreGraphicsState()
          return true
        }
      }
    }
    return nil
  }

  private static func readClipboardFiles(result: @escaping FlutterResult) {
    let pb = NSPasteboard.general
    var urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter { $0.isFileURL }
    if urls.isEmpty, let paths = pb.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
      urls = paths.map { URL(fileURLWithPath: $0) }
    }
    var seen = Set<String>()
    let scoped = urls.filter { seen.insert($0.path).inserted }.map { ($0, $0.startAccessingSecurityScopedResource()) }
    guard !scoped.isEmpty else { result([[String]]()); return }
    // Snapshot pasteboard URLs on the platform thread. File I/O happens on a
    // worker and every acquired security scope is balanced on all outcomes.
    DispatchQueue.global(qos: .userInitiated).async {
      defer { for (url, access) in scoped where access { url.stopAccessingSecurityScopedResource() } }
      let fm = FileManager.default
      var directories = [URL]()
      do {
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "im.navo.app").appendingPathComponent("navo-outgoing")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var entries = [[String]]()
        for (url, _) in scoped {
          let directory = root.appendingPathComponent("clipboard-" + UUID().uuidString, isDirectory: true)
          try fm.createDirectory(at: directory, withIntermediateDirectories: true)
          directories.append(directory)
          let destination = directory.appendingPathComponent(url.lastPathComponent)
          try fm.copyItem(at: url, to: destination)
          entries.append([destination.path, "", "owned"])
        }
        let completed = entries
        DispatchQueue.main.async { result(completed) }
      } catch {
        for directory in directories { try? fm.removeItem(at: directory) }
        DispatchQueue.main.async { result(FlutterError(code: "clipboard_read_failed", message: "Unable to read selected clipboard files", details: nil)) }
      }
    }
  }

  private static func readClipboardImage(result: @escaping FlutterResult) {
    let pb = NSPasteboard.general
    for (type, mime) in [
      (NSPasteboard.PasteboardType.png, "image/png"),
      (NSPasteboard.PasteboardType("public.jpeg"), "image/jpeg"),
      (NSPasteboard.PasteboardType("com.compuserve.gif"), "image/gif"),
    ] {
      if let data = pb.data(forType: type) {
        result(["mimeType": mime, "data": FlutterStandardTypedData(bytes: data)])
        return
      }
    }
    // Pasteboard access stays on the main thread; the TIFF snapshot and the
    // worker-owned bitmap representation never share mutable AppKit state.
    guard let tiff = pb.data(forType: .tiff) ?? NSImage(pasteboard: pb)?.tiffRepresentation else {
      result(nil)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
      DispatchQueue.main.async {
        if let png {
          result(["mimeType": "image/png", "data": FlutterStandardTypedData(bytes: png)])
        } else {
          result(nil)
        }
      }
    }
  }

  @discardableResult
  private static func writeClipboardImage(_ arguments: Any?) -> Any? {
    guard
      let args = arguments as? [String: Any],
      let typed = args["data"] as? FlutterStandardTypedData
    else {
      return FlutterError(
        code: "invalid_arguments",
        message: "writeImage requires data bytes",
        details: nil
      )
    }
    let data = typed.data
    guard !data.isEmpty else {
      return FlutterError(
        code: "invalid_arguments",
        message: "writeImage data is empty",
        details: nil
      )
    }
    let mime = (args["mimeType"] as? String)?.lowercased() ?? "image/png"
    let pb = NSPasteboard.general
    pb.clearContents()
    if mime.contains("png") {
      pb.setData(data, forType: .png)
    } else if mime.contains("jpeg") || mime.contains("jpg") {
      pb.setData(data, forType: NSPasteboard.PasteboardType("public.jpeg"))
      if let image = NSImage(data: data) {
        pb.writeObjects([image])
      }
    } else if mime.contains("gif") {
      pb.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
    } else if let image = NSImage(data: data) {
      pb.writeObjects([image])
      if let tiff = image.tiffRepresentation,
         let rep = NSBitmapImageRep(data: tiff),
         let png = rep.representation(using: .png, properties: [:])
      {
        pb.setData(png, forType: .png)
      }
    } else {
      pb.setData(data, forType: .png)
    }
    return nil
  }

  @discardableResult
  private static func writeClipboardFiles(_ arguments: Any?) -> Any? {
    guard let args = arguments as? [String: Any] else {
      return FlutterError(
        code: "invalid_arguments",
        message: "writeFiles requires paths",
        details: nil
      )
    }
    let rawPaths = args["paths"] as? [String] ?? []
    var urls = [URL]()
    for path in rawPaths {
      let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let url = URL(fileURLWithPath: trimmed)
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            !isDirectory.boolValue
      else {
        continue
      }
      urls.append(url)
    }
    guard !urls.isEmpty else {
      return FlutterError(
        code: "invalid_arguments",
        message: "writeFiles found no readable files",
        details: nil
      )
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.writeObjects(urls as [NSPasteboardWriting])
    let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    pb.setPropertyList(urls.map(\.path), forType: legacyType)
    return nil
  }

  private static func machineArchitecture() -> String {
    var sysinfo = utsname()
    uname(&sysinfo)
    return withUnsafePointer(to: &sysinfo.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) {
        String(validatingUTF8: $0) ?? "unknown"
      }
    }
  }
}

/// Bridges macOS sleep/wake notifications that are not guaranteed to arrive
/// as Flutter lifecycle transitions while the process remains alive.
enum MacSystemLifecycleBridge {
  fileprivate static var sink: FlutterEventSink?

  static func emit(_ event: String) {
    DispatchQueue.main.async { sink?(event) }
  }
}

private final class MacSystemLifecycleStreamHandler: NSObject, FlutterStreamHandler {
  private var observers: [NSObjectProtocol] = []
  private var sink: FlutterEventSink?
  private var inactiveReasons: Set<String> = []

  private func enterSleep(_ reason: String) {
    let wasActive = inactiveReasons.isEmpty
    inactiveReasons.insert(reason)
    if wasActive { sink?("willSleep") }
  }

  private func leaveSleep(_ reason: String) {
    let removed = inactiveReasons.remove(reason) != nil
    if removed && inactiveReasons.isEmpty { sink?("didWake") }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    MacSystemLifecycleBridge.sink = events
    let center = NSWorkspace.shared.notificationCenter
    // `willSleep` alone is insufficient on desktop Macs. Screen sleep and a
    // locked/Fast-User-Switched session can leave the process running while
    // Flutter has no drawable surface. Treat all of them as one coalesced
    // background boundary so texture producers are stopped before the night.
    observers = [
      center.addObserver(
        forName: NSWorkspace.willSleepNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.enterSleep("system") },
      center.addObserver(
        forName: NSWorkspace.screensDidSleepNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.enterSleep("screen") },
      center.addObserver(
        forName: NSWorkspace.sessionDidResignActiveNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.enterSleep("session") },
      center.addObserver(
        forName: NSWorkspace.didWakeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.leaveSleep("system") },
      center.addObserver(
        forName: NSWorkspace.screensDidWakeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.leaveSleep("screen") },
      center.addObserver(
        forName: NSWorkspace.sessionDidBecomeActiveNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.leaveSleep("session") },
    ]
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    let center = NSWorkspace.shared.notificationCenter
    observers.forEach { center.removeObserver($0) }
    observers.removeAll()
    sink = nil
    MacSystemLifecycleBridge.sink = nil
    inactiveReasons.removeAll()
    return nil
  }
}

final class AccountSessionBackupKeychain {
  private let service: String
  private let fileStoreDir: URL

  init() {
    let bundleId = Bundle.main.bundleIdentifier ?? "im.navo.app"
    self.service = "\(bundleId).sessionsbackup"
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSTemporaryDirectory())
    self.fileStoreDir = base.appendingPathComponent("account_session_backups", isDirectory: true)
  }

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "isSupported":
        result(true)
      case "saveSession":
        guard
          let args = call.arguments as? [String: Any],
          let id = args["id"] as? String,
          !id.isEmpty,
          let data = Self.bytes(from: args["data"])
        else {
          throw AccountSessionBackupError.invalidArguments
        }
        try saveSession(id: id, data: data)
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
    // Always persist to the sandboxed Application Support directory first.
    // Keychain is best-effort: Debug/AdHoc often lacks Team signing, so
    // SecItemAdd can "succeed" for an item that SecItemCopyMatching cannot
    // round-trip — leaving the UI with an empty list.
    try saveToFileStore(id: id, data: data)
    do {
      try saveToKeychain(id: id, data: data)
    } catch {
      NSLog("[Navo] account backup keychain save skipped: \(error.localizedDescription)")
    }
  }

  private func saveToKeychain(id: String, data: Data) throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
      kSecValueData as String: data,
    ]
    // Do not set kSecUseDataProtectionKeychain / synchronizable / accessible —
    // those require Team signing + entitlements and fail with -50 on ad-hoc Debug.
    let status = SecItemAdd(query as CFDictionary, nil)
    if status == errSecDuplicateItem {
      let updateStatus = SecItemUpdate(
        [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: service,
          kSecAttrAccount as String: id,
        ] as CFDictionary,
        [kSecValueData as String: data] as CFDictionary
      )
      guard updateStatus == errSecSuccess else {
        throw AccountSessionBackupError.keychain(updateStatus)
      }
    } else if status != errSecSuccess {
      throw AccountSessionBackupError.keychain(status)
    }
  }

  private func getAllSessions() throws -> [Data] {
    // File store is the reliable source; merge any keychain copies.
    var byPayload = [Data: Data]()
    for item in (try? readAllFromFileStore()) ?? [] {
      byPayload[item] = item
    }
    for item in (try? readAllFromKeychain()) ?? [] {
      byPayload[item] = item
    }
    return Array(byPayload.values)
  }

  private func readAllFromKeychain() throws -> [Data] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var result: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound {
      return []
    }
    guard status == errSecSuccess else {
      throw AccountSessionBackupError.keychain(status)
    }
    if let many = result as? [Data] {
      return many
    }
    if let one = result as? Data {
      return [one]
    }
    if let many = result as? [Any] {
      return many.compactMap { item in
        if let data = item as? Data { return data }
        if let typed = item as? FlutterStandardTypedData { return typed.data }
        return nil
      }
    }
    return []
  }

  private func deleteSession(id: String) throws {
    let keychainQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
    ]
    let status = SecItemDelete(keychainQuery as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountSessionBackupError.keychain(status)
    }
    try deleteFromFileStore(id: id)
  }

  private func deleteAllSessions() throws {
    let keychainQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
    ]
    let status = SecItemDelete(keychainQuery as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountSessionBackupError.keychain(status)
    }
    try deleteAllFromFileStore()
  }

  private func ensureFileStoreDir() throws {
    try FileManager.default.createDirectory(
      at: fileStoreDir,
      withIntermediateDirectories: true
    )
  }

  private func fileURL(for id: String) -> URL {
    let safe = id.replacingOccurrences(
      of: "[^a-zA-Z0-9_-]",
      with: "_",
      options: .regularExpression
    )
    return fileStoreDir.appendingPathComponent("\(safe).json")
  }

  private func saveToFileStore(id: String, data: Data) throws {
    try ensureFileStoreDir()
    try data.write(to: fileURL(for: id), options: [.atomic])
  }

  private func readAllFromFileStore() throws -> [Data] {
    guard FileManager.default.fileExists(atPath: fileStoreDir.path) else {
      return []
    }
    let urls = try FileManager.default.contentsOfDirectory(
      at: fileStoreDir,
      includingPropertiesForKeys: nil
    )
    return try urls.compactMap { url -> Data? in
      guard url.pathExtension == "json" else { return nil }
      return try Data(contentsOf: url)
    }
  }

  private func deleteFromFileStore(id: String) throws {
    let url = fileURL(for: id)
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }

  private func deleteAllFromFileStore() throws {
    if FileManager.default.fileExists(atPath: fileStoreDir.path) {
      try FileManager.default.removeItem(at: fileStoreDir)
    }
  }

  private static func bytes(from value: Any?) -> Data? {
    if let typed = value as? FlutterStandardTypedData {
      return typed.data
    }
    if let data = value as? Data {
      return data
    }
    if let bytes = value as? [UInt8] {
      return Data(bytes)
    }
    if let bytes = value as? [Int] {
      return Data(bytes.map { UInt8(truncatingIfNeeded: $0) })
    }
    return nil
  }
}

// Separate from the local store: a failed iCloud write must never silently
// fall back to device storage while the UI claims the backup is remote.
private final class ICloudSessionBackupKeychain {
  private let service = "im.navo.app.icloud.sessions.v1"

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
          "format": "navo.icloud.recovery.v4", "storageId": id,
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
        return ["storageId": storageId, "accountId": storageId,
          "state": "legacy", "createdAt": "1970-01-01T00:00:00Z"]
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
    var query = base()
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
      guard let marker = item[kSecAttrGeneric as String] as? Data else { return data }
      if String(data: marker, encoding: .utf8) == "navo.icloud.recovery.v2" { return data }
      guard let json = try? JSONSerialization.jsonObject(with: marker) as? [String: Any]
      else { return data }
      return json["state"] as? String == "canonical" ? data : nil
    }
  }

  private func delete(id: String) throws {
    let status = SecItemDelete(base(id: id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountSessionBackupError.keychain(status)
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

/// MethodChannel `navo/calendar`: EventKit events and reminders.
enum CalendarChannel {
  private static let store = EKEventStore()

  static func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "permissionStatus" {
      let kind = (call.arguments as? [String: Any])?["kind"] as? String
      let entity: EKEntityType = kind == "reminders" ? .reminder : .event
      switch EKEventStore.authorizationStatus(for: entity) {
      case .denied, .restricted: result("denied")
      case .notDetermined: result("notDetermined")
      default: result("granted")
      }
      return
    }
    guard let args = call.arguments as? [String: Any],
          let title = args["title"] as? String,
          let unix = readUnix(args)
    else {
      result(
        FlutterError(
          code: "bad_args",
          message: "Missing calendar arguments",
          details: nil
        )
      )
      return
    }
    let includeTime = (args["includeTime"] as? Bool) ?? true
    let date = Date(timeIntervalSince1970: TimeInterval(unix))
    switch call.method {
    case "addEvent":
      requestEvents { granted, error in
        guard granted else {
          result(
            FlutterError(
              code: "denied",
              message: error?.localizedDescription ?? "Calendar access denied",
              details: nil
            )
          )
          return
        }
        saveEvent(title: title, date: date, includeTime: includeTime, result: result)
      }
    case "addReminder":
      requestReminders { granted, error in
        guard granted else {
          result(
            FlutterError(
              code: "denied",
              message: error?.localizedDescription ?? "Reminders access denied",
              details: nil
            )
          )
          return
        }
        saveReminder(title: title, date: date, includeTime: includeTime, result: result)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func readUnix(_ args: [String: Any]) -> Int? {
    if let v = args["unixTime"] as? Int { return v }
    if let v = args["unixTime"] as? Int64 { return Int(v) }
    if let v = args["unixTime"] as? NSNumber { return v.intValue }
    if let v = args["unixTime"] as? Double { return Int(v) }
    return nil
  }

  private static func requestEvents(
    completion: @escaping (Bool, Error?) -> Void
  ) {
    if #available(macOS 14.0, *) {
      store.requestFullAccessToEvents(completion: completion)
    } else {
      store.requestAccess(to: .event, completion: completion)
    }
  }

  private static func requestReminders(
    completion: @escaping (Bool, Error?) -> Void
  ) {
    if #available(macOS 14.0, *) {
      store.requestFullAccessToReminders(completion: completion)
    } else {
      store.requestAccess(to: .reminder, completion: completion)
    }
  }

  private static func saveEvent(
    title: String,
    date: Date,
    includeTime: Bool,
    result: @escaping FlutterResult
  ) {
    let event = EKEvent(eventStore: store)
    event.title = title
    event.startDate = date
    if includeTime {
      event.isAllDay = false
      event.endDate = date.addingTimeInterval(3600)
    } else {
      event.isAllDay = true
      event.endDate =
        Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
    }
    event.calendar = store.defaultCalendarForNewEvents
    do {
      try store.save(event, span: .thisEvent, commit: true)
      DispatchQueue.main.async { result(nil) }
    } catch {
      DispatchQueue.main.async {
        result(
          FlutterError(
            code: "save_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }

  private static func saveReminder(
    title: String,
    date: Date,
    includeTime: Bool,
    result: @escaping FlutterResult
  ) {
    let reminder = EKReminder(eventStore: store)
    reminder.title = title
    reminder.calendar = store.defaultCalendarForNewReminders()
    var units: Set<Calendar.Component> = [.year, .month, .day]
    if includeTime {
      units.formUnion([.hour, .minute])
      reminder.addAlarm(EKAlarm(absoluteDate: date))
    }
    reminder.dueDateComponents = Calendar.current.dateComponents(units, from: date)
    do {
      try store.save(reminder, commit: true)
      DispatchQueue.main.async { result(nil) }
    } catch {
      DispatchQueue.main.async {
        result(
          FlutterError(
            code: "save_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }
}
