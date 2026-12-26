import Cocoa
import CryptoKit
import FlutterMacOS
import Security
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate {
  private(set) var apnsDeviceToken: String?
  private var pushChannel: FlutterMethodChannel?
  private var notificationCenterDelegateProxy: MacNotificationCenterDelegateProxy?
  private var terminationRequested = false
  private var orderlyTerminationReady = false

  override func applicationWillFinishLaunching(_ notification: Notification) {
    // A notification response can launch the process before
    // applicationDidFinishLaunching. Install the proxy at the earliest
    // delegate phase so the cold-start click is durably captured.
    installNotificationCenterDelegateProxy()
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    NavoChannels.restoreAppIcon()
    // Plugins may replace the notification-center delegate while finishing
    // launch. Re-wrap it idempotently without losing the early cold-start hook.
    installNotificationCenterDelegateProxy()
    flushNotificationEvents()
  }

  override func applicationShouldTerminate(
    _ sender: NSApplication
  ) -> NSApplication.TerminateReply {
    if NavoPrimaryInstance.isDuplicateLaunch {
      return .terminateNow
    }
    if orderlyTerminationReady {
      return .terminateNow
    }
    if terminationRequested {
      return .terminateLater
    }
    terminationRequested = true
    // Cmd+Q, the application menu, Apple Events and the tray must all wait for
    // the same Dart barrier. Returning terminateNow here lets tdjson/ntgcalls
    // C++ statics destruct while their worker threads are still running.
    DesktopStatusTray.shared.prepareForTermination { [weak self] safeToExit in
      DispatchQueue.main.async {
        guard let self else {
          sender.reply(toApplicationShouldTerminate: false)
          return
        }
        self.terminationRequested = false
        self.orderlyTerminationReady = safeToExit
        sender.reply(toApplicationShouldTerminate: safeToExit)
      }
    }
    return .terminateLater
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep the process alive when the window is closed/hidden;
    // real quit is Navo → Quit / Cmd+Q / tray Quit.
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    DesktopStatusTray.activateMainWindow()
    return true
  }

  override func applicationDidBecomeActive(_ notification: Notification) {
    flushNotificationEvents()
    if !NavoPrimaryInstance.isDuplicateLaunch,
       !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) {
      DesktopStatusTray.activateMainWindow()
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  func attachPushChannel(_ channel: FlutterMethodChannel) {
    pushChannel = channel
  }

  override func application(
    _ application: NSApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    apnsDeviceToken = token
    publishPushRegistration()
  }

  override func application(
    _ application: NSApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    let nativeError = error as NSError
    NSLog(
      "[push] platform=macos stage=apns_registration result=failed domain=%@ code=%ld",
      nativeError.domain,
      nativeError.code
    )
    pushChannel?.invokeMethod("registrationError", arguments: [
      "code": nativeError.code,
      "domain": nativeError.domain,
    ])
  }

  override func application(
    _ application: NSApplication,
    didReceiveRemoteNotification userInfo: [String: Any]
  ) {
    guard let payload = Self.encodePushPayload(userInfo) else { return }
    Self.debugLogPushPayload(stage: "background_received", payload: payload)
    UNUserNotificationCenter.current().getDeliveredNotifications { [weak self] notifications in
      let delivered = notifications.first { notification in
        let info = Dictionary(uniqueKeysWithValues:
          notification.request.content.userInfo.map {
            (String(describing: $0.key), $0.value)
          }
        )
        return info["aps"] != nil && Self.encodePushPayload(info) == payload
      }
      let identifier = delivered?.request.identifier
      DispatchQueue.main.async {
        self?.deliverPushPayload(
          payload,
          // A missing request can still be in flight. Only willPresent
          // can say with certainty that we suppressed an APNs banner.
          systemPresented: identifier == nil ? nil : true,
          requestIdentifier: identifier
        )
      }
    }
  }

  func pushRegistrationInfo(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        result(self?.pushRegistrationInfo(authorizationStatus: settings.authorizationStatus))
      }
    }
  }

  func setRemoteNotificationsEnabled(_ enabled: Bool) {
    NSLog(
      "[push] platform=macos stage=apns_transport result=%@",
      enabled ? "enabled" : "disabled"
    )
    if enabled {
      NSApplication.shared.registerForRemoteNotifications()
    } else {
      NSApplication.shared.unregisterForRemoteNotifications()
      apnsDeviceToken = nil
    }
  }

  private func publishPushRegistration() {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self else { return }
        let environment = Self.pushEnvironment()
        NSLog(
          "[push] platform=macos stage=apns_registration result=success entitlement=%@ authorization=%@",
          environment == "unavailable" ? "missing" : "available",
          Self.authorizationStatusName(settings.authorizationStatus)
        )
        self.pushChannel?.invokeMethod(
          "registration",
          arguments: self.pushRegistrationInfo(authorizationStatus: settings.authorizationStatus)
        )
      }
    }
  }

  func markNotificationBridgeReady() {
    notificationBridgeReady = true
    flushNotificationEvents()
    flushNotificationActions()
  }

  // Never persist inline reply text in the notification event spool.
  private var pendingNotificationActions = [UUID: (FlutterMethodChannel) -> Void]()

  fileprivate func dispatchNotificationAction(_ args: [String: Any], completion: @escaping () -> Void) {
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

  private static func pushEnvironment() -> String {
    guard let task = SecTaskCreateFromSelf(nil),
          let value = SecTaskCopyValueForEntitlement(
            task,
            "com.apple.developer.aps-environment" as CFString,
            nil
          ) as? String else {
      return "unavailable"
    }
    return value == "development" ? "sandbox" : value
  }

  private static func authorizationStatusName(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .denied: return "denied"
    case .authorized: return "authorized"
    case .provisional: return "provisional"
    default: return "unknown"
    }
  }

  fileprivate static func encodePushPayload(_ userInfo: [String: Any]) -> String? {
    guard JSONSerialization.isValidJSONObject(userInfo),
          let data = try? JSONSerialization.data(withJSONObject: userInfo, options: [.sortedKeys]),
          let payload = String(data: data, encoding: .utf8) else {
      return nil
    }
    return payload
  }

  fileprivate static func debugLogPushPayload(stage: String, payload: String) {
    #if DEBUG
    NSLog("[push_raw] platform=macos stage=%@ payload_json=%@", stage, payload)
    #endif
  }

  func removeDeliveredPushNotification(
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

  func deliveredPushNotifications(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
      let values = notifications.compactMap { notification -> [String: Any]? in
        let userInfo = Dictionary(uniqueKeysWithValues:
          notification.request.content.userInfo.map {
            (String(describing: $0.key), $0.value)
          }
        )
        guard userInfo["aps"] != nil,
              let payload = Self.encodePushPayload(userInfo) else { return nil }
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

  fileprivate static func pushPayloadDigest(_ payload: String) -> String {
    SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
  }


  func flushPendingPushPayloads() { flushNotificationEvents() }

  func installNotificationCenterDelegateProxy() {
    let center = UNUserNotificationCenter.current()
    if center.delegate is MacNotificationCenterDelegateProxy { return }
    let proxy = MacNotificationCenterDelegateProxy(
      appDelegate: self,
      original: center.delegate
    )
    notificationCenterDelegateProxy = proxy
    center.delegate = proxy
  }

  fileprivate func deliverOpenedPushPayload(
    _ payload: String,
    requestIdentifier: String? = nil,
    completionHandler: @escaping () -> Void
  ) {
    DesktopStatusTray.activateMainWindow()
    enqueueNotificationEvent("pushOpened", payload: payload,
      presented: true, requestId: requestIdentifier)
    completionHandler()
  }

  fileprivate func deliverDismissedPushPayload(
    _ payload: String,
    requestIdentifier: String? = nil,
    completionHandler: @escaping () -> Void
  ) {
    enqueueNotificationEvent("pushDismissed", payload: payload,
      presented: true, requestId: requestIdentifier)
    completionHandler()
  }

  fileprivate func deliverPushPayload(_ payload: String,
    systemPresented: Bool? = nil, requestIdentifier: String? = nil) {
    enqueueNotificationEvent("pushPayload", payload: payload,
      presented: systemPresented, requestId: requestIdentifier)
  }


}

private final class MacNotificationCenterDelegateProxy: NSObject,
  UNUserNotificationCenterDelegate {
  private weak var appDelegate: AppDelegate?
  private weak var original: UNUserNotificationCenterDelegate?

  init(
    appDelegate: AppDelegate,
    original: UNUserNotificationCenterDelegate?
  ) {
    self.appDelegate = appDelegate
    self.original = original
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let userInfo = notification.request.content.userInfo
    guard userInfo["aps"] != nil,
          let payload = AppDelegate.encodePushPayload(
            Dictionary(uniqueKeysWithValues: userInfo.map {
              (String(describing: $0.key), $0.value)
            })
          ) else {
      if let original {
        original.userNotificationCenter?(
          center,
          willPresent: notification,
          withCompletionHandler: completionHandler
        )
      } else {
        completionHandler([])
      }
      return
    }
    // A running macOS process can always let TDLib resolve mute, pin and
    // mention policy, even when its window is hidden. Presenting raw APNs
    // here bypassed those settings before Dart received the notification.
    AppDelegate.debugLogPushPayload(stage: "foreground_received", payload: payload)
    appDelegate?.deliverPushPayload(
      payload,
      systemPresented: false,
      requestIdentifier: notification.request.identifier
    )
    completionHandler([])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    guard userInfo["aps"] != nil,
          let payload = AppDelegate.encodePushPayload(
            Dictionary(uniqueKeysWithValues: userInfo.map {
              (String(describing: $0.key), $0.value)
            })
          ) else {
      if let original {
        original.userNotificationCenter?(
          center,
          didReceive: response,
          withCompletionHandler: completionHandler
        )
      } else {
        completionHandler()
      }
      return
    }
    let action = response.actionIdentifier
    if action == "navo.reply" || action == "navo.read" {
      guard let appDelegate else {
        completionHandler()
        return
      }
      var args: [String: Any] = [
        "action": action, "payload": payload, "local": false,
        "payloadDigest": AppDelegate.pushPayloadDigest(payload),
        "requestIdentifier": response.notification.request.identifier
      ]
      if let reply = response as? UNTextInputNotificationResponse {
        args["input"] = reply.userText
      }
      appDelegate.dispatchNotificationAction(args, completion: completionHandler)
      return
    }
    if response.actionIdentifier == UNNotificationDismissActionIdentifier {
      AppDelegate.debugLogPushPayload(stage: "dismissed", payload: payload)
      appDelegate?.deliverDismissedPushPayload(
        payload,
        requestIdentifier: response.notification.request.identifier,
        completionHandler: completionHandler
      )
    } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      AppDelegate.debugLogPushPayload(stage: "opened", payload: payload)
      appDelegate?.deliverOpenedPushPayload(
        payload,
        requestIdentifier: response.notification.request.identifier,
        completionHandler: completionHandler
      )
    } else {
      completionHandler()
    }
  }
}
