import AppKit

private final class RelayHumanWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class RelayHumanView: NSView {
    var held: CGPoint?
    var paths: [[CGPoint]] = []
    var text = ""
    var hovered = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: CGRect) {
        NSColor(calibratedWhite: 0.20, alpha: 1).setFill()
        dirtyRect.fill()
        NSColor.systemMint.setStroke()
        for points in paths {
            guard let first = points.first else { continue }
            let path = NSBezierPath()
            path.move(to: first)
            points.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = 3
            path.stroke()
        }
        (("Human drag fixture  " + text) as NSString).draw(at: CGPoint(x: 20, y: 20),
            withAttributes: [.foregroundColor: hovered ? NSColor.systemMint : NSColor.white,
                             .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .regular)])
    }

    private func receipt(_ event: NSEvent, phase: String) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        relayLog("human-receipt", ["phase": phase, "x": point.x, "y": point.y,
                                   "held": NSEvent.pressedMouseButtons & 1 != 0])
        return point
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true; needsDisplay = true; _ = receipt(event, phase: "enter")
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false; needsDisplay = true; _ = receipt(event, phase: "exit")
    }
    override func mouseMoved(with event: NSEvent) { _ = receipt(event, phase: "hover") }
    override func mouseDown(with event: NSEvent) { paths.append([receipt(event, phase: "down")]); needsDisplay = true }
    override func mouseDragged(with event: NSEvent) {
        let point = receipt(event, phase: "move")
        if !paths.isEmpty { paths[paths.count - 1].append(point) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) { _ = receipt(event, phase: "up") }
    override func keyDown(with event: NSEvent) {
        let characters = event.characters ?? ""
        text += characters
        relayLog("human-text", ["characters": characters, "value": text])
        needsDisplay = true
    }
}

@MainActor
func runRelayHuman(_ args: [String]) {
    guard args.count == 5, let pid = pid_t(args[0]), let wid = CGWindowID(args[1]),
          let window = windowBounds(Target(pid: pid, windowID: wid)),
          let width = Double(args[2]), let height = Double(args[3]), width >= window.width, height >= window.height,
          let strip = Double(args[4]), strip >= 0, strip <= width / 4,
          let display = NSScreen.main?.frame, CGPreflightPostEventAccess() else { exit(64) }
    let box = NSRect(x: window.minX, y: display.maxY - window.minY - height, width: width - strip, height: height)
    let owned = RelayHumanWindow(contentRect: box, styleMask: [.borderless], backing: .buffered, defer: false)
    owned.title = "Owned concurrent canvas"
    owned.level = .floating
    owned.acceptsMouseMovedEvents = true
    let view = RelayHumanView(frame: CGRect(origin: .zero, size: box.size))
    view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways,
                                                             .mouseMoved, .mouseEnteredAndExited], owner: view))
    owned.contentView = view
    NSApp.setActivationPolicy(.regular)
    owned.makeKeyAndOrderFront(nil)
    owned.makeFirstResponder(view)
    NSApp.activate(ignoringOtherApps: true)
    let handle: @MainActor @Sendable (RelayInput) -> Void = { input in
        guard let source = CGEventSource(stateID: .hidSystemState),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
              owned.isKeyWindow, owned.firstResponder === view else { relayLog("human-refused"); return }
        if input.phase == "text" {
            for (code, character) in [(0, "a"), (11, "b"), (8, "c"), (2, "d")] {
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
                    let units = Array(character.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event.post(tap: .cghidEventTap)
                }
            }
            relayLog("human-text-post", ["value": "abcd"])
            return
        }
        guard view.bounds.contains(input.point) else { relayLog("human-refused"); return }
        let global = CGPoint(x: box.minX + input.x, y: display.maxY - box.maxY + input.y)
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
        let top = rows.first { row in
            guard let layer = row[kCGWindowLayer as String] as? Int,
                  layer == 0 || layer == Int(owned.level.rawValue) else { return false }
            guard let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return false }
            return bounds.contains(global)
        }
        guard top?[kCGWindowNumber as String] as? Int == owned.windowNumber else {
            relayLog("human-refused", ["phase": input.phase, "top": top?[kCGWindowNumber as String] ?? -1])
            return
        }
        let kind: CGEventType
        switch (input.phase, view.held) {
        case ("hover", nil): kind = .mouseMoved
        case ("down", nil) where !CGEventSource.buttonState(.combinedSessionState, button: .left): kind = .leftMouseDown
        case ("move", .some): kind = .leftMouseDragged
        case ("up", .some): kind = .leftMouseUp
        default: relayLog("human-refused"); return
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: global,
                                  mouseButton: .left) else { return }
        if kind == .leftMouseUp { view.held = nil }
        else if kind != .mouseMoved { view.held = global }
        event.post(tap: .cghidEventTap)
        relayLog("human-post", ["phase": input.phase, "x": input.x, "y": input.y])
    }
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
        MainActor.assumeIsolated {
            relayLog("human-ready", ["pid": getpid(), "window": owned.windowNumber, "level": owned.level.rawValue, "x": box.minX,
                                     "y": display.maxY - box.maxY, "width": box.width, "height": box.height])
        }
    }
    DispatchQueue.global().async {
        while let line = readLine() {
            guard let input = try? JSONDecoder().decode(RelayInput.self, from: Data(line.utf8)) else { continue }
            DispatchQueue.main.sync { handle(input) }
        }
        DispatchQueue.main.async {
            if let point = view.held, let source = CGEventSource(stateID: .hidSystemState),
               let event = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point,
                                   mouseButton: .left) {
                event.post(tap: .cghidEventTap)
            }
            NSApp.terminate(nil)
        }
    }
    withExtendedLifetime(owned) { NSApp.run() }
}
