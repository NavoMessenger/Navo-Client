import Cocoa
import FlutterMacOS
import Foundation

typealias WindowId = String

extension WindowId {
    static func generate() -> WindowId {
        return UUID().uuidString
    }
}

class CustomWindow: NSWindow, NSWindowDelegate {

    private let hideInsteadOfClose: Bool
    let cleanupBeforeClose: Bool
    private var forceClosing = false
    private var closeRequestInFlight = false
    private var closeRequestAttempt = 0
    private var closeRetryWorkItem: DispatchWorkItem?
    private var closeAcknowledgementObserver: NSObjectProtocol?
    var onCloseRequested: (() -> Void)?

    init(configuration: WindowConfiguration) {
        hideInsteadOfClose = configuration.arguments.contains("\"businessId\":\"desktopAux\"")
            && configuration.arguments.contains("\"kind\":\"call\"")
        cleanupBeforeClose = configuration.arguments.contains("\"businessId\":\"desktopAux\"")
            && configuration.arguments.contains("\"kind\":\"media\"")
        super.init(
            contentRect: NSRect(x: 10, y: 10, width: 800, height: 600),
            styleMask: [.miniaturizable, .closable, .titled, .resizable], backing: .buffered,
            defer: false)

        // MultiWindowManager owns the window until its will-close teardown has
        // detached and stopped the child Flutter engine on the next main-loop turn.
        self.isReleasedWhenClosed = false
        self.delegate = self
        closeAcknowledgementObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("navo.desktopAuxCloseAcknowledged"),
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.acknowledgeCloseRequest()
        }
    }

    deinit {
        if let closeAcknowledgementObserver {
            NotificationCenter.default.removeObserver(closeAcknowledgementObserver)
        }
        closeRetryWorkItem?.cancel()
    }

    override func performClose(_ sender: Any?) {
        super.performClose(sender)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if forceClosing {
            return true
        }
        if cleanupBeforeClose || hideInsteadOfClose {
            // The traffic-light button, Cmd-W and the Window menu all consult
            // this delegate even when AppKit bypasses performClose(). Cancel
            // the native close until Dart has paused audio, exited fullscreen,
            // and awaited every media controller. Do not orderOut first: an
            // occluded child engine may stop servicing the close message.
            if !closeRequestInFlight {
                closeRequestInFlight = true
                closeRequestAttempt = 0
                deliverCloseRequest()
            }
            return false
        }
        return true
    }

    func prepareForReuse() {
        cancelCloseRetry()
        closeRequestInFlight = false
        forceClosing = false
        ignoresMouseEvents = false
        alphaValue = 1
    }

    func closePermanently() {
        cancelCloseRetry()
        forceClosing = true
        closeRequestInFlight = false
        onCloseRequested = nil
        super.performClose(nil)
    }

    /// Confirms that Dart entered its resource-release transaction. The title
    /// bar close event is deliberately retried until this acknowledgement so a
    /// listener-registration race can never leave media playing invisibly.
    func acknowledgeCloseRequest() {
        cancelCloseRetry()
        closeRequestInFlight = false
    }

    private func deliverCloseRequest() {
        guard closeRequestInFlight, !forceClosing else { return }
        closeRequestAttempt += 1
        NotificationCenter.default.post(
            name: Notification.Name("navo.desktopAuxNativeCloseRequested"),
            object: self
        )
        onCloseRequested?()
        guard closeRequestAttempt < 20 else {
            // Let a later user click start a fresh transaction if the child
            // engine never acknowledged this request.
            closeRequestInFlight = false
            closeRequestAttempt = 0
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.deliverCloseRequest()
        }
        closeRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func cancelCloseRetry() {
        closeRetryWorkItem?.cancel()
        closeRetryWorkItem = nil
        closeRequestAttempt = 0
    }

}

class FlutterWindow: NSObject {
    let windowId: WindowId
    let windowArgument: String
    private(set) var window: NSWindow
    private var channel: FlutterMethodChannel?
    private var plugin: FlutterMultiWindowPlugin?
    private var windowChannel: WindowChannel?
    private var ownedViewController: FlutterViewController?
    private var engineCleanup: (() -> Void)?
    private var isShuttingDown = false

    private var willBecomeActiveObserver: NSObjectProtocol?
    private var didResignActiveObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?

