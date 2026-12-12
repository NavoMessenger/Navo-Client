import Cocoa
import FlutterMacOS

/// Method channel bound to a specific FlutterViewController's NSWindow.
/// Used by desktop Mini App child windows so close/maximize never touch the
/// main chat window (unlike package:window_manager in multi-engine setups).
enum NavoMiniAppWindow {
  static let channelName = "navo/miniapp_window"

  /// Registers the channel for one owned child engine and returns its explicit
  /// teardown. The package invokes that teardown before shutting the engine down.
  static func register(with controller: FlutterViewController) -> () -> Void {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: controller.engine.binaryMessenger
    )
    let nativeCloseObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name("navo.desktopAuxNativeCloseRequested"),
      object: nil,
      queue: .main
    ) { [weak controller, weak channel] notification in
      guard let controller,
            let sourceWindow = notification.object as? NSWindow,
            controller.view.window === sourceWindow else { return }
      channel?.invokeMethod("nativeCloseRequested", arguments: nil)
    }
    channel.setMethodCallHandler { [weak controller] call, result in
      guard let controller else {
        result(
          FlutterError(
            code: "window_closed",
            message: "Mini App window is closing",
            details: nil
          )
        )
        return
      }
      guard let window = controller.view.window else {
        result(
          FlutterError(
            code: "no_window",
            message: "Mini App window not attached",
            details: nil
          )
        )
        return
      }
      switch call.method {
      case "configure":
        configure(window: window, arguments: call.arguments, result: result)
      case "maximize":
        if !window.isZoomed {
          window.zoom(nil)
        }
        result(nil)
      case "unmaximize":
        if window.isZoomed {
          window.zoom(nil)
        }
        result(nil)
      case "isMaximized":
        result(window.isZoomed)
      case "close":
        // Close only this child window; AppDelegate keeps the process alive.
        window.performClose(nil)
        result(nil)
      case "hide":
        hideAfterLeavingFullScreen(window: window, result: result)
      case "prepareForHide":
        prepareForHide(window: window, result: result)
      case "enterFullscreen":
        if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        result(nil)
      case "exitFullscreen":
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        result(nil)
      case "setAlwaysOnTop":
        let args = call.arguments as? [String: Any]
        window.level = (args?["value"] as? Bool == true) ? .floating : .normal
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return {
      NotificationCenter.default.removeObserver(nativeCloseObserver)
      channel.setMethodCallHandler(nil)
    }
  }

  /// Leave the macOS fullscreen Space before Flutter clears its last frame or
  /// the host hides the child window. Hiding a fullscreen NSWindow directly
  /// leaves an opaque black Space behind on some macOS releases.
  private static func prepareForHide(
    window: NSWindow,
    result: @escaping FlutterResult
  ) {
    NotificationCenter.default.post(
      name: Notification.Name("navo.desktopAuxCloseAcknowledged"),
      object: window
    )
    guard window.styleMask.contains(.fullScreen) else {
      finishHiding(window: window)
      result(nil)
      return
    }
    let center = NotificationCenter.default
    var completed = false
    var observer: NSObjectProtocol?
    func complete() {
      guard !completed else { return }
      completed = true
      if let observer { center.removeObserver(observer) }
      observer = nil
      // didExitFullScreen can be posted before Spaces has committed the final
      // window tree. Remove the window on the following AppKit turn so the
      // user never sees a texture-less black frame.
      DispatchQueue.main.async {
        finishHiding(window: window)
        result(nil)
      }
    }
    observer = center.addObserver(
      forName: NSWindow.didExitFullScreenNotification,
      object: window,
      queue: .main
    ) { _ in
      complete()
    }
    window.toggleFullScreen(nil)
    // Do not deadlock the Dart close transaction if AppKit omits the
    // notification while Spaces are being rearranged.
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
      guard !completed else { return }
      if !window.styleMask.contains(.fullScreen) {
        complete()
        return
      }
      completed = true
      if let observer { center.removeObserver(observer) }
      observer = nil
      // Never clear Flutter's last frame while AppKit still owns a fullscreen
      // Space. Dart will abort this close transaction and a later click can
      // retry after the transition settles.
      result(
        FlutterError(
          code: "fullscreen_exit_timeout",
          message: "Fullscreen exit did not complete",
          details: nil
        )
      )
    }
  }

  /// AppKit must finish moving a fullscreen window out of its Space before it
  /// is ordered out. Ordering it out during the transition can leave that
  /// Space showing a permanent black frame even though Flutter has already
  /// released its texture.
  private static func hideAfterLeavingFullScreen(
    window: NSWindow,
    result: @escaping FlutterResult
  ) {
    guard window.styleMask.contains(.fullScreen) else {
      finishHiding(window: window)
      result(nil)
      return
    }
    let center = NotificationCenter.default
    var completed = false
    var observer: NSObjectProtocol?
    func complete() {
      guard !completed else { return }
      completed = true
      if let observer { center.removeObserver(observer) }
      observer = nil
      finishHiding(window: window)
      result(nil)
    }
    observer = center.addObserver(
      forName: NSWindow.didExitFullScreenNotification,
      object: window,
      queue: .main
    ) { _ in
      complete()
    }
    window.toggleFullScreen(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
      guard !completed else { return }
      if !window.styleMask.contains(.fullScreen) {
        complete()
        return
      }
      completed = true
      if let observer { center.removeObserver(observer) }
      observer = nil
      result(
        FlutterError(
          code: "fullscreen_exit_timeout",
          message: "Fullscreen exit did not complete",
          details: nil
        )
      )
    }
  }

  /// A fullscreen child lives in its own Space. Ordering it out without
  /// restoring a main application window can leave the user looking at that
  /// now-empty black Space. Hand focus back after AppKit commits the exit.
  private static func finishHiding(window: NSWindow) {
    window.orderOut(nil)
    guard let main = NSApp.windows.first(where: {
      $0 !== window && $0.isVisible && $0.canBecomeKey
    }) else { return }
    main.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  private static func configure(
    window: NSWindow,
    arguments: Any?,
    result: @escaping FlutterResult
  ) {
    let args = arguments as? [String: Any] ?? [:]
    if let title = args["title"] as? String, !title.isEmpty {
      window.title = title
    }
    let width = (args["width"] as? NSNumber)?.doubleValue
    let height = (args["height"] as? NSNumber)?.doubleValue
    if let width, let height, width > 0, height > 0 {
      var frame = window.frame
      let oldOrigin = frame.origin
      // Keep top-left stable when resizing from current origin.
      frame.size = NSSize(width: width, height: height)
      frame.origin = oldOrigin
      window.setFrame(frame, display: true)
    }
    if args["center"] as? Bool == true {
      window.center()
    }
    result(nil)
  }
}
