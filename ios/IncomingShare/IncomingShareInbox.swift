// Adapted by Navo from Kelivo 2c9c19d (AGPL-3.0), 2026-12-27. See packages/kelivo_client/NAVO.md.
import Foundation
import Security
import UniformTypeIdentifiers

/// Shared by the app and its Share extension. Only completed inbox manifests
/// become visible to the app; each delivery owns a separate directory.
enum IncomingShareInbox {
  static let maxFiles = 32

  enum InboxError: Error { case unavailable, invalidFile, cancelled, empty, tooLarge }

  static func textContents(in items: [NSExtensionItem]) -> [String] {
    // An item can carry both a caption and attachments.
    items.compactMap { $0.attributedContentText?.string }.filter { !$0.isEmpty }
  }

  static func acceptsApplicationURL(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    let path = url.resolvingSymlinksInPath().path
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    guard path == home || path.hasPrefix(home + "/") else { return true }
    // An external opener must not be able to name the app's private database
    // or settings. Legacy document imports copied by iOS live in Documents/Inbox.
    guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
    let inbox = documents.appendingPathComponent("Inbox").resolvingSymlinksInPath().path
    return path.hasPrefix(inbox + "/")
  }

  // Each attachment is streamed directly into the shared container. Keep the
  // extension's memory use independent of the file size.
  static let maxFileBytes = 128 * 1024 * 1024

  static func root() throws -> URL {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "NavoAIShareGroup") as? String,
          let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { throw InboxError.unavailable }
    let root = container.appendingPathComponent("IncomingShares", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    return root
  }

