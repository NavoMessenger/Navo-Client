import CryptoKit
import Foundation
import UserNotifications

/// This target runs without Flutter or an account database. Never change the
/// original userInfo: the host validates it again on every tap and action.
final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(_ request: UNNotificationRequest,
                           withContentHandler finish: @escaping (UNNotificationContent) -> Void) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      finish(request.content)
      return
    }
    let preferences = UserDefaults(suiteName: "group.im.navo.app.notifications")
    let settings = preferences?.dictionary(forKey: "presentation") as? [String: Bool] ?? [:]
    let info = content.userInfo
    let data = info["data"] as? [String: Any] ?? info as? [String: Any] ?? [:]
    let aps = info["aps"] as? [String: Any]
    let alert = aps?["alert"] as? [String: Any]
    let kind = data["loc_key"] as? String ?? alert?["loc-key"] as? String ?? ""
    let known = ["r", "m", "gr", "gm", "c"].contains(content.categoryIdentifier)
    let message = ["MESSAGE_", "CHAT_MESSAGE_", "CHANNEL_MESSAGE_",
                   "PUSH_MESSAGE_", "PUSH_CHAT_MESSAGE_", "PUSH_CHANNEL_MESSAGE_"]
      .contains { kind.hasPrefix($0) }
    guard known || message else { finish(content); return }

    guard settings["preview"] == true else {
      content.title = "Navo"
      content.subtitle = ""
      content.body = NSLocalizedString("LOCKED_MESSAGE", comment: "Hidden notification")
      content.attachments = []
      content.categoryIdentifier = "navo.message"
      content.threadIdentifier = ""
      finish(content)
      return
    }
    if settings["media"] != true { content.attachments = [] }
    let custom = data["custom"] as? [String: Any] ?? data
    func positive(_ value: Any?) -> Int64? {
      guard let value, let number = Int64(String(describing: value)), number > 0 else { return nil }
      return number
    }
    let peerKeys = ["channel_id", "chat_id", "from_id"]
    if let user = positive(data["user_id"] ?? info["user_id"]),
       let peerKey = peerKeys.first(where: { positive(custom[$0]) != nil }),
       let peer = positive(custom[peerKey]), positive(custom["msg_id"]) != nil {
      if content.categoryIdentifier.isEmpty && message {
        // A numeric channel ID alone does not distinguish a supergroup from
        // a broadcast channel. Do not infer write access in that case.
        content.categoryIdentifier = peerKey == "channel_id" ? "c" : (peerKey == "chat_id" ? "gr" : "r")
      }
      let topic = positive(custom["topic_id"]) ?? positive(custom["forum_topic_id"]) ?? 0
      let key = "\(user):\(peerKey):\(peer):\(topic)"
      let digest = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
      if settings["group"] == true {
        content.threadIdentifier = "navo." + digest
        if content.sound != nil, let preferences {
          let now = Date().timeIntervalSince1970
          var recent = preferences.dictionary(forKey: "recent") as? [String: Double] ?? [:]
          recent = recent.filter { now >= $0.value && now - $0.value < 3 }
          if recent[digest] != nil {
            content.sound = nil
            content.interruptionLevel = .passive
          } else {
            recent[digest] = now
          }
          preferences.set(recent, forKey: "recent")
        }
      } else {
        content.threadIdentifier = ""
      }
    }
    finish(content)
  }
}
