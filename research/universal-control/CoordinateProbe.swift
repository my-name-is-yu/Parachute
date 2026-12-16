import AppKit
import CoreGraphics

@MainActor
func coordinateProbe(_ args: [String]) {
    guard args.count >= 7, let pid = pid_t(args[0]), let wid = Int32(args[1]),
          let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == args[2],
          ["targeted", "focused", "focused-frames", "focused-repeat", "focused-perturb",
           "focused-borrow", "focused-borrow-overlap", "focused-no-fields", "targeted-front", "native",
           "native-click-trace"].contains(args[3]),
          ["hover", "drag"].contains(args[4]),
          let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
          let row = rows.first(where: {
              $0[kCGWindowNumber as String] as? Int32 == wid && $0[kCGWindowOwnerPID as String] as? pid_t == pid
                  && $0[kCGWindowLayer as String] as? Int == 0
          }), let rawBounds = row[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: rawBounds) else {
        emit("coordinate-refused", ["reason": "target window identity unavailable"])
        return
    }
    let nativeClickTrace = args[3] == "native-click-trace"
    let native = args[3] == "native" || nativeClickTrace
    let repeatDrag = ["focused-repeat", "focused-perturb"].contains(args[3])
    let perturb = args[3] == "focused-perturb"
    let borrowOverlap = args[3] == "focused-borrow-overlap"
    let borrow = args[3] == "focused-borrow" || borrowOverlap
    let frameTrace = args[3] == "focused-frames" || repeatDrag || borrow || nativeClickTrace
    let foregroundControl = native || args[3] == "targeted-front"
    let drag = args[4] == "drag"
    let initialFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let points = args.dropFirst(6).compactMap { pair -> CGPoint? in
        let parts = pair.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]),
              x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }
    guard points.count == args.count - 6, points.count >= 2, points.count <= 24,
          !(repeatDrag || borrow || nativeClickTrace) || drag,
          points.allSatisfy({ bounds.contains($0.applying(.init(translationX: bounds.minX, y: bounds.minY))) }),
          (foregroundControl ? initialFront == pid :
             initialFront != nil && initialFront != pid && (args[3].hasPrefix("focused") || !app.isActive)),
          CGPreflightPostEventAccess(),
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let source = CGEventSource(stateID: native ? .hidSystemState : .privateState),
          let startCursor = CGEvent(source: nil)?.location else {
        emit("coordinate-refused", ["reason": "coordinates, foreground policy, button or posting precondition"])
        return
    }
    if !native {
        guard let _: SkyPostToPid = skySymbol("SLEventPostToPid", as: SkyPostToPid.self),
              let _: SkySetInteger = skySymbol("SLEventSetIntegerValueField", as: SkySetInteger.self),
              let _: SkySetWindowLocation = skySymbol("CGEventSetWindowLocation", as: SkySetWindowLocation.self)
        else {
            emit("coordinate-refused", ["reason": "targeted symbols unavailable"])
            return
        }
    }
    let first = points[0]
    if (perturb || borrow) && (
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < 1 ||
        CGEventSource.buttonState(.combinedSessionState, button: .right) ||
        CGEventSource.buttonState(.combinedSessionState, button: .center)
    ) {
        emit("coordinate-refused", ["reason": "diagnostic requires idle mouse"])
        return
    }
    var expectedCursor = startCursor
    let humanDestination = startCursor.applying(.init(translationX: 18, y: 0))
    var overlapAttempted = false
    func sendOwnedHumanMove() {
        overlapAttempted = true
        let human = NSWorkspace.shared.frontmostApplication
        let fixture = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().appendingPathComponent("fixture")
        guard human?.processIdentifier == initialFront, human?.executableURL?.resolvingSymlinksInPath() == fixture,
              CGEvent(source: nil)?.location == expectedCursor,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
              let row = rows.first(where: { row in
                  if row[kCGWindowOwnerName as String] as? String == "Window Server",
                     row[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.cursorWindow)) { return false }
                  guard let raw = row[kCGWindowBounds as String] as? NSDictionary,
                        let box = CGRect(dictionaryRepresentation: raw) else { return false }
                  return box.contains(humanDestination)
              }), row[kCGWindowOwnerPID as String] as? pid_t == initialFront,
              row[kCGWindowName as String] as? String == "Universal Control Human",
              let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: humanDestination, mouseButton: .left) else {
            emit("coordinate-overlap-refused")
            return
        }
        event.setIntegerValueField(.eventSourceUserData, value: probeMarker + 18)
        event.post(tap: .cghidEventTap)
        emit("coordinate-overlap-post", ["x": humanDestination.x, "y": humanDestination.y])
    }
    func moveDiagnosticCursor(to point: CGPoint) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront,
              CGEvent(source: nil)?.location == expectedCursor,
              CGDisplayBounds(CGMainDisplayID()).contains(point),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.combinedSessionState, button: .right),
              !CGEventSource.buttonState(.combinedSessionState, button: .center),
              CGWarpMouseCursorPosition(point) == .success else { return false }
        expectedCursor = point
        let actual = CGEvent(source: nil)?.location
        emit("coordinate-cursor", ["x": point.x, "y": point.y, "matched": actual == point])
        return actual == point
    }
    defer {
        if expectedCursor != startCursor {
            emit("coordinate-restore", ["restored": moveDiagnosticCursor(to: startCursor)])
        }
    }
    var lastScreen = frameTrace ? CGPoint(x: bounds.minX + first.x, y: bounds.minY + first.y) : startCursor
    func capture(_ path: String) -> Bool {
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(wid)", path]
        do { try capture.run() } catch { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        while capture.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        if capture.isRunning { capture.terminate(); return false }
        return capture.terminationStatus == 0
    }
    var frame = 0
    var lastIssuedDrag: CGPoint?
    func post(_ type: CGEventType, _ local: CGPoint) -> Bool {
        let screen = CGPoint(x: bounds.minX + local.x, y: bounds.minY + local.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: screen, mouseButton: .left) else { return false }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventNumber, value: 17)
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(screen.x - lastScreen.x))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(screen.y - lastScreen.y))
        event.setDoubleValueField(.mouseEventPressure, value: [.leftMouseDown, .leftMouseDragged].contains(type) ? 1 : 0)
        lastScreen = screen
        let posted: Bool
        if native {
            event.post(tap: .cghidEventTap)
            posted = true
        } else {
            posted = skyPost(event, pid: pid, target: wid, arm: 14, windowLocation: local, mouseSubtype: 0,
                             pointerWindow: args[3] == "focused-no-fields" ? 0 : nil)
        }
        if posted && type == .leftMouseDragged { lastIssuedDrag = local }
        if borrowOverlap && type == .leftMouseDragged && !overlapAttempted {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.012))
            sendOwnedHumanMove()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.022))
        } else {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: nativeClickTrace ? 0.28 : 0.034))
        }
        let restored = !borrow || expectedCursor == startCursor || moveDiagnosticCursor(to: startCursor)
        emit("coordinate-event", ["kind": type.rawValue, "x": local.x, "y": local.y, "posted": posted,
                                  "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                                  "cursorChanged": CGEvent(source: nil)?.location != startCursor,
                                  "sharedHeld": CGEventSource.buttonState(.combinedSessionState, button: .left)])
        if frameTrace && posted {
            let path = URL(fileURLWithPath: args[5]).deletingPathExtension().path + "-step-\(frame).png"
            emit("coordinate-frame", ["step": frame, "kind": type.rawValue, "captured": capture(path)])
            frame += 1
        }
        return posted && restored
    }
    guard post(.mouseMoved, first), NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront,
          !drag || post(.leftMouseDown, first) else {
        emit("coordinate-incomplete", ["reason": "initial event dispatch failed"])
        return
    }
    var last = first
    var complete = true
    for (index, point) in points.dropFirst().enumerated() {
        if perturb && index == 1 {
            let shifted = CGPoint(x: startCursor.x, y: startCursor.y + 41)
            if !moveDiagnosticCursor(to: shifted) { complete = false; break }
        }
        if borrow {
            let query = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
            if !moveDiagnosticCursor(to: query) { complete = false; break }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront,
              post(drag ? .leftMouseDragged : .mouseMoved, point) else {
            complete = false
            break
        }
        last = point
    }
    if complete { _ = capture(args[5]) }
    if drag, !post(.leftMouseUp, lastIssuedDrag ?? last) { complete = false }
    if repeatDrag && complete && NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront {
        if perturb && !moveDiagnosticCursor(to: startCursor) { complete = false }
        if complete, post(.mouseMoved, first), NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront,
           post(.leftMouseDown, first) {
            last = first
            for point in points.dropFirst() {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront,
                      post(.leftMouseDragged, point) else { complete = false; break }
                last = point
            }
            if !post(.leftMouseUp, last) { complete = false }
        } else {
            complete = false
        }
    }
    if nativeClickTrace && NSWorkspace.shared.frontmostApplication?.processIdentifier != initialFront {
        complete = false
    }
    if frameTrace && drag && complete && NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront {
        let next = CGPoint(x: first.x, y: last.y)
        complete = post(.mouseMoved, next)
        if nativeClickTrace && complete {
            complete = NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFront
                && post(.leftMouseDown, next) && post(.leftMouseUp, next)
        }
    }
    emit(complete ? "coordinate-complete" : "coordinate-incomplete", ["target": wid])
}
