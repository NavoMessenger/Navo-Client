import AppKit
import Carbon.HIToolbox
import FlutterMacOS

/// Menu-bar status item: unread badge, account switcher, Open / Quit.
/// Mirrors Telegram-style tray UX on macOS.
final class DesktopStatusTray: NSObject {
  static let shared = DesktopStatusTray()

  private var toggleKey = NavoToggleKey()
  private var statusItem: NSStatusItem?
  private var channel: FlutterMethodChannel?
  private var accounts: [[String: Any]] = []
  private var unreadCount = 0
  private var lastDockBadgeCount: Int = -1
  private var aiLabel = "Navo AI"
  private var openLabel = "打开 Navo"
  private var quitLabel = "退出"
  private var baseIcon: NSImage?

  func attach(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call: call, result: result)
    }
    DispatchQueue.main.async { [weak self] in
      self?.ensureStatusItem()
    }
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setAIHotkey":
      guard let args = call.arguments as? [Any], args.count == 3,
        let owner = args[0] as? String, let code = args[1] as? Int,
        let mask = args[2] as? Int else { result(false); return }
      result(toggleKey.bind(owner, code, mask))
    case "update":
      guard let args = Self.asStringKeyedMap(call.arguments) else {
        result(nil)
        return
      }
      if let list = args["accounts"] as? [[String: Any]] {
        accounts = list
      } else if let list = args["accounts"] as? [Any] {
        accounts = list.compactMap { Self.asStringKeyedMap($0) }
      }
      if let count = Self.readInt(args["unreadCount"]) {
        unreadCount = max(0, count)
      }
      if let open = args["openLabel"] as? String, !open.isEmpty {
        openLabel = open
      }
      if let ai = args["aiLabel"] as? String, !ai.isEmpty { aiLabel = ai }
      if let quit = args["quitLabel"] as? String, !quit.isEmpty {
        quitLabel = quit
      }
      DispatchQueue.main.async { [weak self] in
        self?.ensureStatusItem()
        self?.refreshAppearance()
      }
      result(nil)
    case "showApp":
      Self.activateMainWindow()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func asStringKeyedMap(_ value: Any?) -> [String: Any]? {
    if let map = value as? [String: Any] { return map }
    if let map = value as? [AnyHashable: Any] {
      var out: [String: Any] = [:]
      for (key, item) in map {
        if let s = key as? String { out[s] = item }
      }
      return out.isEmpty ? nil : out
    }
    if let dict = value as? NSDictionary {
      var out: [String: Any] = [:]
      for (key, item) in dict {
        if let s = key as? String { out[s] = item }
      }
      return out.isEmpty ? nil : out
    }
    return nil
  }

  private static func readInt(_ value: Any?) -> Int? {
    if let v = value as? Int { return v }
    if let v = value as? Int64 { return Int(v) }
    if let v = value as? NSNumber { return v.intValue }
    if let v = value as? String { return Int(v) }
    return nil
  }

  private func ensureStatusItem() {
    if statusItem != nil { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem = item
    if let button = item.button {
      button.imagePosition = .imageOnly
      button.target = self
      button.action = #selector(statusItemClicked(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    baseIcon = Self.makeTemplateIcon()
    refreshAppearance()
  }

  @objc private func statusItemClicked(_ sender: Any?) {
    popUpMenu()
  }

  private func popUpMenu() {
    guard let item = statusItem else { return }
    let menu = buildMenu()
    item.menu = menu
    item.button?.performClick(nil)
    // Clear so next click routes through action again.
    DispatchQueue.main.async {
      item.menu = nil
    }
  }

  private func refreshAppearance() {
    // Dock badge must update even if the menu-bar status item has no button yet.
    refreshDockBadge()
    guard let button = statusItem?.button else { return }
    button.image = Self.iconWithBadge(
      base: baseIcon ?? Self.makeTemplateIcon(),
      count: unreadCount
    )
    button.toolTip = nil
    button.setAccessibilityLabel(unreadCount > 0 ? "Navo (\(unreadCount))" : "Navo")
  }

  private func refreshDockBadge() {
    let count = max(0, unreadCount)

    // Skip no-op redraws — TDLib / local unread deltas often re-push the same
    // count many times per second while scrolling a chat.
    if count == lastDockBadgeCount { return }
    lastDockBadgeCount = count

    // Use exactly one presenter. Combining the system badge with a custom Dock
    // content view draws two overlapping unread numbers.
    NSApp.dockTile.badgeLabel = nil
    if count > 0 {
      let view = DockBadgeContentView(count: count)
      NSApp.dockTile.contentView = view
      view.needsDisplay = true
    } else {
      NSApp.dockTile.contentView = nil
    }
    NSApp.dockTile.display()
    NSLog("[Navo] dock badge applied count=%d presenter=custom", count)
  }

  private func buildMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false

    for (index, account) in accounts.enumerated() {
      let name = account["name"] as? String ?? ""
      let active = account["active"] as? Bool ?? false
      let slot = Self.readInt(account["slot"]) ?? -1
      let avatarPath = account["avatarPath"] as? String
      let unread = Self.readInt(account["unreadCount"]) ?? 0
      let title = unread > 0 ? "\(name) (\(unread))" : name

      let item = NSMenuItem(
        title: title,
        action: #selector(switchAccount(_:)),
        keyEquivalent: ""
      )
      item.target = self
      item.representedObject = slot
      item.state = active ? .on : .off
      item.image = Self.avatarImage(path: avatarPath, name: name)
      menu.addItem(item)

      if index < accounts.count - 1 {
        menu.addItem(.separator())
      }
    }

    if !accounts.isEmpty {
      menu.addItem(.separator())
    }

    let openItem = NSMenuItem(
      title: openLabel,
      action: #selector(openApp(_:)),
      keyEquivalent: ""
    )
    openItem.target = self
    menu.addItem(openItem)

    let ai = NSMenuItem(title: aiLabel, action: #selector(openAI(_:)), keyEquivalent: "")
    ai.target = self
    menu.addItem(ai)

    let quitItem = NSMenuItem(
      title: quitLabel,
      action: #selector(quitApp(_:)),
      keyEquivalent: "q"
    )
    quitItem.keyEquivalentModifierMask = [.command]
    quitItem.target = self
    menu.addItem(quitItem)

    return menu
  }

  @objc private func switchAccount(_ sender: NSMenuItem) {
    guard let slot = sender.representedObject as? Int else { return }
    channel?.invokeMethod("switchAccount", arguments: ["slot": slot])
    Self.activateMainWindow()
  }

  @objc private func openApp(_ sender: Any?) {
    Self.activateMainWindow()
    channel?.invokeMethod("showApp", arguments: nil)
  }

  @objc private func openAI(_ sender: Any?) {
    Self.activateMainWindow()
    channel?.invokeMethod("openAI", arguments: nil)
  }

  @objc private func quitApp(_ sender: Any?) {
    // AppDelegate intercepts this and replies only after Dart confirms that
    // calls, players and every TDLib client have stopped.
    NSApp.terminate(nil)
  }

  func prepareForTermination(completion: @escaping (Bool) -> Void) {
    guard let channel else {
      // Before the Flutter channel is attached no account/native resources
      // have been bootstrapped yet, so immediate termination is safe.
      completion(true)
      return
    }
    channel.invokeMethod("quitApp", arguments: nil) { response in
      // A FlutterError means orderly teardown failed; cancel termination so
      // users can retry instead of entering unsafe C++ static destruction.
      completion(!(response is FlutterError))
    }
  }

  static func activateMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    guard let window = NSApp.windows.first(where: { $0 is MainFlutterWindow })
      ?? NSApp.windows.first
    else { return }
    (window as? MainFlutterWindow)?.cancelPendingHideAfterFullScreen()
    // Legacy / race: never reopen a window still tagged fullscreen after hide.
    if window.styleMask.contains(.fullScreen) {
      window.toggleFullScreen(nil)
    }
    if window.isMiniaturized {
      window.deminiaturize(nil)
    }
    window.makeKeyAndOrderFront(nil)
    MacSystemLifecycleBridge.emit("mainWindowShown")
  }

  private static func makeTemplateIcon() -> NSImage {
    let size = NSSize(width: 18, height: 18)
    // Dedicated menu-bar glyph (N + plane silhouette). AppIcon is a solid
    // colored square and becomes an unreadable white blob as a template.
    if let named = NSImage(named: "TrayIcon") {
      let scaled = NSImage(size: size)
      scaled.lockFocus()
      NSGraphicsContext.current?.imageInterpolation = .high
      named.draw(
        in: NSRect(origin: .zero, size: size),
        from: NSRect(origin: .zero, size: named.size),
        operation: .sourceOver,
        fraction: 1
      )
      scaled.unlockFocus()
      scaled.isTemplate = true
      return scaled
    }
    if let appIcon = NSApp.applicationIconImage {
      let scaled = NSImage(size: size)
      scaled.lockFocus()
      NSGraphicsContext.current?.imageInterpolation = .high
      appIcon.draw(
        in: NSRect(origin: .zero, size: size),
        from: NSRect(origin: .zero, size: appIcon.size),
        operation: .copy,
        fraction: 1
      )
      scaled.unlockFocus()
      scaled.isTemplate = true
      return scaled
    }
    let image = NSImage(size: size)
    image.isTemplate = true
    return image
  }

  private static func iconWithBadge(base: NSImage, count: Int) -> NSImage {
    if count <= 0 {
      return base
    }
    let size = NSSize(width: 22, height: 18)
    let image = NSImage(size: size)
    image.lockFocus()
    base.draw(
      in: NSRect(x: 0, y: 0, width: 18, height: 18),
      from: .zero,
      operation: .sourceOver,
      fraction: 1
    )
    let label = count > 99 ? "99+" : "\(count)"
    let badgeWidth: CGFloat = count > 9 ? 14 : 10
    let badgeRect = NSRect(x: size.width - badgeWidth, y: 0, width: badgeWidth, height: 10)
    NSColor.systemRed.setFill()
    NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5).fill()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 7, weight: .bold),
      .foregroundColor: NSColor.white,
    ]
    let text = NSAttributedString(string: label, attributes: attrs)
    let textSize = text.size()
    text.draw(
      at: NSPoint(
        x: badgeRect.midX - textSize.width / 2,
        y: badgeRect.midY - textSize.height / 2 - 0.5
      )
    )
    image.unlockFocus()
    image.isTemplate = false
    return image
  }

  private static func avatarImage(path: String?, name: String) -> NSImage {
    let size = NSSize(width: 20, height: 20)
    let image = NSImage(size: size)
    image.lockFocus()
    let rect = NSRect(origin: .zero, size: size)
    let pathClip = NSBezierPath(ovalIn: rect)
    pathClip.addClip()

    if let path, let source = NSImage(contentsOfFile: path) {
      source.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
    } else {
      NSColor.tertiaryLabelColor.setFill()
      pathClip.fill()
      let initial = String(name.prefix(1)).uppercased()
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: NSColor.white,
      ]
      let text = NSAttributedString(string: initial, attributes: attrs)
      let textSize = text.size()
      text.draw(
        at: NSPoint(
          x: (size.width - textSize.width) / 2,
          y: (size.height - textSize.height) / 2 - 1
        )
      )
    }
    image.unlockFocus()
    return image
  }
}

