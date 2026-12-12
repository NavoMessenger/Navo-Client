import Cocoa
import FlutterMacOS

public class FlutterMultiWindowPlugin: NSObject, FlutterPlugin {

    private let windowId: WindowId
    private let windowArgument: String
    

    init(window: FlutterWindow) {
        self.windowId = window.windowId
        self.windowArgument = window.windowArgument
        super.init()
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        guard let app = NSApplication.shared.delegate as? FlutterAppDelegate else {
            debugPrint(
                "failed to find flutter main window, application delegate is not FlutterAppDelegate"
            )
            return
        }
        guard let window = app.mainFlutterWindow else {
            debugPrint("failed to find flutter main window")
            return
        }
        MultiWindowManager.shared.AttachWindow(window: window, registrar: registrar)
    }

    /// Attaches the primary Flutter window without relying on
    /// `FlutterAppDelegate.mainFlutterWindow` having been connected already.
    ///
    /// AppKit may invoke the window's `awakeFromNib` while the application
    /// delegate outlet graph is still being completed. In that ordering the
    /// normal generated registration above cannot find `mainFlutterWindow`
    /// and returns without installing the method channel. The runner owns the
    /// concrete window at that point, so it can safely use this deterministic
    /// registration path. `AttachWindow` is idempotent for the same NSWindow.
    public static func attachMainWindow(
        _ window: NSWindow,
        registrar: FlutterPluginRegistrar
    ) {
        MultiWindowManager.shared.AttachWindow(window: window, registrar: registrar)
    }

    public typealias OnWindowCreatedCallback = (FlutterViewController, String) -> Void
    public typealias WindowCleanupCallback = () -> Void
    public typealias OnWindowCreatedWithCleanupCallback =
        (FlutterViewController, String) -> WindowCleanupCallback?
    static var onWindowCreatedCallback: OnWindowCreatedWithCleanupCallback?

    /// Backward-compatible registration used by upstream callers that do not
    /// own any child-engine resources requiring explicit teardown.
    public static func setOnWindowCreatedCallback(_ callback: @escaping OnWindowCreatedCallback) {
        onWindowCreatedCallback = { controller, arguments in
            callback(controller, arguments)
            return nil
        }
    }

    /// Registers child-engine plugins and returns a cleanup invoked immediately
    /// before that child engine is shut down.
    public static func setOnWindowCreatedCallbackWithCleanup(
        _ callback: @escaping OnWindowCreatedWithCleanupCallback
    ) {
        onWindowCreatedCallback = callback
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let isWindowEvent = call.method.hasPrefix("window_")
        if isWindowEvent {
            let arguments = call.arguments as! [String: Any?]
            let windowId = arguments["windowId"] as! WindowId
            guard let window = MultiWindowManager.shared.windows[windowId] else {
                result(
                    FlutterError(
                        code: "-1", message: "failed to find target window. \(windowId)",
                        details: nil))
                return
            }

            window.handleWindowMethod(method: call.method, arguments: arguments, result: result)
            return
        }

        switch call.method {
        case "getBackendInfo":
            result([
                "protocolVersion": 1,
                "platform": "macos",
                "mainWindowAttached": windowArgument.isEmpty,
                "supportsCreateWindow": true,
                "supportsChildEngines": FlutterMultiWindowPlugin.onWindowCreatedCallback != nil,
            ])
        case "createWindow":
            guard windowArgument.isEmpty else {
                result(FlutterError(code: "not_main_window",
                                    message: "Only the primary window may create child windows",
                                    details: nil))
                return
            }
            guard FlutterMultiWindowPlugin.onWindowCreatedCallback != nil else {
                result(FlutterError(code: "child_callback_missing",
                                    message: "Child engine registration is unavailable",
                                    details: nil))
                return
            }
            guard let arguments = call.arguments as? [String: Any?] else {
                result(FlutterError(code: "invalid_arguments",
                                    message: "Window configuration must be a map",
                                    details: nil))
                return
            }
            let windowId = MultiWindowManager.shared.CreateWindow(arguments: arguments)
            result(windowId)
        case "getWindowDefinition":
            let definition: [String: Any] = [
                "windowId": windowId,
                "windowArgument": windowArgument,
            ]
            result(definition)
        case "getAllWindows":
            let windows = MultiWindowManager.shared.getAllWindows()
            result(windows)
        default:
            result(FlutterMethodNotImplemented)
        }

    }
}

class MultiWindowManager: NSObject {

    static let shared: MultiWindowManager = MultiWindowManager()

