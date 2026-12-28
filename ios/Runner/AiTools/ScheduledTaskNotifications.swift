// Adapted by Navo from Kelivo 2c9c19d (AGPL-3.0), 2026-12-27. See packages/kelivo_client/NAVO.md.
import Flutter
import UIKit
import UserNotifications

/// This adapter never starts a model on a timer. Notification content is already
/// persisted by Dart before being registered here.
final class ScheduledTaskNotifications {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "navo-ai-task:"
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    // Separate from the scheduled reminder preparation assertion. Never enable
    // silent playback, location or a background engine for a model response.
    private var generation: UIBackgroundTaskIdentifier = .invalid
    private var runningIds: [String] = []
    private var generationEpoch: UInt64 = 0
    private var activeObserver: NSObjectProtocol?

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    private func finishGeneration() {
        generationEpoch &+= 1
        runningIds = []
        GenerationStatus.update(enabled:false)
        let previous = generation
        generation = .invalid
        if previous != .invalid { UIApplication.shared.endBackgroundTask(previous) }
    }

    private func configureGeneration(messenger: FlutterBinaryMessenger) {
        GenerationStatus.update(enabled:false)
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            if let self, !self.runningIds.isEmpty { GenerationStatus.retryIfNeeded() }
        }
        let bridge = FlutterMethodChannel(name: "app.mobile_background", binaryMessenger: messenger)
        bridge.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "takePendingConversation", "audioOwner": result(nil)
            case "sync":
                let args = call.arguments as? [String: Any]
                let ids = args?["ids"] as? [String] ?? []
                if args?["enabled"] as? Bool != true || ids.isEmpty {
                    self.finishGeneration()
                } else {
                    self.runningIds = ids
                    GenerationStatus.update(enabled:args?["liveActivity"] as? Bool == true,
                                            label:args?["working"] as? String ?? "Navo AI")
                    if self.generation == .invalid {
                        self.generationEpoch &+= 1
                        let epoch = self.generationEpoch
                        self.generation = UIApplication.shared.beginBackgroundTask(withName: "Navo AI") { [weak self] in
                            guard let self, epoch == self.generationEpoch else { return }
                            let interrupted = self.runningIds
                            self.finishGeneration()
                            bridge.invokeMethod("interrupted", arguments: ["ids": interrupted, "reason": "expired"])
                        }
                    }
                }
                result(["serviceActive": self.generation != .invalid,
                        "liveActivityFailed": GenerationStatus.startFailed,
                        "liveActivityActive": GenerationStatus.active,
                        "unavailable": !self.runningIds.isEmpty && self.generation == .invalid])
            case "getStatus":
                self.center.getNotificationSettings { settings in
                    let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                    DispatchQueue.main.async {
                        result(["notificationsAuthorized": allowed, "serviceActive": self.generation != .invalid,
                                "notificationsDenied": settings.authorizationStatus == .denied,
                                "liveActivitySupported": GenerationStatus.packaged,
                                "liveActivityEnabled": GenerationStatus.enabled,
                                "liveActivityFailed": GenerationStatus.startFailed,
                                "liveActivityActive": GenerationStatus.active])
                    }
                }
            case "openSettings":
                guard let destination = call.arguments as? String,
                      ["liveActivity", "notifications"].contains(destination),
                      let url = URL(string: UIApplication.openSettingsURLString) else {
                    result(FlutterMethodNotImplemented)
                    return
                }
                UIApplication.shared.open(url, options: [:]) { _ in result(nil) }
            case "requestPermission":
                self.center.requestAuthorization(options: [.alert, .sound]) { _, _ in
                    DispatchQueue.main.async { result(nil) }
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    func configure(messenger: FlutterBinaryMessenger) {
        configureGeneration(messenger: messenger)
        let channel = FlutterMethodChannel(name: "app.scheduled_notifications", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { return }
            switch call.method {
            case "schedule": self.schedule(call.arguments, result: result)
            case "cancel":
                guard let id = call.arguments as? String else {
                    result(FlutterError(code: "invalid_args", message: nil, details: nil)); return
                }
                self.center.removePendingNotificationRequests(withIdentifiers: [self.prefix + id])
                result(nil)
            case "pending":
                self.center.getPendingNotificationRequests { requests in
                    let ids = requests.map(\.identifier).filter { $0.hasPrefix(self.prefix) }
                        .map { String($0.dropFirst(self.prefix.count)) }
                    DispatchQueue.main.async { result(ids) }
                }
            case "purgeAccount":
                guard let slot = call.arguments as? Int, slot >= 0 else {
                    result(FlutterError(code: "invalid_args", message: nil, details: nil)); return
                }
                let namespace = self.prefix + "navo.ai.v1.\(slot)."
                self.center.getPendingNotificationRequests { requests in
                    self.center.removePendingNotificationRequests(withIdentifiers:
                        requests.map(\.identifier).filter { $0.hasPrefix(namespace) })
                    self.center.getDeliveredNotifications { items in
                        self.center.removeDeliveredNotifications(withIdentifiers:
                            items.map { $0.request.identifier }.filter { $0.hasPrefix(namespace) })
                        DispatchQueue.main.async { result(nil) }
                    }
                }
            case "permission":
                self.center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
                    DispatchQueue.main.async {
                        if let error { result(FlutterError(code: "notification_permission", message: error.localizedDescription, details: nil)) }
                        else { result(granted) }
                    }
                }
            case "beginPreparation":
                if self.backgroundTask == .invalid {
                    self.backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Prepare scheduled task") { [weak self] in
                        channel.invokeMethod("expired", arguments: nil)
                        self?.endPreparation()
                    }
                }
                result(nil)
            case "endPreparation": self.endPreparation(); result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    private func endPreparation() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func schedule(_ arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let runId = args["runId"] as? String,
              let at = args["at"] as? NSNumber,
              let title = args["title"] as? String,
              let body = args["body"] as? String,
              let payload = args["payload"] as? String else {
            result(FlutterError(code: "invalid_args", message: nil, details: nil)); return
        }
        let date = Date(timeIntervalSince1970: at.doubleValue / 1000)
        guard date > Date() else { result(false); return }
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                DispatchQueue.main.async { result(false) }; return
            }
            self.center.getPendingNotificationRequests { pending in
                let identifier = self.prefix + runId
                // Leave room for other notifications, and never silently evict
                // another task when iOS's finite pending queue fills up.
                if pending.count >= 60 && !pending.contains(where: { $0.identifier == identifier }) {
                    DispatchQueue.main.async { result(false) }; return
                }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = String(body.prefix(4000))
                content.sound = .default
                content.threadIdentifier = "im.navo.ai.scheduled"
                // Use flutter_local_notifications' response bridge for both
                // cold-launch and warm-launch taps, alongside normal replies.
                content.userInfo = ["NotificationId": 0, "payload": payload,
                    "scheduledPrepared": args["prepared"] as? Bool ?? false,
                    "presentAlert": true, "presentSound": true, "presentBadge": false,
                    "presentBanner": true, "presentList": true]
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                components.timeZone = calendar.timeZone
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                self.center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) { error in
                    DispatchQueue.main.async {
                        if let error { result(FlutterError(code: "notification_schedule", message: error.localizedDescription, details: nil)) }
                        else { result(true) }
                    }
                }
            }
        }
    }
}
