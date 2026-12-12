import Foundation
import UniformTypeIdentifiers

@main
enum ClipboardPolicyTests {
  static func main() {
    var checked = 0
    func check(_ types: [String], strings: Bool = true,
               expected: NavoClipboardFileRepresentation = .none) {
      let actual = NavoClipboardFilePolicy.representation(types: types, hasStrings: strings)
      precondition(actual == expected, "Unexpected classification for \(types): \(actual)")
      checked += 1
    }
    check(["public.utf8-plain-text"])
    check(["public.utf16-plain-text"])
    check(["public.html", "public.utf8-plain-text", "public.data"])
    check(["public.utf8-plain-text", "com.apple.WebKit.custom-pasteboard-data"])
    check(["public.rtf", "public.data"])
    check(["com.apple.flat-rtfd", "public.data"])
    check(["com.apple.webarchive", "public.data"])
    check(["org.chromium.web-custom-data", "public.data"])
    check(["com.apple.WebKit.custom-pasteboard-data"], strings: false)
    check(["public.url", "public.data"])
    check(["public.data"])
    check(["public.utf8-plain-text", "public.file-url"], expected: .fileURL("public.file-url"))
    check(["public.url", "public.file-url"], expected: .fileURL("public.file-url"))
    check(["public.data", "com.adobe.pdf"], strings: false, expected: .file("com.adobe.pdf"))
    check(["public.data", "com.adobe.pdf"], expected: .file("com.adobe.pdf"))
    check(["public.png", "public.data"], strings: false)
    check(["com.compuserve.gif", "public.url"], strings: false)
    check(["public.data"], strings: false, expected: .file("public.data"))
    check([], strings: false)
    let fileURL = URL(fileURLWithPath: "/tmp/example.txt")
    precondition(NavoClipboardFilePolicy.localFileURL(from: fileURL) == fileURL)
    precondition(NavoClipboardFilePolicy.localFileURL(from: Data(fileURL.absoluteString.utf8)) == fileURL)
    precondition(NavoClipboardFilePolicy.localFileURL(from: fileURL.absoluteString) == fileURL)
    precondition(NavoClipboardFilePolicy.localFileURL(from: "https://example.test/file.txt") == nil)
    let archived = try! NSKeyedArchiver.archivedData(withRootObject: fileURL as NSURL, requiringSecureCoding: true)
    precondition(NavoClipboardFilePolicy.localFileURL(from: archived) == fileURL)
    let webArchive = try! NSKeyedArchiver.archivedData(withRootObject: NSURL(string: "https://example.test/file.txt")!, requiringSecureCoding: true)
    precondition(NavoClipboardFilePolicy.localFileURL(from: webArchive) == nil)
    let urlPlist = try! PropertyListSerialization.data(fromPropertyList: fileURL.absoluteString, format: .binary, options: 0)
    precondition(NavoClipboardFilePolicy.localFileURL(from: urlPlist) == fileURL)
    let urlTuple = try! PropertyListSerialization.data(fromPropertyList: [fileURL.absoluteString, "", [:]] as [Any], format: .binary, options: 0)
    precondition(NavoClipboardFilePolicy.localFileURL(from: urlTuple) == fileURL)
    checked += 8
    print("iOS clipboard classification passed: \(checked) cases")
  }
}
