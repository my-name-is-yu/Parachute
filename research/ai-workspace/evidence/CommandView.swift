import AppKit

func record(_ values: [String: Any]) {
    var row = values
    row["t"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    row["appActive"] = NSApp.isActive
    row["key"] = NSApp.keyWindow?.windowNumber ?? -1
    row["front"] = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
    let data = try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

final class CommandView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { report("down", event) }
    override func mouseUp(with event: NSEvent) { report("up", event) }

    private func report(_ kind: String, _ event: NSEvent) {
        record(["kind": kind, "command": event.modifierFlags.contains(.command),
                "clickCount": event.clickCount, "targetKey": window?.isKeyWindow ?? false])
    }
}

final class CommandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
guard let physical = NSScreen.screens.first, let virtual = NSScreen.screens.dropFirst().first else { exit(2) }
let cross = CommandLine.arguments.contains("--cross")
let frame = CGRect(x: 55, y: 100, width: 440, height: 260)
let target: NSWindow = cross
    ? CommandPanel(contentRect: frame, styleMask: [.titled, .nonactivatingPanel],
                   backing: .buffered, defer: false, screen: virtual)
    : NSWindow(contentRect: frame, styleMask: [.titled, .closable],
               backing: .buffered, defer: false, screen: virtual)
target.title = "Parachute Command B"
target.contentView = CommandView()
target.orderFrontRegardless()

let human = NSWindow(contentRect: CGRect(x: 80, y: 160, width: 420, height: 200),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false, screen: physical)
human.title = "Parachute Command A"
let editor = NSTextView(frame: CGRect(x: 40, y: 50, width: 340, height: 100))
human.contentView?.addSubview(editor)
if !cross {
    app.activate(ignoringOtherApps: true)
    human.makeKeyAndOrderFront(nil)
    human.makeFirstResponder(editor)
}
record(["kind": "ready", "a": human.windowNumber, "b": target.windowNumber,
        "pid": getpid(), "targetCanBecomeKey": target.canBecomeKey])
let observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                      object: target, queue: nil) { _ in
    record(["kind": "b-key"])
}
let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    if !cross {
        record(["kind": "editor", "marked": editor.hasMarkedText(), "text": editor.string,
                "firstResponder": human.firstResponder === editor])
    }
}
withExtendedLifetime((target, human, observer, timer)) { app.run() }
