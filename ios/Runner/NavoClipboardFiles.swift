import Foundation
import UniformTypeIdentifiers

/// A provider can advertise text plus HTML/WebKit metadata. The ability to
/// materialize a representation does not make that representation a file.
enum NavoClipboardFileRepresentation: Equatable {
  case fileURL(String)
  case file(String)
  case none
}

enum NavoClipboardFilePolicy {
  static func representation(
    types: [String], hasStrings: Bool
  ) -> NavoClipboardFileRepresentation {
    // A file copied from Files may also carry its textual filename or a URL.
    // Only an explicit file-URL representation outranks those text forms.
    if let type = types.first(where: { UTType($0)?.conforms(to: .fileURL) == true }) {
      return .fileURL(type)
    }
    // Keep images on the existing byte/MIME path, including animated GIFs.
    if types.contains(where: { UTType($0)?.conforms(to: .image) == true }) {
      return .none
    }
    // UTType.text includes HTML, RTF, UTF-16 and app-defined text subtypes.
    // RTFD and web archives are composite data, so handle them explicitly.
    if types.contains(where: isTextRepresentation) { return .none }

    let candidates = types.filter { !isMetadata($0) }
    // Prefer a real document/media type over a generic public.data flavor.
    if let type = candidates.first(where: {
      guard let type = UTType($0) else { return false }
      return type != .data && type.conforms(to: .data) && type.preferredMIMEType != nil
    }) {
      return .file(type)
    }
    // A separate provider may contain only a browser's auxiliary bytes. When
    // the pasteboard has text, those opaque bytes must not become paste.bin.
    if hasStrings { return .none }
    // Preserve genuinely binary providers (and generic screenshot data); the
    // Dart media path sniffs image headers before deciding photo vs document.
    if let type = candidates.first(where: { UTType($0)?.conforms(to: .data) == true }) {
      return .file(type)
    }
    return .none
  }

  static func localFileURL(from item: Any?) -> URL? {
    if let url = item as? URL { return url.isFileURL ? url : nil }
    let text: String?
    if let data = item as? Data {
      // UIKit may serialize an NSURL instead of exposing its UTF-8 spelling.
      if data.starts(with: Data("bplist00".utf8)) {
        if let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
          if let text = value as? String { return localFileURL(from: text) }
          // UIKit also uses a URL tuple: spelling, base, properties. Accept
          // only an absolute file URL, never a base directory or web URL.
          if let parts = value as? [Any], parts.count == 3,
            let text = parts[0] as? String, parts[1] is String,
            parts[2] is [String: Any] {
            return localFileURL(from: text)
          }
        }
        if let archived = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSURL.self, from: data) {
          let url = archived as URL
          return url.isFileURL ? url : nil
        }
      }
      text = String(data: data, encoding: .utf8)
    } else {
      text = item as? String
    }
    guard let text,
      let url = URL(string: text.trimmingCharacters(in: .controlCharacters)),
      url.isFileURL else { return nil }
    return url
  }

  private static func isTextRepresentation(_ identifier: String) -> Bool {
    if let type = UTType(identifier), type.conforms(to: .text) || type.conforms(to: .url) {
      return true
    }
    return ["com.apple.rtfd", "com.apple.flat-rtfd", "com.apple.webarchive"].contains(identifier)
  }

  private static func isMetadata(_ identifier: String) -> Bool {
    let identifier = identifier.lowercased()
    return identifier.hasPrefix("com.apple.webkit.") ||
      identifier.hasPrefix("org.webkit.") ||
      identifier == "org.chromium.web-custom-data" ||
      identifier == "com.apple.uikit.pboardtype.automatic"
  }
}

#if canImport(UIKit)
import UIKit

