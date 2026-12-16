import AppKit
import CoreGraphics
import Darwin

let probeMarker: Int64 = 0x50435200

typealias SkyPostToPid = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Void
typealias SkySetInteger = @convention(c) (UnsafeMutableRawPointer, UInt32, Int64) -> Void
typealias SkySetWindowLocation = @convention(c) (UnsafeMutableRawPointer, Double, Double) -> Void
typealias SkyPostRecord = @convention(c) (UnsafeRawPointer, UnsafePointer<UInt8>) -> Int32
typealias GetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
typealias MainConnection = @convention(c) () -> UInt32
typealias WindowOwner = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<UInt32>) -> Int32
typealias ConnectionPSN = @convention(c) (UInt32, UnsafeMutableRawPointer) -> Int32

func skySymbol<T>(_ name: String, as: T.Type) -> T? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                              RTLD_LAZY | RTLD_LOCAL),
          let symbol = dlsym(handle, name) else { return nil }
    return unsafeBitCast(symbol, to: T.self)
}

@MainActor
func skyPost(_ event: CGEvent, pid: pid_t, target: Int32, arm: Int, windowLocation: CGPoint? = nil) -> Bool {
    guard let post: SkyPostToPid = skySymbol("SLEventPostToPid", as: SkyPostToPid.self) else {
        emit("pid-refused", ["reason": "SLEventPostToPid unresolved"])
        return false
    }
    guard let set: SkySetInteger = skySymbol("SLEventSetIntegerValueField", as: SkySetInteger.self) else {
        emit("pid-refused", ["reason": "SLEventSetIntegerValueField unresolved"])
        return false
    }
    let raw = Unmanaged.passUnretained(event).toOpaque()
    if let windowLocation {
        guard let setLocation: SkySetWindowLocation = skySymbol("CGEventSetWindowLocation",
                                                               as: SkySetWindowLocation.self) else {
            emit("pid-refused", ["reason": "CGEventSetWindowLocation unresolved"])
            return false
        }
        setLocation(raw, windowLocation.x, windowLocation.y)
        set(raw, 1, 1)
    }
    set(raw, 40, Int64(pid))
    set(raw, 51, Int64(target))
    set(raw, 52, Int64(target))
    set(raw, 91, Int64(target))
    set(raw, 92, Int64(target))
    set(raw, 101, probeMarker + Int64(arm))
    post(pid, raw)
    return true
}

func fixturePSN(_ pid: pid_t, window: UInt32) -> [UInt8]? {
    var psn = [UInt8](repeating: 0, count: 8)
    if let main: MainConnection = skySymbol("CGSMainConnectionID", as: MainConnection.self),
       let owner: WindowOwner = skySymbol("SLSGetWindowOwner", as: WindowOwner.self),
       let connection: ConnectionPSN = skySymbol("SLSGetConnectionPSN", as: ConnectionPSN.self) {
        var ownerConnection: UInt32 = 0
        if owner(main(), window, &ownerConnection) == 0,
           ownerConnection != 0,
           connection(ownerConnection, &psn) == 0 { return psn }
    }
    guard let get: GetPSN = skySymbol("GetProcessForPID", as: GetPSN.self) else { return nil }
    return get(pid, &psn) == 0 ? psn : nil
}

@MainActor
func skyFocusRecord(_ pid: pid_t, window: Int32) {
    guard let post: SkyPostRecord = skySymbol("SLPSPostEventRecordTo", as: SkyPostRecord.self) else {
        emit("skylight-focus-unavailable", ["reason": "SLPSPostEventRecordTo unresolved"])
        return
    }
    guard let psn = fixturePSN(pid, window: UInt32(window)) else {
        emit("skylight-focus-unavailable", ["reason": "fixture PSN lookup failed"])
        return
    }
    var record = [UInt8](repeating: 0, count: 0xF8)
    record[0x04] = 0xF8
    record[0x08] = 0x0D
    var little = window.littleEndian
    withUnsafeBytes(of: &little) { record.replaceSubrange(0x3C..<0x40, with: $0) }
    record[0x8A] = 0x01
    let status = psn.withUnsafeBytes { post($0.baseAddress!, record) }
    emit("skylight-focus", ["status": status, "target": window])
}

final class ProbeApplication: NSApplication {
    static var activeProbe: Int?

    override func sendEvent(_ event: NSEvent) {
        if let arm = Self.activeProbe,
           [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown, .keyUp].contains(event.type) {
            let point = event.locationInWindow
            let buttons = NSEvent.pressedMouseButtons
            emit("pid-receipt", ["arm": arm, "kind": event.type.rawValue, "wid": event.windowNumber,
                                 "active": isActive, "keyWindow": keyWindow?.windowNumber ?? 0,
                                 "x": point.x, "y": point.y,
                                 "globalHeld": buttons & 1 != 0, "pressedMouseButtons": buttons,
                                 "tagged": event.cgEvent?.getIntegerValueField(.eventSourceUserData)
                                     == probeMarker + Int64(arm)])
        }
        super.sendEvent(event)
    }
}

