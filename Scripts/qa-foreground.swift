import AppKit
import CoreGraphics

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { exit(1) }

let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
let visible = windows.contains { window in
    (window[kCGWindowOwnerPID as String] as? Int32) == pid &&
    (window[kCGWindowLayer as String] as? Int) == 0
}
exit(visible ? 0 : 1)
