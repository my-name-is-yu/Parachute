import AppKit

private func trace(_ phase: String, _ values: [String: Any] = [:]) {
    let row = values.merging(["phase": phase, "time": ProcessInfo.processInfo.systemUptime]) { old, _ in old }
    if let data = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

private func onDisplay(_ bounds: CGRect, _ id: CGDirectDisplayID) -> Bool {
    CGDisplayIsActive(id) != 0 && CGDisplayBounds(id).contains(bounds)
}

@main
struct KritaFocusProbe {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 8, let pid = pid_t(args[0]),
              let aID = CGWindowID(args[1]), let bID = CGWindowID(args[2]), aID != bID,
              let aDisplay = CGDirectDisplayID(args[3]), let bDisplay = CGDirectDisplayID(args[4]),
              bDisplay != CGMainDisplayID(), let gap = Int(args[5]), [470, 870].contains(gap),
              let app = NSRunningApplication(processIdentifier: pid),
              app.executableURL?.path == "/Applications/Krita.app/Contents/MacOS/krita",
              AXIsProcessTrusted(), CGPreflightPostEventAccess() else { exit(64) }
        let profile = URL(fileURLWithPath: args[6]).standardizedFileURL
        let log = profile.appendingPathComponent("krita.log")
        let ps = Process()
        let pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-p", String(pid), "-o", "command="]
        ps.standardOutput = pipe
        do { try ps.run() } catch { exit(64) }
        let command = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        ps.waitUntilExit()
        guard ps.terminationStatus == 0,
              command == "/Applications/Krita.app/Contents/MacOS/krita --resource-location "
                + profile.appendingPathComponent("resources").path + " "
                + profile.appendingPathComponent("focus-b.ppm").path,
              run(pid, aID, bID, aDisplay, bDisplay, gap, log, args[7]) else { exit(1) }
    }

    @MainActor
    private static func run(_ pid: pid_t, _ aID: CGWindowID, _ bID: CGWindowID,
                            _ aDisplay: CGDirectDisplayID, _ bDisplay: CGDirectDisplayID,
                            _ gap: Int, _ log: URL, _ aTitle: String) -> Bool {
        let a = Target(pid: pid, windowID: aID)
        let b = Target(pid: pid, windowID: bID)
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.16)
        guard let aBounds = windowBounds(a), let bBounds = windowBounds(b),
              !bBounds.intersects(CGDisplayBounds(CGMainDisplayID())), !aBounds.intersects(bBounds),
              aBounds.width >= 850, aBounds.height >= 600, bBounds.width >= 850, bBounds.height >= 600,
              let aWindow = uniqueWindow(a, in: ax), let bWindow = uniqueWindow(b, in: ax),
              let bTitle = read(bWindow, "AXTitle") as? String, bTitle.hasPrefix("focus-b.ppm "),
              let post = controlSky("SLEventPostToPid", ControlSkyPost.self),
              let set = controlSky("SLEventSetIntegerValueField", ControlSkyInteger.self),
              let locate = controlSky("CGEventSetWindowLocation", ControlSkyLocation.self),
              let source = CGEventSource(stateID: .privateState),
              let initialLog = try? Data(contentsOf: log).count,
              let cursor = CGEvent(source: nil)?.location else { return false }
        func identity() -> Bool {
            onDisplay(aBounds, aDisplay) && onDisplay(bBounds, bDisplay)
                && windowBounds(a) == aBounds && windowBounds(b) == bBounds
        }
        func snapshot(_ phase: String) -> Bool {
            let focused = read(ax, "AXFocusedWindow")
            let element = read(ax, "AXFocusedUIElement").flatMap {
                CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
            }
            let window = element.flatMap { read($0, "AXWindow") }
            let focusedRole = element.map(role) ?? ""
            let focusedWindow = focused.map { CFEqual($0, aWindow) ? "A" : CFEqual($0, bWindow) ? "B" : "other" } ?? "unavailable"
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
            trace(phase, ["frontPID": front, "axWindow": focusedWindow, "axRole": focusedRole,
                          "axElementWindow": window.map { CFEqual($0, aWindow) ? "A" : CFEqual($0, bWindow) ? "B" : "other" } ?? "unavailable",
                          "axElementTitle": element.flatMap { read($0, "AXTitle") } as? String ?? "",
                          "axElementDescription": element.flatMap { read($0, "AXDescription") } as? String ?? ""])
            return identity() && front == pid && focusedWindow == "A"
                && !["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(focusedRole)
                && CGEvent(source: nil)?.location == cursor
                && !CGEventSource.buttonState(.combinedSessionState, button: .left)
        }
        let actualATitle = read(aWindow, "AXTitle") as? String ?? ""
        trace("identity", ["stable": identity(), "aTitle": actualATitle, "bTitle": bTitle,
                           "aWindow": aID, "bWindow": bID, "aDisplay": aDisplay, "bDisplay": bDisplay,
                           "cursorInsideB": bBounds.contains(cursor)])
        guard identity(), actualATitle == aTitle, snapshot("baseline") else { return false }
        var previous = CGPoint(x: 270, y: 325)
        var entered = false
        var held: (Target, CGPoint, Bool)?
        let device: Int64 = 0xe6a1
        let uid: Int64 = 0x504352540001
        @discardableResult
        func emit(_ kind: CGEventType, _ target: Target, _ point: CGPoint, pen: Bool, enter: Bool = false) -> Bool {
            guard identity() else { return false }
            let bounds = target.windowID == aID ? aBounds : bBounds
            let global = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
            guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                      mouseCursorPosition: global, mouseButton: .left) else { return false }
            event.type = kind
            event.setIntegerValueField(.eventSourceUserData, value: uid)
            let raw = Unmanaged.passUnretained(event).toOpaque()
            if kind == .tabletProximity {
                event.setIntegerValueField(.tabletProximityEventDeviceID, value: device)
                event.setIntegerValueField(.tabletProximityEventVendorPointerType, value: 2)
                event.setIntegerValueField(.tabletProximityEventVendorUniqueID, value: uid)
                event.setIntegerValueField(.tabletProximityEventPointerType, value: 1)
                event.setIntegerValueField(.tabletProximityEventEnterProximity, value: enter ? 1 : 0)
                locate(raw, point.x, point.y)
                set(raw, 40, Int64(pid))
                for field: UInt32 in [51, 52, 91, 92] { set(raw, field, Int64(target.windowID)) }
                post(pid, raw)
                entered = enter
            } else {
                let pressure = kind == .leftMouseDown || kind == .leftMouseDragged ? (pen ? 0.5 : 1.0) : 0
                event.setDoubleValueField(.mouseEventPressure, value: pressure)
                if pen {
                    set(raw, 7, 1)
                    event.setIntegerValueField(.tabletEventDeviceID, value: device)
                    event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
                }
                controlCoordinate(event, pid: pid, window: target.windowID, location: point,
                                  delta: CGPoint(x: point.x - previous.x, y: point.y - previous.y),
                                  post: post, set: set, setLocation: locate, mouseSubtype: pen ? 1 : 0)
                if kind == .leftMouseDown || kind == .leftMouseDragged { held = (target, point, pen) }
                if kind == .leftMouseUp { held = nil }
            }
            previous = point
            trace("post", ["kind": kind.rawValue, "window": target.windowID, "pen": pen, "enter": enter,
                           "x": point.x, "y": point.y])
            return true
        }
        defer {
            if let (target, point, pen) = held { emit(.leftMouseUp, target, point, pen: pen) }
            if entered { emit(.tabletProximity, b, previous, pen: true) }
        }
        func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
        func tabletCounts() -> (Int, Int) {
            guard let data = try? Data(contentsOf: log) else { return (0, 0) }
            let lines = String(decoding: data.dropFirst(initialLog), as: UTF8.self).split(separator: "\n")
            return (lines.filter { $0.contains("proximity change on tablet 59041:") }.count,
                    lines.filter { $0.contains("event on tablet 59041 ") }.count)
        }
        let start = CGPoint(x: 270, y: 325)
        let second = CGPoint(x: 310, y: 345)
        let end = CGPoint(x: 420, y: 365)
        guard emit(.tabletProximity, b, start, pen: true, enter: true) else { return false }
        wait(0.20)
        guard tabletCounts() == (1, 0), snapshot("registered") else { return false }
        let t0 = ProcessInfo.processInfo.systemUptime
        guard emit(.mouseMoved, b, start, pen: true) else { return false }
        wait(0.13)
        guard snapshot("after-first-move") else { return false }
        wait(max(0, t0 + Double(gap) / 1000 - ProcessInfo.processInfo.systemUptime))
        guard emit(.mouseMoved, b, second, pen: true) else { return false }
        wait(0.18)
        let prePress = tabletCounts()
        trace("pre-press-receipt", ["proximityCount": prePress.0, "tabletPoints": prePress.1])
        guard snapshot("after-second-move") else { return false }
        for (phase, kind, point) in [("press", CGEventType.leftMouseDown, second),
                                     ("stroke", .leftMouseDragged, end), ("release", .leftMouseUp, end)] {
            guard emit(kind, b, point, pen: true) else { return false }
            wait(0.20)
            guard snapshot(phase) else { return false }
        }
        guard emit(.tabletProximity, b, end, pen: true) else { return false }
        wait(0.20)
        let released = tabletCounts()
        trace("post-exit-receipt", ["proximityCount": released.0, "tabletPoints": released.1])
        guard released == (2, prePress.1 + 3), snapshot("after-exit") else { return false }
        for (target, point, phase) in [(a, CGPoint(x: 500, y: 430), "a-next"),
                                       (b, CGPoint(x: 530, y: 470), "b-next")] {
            guard emit(.leftMouseDown, target, point, pen: false) else { return false }
            wait(0.09)
            guard emit(.leftMouseUp, target, point, pen: false) else { return false }
            wait(0.20)
            guard snapshot(phase) else { return false }
        }
        return tabletCounts() == released
    }
}