/// Draws the app icon plus a red unread pill onto the Dock tile.
/// Does not require UserNotifications authorization (unlike badgeLabel).
private final class DockBadgeContentView: NSView {
  private let count: Int

  init(count: Int) {
    self.count = max(0, count)
    // Dock tiles are drawn at a fixed logical size; 128 matches common usage.
    super.init(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    let bounds = self.bounds
    NSColor.clear.setFill()
    bounds.fill()

    let icon = NSApp.applicationIconImage
    icon?.draw(
      in: bounds,
      from: .zero,
      operation: .sourceOver,
      fraction: 1,
      respectFlipped: true,
      hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
    )

    guard count > 0 else { return }

    let label = count > 99 ? "99+" : "\(count)"
    let fontSize: CGFloat = label.count > 2 ? 28 : 34
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
      .foregroundColor: NSColor.white,
    ]
    let text = NSAttributedString(string: label, attributes: attrs)
    let textSize = text.size()
    let padX: CGFloat = 10
    let padY: CGFloat = 6
    let badgeW = max(textSize.width + padX * 2, textSize.height + padY * 2)
    let badgeH = textSize.height + padY * 2
    let badgeRect = NSRect(
      x: bounds.maxX - badgeW - 4,
      y: bounds.maxY - badgeH - 4,
      width: badgeW,
      height: badgeH
    )

    NSColor.systemRed.setFill()
    NSBezierPath(roundedRect: badgeRect, xRadius: badgeH / 2, yRadius: badgeH / 2).fill()
    text.draw(
      at: NSPoint(
        x: badgeRect.midX - textSize.width / 2,
        y: badgeRect.midY - textSize.height / 2
      )
    )
  }
}

