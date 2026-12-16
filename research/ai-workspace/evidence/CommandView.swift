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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        let accepts = !CommandLine.arguments.contains("--reject-first")
        record(["kind": "first-mouse", "accepts": accepts])
        return accepts
    }

    override func mouseDown(with event: NSEvent) { report("down", event) }
    override func mouseUp(with event: NSEvent) { report("up", event) }
    override func mouseMoved(with event: NSEvent) { report("move", event) }
    override func mouseDragged(with event: NSEvent) { report("drag", event) }

    private func report(_ kind: String, _ event: NSEvent) {
        record(["kind": kind, "command": event.modifierFlags.contains(.command),
                "clickCount": kind == "move" ? 0 : event.clickCount,
                "eventNumber": kind == "move" ? 0 : event.eventNumber,
                "button": kind == "move" ? 0 : event.buttonNumber, "pressure": kind == "move" ? 0 : event.pressure,
                "pressed": NSEvent.pressedMouseButtons,
                "hidLeft": CGEventSource.buttonState(.hidSystemState, button: .left),
                "sessionLeft": CGEventSource.buttonState(.combinedSessionState, button: .left),
                "targetKey": window?.isKeyWindow ?? false, "window": event.windowNumber,
                "point": [event.locationInWindow.x, event.locationInWindow.y]])
    }
}

final class CommandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CommandWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged].contains(event.type) {
            record(["kind": "window-event", "type": event.type.rawValue, "window": event.windowNumber])
        }
        super.sendEvent(event)
    }

    override func becomeKey() {
        record(["kind": "become-key", "stack": Array(Thread.callStackSymbols.prefix(12))])
        super.becomeKey()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
let virtualScreen = CommandLine.arguments.contains("--workspace")
    ? NSScreen.screens.first(where: { $0.localizedName == "Parachute Virtual Windows" })
    : NSScreen.screens.dropFirst().first
guard let physical = NSScreen.screens.first, let virtual = virtualScreen else { exit(2) }
let panel = CommandLine.arguments.contains("--cross")
let cross = panel || CommandLine.arguments.contains("--cross-regular")
let frame = CGRect(x: 55, y: 100, width: 440, height: 260)
let target: NSWindow = panel
    ? CommandPanel(contentRect: frame, styleMask: [.titled, .nonactivatingPanel],
                   backing: .buffered, defer: false, screen: virtual)
    : CommandWindow(contentRect: frame, styleMask: [.titled, .closable],
               backing: .buffered, defer: false, screen: virtual)
target.title = "Parachute Command B"
target.contentView = CommandView()
target.acceptsMouseMovedEvents = true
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
