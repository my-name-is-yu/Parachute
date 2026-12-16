import AppKit

func emit(_ row: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
          let line = String(data: data, encoding: .utf8) else { return }
    print(line)
    fflush(stdout)
}

func xy(_ point: CGPoint) -> [CGFloat] { [point.x, point.y] }

func warpControl(in bounds: CGRect) {
    guard NSApp.isActive, NSEvent.pressedMouseButtons == 0,
          let original = CGEvent(source: nil)?.location, bounds.contains(original) else { exit(4) }
    let target = CGPoint(x: original.x + (original.x + 28 < bounds.maxX ? 24 : -24), y: original.y)
    let disconnect = CGAssociateMouseAndMouseCursorPosition(0)
    let warp = CGWarpMouseCursorPosition(target)
    let sampled = CGEvent(source: nil)?.location ?? .zero
    let query = NSEvent.mouseLocation
    let restore = CGWarpMouseCursorPosition(original)
    let reconnect = CGAssociateMouseAndMouseCursorPosition(1)
    emit(["kind": "warp-control", "disconnect": disconnect.rawValue, "warp": warp.rawValue,
          "restore": restore.rawValue, "reconnect": reconnect.rawValue, "original": xy(original),
          "target": xy(target), "sampled": xy(sampled), "query": xy(query),
          "restored": xy(CGEvent(source: nil)?.location ?? .zero)])
    exit(restore == .success && reconnect == .success ? 0 : 5)
}

final class CursorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CursorView: NSView {
    private var area: NSTrackingArea?
    private var hovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero,
                                  options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                                  owner: self)
        addTrackingArea(next)
        area = next
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard CommandLine.arguments.contains("priority") else { return }
        let half = bounds.divided(atDistance: bounds.width / 2, from: .minXEdge)
        addCursorRect(half.slice, cursor: .iBeam)
        addCursorRect(half.remainder, cursor: .pointingHand)
    }

    private func report(_ kind: String, _ event: NSEvent) {
        var row: [String: Any] = ["kind": kind, "local": xy(event.locationInWindow),
              "query": xy(NSEvent.mouseLocation),
              "global": xy(CGEvent(source: nil)?.location ?? .zero),
              "left": NSEvent.pressedMouseButtons & 1 != 0, "hovered": hovered,
              "active": NSApp.isActive, "key": window?.isKeyWindow ?? false]
        if CommandLine.arguments.contains("priority") { row.merge(priorityFields()) { $1 } }
        emit(row)
    }

    private func priorityFields() -> [String: Any] {
        let image = NSCursor.currentSystem?.image.tiffRepresentation
        let shapes: [(String, NSCursor)] = [("arrow", .arrow), ("ibeam", .iBeam), ("hand", .pointingHand)]
        return ["t": clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
                "shape": shapes.first { $0.1.image.tiffRepresentation == image }?.0 ?? "unknown"]
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; report("enter", event) }
    override func mouseExited(with event: NSEvent) { hovered = false; report("exit", event) }
    override func mouseMoved(with event: NSEvent) { report("move", event) }
    override func mouseDragged(with event: NSEvent) { report("drag", event) }
    override func mouseUp(with event: NSEvent) { report("up", event) }
    override func scrollWheel(with event: NSEvent) { report("scroll", event) }

    override func mouseDown(with event: NSEvent) {
        report("down", event)
        guard CommandLine.arguments.contains("track"), let window else { return }
        let deadline = Date(timeIntervalSinceNow: 0.35)
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                          until: deadline, inMode: .eventTracking, dequeue: true) {
            report(next.type == .leftMouseUp ? "tracked-up" : "tracked-drag", next)
            if next.type == .leftMouseUp { return }
        }
        emit(["kind": "tracking-timeout"])
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
guard let primary = NSScreen.screens.first else { exit(2) }
let arguments = CommandLine.arguments
if arguments.contains("control") {
    let window = NSWindow(contentRect: CGRect(x: primary.frame.minX + 80, y: primary.frame.maxY - 380,
                                               width: 450, height: 220),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Parachute Cursor A"
    window.acceptsMouseMovedEvents = true
    window.contentView = CursorView(frame: window.contentView!.bounds)
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    emit(["kind": "ready", "pid": getpid(),
          "frame": [window.frame.minX, primary.frame.maxY - window.frame.maxY,
                    window.frame.width, window.frame.height]])
    if arguments.contains("warp") {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            warpControl(in: CGDisplayBounds(CGMainDisplayID()))
        }
    }
    withExtendedLifetime(window) { app.run() }
} else {
    let screen = arguments.contains("virtual") ? NSScreen.screens.dropFirst().first : primary
    guard let screen else { exit(3) }
    let rect = CGRect(x: screen.frame.maxX - 540, y: screen.frame.maxY - 490, width: 440, height: 320)
    let panel = CursorPanel(contentRect: rect, styleMask: [.titled, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
    panel.setFrameOrigin(rect.origin)
    panel.title = "Parachute Cursor B"
    panel.acceptsMouseMovedEvents = true
    panel.contentView = CursorView(frame: CGRect(origin: .zero, size: rect.size))
    panel.orderFrontRegardless()
    emit(["kind": "ready", "pid": getpid(), "wid": panel.windowNumber,
          "frame": [panel.frame.minX, primary.frame.maxY - panel.frame.maxY,
                    panel.frame.width, panel.frame.height]])
    withExtendedLifetime(panel) { app.run() }
}