// Carbon reports system conflicts synchronously. Keep the previous registration
// until its replacement has succeeded, including during account transitions.
private final class NavoToggleKey {
  private var binding: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var owner = ""
  private var code = -1
  private var mask = 0
  private var sequence: UInt32 = 0

  func bind(_ token: String, _ key: Int, _ mods: Int) -> Bool {
    if key < 0 {
      if owner == token, let binding {
        UnregisterEventHotKey(binding)
        self.binding = nil
        code = -1
        owner = ""
      }
      return true
    }
    guard key < 256 && mods & 11 != 0 else { return false }
    if code == key && mask == mods { owner = token; return true }
    if handler == nil {
      var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
        guard let context else { return OSStatus(eventNotHandledErr) }
        let target = Unmanaged<NavoToggleKey>.fromOpaque(context).takeUnretainedValue()
        var id = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
          nil, &id) == noErr, id.signature == 0x4e41564f,
          id.id == target.sequence, target.binding != nil else {
          return OSStatus(eventNotHandledErr)
        }
        if NSApp.isActive, let window = NSApp.keyWindow as? MainFlutterWindow,
           window.isVisible && !window.isMiniaturized {
          window.performClose(nil)
        } else {
          DesktopStatusTray.activateMainWindow()
        }
        return noErr
      }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
      guard status == noErr else { return false }
    }
    var flags: UInt32 = 0
    if mods & 1 != 0 { flags |= UInt32(optionKey) }
    if mods & 2 != 0 { flags |= UInt32(controlKey) }
    if mods & 4 != 0 { flags |= UInt32(shiftKey) }
    if mods & 8 != 0 { flags |= UInt32(cmdKey) }
    var next: EventHotKeyRef?
    let id = EventHotKeyID(signature: 0x4e41564f, id: sequence &+ 1)
    guard RegisterEventHotKey(UInt32(key), flags, id, GetApplicationEventTarget(),
                              0, &next) == noErr, let next else { return false }
    if let binding { UnregisterEventHotKey(binding) }
    binding = next
    sequence = id.id
    owner = token
    code = key
    mask = mods
    return true
  }

  deinit {
    if let binding { UnregisterEventHotKey(binding) }
    if let handler { RemoveEventHandler(handler) }
  }
}
