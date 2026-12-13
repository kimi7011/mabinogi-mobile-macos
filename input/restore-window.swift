import AppKit

// Bind by the isolated executable's mapped file and then by the nonce title.
// Never identify a target by process basename, game title or foreground state.
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("AX fixture: \(reason)\n".utf8))
    exit(1)
}
let args = CommandLine.arguments
guard args.count == 4, args[3].hasPrefix("Restore fixture ") else { fail("invalid arguments") }
let drive = args[1], executable = args[2], title = args[3]
guard FileManager.default.fileExists(atPath: drive + "/restore.marker"),
      executable.hasPrefix(drive + "/Nexon/Library/MabinogiMobile_TW/appdata/"),
      AXIsProcessTrusted() else { fail("fixture marker or Accessibility unavailable") }
func waitFor(_ label: String, _ satisfied: () -> Bool) {
    for _ in 0..<400 {
        if satisfied() { return }
        Thread.sleep(forTimeInterval: 0.1)
    }
    fail("timeout during \(label)")
}
func mappedPIDs() -> [pid_t] {
    var owners = [pid_t](repeating: 0, count: 16)
    let bytes = owners.withUnsafeMutableBytes { buf in
        proc_listpidspath(UInt32(PROC_UID_ONLY), getuid(), executable,
                         UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), buf.baseAddress, Int32(buf.count))
    }
    let n = Int(bytes) / MemoryLayout<pid_t>.stride
    guard n > 0, n < owners.count else { return [] }
    return owners.prefix(n).filter { $0 > 1 }
}
func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
}
func phase(_ round: Int, _ name: String) {
    waitFor(name) { FileManager.default.fileExists(atPath: "\(drive)/restore.\(round).\(name)") }
}
func matchingWindow(_ pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    let windows = (value(app, "AXWindows") as? [AXUIElement] ?? []).filter {
        value($0, "AXTitle") as? String == title
    }
    return windows.count == 1 ? windows[0] : nil
}
// The bottle's wineserver can also hold a reference to the image.
phase(1, "ready")
let candidates = mappedPIDs().filter { matchingWindow($0) != nil }
guard candidates.count == 1, let pid = candidates.first else { fail("no unique fixture process with expected title") }
func change(_ window: AXUIElement, minimized: Bool) {
    var actual: pid_t = 0
    guard AXUIElementGetPid(window, &actual) == .success, actual == pid,
          value(window, "AXTitle") as? String == title,
          value(window, "AXMinimized") as? Bool == !minimized, mappedPIDs().contains(pid) else {
        fail("fixture identity or window state changed")
    }
    let status = AXUIElementSetAttributeValue(window, "AXMinimized" as CFString,
                                             minimized ? kCFBooleanTrue : kCFBooleanFalse)
    if status != .success { fail("AXMinimized \(minimized) returned \(status.rawValue)") }
}
for round in 1...3 {
    phase(round, "ready")
    waitFor("unique window") { matchingWindow(pid) != nil }
    guard let window = matchingWindow(pid) else { fail("no fixture window") }
    change(window, minimized: true)
    phase(round, "minimized")
    change(matchingWindow(pid) ?? window, minimized: false)
}
