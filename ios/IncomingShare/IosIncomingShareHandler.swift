// Adapted by Navo from Kelivo 2c9c19d (AGPL-3.0), 2026-12-27. See packages/kelivo_client/NAVO.md.
import Flutter
import Foundation

final class IosIncomingShareHandler {
  private let queue = DispatchQueue(label: "im.navo.ai.incoming-share")
  private var channel: FlutterMethodChannel?
  private let lock = NSLock()
  private var progress: [String: Any]?
  private var controls: [String: ShareCopyControl] = [:]

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "app.incoming_share", binaryMessenger: messenger)
    self.channel = channel
    let inbox = FlutterMethodChannel(name: "navo/ai_inbox", binaryMessenger: messenger)
    inbox.setMethodCallHandler { call, result in
      guard call.method == "hasPending" else { result(FlutterMethodNotImplemented); return }
      self.perform(result) { try !IncomingShareInbox.pending().isEmpty }
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "getImportProgress":
        self.lock.lock(); let progress = self.progress; self.lock.unlock()
        result(progress)
      case "cancelImport":
        self.lock.lock(); let control = self.controls[call.arguments as? String ?? ""]; self.lock.unlock()
        control?.cancel()
        result(nil)
      case "getPendingShares":
        self.perform(result) { try IncomingShareInbox.pending() }
      case "acknowledgeShares":
        self.perform(result) {
          try IncomingShareInbox.acknowledge(call.arguments as? [String] ?? [])
          return nil
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func perform(_ result: @escaping FlutterResult, work: @escaping () throws -> Any?) {
    queue.async {
      do {
        let value = try work()
        DispatchQueue.main.async { result(value) }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "share_failed", message: "Unable to read shared content", details: nil)) }
      }
    }
  }
}