/// The production iOS file reader. Plain/rich text and browser metadata never
/// enter loadFileRepresentation; the caller can fall back to normal text paste.
enum NavoClipboardFiles {
  static func read(
    from pasteboard: UIPasteboard = .general,
    completion: @escaping ([[String]]) -> Void,
    failure: ((Error) -> Void)? = nil
  ) {
    // Type probes don't materialize cross-process payloads or request paste
    // permission. Text must never acquire itemProviders just to fall through.
    let hasStrings = pasteboard.hasStrings
    let hasFiles = (0..<pasteboard.numberOfItems).contains { index in
      NavoClipboardFilePolicy.representation(
        types: pasteboard.types(forItemSet: IndexSet(integer: index))?.flatMap { $0 } ?? [],
        hasStrings: hasStrings
      ) != .none
    }
    guard hasFiles else { completion([]); return }
    let fileManager = FileManager.default
    let tempDir = fileManager.temporaryDirectory
    let group = DispatchGroup()
    let entriesQueue = DispatchQueue(label: "navo.clipboard.files.paths")
    var entries: [(Int, [String])] = []
    var failed = false

    func mimeForExtension(_ ext: String) -> String? {
      guard !ext.isEmpty else { return nil }
      return UTType(filenameExtension: ext)?.preferredMIMEType
    }

    func copyToTemp(_ src: URL, _ mimeHint: String?, _ index: Int) {
      guard src.isFileURL else { return }
      let access = src.startAccessingSecurityScopedResource()
      defer { if access { src.stopAccessingSecurityScopedResource() } }
      let ext = src.pathExtension.isEmpty ? "bin" : src.pathExtension
      let base = src.deletingPathExtension().lastPathComponent
      let safeBase = base.isEmpty ? "paste" : base.replacingOccurrences(of: "/", with: "_")
      let dest = tempDir.appendingPathComponent("\(safeBase)-\(UUID().uuidString).\(ext)")
      do {
        try fileManager.copyItem(at: src, to: dest)
        let mime = mimeHint ?? mimeForExtension(ext)
        entriesQueue.sync { entries.append((index, [dest.path, mime ?? "", "owned"])) }
      } catch {
        entriesQueue.sync { failed = true }
      }
    }

    for (index, provider) in pasteboard.itemProviders.enumerated() {
      switch NavoClipboardFilePolicy.representation(
        types: provider.registeredTypeIdentifiers, hasStrings: hasStrings
      ) {
      case .none:
        continue
      case .fileURL(let type):
        group.enter()
        // File URLs can be encoded as a UIKit property list. Request those
        // bytes asynchronously rather than synchronously reading pasteboard
        // contents on the platform thread (which may wait for another app).
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
          if let src = NavoClipboardFilePolicy.localFileURL(from: data) {
            copyToTemp(src, mimeForExtension(src.pathExtension), index)
            group.leave()
          } else {
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
              defer { group.leave() }
              guard error == nil,
                let src = NavoClipboardFilePolicy.localFileURL(from: item) else { entriesQueue.sync { failed = true }; return }
              copyToTemp(src, mimeForExtension(src.pathExtension), index)
            }
          }
        }
      case .file(let type):
        guard provider.hasItemConformingToTypeIdentifier(type) else { continue }
        group.enter()
        provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
          defer { group.leave() }
          guard let url, error == nil else { entriesQueue.sync { failed = true }; return }
          copyToTemp(url, UTType(type)?.preferredMIMEType, index)
        }
      }
    }
    group.notify(queue: .main) {
      let snapshot = entriesQueue.sync { (failed, entries.sorted { $0.0 < $1.0 }.map { $0.1 }) }
      if snapshot.0 {
        for entry in snapshot.1 { if let path = entry.first { try? fileManager.removeItem(atPath: path) } }
        if let failure { failure(NSError(domain: "NavoClipboard", code: 1, userInfo: nil)) }
        else { completion([]) }
      } else { completion(snapshot.1) }
    }
  }
}

/// Asynchronous image transfer preserves the original encoded bytes (including
/// GIF animation). Only an object-only provider needs bitmap re-encoding.
enum NavoClipboardImages {
  static func read(
    from pasteboard: UIPasteboard = .general,
    completion: @escaping (Data?, String?) -> Void
  ) {
    guard pasteboard.hasImages else { completion(nil, nil); return }
    read(providers: pasteboard.itemProviders, completion: completion)
  }

  static func read(
    providers: [NSItemProvider], completion: @escaping (Data?, String?) -> Void
  ) {
    let preferred = ["com.compuserve.gif", "public.png", "public.jpeg"]
    for provider in providers {
      let types = provider.registeredTypeIdentifiers
      if let type = preferred.first(where: { types.contains($0) }) ??
        types.first(where: { UTType($0)?.conforms(to: .image) == true }) {
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
          if let data, !data.isEmpty {
            DispatchQueue.main.async { completion(data, UTType(type)?.preferredMIMEType ?? "image/png") }
          } else {
            loadObject(provider, completion: completion)
          }
        }
        return
      }
    }
    if let provider = providers.first(where: { $0.canLoadObject(ofClass: UIImage.self) }) {
      loadObject(provider, completion: completion)
    } else { completion(nil, nil) }
  }

  private static func loadObject(
    _ provider: NSItemProvider, completion: @escaping (Data?, String?) -> Void
  ) {
    guard provider.canLoadObject(ofClass: UIImage.self) else {
      DispatchQueue.main.async { completion(nil, nil) }
      return
    }
    provider.loadObject(ofClass: UIImage.self) { object, _ in
      // Providers choose the callback queue; explicitly move encoding off main.
      DispatchQueue.global(qos: .userInitiated).async {
        let data = (object as? UIImage)?.pngData()
        DispatchQueue.main.async { completion(data, data == nil ? nil : "image/png") }
      }
    }
  }
}

enum NavoClipboardText {
  static func read(
    from pasteboard: UIPasteboard = .general,
    completion: @escaping (String?) -> Void
  ) {
    guard pasteboard.hasStrings else { completion(nil); return }
    read(providers: pasteboard.itemProviders, completion: completion)
  }

  static func read(providers: [NSItemProvider], completion: @escaping (String?) -> Void) {
    // Notes and other rich-text sources can vend a plain-text representation
    // without supporting an NSString object. Use the same authorized provider.
    guard let provider = providers.first(where: {
      $0.canLoadObject(ofClass: NSString.self) ||
        $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
    }) else { completion(nil); return }
    func readPlainText() {
      guard let type = provider.registeredTypeIdentifiers.first(where: {
        UTType($0)?.conforms(to: .plainText) == true
      }) else { completion(nil); return }
      provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
        let encoding: String.Encoding = type == UTType.utf16PlainText.identifier ? .utf16 : .utf8
        let text = data.flatMap { String(data: $0, encoding: encoding) }
        DispatchQueue.main.async { completion(text) }
      }
    }
    guard provider.canLoadObject(ofClass: NSString.self) else { readPlainText(); return }
    provider.loadObject(ofClass: NSString.self) { object, _ in
      DispatchQueue.main.async {
        if let text = object as? String, !text.isEmpty { completion(text) }
        else { readPlainText() }
      }
    }
  }
}

#endif