  private static func legacyRoot() throws -> URL {
    try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: false).appendingPathComponent("NavoIncomingAI", isDirectory: true)
  }

  static func createDelivery() throws -> URL {
    let id = "\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.lowercased())"
    let directory = try root().appendingPathComponent(id, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var excluded = directory
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try excluded.setResourceValues(values)
    return directory
  }

  // Read-only migration for shares queued by the previous development build.
  // Only the host has the old inbox access group. Never write file data there.
  private static var legacyGroup: String? {
    guard Bundle.main.bundleURL.pathExtension != "appex",
          let bundle = Bundle.main.bundleIdentifier,
          let name = Bundle.main.object(forInfoDictionaryKey: "NavoInboxAccessGroup") as? String,
          !name.contains("$"), name.hasSuffix(".\(bundle).aiInbox") else { return nil }
    return name
  }
  private static func query(_ group: String) -> [String:Any] {
    [kSecClass as String:kSecClassGenericPassword,
     kSecAttrService as String:"im.navo.app.ai.pending.v1", kSecAttrAccessGroup as String:group,
     kSecAttrSynchronizable as String:false]
  }

  private static func collect(_ group:String, into root:URL) throws {
    var lookup = query(group)
    lookup[kSecReturnAttributes as String] = true
    lookup[kSecMatchLimit as String] = kSecMatchLimitAll
    var response: CFTypeRef?
    let status = SecItemCopyMatching(lookup as CFDictionary,&response)
    if status == errSecItemNotFound { return }
    guard status == errSecSuccess, let rows = response as? [[String:Any]] else { throw InboxError.unavailable }
    for row in rows {
      guard let id = row[kSecAttrAccount as String] as? String,
        id.range(of:"^[0-9]+-[a-f0-9-]+$",options:.regularExpression) != nil else { continue }
      var key = query(group)
      key[kSecAttrAccount as String] = id
      if let created = row[kSecAttrCreationDate as String] as? Date, Date().timeIntervalSince(created)>86400 {
        SecItemDelete(key as CFDictionary)
        continue
      }
      let destination = root.appendingPathComponent(id,isDirectory:true)
      let manifest = destination.appendingPathComponent("share.json")
      if !FileManager.default.fileExists(atPath:manifest.path) {
        var request=key
        request[kSecReturnData as String]=true
        var raw: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary,&raw)==errSecSuccess, let bytes=raw as? Data,
              var delivery = try PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:Any],
              delivery["id"] as? String == id else { continue }
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        var local=destination
        try local.setResourceValues(values)
        delivery["files"] = try (delivery["files"] as? [[String:Any]] ?? []).enumerated().map { index,item -> [String:Any] in
          guard let data=item["content"] as? Data, let name=item["name"] as? String,
            !name.isEmpty, name != ".", name != "..", (name as NSString).lastPathComponent == name
            else { throw InboxError.invalidFile }
          var file=item
          let dir=destination.appendingPathComponent(String(index),isDirectory:true)
          try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
          let path=dir.appendingPathComponent(name)
          try data.write(to:path,options:[.atomic,.completeFileProtection])
          file.removeValue(forKey:"content")
          file["path"]=path.path
          return file
        }
        try JSONSerialization.data(withJSONObject:delivery).write(to:manifest,options:[.atomic,.completeFileProtection])
      }
      SecItemDelete(key as CFDictionary)
    }
  }

  static func save(directory: URL, text: String, files: [[String: Any]], failedFiles: Int) throws {
    guard text.utf8.count <= 1024000 else { throw InboxError.invalidFile }
    // Persist a relative slot, never an app-container UUID. The absolute path
    // can change after an update and must never be trusted from a manifest.
    let entries = try files.map { item -> [String: Any] in
      guard let path = item["path"] as? String else { throw InboxError.invalidFile }
      let file = URL(fileURLWithPath: path)
      let parent = file.deletingLastPathComponent()
      guard parent.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
            let slot = Int(parent.lastPathComponent), (0..<maxFiles).contains(slot),
            item["name"] as? String == file.lastPathComponent else { throw InboxError.invalidFile }
      var value = item
      value.removeValue(forKey: "path")
      value["slot"] = slot
      return value
    }
    let payload: [String: Any] = ["id": directory.lastPathComponent, "text": text,
                                  "files": entries, "failedFiles": failedFiles]
    let data = try JSONSerialization.data(withJSONObject: payload)
    try data.write(to: directory.appendingPathComponent("share.json"),
                   options: [.atomic, .completeFileProtection])
  }

  private static func validID(_ id: String) -> Bool {
    id.range(of: "^[0-9]+-[a-f0-9-]+$", options: .regularExpression) != nil
  }

  static func pending() throws -> [[String: Any]] {
    var roots: [URL] = []
    if let shared = try? root() { roots.append(shared) }
    if let local = try? legacyRoot() {
      if let group = legacyGroup { try? collect(group, into: local) }
      if FileManager.default.fileExists(atPath: local.path) { roots.append(local) }
    }
    var deliveries: [[String: Any]] = []
    for root in roots {
      let directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
      for directory in directories {
        let id = directory.lastPathComponent
        guard validID(id),
              let values = try? directory.resourceValues(forKeys: [.creationDateKey, .isSymbolicLinkKey]),
              values.isSymbolicLink != true else { continue }
        if let created = values.creationDate, Date().timeIntervalSince(created) > 86400 {
          try? FileManager.default.removeItem(at: directory)
          continue
        }
        let manifest = directory.appendingPathComponent("share.json")
        guard let meta = try? manifest.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
              meta.isSymbolicLink != true, let length = meta.fileSize, length <= 8 * 1024 * 1024,
              let data = try? Data(contentsOf: manifest),
              var delivery = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              delivery["id"] as? String == id,
              let files = delivery["files"] as? [[String: Any]], files.count <= maxFiles else { continue }
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let restored = files.compactMap { item -> [String: Any]? in
          guard let name = item["name"] as? String, !name.isEmpty, name != ".", name != "..",
                (name as NSString).lastPathComponent == name else { return nil }
          let oldSlot = (item["path"] as? String).flatMap {
            Int(URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent)
          }
          guard let slot = (item["slot"] as? Int) ?? oldSlot, (0..<maxFiles).contains(slot) else { return nil }
          let path = directory.appendingPathComponent(String(slot)).appendingPathComponent(name)
          guard path.resolvingSymlinksInPath().standardizedFileURL.path == base + "/\(slot)/\(name)",
                let values = try? path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true, let size = values.fileSize, size <= maxFileBytes,
                item["size"] as? Int == size else { return nil }
          var file = item
          file["path"] = path.path
          return file
        }
        delivery["failedFiles"] = (delivery["failedFiles"] as? Int ?? 0) + files.count - restored.count
        delivery["files"] = restored
        deliveries.append(delivery)
      }
    }
    return deliveries.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
  }

  static func acknowledge(_ ids: [String]) throws {
    for root in [try? root(), try? legacyRoot()].compactMap({ $0 }) {
      for id in ids where validID(id) {
        let target = root.appendingPathComponent(id)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
      }
    }
  }

  static func copyFile(_ source: URL, to directory: URL, index: Int,
                       suggestedName: String? = nil, typeIdentifier: String? = nil,
                       isCancelled: () -> Bool = { false },
                       onProgress: (Int, Int?) -> Void = { _, _ in }) throws -> [String: Any] {
    guard source.isFileURL else { throw InboxError.invalidFile }
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    var result: Result<[String: Any], Error>?
    let byteLimit = maxFileBytes
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
      result = Result {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw InboxError.invalidFile }
        if let size = values.fileSize, size > byteLimit {
          throw InboxError.tooLarge
        }
        if isCancelled() { throw InboxError.cancelled }
        var name = (suggestedName ?? source.lastPathComponent).replacingOccurrences(of: "\\", with: "/")
        name = (name as NSString).lastPathComponent.components(separatedBy: .controlCharacters).joined(separator: "_")
        if name.isEmpty || name == "." || name == ".." { name = "shared-\(index + 1)" }
        while name.utf8.count > 180 { name.removeLast() }
        let sourceType = UTType(filenameExtension: source.pathExtension)
        let type = typeIdentifier.flatMap(UTType.init) ?? sourceType
        if (name as NSString).pathExtension.isEmpty, let ext = type?.preferredFilenameExtension { name += ".\(ext)" }
        let slot = directory.appendingPathComponent(String(index), isDirectory: true)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        let target = slot.appendingPathComponent(name)
        do {
          let bytes = try copyBytes(from: url, to: target, limit: byteLimit, isCancelled: isCancelled) { bytes in
            onProgress(bytes, values.fileSize)
          }
          let fileType = UTType(filenameExtension: (name as NSString).pathExtension) ?? type
          return ["path": target.path, "name": name,
                  "mime": fileType?.preferredMIMEType ?? "application/octet-stream", "size": bytes]
        } catch {
          try? FileManager.default.removeItem(at: target)
          throw error
        }
      }
    }
    if let error = coordinationError { throw error }
    guard let result else { throw InboxError.invalidFile }
    return try result.get()
  }

  private static func copyBytes(from source: URL, to target: URL, limit: Int, isCancelled: () -> Bool, onProgress: (Int) -> Void) throws -> Int {
    guard let input = InputStream(url: source), let output = OutputStream(url: target, append: false)
    else { throw InboxError.invalidFile }
    input.open()
    output.open()
    defer { input.close(); output.close() }
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    var total = 0
    var lastProgress = Date.distantPast
    onProgress(0)
    while true {
      if isCancelled() { throw InboxError.cancelled }
      let count = input.read(&buffer, maxLength: buffer.count)
      if count < 0 { throw input.streamError ?? InboxError.invalidFile }
      if count == 0 { break }
      total += count
      guard total <= limit else { throw InboxError.tooLarge }
      try buffer.withUnsafeBufferPointer { pointer in
        var offset = 0
        while offset < count {
          let written = output.write(pointer.baseAddress!.advanced(by: offset), maxLength: count - offset)
          if written <= 0 { throw output.streamError ?? InboxError.invalidFile }
          offset += written
        }
      }
      if Date().timeIntervalSince(lastProgress) >= 0.1 {
        lastProgress = Date()
        onProgress(total)
      }
    }
    onProgress(total)
    return total
  }
}

/// Cancellation can be requested by the UI while a provider copy runs off-thread.
final class ShareCopyControl: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
  func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
