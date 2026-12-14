// Print the CGWindowID of the Connect IQ simulator window (for screencapture -l).
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]
for w in list {
    let name = w[kCGWindowName as String] as? String ?? ""
    if name.hasPrefix("CIQ Simulator") {
        print(w[kCGWindowNumber as String]!)
        break
    }
}