    private override init() {}

    var windows: [WindowId: FlutterWindow] = [:]

    func AttachWindow(window: NSWindow, registrar: FlutterPluginRegistrar) {
        // check window exists
        for (_, flutterWindow) in windows {
            if flutterWindow.window == window {
                return
            }
        }
        let windowId = WindowId.generate()
        let flutterWindow = FlutterWindow(windowId: windowId, windowArgument: "", window: window)
        windows[windowId] = flutterWindow

        registerMultiWindowChannel(window: flutterWindow, with: registrar)
        // The primary window is attached while the Dart isolate is still
        // starting, so there cannot be a listener for this initial state yet.
        // Broadcasting here calls FlutterEngineSendPlatformMessage with an
        // engine that is not ready. Later create/remove operations still
        // publish the normal window-list updates.
    }

    func CreateWindow(arguments: [String: Any?]) -> WindowId {
        precondition(Thread.isMainThread, "Flutter windows must be created on the main thread")
        NSLog("[desktop-window] create begin active=%ld", windows.count)
        let windowId = WindowId.generate()

        let config = WindowConfiguration.fromJson(arguments)

        let window = CustomWindow(configuration: config)

        let project = FlutterDartProject()
        project.dartEntrypointArguments = ["multi_window", windowId, config.arguments]
        let flutterViewController = FlutterViewController(project: project)
        NSLog("[desktop-window] child controller created active=%ld", windows.count)
        window.contentViewController = flutterViewController
        window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 600), display: true)

        let flutterWindow = FlutterWindow(
            windowId: windowId,
            windowArgument: config.arguments,
            window: window,
            ownedViewController: flutterViewController)
        window.onCloseRequested = { [weak flutterWindow] in
            flutterWindow?.notifyWindowEvent("onCloseRequested", data: [:])
        }
        windows[windowId] = flutterWindow

        let cleanup = FlutterMultiWindowPlugin.onWindowCreatedCallback?(
            flutterViewController,
            config.arguments
        )
        NSLog("[desktop-window] child plugins registered active=%ld", windows.count)
        flutterWindow.setEngineCleanup(cleanup)

        let registrar = flutterViewController.registrar(forPlugin: "DesktopMultiWindowPlugin")
        registerMultiWindowChannel(window: flutterWindow, with: registrar)

        if config.hiddenAtLaunch && window.cleanupBeforeClose {
            // Starting Dart explicitly keeps the bootstrap handshake live
            // without presenting an empty default-size Flutter surface.
            if !flutterViewController.engine.run(withEntrypoint: nil) {
                window.orderFront(nil)
                window.orderOut(nil)
            }
        } else {
            window.orderFront(nil)
            window.setIsVisible(!config.hiddenAtLaunch)
        }

        notifyWindowsChanged()
        NSLog("[desktop-window] create complete active=%ld", windows.count)

        return windowId
    }

    func removeWindow(windowId: WindowId) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.removeWindow(windowId: windowId)
            }
            return
        }
        if let window = windows.removeValue(forKey: windowId) {
            window.shutdownForRemoval()
            notifyWindowsChanged()
            NSLog("[desktop-window] removed active=%ld", windows.count)
        }
    }

    func getAllWindowIds() -> [WindowId] {
        return Array(windows.keys)
    }

    func getAllWindows() -> [[String: String]] {
        return windows.values.map { window in
            [
                "windowId": window.windowId,
                "windowArgument": window.windowArgument,
            ]
        }
    }

    private func notifyWindowsChanged() {
        for (_, window) in windows {
            window.notifyWindowEvent("onWindowsChanged", data: [:])
        }
    }

    // register multi window method channel for all engine. include main or created by this plugin
    private func registerMultiWindowChannel(
        window: FlutterWindow, with registrar: FlutterPluginRegistrar
    ) {
        let channel = FlutterMethodChannel(
            name: "mixin.one/desktop_multi_window", binaryMessenger: registrar.messenger)
        let plugin = FlutterMultiWindowPlugin(window: window)
        channel.setMethodCallHandler { [weak plugin] call, result in
            guard let plugin else {
                result(
                    FlutterError(
                        code: "WINDOW_CLOSED", message: "window engine is shutting down",
                        details: nil))
                return
            }
            plugin.handle(call, result: result)
        }

        // register window method channel plugin
        let windowChannel = WindowChannel.register(with: registrar)
        window.setChannels(channel, plugin: plugin, windowChannel: windowChannel)
    }

}
