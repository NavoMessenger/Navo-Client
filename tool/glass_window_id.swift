import Foundation
import CoreGraphics
let owner = Int(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
if let window = windows.first(where: { ($0[kCGWindowOwnerPID as String] as? Int) == owner && ($0[kCGWindowLayer as String] as? Int) == 0 }) {
 print(window[kCGWindowNumber as String]!)
}
