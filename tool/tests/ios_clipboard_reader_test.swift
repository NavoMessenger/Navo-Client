// Compile with the production reader into a small iOS Simulator app. Uses a
// private pasteboard, never the user's general clipboard or a Telegram account.
import UIKit

@main
struct ClipboardRegressionMain {
  static func main() {
    _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil,
                          NSStringFromClass(ClipboardRegressionDelegate.self))
  }
}

final class ClipboardRegressionDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  private let board = UIPasteboard.withUniqueName()
  private let text = "网页复制的文字：示例 abc 123"
  private let png = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
  private var index = 0
  private var source: URL!

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = UIViewController()
    window?.makeKeyAndVisible()
    source = FileManager.default.temporaryDirectory.appendingPathComponent("real-document.txt")
    try! Data("file contents".utf8).write(to: source)
    DispatchQueue.main.async { self.next() }
    return true
  }

  private func next() {
    let name: String
    switch index {
    case 0:
      name = "web text with HTML and 38-byte WebKit metadata"
      board.items = [["public.utf8-plain-text": text,
                      "public.html": Data("<p>example</p>".utf8),
                      "com.apple.WebKit.custom-pasteboard-data": Data(repeating: 7, count: 38)]]
    case 1:
      name = "text with a separate opaque data provider"
      board.items = [["public.utf8-plain-text": text], ["public.data": Data(repeating: 7, count: 38)]]
    case 2:
      name = "RTF and UTF-16 text"
      board.items = [["public.utf16-plain-text": text.data(using: .utf16)!,
                      "public.rtf": Data("{\\rtf1 example}".utf8)]]
    case 3:
      name = "web URL remains text"
      board.items = [["public.url": URL(string: "https://example.test/article")!,
                      "public.utf8-plain-text": "https://example.test/article"]]
    case 4:
      name = "real TXT file with a textual filename"
      let provider = NSItemProvider(item: source as NSURL, typeIdentifier: "public.file-url")
      provider.registerDataRepresentation(forTypeIdentifier: "public.utf8-plain-text", visibility: .all) { done in
        done(Data("real-document.txt".utf8), nil)
        return nil
      }
      board.itemProviders = [provider]
    case 5:
      name = "PNG stays on the image path"
      board.items = [["public.png": png]]
    case 6:
      name = "genuine PDF data remains a file"
      board.items = [["public.data": Data("%PDF-1.4 fixture".utf8),
                      "com.adobe.pdf": Data("%PDF-1.4 fixture".utf8)]]
    case 7:
      name = "opaque image bytes remain available for Dart header sniffing"
      board.items = [["public.data": png]]
    case 8:
      // A slow source application must not stall UIKit while transferring an
      // image. Preserve encoded GIF bytes, and deliver exactly once on main.
      let provider = NSItemProvider()
      let bytes = Data("GIF89a fixture".utf8)
      provider.registerDataRepresentation(forTypeIdentifier: "com.compuserve.gif", visibility: .all) { done in
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { done(bytes, nil) }
        return nil
      }
      var heartbeat = false
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { heartbeat = true }
      NavoClipboardImages.read(providers: [provider]) { data, mime in
        precondition(Thread.isMainThread)
        precondition(heartbeat, "Slow image provider blocked the main queue")
        precondition(data == bytes && mime == "image/gif")
        print("PASS: slow image provider leaves main queue responsive, preserves GIF bytes")
        self.index += 1
        self.next()
      }
      return
    case 9:
      board.items = [["public.utf8-plain-text": text]]
      NavoClipboardImages.read(from: board) { data, mime in
        precondition(data == nil && mime == nil)
        print("PASS: image read skips a text-only pasteboard")
        self.index += 1
        self.next()
      }
      return
    case 10:
      board.items = [["public.utf8-plain-text": text,
                      "public.html": Data("<p>example</p>".utf8)]]
      NavoClipboardText.read(from: board) { value in
        precondition(Thread.isMainThread && value == self.text)
        print("PASS: async text reader preserves Unicode text from a rich pasteboard")
        self.index += 1
        self.next()
      }
      return
    case 11:
      let provider = NSItemProvider()
      provider.registerDataRepresentation(forTypeIdentifier: "public.utf8-plain-text", visibility: .all) { done in
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { done(Data(self.text.utf8), nil) }
        return nil
      }
      var heartbeat = false
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { heartbeat = true }
      NavoClipboardText.read(providers: [provider]) { value in
        precondition(Thread.isMainThread && heartbeat && value == self.text)
        print("PASS: slow text provider leaves main queue responsive")
        self.index += 1
        self.next()
      }
      return
    default:
      UIPasteboard.remove(withName: board.name)
      try? FileManager.default.removeItem(at: source)
      print("iOS Simulator clipboard reader passed: \(index) cases")
      fflush(stdout)
      exit(0)
    }
    let current = index
    NavoClipboardFiles.read(from: board) { entries in
      if current < 4 || current == 5 {
        precondition(entries.isEmpty, "Text/image unexpectedly became a file: \(name)")
      } else {
        precondition(entries.count == 1, "Expected one genuine file: \(name)")
        let data = try! Data(contentsOf: URL(fileURLWithPath: entries[0][0]))
        let expected = current == 4 ? Data("file contents".utf8) :
          (current == 6 ? Data("%PDF-1.4 fixture".utf8) : self.png)
        precondition(data == expected, "Copied wrong representation: \(name)")
        if current == 4 { precondition(entries[0][1] == "text/plain") }
        if current == 6 { precondition(entries[0][1] == "application/pdf") }
        try? FileManager.default.removeItem(atPath: entries[0][0])
      }
      if current == 0 || current == 1 { precondition(self.board.string == self.text) }
      if current == 5 { precondition(self.board.data(forPasteboardType: "public.png") == self.png) }
      print("PASS: \(name)")
      fflush(stdout)
      self.index += 1
      self.next()
    }
  }
}
