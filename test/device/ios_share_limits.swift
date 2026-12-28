// macOS regression for the same streaming copier used by the iPhone extension.
// Compile with ios/IncomingShare/IncomingShareInbox.swift. No app data required.
import Foundation

@main
enum ShareLimitCheck {
  static func main() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let delivery = root.appendingPathComponent("123-0000", isDirectory: true)
    try manager.createDirectory(at: delivery, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }

    let source = root.appendingPathComponent("fixture.bin")
    let limit = 128 * 1024 * 1024
    try Data([12]).write(to: source)
    let handle = try FileHandle(forWritingTo: source)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(limit))
    var bytes = 0
    let item = try IncomingShareInbox.copyFile(source, to: delivery, index: 2, onProgress: { next, _ in
      precondition(next >= bytes)
      bytes = next
    })
    let copied = delivery.appendingPathComponent("2/fixture.bin")
    let size = try copied.resourceValues(forKeys: [.fileSizeKey]).fileSize
    precondition(bytes == limit && item["size"] as? Int == limit && size == limit)
    try IncomingShareInbox.save(directory: delivery, text: "limit", files: [item], failedFiles: 0)
    let data = try Data(contentsOf: delivery.appendingPathComponent("share.json"))
    guard let receipt = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let items = receipt["files"] as? [[String: Any]], items.count == 1,
          items[0]["slot"] as? Int == 2, items[0]["path"] == nil else {
      fatalError("Expected a relative file reference in the share manifest")
    }

    // Cancel during a copy, after the destination has been opened.
    var checks = 0
    do {
      _ = try IncomingShareInbox.copyFile(source, to: delivery, index: 1, isCancelled: {
        checks += 1
        return checks >= 4
      })
      fatalError("Expected cancellation")
    } catch IncomingShareInbox.InboxError.cancelled {
      precondition(!manager.fileExists(atPath: delivery.appendingPathComponent("1/fixture.bin").path))
    }
    try handle.truncate(atOffset: UInt64(limit + 1))
    do {
      _ = try IncomingShareInbox.copyFile(source, to: delivery, index: 3)
      fatalError("Expected file size limit")
    } catch IncomingShareInbox.InboxError.tooLarge {
      precondition(!manager.fileExists(atPath: delivery.appendingPathComponent("3/fixture.bin").path))
    }
    print("Share inbox verified at 128 MiB, on cancellation and above the file limit.")
  }
}
