import AppKit

// Only a known fixture in the fresh Chrome process is eligible. Never log AX text.
func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
    return value
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element,"AXChildren") as? [AXUIElement] ?? []
}
func search(_ element: AXUIElement, role: String, depth: Int = 15) -> [AXUIElement] {
    if attribute(element,"AXRole") as? String == role { return [element] }
    if depth == 0 { return [] }
    return children(element).flatMap { search($0,role:role,depth:depth-1) }
}

let base = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let expected = base.appendingPathComponent("fixture.html")
let pid = Int32(try String(contentsOfFile:".work/chrome.pid",encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines))!
guard AXIsProcessTrusted(), let chrome = NSRunningApplication(processIdentifier:pid),
      chrome.bundleIdentifier == "com.google.Chrome" else { print("no access"); exit(1) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app,1)
func button(_ n:Int) -> AXUIElement? {
    guard !chrome.isTerminated, let windows = attribute(app,"AXWindows") as? [AXUIElement],
          windows.count == 1 else { return nil }
    let pages = search(windows[0],role:"AXWebArea")
    guard pages.count == 1, let url = attribute(pages[0],"AXURL") as? URL,
          url.standardizedFileURL == expected.standardizedFileURL else { return nil }
    let buttons = search(pages[0],role:"AXButton")
    guard buttons.count == 1, attribute(buttons[0],"AXTitle") as? String == "Orchid \(n)" else { return nil }
    return buttons[0]
}
func frontmost() -> Bool? {
    attribute(app,"AXFrontmost") as? Bool
}
func record(_ event:String, _ n:Int) {
    print(Int(ProcessInfo.processInfo.systemUptime*1000),event,n,"frontmost",frontmost().map(String.init) ?? "unknown")
    fflush(stdout)
}
func publish(_ n:Int) throws {
    try String(n).write(toFile:".work/count",atomically:true,encoding:.utf8)
    record("read",n)
}
guard button(0) != nil else { print("fixture unavailable"); exit(2) }
try publish(0)
for n in 0..<2 {
    let deadline = Date().addingTimeInterval(240)
    while !FileManager.default.fileExists(atPath:".work/press-\(n)") {
        guard deadline.timeIntervalSinceNow > 0, !chrome.isTerminated else { exit(3) }
        RunLoop.current.run(until:Date().addingTimeInterval(0.05))
    }
    guard let target = button(n), frontmost() == false else { record("reject",n); exit(4) }
    record("press",n)
    guard AXUIElementPerformAction(target,"AXPress" as CFString) == .success else { exit(5) }
    for _ in 0..<30 {
        if button(n+1) != nil { break }
        RunLoop.current.run(until:Date().addingTimeInterval(0.05))
    }
    guard button(n+1) != nil else { exit(6) }
    try publish(n+1)
}
