import AppKit

@MainActor
final class LabWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if [.keyDown, .leftMouseDown, .leftMouseUp, .scrollWheel, .mouseMoved].contains(event.type) {
            emit("receive", [
                "role": title, "event": event.type.rawValue,
                "tag": event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0,
            ])
        }
        super.sendEvent(event)
    }
}

@MainActor
final class FlippedDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class Pane: NSObject, NSTextFieldDelegate {
    let window: LabWindow
    let entry = NSTextField()
    let clock = NSTextField(labelWithString: "")
    let scroll = NSScrollView(frame: NSRect(x: 20, y: 18, width: 350, height: 150))
    let button = NSButton()
    var clicks = 0
    var lastState = ""

    init(role: String, frame: NSRect) {
        window = LabWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable],
                           backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.title = role
        guard let content = window.contentView else { return }
        entry.frame = NSRect(x: 20, y: 212, width: 350, height: 24)
        entry.usesSingleLineMode = true
        entry.delegate = self
        entry.setAccessibilityLabel("Test input")
        button.frame = NSRect(x: 20, y: 177, width: 120, height: 28)
        button.title = "Click target"
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(clicked)
        clock.frame = NSRect(x: 152, y: 179, width: 218, height: 22)
        let document = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        for i in 0..<25 {
            let row = NSTextField(labelWithString: "Scroll target row \(i)")
            row.frame = NSRect(x: 5, y: 16 + i * 38, width: 280, height: 24)
            document.addSubview(row)
        }
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy
        for view in [entry, button, clock, scroll] { content.addSubview(view) }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(entry)
        reportGeometry()
        snapshot()
    }

    private func reportGeometry() {
        let screenHeight = CGDisplayBounds(CGMainDisplayID()).height
        func cgPoint(_ view: NSView) -> [Double] {
            let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
            return [bounds.midX, screenHeight - bounds.midY]
        }
        let frame = window.frame
        emit("ready", [
            "role": window.title, "wid": window.windowNumber, "button": cgPoint(button),
            "scroll": cgPoint(scroll), "entry": cgPoint(entry), "clock": cgPoint(clock),
            "frame": [frame.minX, screenHeight - frame.maxY, frame.width, frame.height],
        ])
    }

    @objc private func clicked() {
        clicks += 1
        snapshot()
    }

    func controlTextDidChange(_ obj: Notification) { snapshot() }

    func snapshot() {
        let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 100_000_000
        clock.stringValue = "Clock \(elapsed)"
        let editor = entry.currentEditor()
        let value = editor?.string ?? entry.stringValue
        let safeValue = value.allSatisfy { "a0123456789 ".contains($0) } ? value : "<non-test input>"
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "-"
        let state: [String: Any] = [
            "role": window.title, "key": window.isKeyWindow, "appKey": NSApp.keyWindow?.title ?? "-",
            "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1,
            "responder": responder, "editing": editor != nil && window.firstResponder === editor,
            "clicks": clicks, "scroll": scroll.contentView.bounds.minY, "value": safeValue,
        ]
        let signature = state.keys.sorted().map { String(describing: state[$0] ?? "") }.joined(separator: "|")
        guard signature != lastState else { return }
        lastState = signature
        emit("ui", state)
    }
}

@main
@MainActor
struct Fixture {
    static func main() {
        guard CommandLine.arguments.count == 2,
              let frame = NSScreen.screens.first?.visibleFrame, frame.width >= 820, frame.height >= 360 else {
            emit("fixture-unavailable", ["reason": "requires display 820x360 or larger"])
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        app.activate(ignoringOtherApps: true)
        let roles = CommandLine.arguments[1] == "same" ? ["B", "A"] : [CommandLine.arguments[1]]
        let panes = roles.map { role in
            let position = NSRect(x: frame.minX + (role == "A" ? 16 : 422),
                                  y: frame.midY - 120, width: 390, height: 250)
            return Pane(role: role, frame: role == "Cover" ? position.insetBy(dx: -35, dy: -35) : position)
        }
        let timer = Timer(timeInterval: 0.005, repeats: true) { _ in
            MainActor.assumeIsolated { panes.forEach { $0.snapshot() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        withExtendedLifetime(panes) { app.run() }
    }
}