    init(
        windowId: WindowId,
        windowArgument: String,
        window: NSWindow,
        ownedViewController: FlutterViewController? = nil
    ) {
        self.windowId = windowId
        self.windowArgument = windowArgument
        self.window = window
        self.ownedViewController = ownedViewController
        super.init()

        willBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.didChangeOcclusionState(notification)
        }

        didResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.didChangeOcclusionState(notification)
        }

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [windowId] _ in
            // Let the close MethodChannel reply unwind before its messenger is
            // detached. The manager still owns the NSWindow during this turn.
            DispatchQueue.main.async {
                MultiWindowManager.shared.removeWindow(windowId: windowId)
            }
        }
    }

    deinit {
        if let willBecomeActiveObserver = willBecomeActiveObserver {
            NotificationCenter.default.removeObserver(willBecomeActiveObserver)
        }
        if let didResignActiveObserver = didResignActiveObserver {
            NotificationCenter.default.removeObserver(didResignActiveObserver)
        }
        if let closeObserver = closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
    }

    @objc func didChangeOcclusionState(_ notification: Notification) {
        if let controller = window.contentViewController as? FlutterViewController {
            controller.engine.handleDidChangeOcclusionState(notification)
        }
    }

    func setChannels(
        _ channel: FlutterMethodChannel,
        plugin: FlutterMultiWindowPlugin,
        windowChannel: WindowChannel
    ) {
        self.channel = channel
        self.plugin = plugin
        self.windowChannel = windowChannel
    }

    func setEngineCleanup(_ cleanup: (() -> Void)?) {
        engineCleanup = cleanup
    }

    /// Explicit child-engine teardown. Never call this from deinit: Flutter
    /// requires shutdown while all platform objects still have deterministic
    /// main-thread ownership.
    func shutdownForRemoval() {
        precondition(Thread.isMainThread, "Flutter engine shutdown must run on the main thread")
        guard !isShuttingDown else { return }
        isShuttingDown = true

        removeObservers()
        channel?.setMethodCallHandler(nil)
        windowChannel?.dispose()
        engineCleanup?()
        engineCleanup = nil
        windowChannel = nil
        plugin = nil
        channel = nil

        guard let controller = ownedViewController else { return }
        if window.contentViewController === controller {
            window.contentViewController = nil
        }
        // A secondary FlutterEngine is registered with the process-wide
        // FlutterAppDelegate as a lifecycle delegate. Leaving it registered
        // after shutDownEngine() makes later activation/occlusion callbacks
        // send flutter/lifecycle through an invalid engine handle.
        if let lifecycleProvider = NSApp.delegate as? FlutterAppLifecycleProvider {
            lifecycleProvider.removeApplicationLifecycleDelegate(controller.engine)
        }
        controller.engine.viewController = nil
        controller.engine.shutDownEngine()
        ownedViewController = nil
    }

    func notifyWindowEvent(_ event: String, data: [String: Any]) {
        guard !isShuttingDown else { return }
        if let channel = channel {
            channel.invokeMethod(event, arguments: data)
        } else {
            debugPrint("Channel not set for window \(windowId), cannot notify event \(event)")
        }
    }

    func handleWindowMethod(method: String, arguments: Any?, result: @escaping FlutterResult) {
        guard !isShuttingDown else {
            result(
                FlutterError(
                    code: "WINDOW_CLOSED", message: "window engine is shutting down", details: nil))
            return
        }
        switch method {
        case "window_show":
            (window as? CustomWindow)?.prepareForReuse()
            window.makeKeyAndOrderFront(nil)
            window.setIsVisible(true)
            NSApp.activate(ignoringOtherApps: true)
            result(nil)
        case "window_hide":
            window.orderOut(nil)
            result(nil)
        case "window_close":
            if let child = window as? CustomWindow {
                child.closePermanently()
            } else {
                window.performClose(nil)
            }
            result(nil)
        default:
            result(FlutterError(code: "-1", message: "unknown method \(method)", details: nil))
        }
    }

    private func removeObservers() {
        if let willBecomeActiveObserver {
            NotificationCenter.default.removeObserver(willBecomeActiveObserver)
            self.willBecomeActiveObserver = nil
        }
        if let didResignActiveObserver {
            NotificationCenter.default.removeObserver(didResignActiveObserver)
            self.didResignActiveObserver = nil
        }
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
    }

}