final class ProbeEditor: NSTextView {
    override func keyDown(with event: NSEvent) {
        emit("target-keyDown", ["wid": event.windowNumber, "receiver": window?.windowNumber ?? 0,
                                "characters": event.characters ?? "",
                                "marked": hasMarkedText()])
        super.keyDown(with: event)
    }
}

@MainActor
extension Fixture {
    func scopedText() {
        guard let target, let probeEditor, !target.isKeyWindow, human?.isKeyWindow == true else { return }
        let before = probeEditor.string
        let cursor = CGEvent(source: nil)?.location
        probeEditor.insertText("雪😀", replacementRange: NSRange(location: 0, length: before.utf16.count))
        emit("scoped-text", ["before": before, "after": probeEditor.string, "wid": target.windowNumber,
                             "targetIsKey": target.isKeyWindow, "cursorChanged": CGEvent(source: nil)?.location != cursor])
    }

    func pidEvents(_ arm: Int) {
        let postPermission = CGPreflightPostEventAccess()
        emit("pid-begin", ["arm": arm, "postPermission": postPermission])
        guard postPermission else { emit("pid-refused", ["reason": "post access unavailable"]); return }
        guard let target, let counter, !target.isKeyWindow, human?.isKeyWindow == true else {
            emit("pid-refused", ["reason": "wrong fixture key state"])
            return
        }
        let initialCursor = CGEvent(source: nil)?.location
        let monitorID = CGMainDisplayID()
        let mainBottom = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == monitorID }?.frame.maxY
        let stateID: CGEventSourceStateID = arm == 1 ? .combinedSessionState : .privateState
        guard let mainBottom else { emit("pid-refused", ["reason": "main screen missing"]); return }
        emit("pid-source-start", ["arm": arm, "state": stateID.rawValue])
        guard let source = CGEventSource(stateID: stateID) else {
            emit("pid-refused", ["reason": "event source unavailable"])
            return
        }
        emit("pid-source-ready", ["arm": arm])
        ProbeApplication.activeProbe = arm
        if arm == 6 {
            skyFocusRecord(getpid(), window: Int32(target.windowNumber))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            emit("skylight-focus-readback", ["targetIsKey": target.isKeyWindow,
                                               "humanIsKey": human?.isKeyWindow ?? false,
                                               "active": NSApp.isActive,
                                               "frontPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0])
        }
        if arm == 3 || arm == 5 || arm == 6 {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: arm == 3 ? 17 : 7,
                                          keyDown: down) else { return }
                event.setIntegerValueField(.eventSourceUserData, value: probeMarker + Int64(arm))
                if arm != 3 {
                    emit("skylight-key-post", ["down": down, "posted": skyPost(event, pid: getpid(),
                                                                  target: Int32(target.windowNumber), arm: arm)])
                } else {
                    event.postToPid(getpid())
                }
            }
        } else {
            for (type, x) in [(CGEventType.leftMouseDown, 45), (.leftMouseDragged, 82), (.leftMouseUp, 110)] {
                let localPoint = CGPoint(x: x, y: 31)
                let nsPoint = target.convertPoint(toScreen: localPoint)
                let point = CGPoint(x: nsPoint.x, y: mainBottom - nsPoint.y)
                guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                          mouseCursorPosition: point, mouseButton: .left) else { return }
                event.setIntegerValueField(.eventSourceUserData, value: probeMarker + Int64(arm))
                event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(target.windowNumber))
                event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                                           value: Int64(target.windowNumber))
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.setDoubleValueField(.mouseEventPressure, value: type == .leftMouseUp ? 0 : 1)
                if arm == 7 {
                    let stamp = CGPoint(x: localPoint.x, y: target.frame.height - localPoint.y)
                    let posted = skyPost(event, pid: getpid(), target: Int32(target.windowNumber),
                                         arm: arm, windowLocation: stamp)
                    emit("skylight-mouse-post", ["kind": type.rawValue, "posted": posted])
                } else {
                    event.postToPid(getpid())
                }
            }
        }
        emit("pid-sent", ["arm": arm, "target": target.windowNumber])
        emit("pid-post", ["arm": arm, "target": target.windowNumber,
                          "sessionHeld": CGEventSource.buttonState(.combinedSessionState, button: .left),
                          "count": counter.stringValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            emit("pid-readback", ["arm": arm, "targetIsKey": target.isKeyWindow,
                                  "targetText": self.probeEditor?.string ?? "",
                                  "paintPoints": self.canvases.map { $0.points.count },
                                  "cursorChanged": CGEvent(source: nil)?.location != initialCursor])
            ProbeApplication.activeProbe = nil
        }
    }
}
